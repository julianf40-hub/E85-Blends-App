//
//  CommunityPriceService.swift
//  EightyFiveBlends
//
//  Created by Codex on 4/27/26.
//

import Foundation

enum CommunityPriceServiceError: LocalizedError {
    case notConfigured
    case invalidBaseURL
    case requestFailed(statusCode: Int, message: String)
    case invalidResponse
    case stationLookupFailed
    /// 85Blends 2.4.2 (SEC-2) — a community WRITE was refused by a rate limit or the emergency shutoff
    /// (see CommunityReportRefusal). `retryAfter` is only ever a valid `Retry-After` from the server.
    case rateLimited(retryAfter: Date?)
    case reportingUnavailable(retryAfter: Date?)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Community price sync is not configured yet."
        case .invalidBaseURL:
            return "Community price sync URL is invalid."
        case .requestFailed:
            return "Community price sync request failed."
        case .invalidResponse:
            return "Community price sync returned an unexpected response."
        case .stationLookupFailed:
            return "Community station lookup failed."
        case .rateLimited:
            return "Community reporting limit reached."
        case .reportingUnavailable:
            return "Community reporting is temporarily unavailable."
        }
    }
}

/// 85Blends 2.4.2 — what the client asks the community report tables for. Reads select only public
/// fields (no anonymous reporter ID); report writes ask for an empty acknowledgement. The anonymous
/// ID is still SENT with each report, for the backend's abuse controls.
enum CommunityReportFields {
    static let priceRead = "id,station_id,price,reported_at,created_at"
    static let ethanolRead = "id,station_id,ethanol_percentage,reported_at,created_at"
    /// 85Blends 2.4.2 — newest first with a fixed tie-break (`created_at`, then `id`), for price and ethanol alike, matching
    /// the identity functions and Android. Price previously had no tie-break, so two reports with the same `reported_at`
    /// could alternate between refreshes.
    static let latestOrder = "reported_at.desc,created_at.desc,id.desc"
    static let minimalWritePreference = "return=minimal"
}

struct CommunityPriceService {
    private static let maximumNoteLength = 500
    private static let defaultTimeoutInterval: TimeInterval = 18

    private let config: SupabaseConfig
    private let session: URLSession
    private let identityAvailability: CommunityIdentityAvailability
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(session: URLSession = CommunityPriceService.defaultSession,
         identityAvailability: CommunityIdentityAvailability = .shared) throws {
        do {
            self.config = try SupabaseConfig.load()
        } catch {
            throw CommunityPriceServiceError.notConfigured
        }

        #if INTERNAL_BUILD
        // 85Blends 2.4.2 — Internal builds must never reach the production community backend. Fail closed:
        // whatever session the caller supplied, only an in-memory fixture session or a test-intercepted one
        // survives; every other session is replaced. No runtime flag, environment variable or default alters this.
        if CommunityReportFixture.isInMemory(session) || ReferralAnalyticsSafetyPolicy.isInterceptedTestSession(session) {
            self.session = session
        } else {
            self.session = CommunityReportFixture.inMemorySession
        }
        #else
        self.session = session
        #endif
        self.identityAvailability = identityAvailability

        let decoder = JSONDecoder()
        // PostgREST returns created_at with fractional seconds, which `.iso8601` is not guaranteed
        // to read on every supported OS; see SupabaseTimestampDecoding.swift. The encoder is unchanged.
        decoder.dateDecodingStrategy = SupabaseTimestamp.decodingStrategy
        self.decoder = decoder

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
    }

    #if DEBUG || INTERNAL_BUILD
    /// Inspection hook for the Internal isolation tests: true when this instance's transport is the in-memory fixture.
    var usesInMemoryTransport: Bool { CommunityReportFixture.isInMemory(session) }
    #endif

    private static var defaultSession: URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = defaultTimeoutInterval
        configuration.timeoutIntervalForResource = defaultTimeoutInterval
        return URLSession(configuration: configuration)
    }

    static var anonymousReporterID: String {
        let key = "communityPriceReporterID"
        if let existing = UserDefaults.standard.string(forKey: key), existing.isEmpty == false {
            return existing
        }

        let generated = UUID().uuidString
        UserDefaults.standard.set(generated, forKey: key)
        return generated
    }

    func fetchLatestPrice(forNormalizedStationKey normalizedStationKey: String) async throws -> CommunityPriceSummary? {
        let trimmedKey = normalizedStationKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedKey.isEmpty == false else { return nil }

        let station = try await fetchCommunityStation(forNormalizedStationKey: trimmedKey)
        guard let stationID = station?.id else { return nil }

        var components = try reportsEndpointComponents()
        components.queryItems = [
            // 85Blends 2.4.2 — only the public fields Stations shows; never the reporter ID, app version or note.
            URLQueryItem(name: "select", value: CommunityReportFields.priceRead),
            URLQueryItem(name: "station_id", value: "eq.\(stationID.uuidString)"),
            URLQueryItem(name: "order", value: CommunityReportFields.latestOrder),
            URLQueryItem(name: "limit", value: "1")
        ]

        let reports: [CommunityPriceReport] = try await performRequest(
            components: components,
            method: "GET",
            functionName: "fetchLatestPrice"
        )

        guard reports.isEmpty == false else { return nil }

        return CommunityPriceSummary(
            normalizedStationKey: trimmedKey,
            latestReport: reports.first,
            reportCount: reports.first == nil ? 0 : 1
        )
    }

    func fetchLatestEthanolReport(
        forNormalizedStationKey normalizedStationKey: String
    ) async throws -> CommunityEthanolSummary? {
        let trimmedKey = normalizedStationKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedKey.isEmpty == false else { return nil }

        let station = try await fetchCommunityStation(forNormalizedStationKey: trimmedKey)
        guard let stationID = station?.id else { return nil }

        var components = try ethanolReportsEndpointComponents()
        components.queryItems = [
            URLQueryItem(
                name: "select",
                value: CommunityReportFields.ethanolRead
            ),
            URLQueryItem(name: "station_id", value: "eq.\(stationID.uuidString)"),
            URLQueryItem(name: "order", value: CommunityReportFields.latestOrder),
            URLQueryItem(name: "limit", value: "1")
        ]

        let reports: [CommunityEthanolReport] = try await performRequest(
            components: components,
            method: "GET",
            functionName: "fetchLatestEthanolReport"
        )

        guard reports.isEmpty == false else { return nil }

        return CommunityEthanolSummary(
            normalizedStationKey: trimmedKey,
            latestReport: reports.first,
            reportCount: reports.first == nil ? 0 : 1
        )
    }

    /// 2.3.2 community-station upsert security hardening: this used to send
    /// `Prefer: resolution=merge-duplicates`, which PostgREST turns into
    /// `INSERT ... ON CONFLICT (normalized_key) DO UPDATE ...` -- Postgres requires UPDATE
    /// privilege for that statement shape regardless of whether a conflict actually occurs.
    /// Granting anonymous clients UPDATE on an existing community station's display/location
    /// fields just to make this upsert convenient was broader than the app actually needs: no
    /// legitimate 85Blends flow edits an *existing* station's details from this call -- the
    /// existence check three lines below already returns early with the current row whenever
    /// one is found, so the POST below only ever runs for a normalized_key this client believes
    /// is genuinely new.
    ///
    /// `Prefer: resolution=ignore-duplicates` instead generates
    /// `INSERT ... ON CONFLICT (normalized_key) DO NOTHING`, which requires only INSERT
    /// privilege -- never UPDATE -- because a DO NOTHING conflict action never touches the
    /// conflicting row. The only behavior difference from the caller's perspective: if another
    /// request has *just* created the same normalized_key (the genuine concurrent-race case --
    /// two devices reporting the same brand-new station within the same moment), this insert
    /// becomes a no-op and PostgREST returns an empty body/array instead of the row. That exact
    /// case was already handled below (`isResponseBodyEmpty` / the empty-array branch of
    /// `decodeSingleOrArray`), which falls back to re-fetching by normalized_key -- so both
    /// racing clients still converge on the one row the winner created, they just never attempt
    /// to overwrite its fields to do so.
    func upsertCommunityStation(
        normalizedStationKey: String,
        name: String,
        streetAddress: String?,
        city: String?,
        state: String?,
        zip: String?,
        latitude: Double?,
        longitude: Double?
    ) async throws -> CommunityStation {
        if let existingStation = try await fetchCommunityStation(forNormalizedStationKey: normalizedStationKey) {
            return existingStation
        }

        var components = try stationsEndpointComponents()
        components.queryItems = [
            URLQueryItem(name: "on_conflict", value: "normalized_key")
        ]

        let payload = CommunityStationPayload(
            normalizedStationKey: normalizedStationKey,
            name: name,
            streetAddress: streetAddress,
            city: city,
            state: state,
            zip: zip,
            latitude: latitude,
            longitude: longitude,
            updatedAt: .now
        )

        let data: Data
        do {
            data = try await performRequestData(
                components: components,
                method: "POST",
                functionName: "upsertCommunityStation",
                payload: AnyEncodable(payload),
                extraHeaders: [
                    "Prefer": "resolution=ignore-duplicates,return=representation"
                ]
            )
        } catch {
            if let existingStation = try await fetchCommunityStation(forNormalizedStationKey: normalizedStationKey) {
                return existingStation
            }
            throw error
        }

        if isResponseBodyEmpty(data) {
            if let existingStation = try await fetchCommunityStation(forNormalizedStationKey: normalizedStationKey) {
                return existingStation
            }
            throw CommunityPriceServiceError.stationLookupFailed
        }

        if let station = try decodeSingleOrArray(CommunityStation.self, from: data) {
            return station
        }

        if let existingStation = try await fetchCommunityStation(forNormalizedStationKey: normalizedStationKey) {
            return existingStation
        }

        throw CommunityPriceServiceError.stationLookupFailed
    }

    // MARK: - Shared station identity (85Blends 2.4.2; see CommunityStationIdentity.swift)

    /// The latest price and ethanol report for every key, each key answered on its own.
    ///
    /// Asks `community_station_latest` first, in chunks of 40 keys. If the backend does not have the function (404 /
    /// PGRST202), the remaining keys use the existing per-key table reads, and the function is not asked again for ten
    /// minutes. Any other failure of a chunk marks only that chunk's keys as failed — never retried against the tables. In
    /// the table path, a key whose price or ethanol read fails is failed for that kind only.
    func fetchCommunityLatest(keys: Set<String>) async -> CommunityLatestResult {
        var result = CommunityLatestResult()
        var remaining = CommunityIdentityRequest.chunks(of: keys)

        while identityAvailability.shouldTry(.latest), let chunk = remaining.first {
            switch await fetchCanonicalLatest(chunk: chunk) {
            case .missingFunction:
                identityAvailability.markMissing(.latest)
            case .failed:
                remaining.removeFirst()
                for key in chunk {
                    result.prices[key] = .failed
                    result.ethanol[key] = .failed
                }
            case .rows(let rows):
                remaining.removeFirst()
                var byKey: [String: CommunityStationLatestRow] = [:]
                for row in rows where byKey[row.requestedKey] == nil { byKey[row.requestedKey] = row }
                for key in chunk {
                    // A key with no row has no community station: an authoritative "nothing", not a failure.
                    result.prices[key] = .value(byKey[key]?.priceSummary)
                    result.ethanol[key] = .value(byKey[key]?.ethanolSummary)
                }
            }
        }

        let legacyKeys = remaining.flatMap { $0 }
        guard legacyKeys.isEmpty == false else { return result }
        await withTaskGroup(of: (String, CommunityKeyOutcome<CommunityPriceSummary>, CommunityKeyOutcome<CommunityEthanolSummary>).self) { group in
            for key in legacyKeys {
                group.addTask {
                    let (price, ethanol) = await legacyLatest(forKey: key)
                    return (key, price, ethanol)
                }
            }
            for await (key, price, ethanol) in group {
                result.prices[key] = price
                result.ethanol[key] = ethanol
            }
        }
        return result
    }

    /// The table reads for one key, the price and the ethanol read failing independently.
    private func legacyLatest(forKey key: String) async
        -> (CommunityKeyOutcome<CommunityPriceSummary>, CommunityKeyOutcome<CommunityEthanolSummary>) {
        let price: CommunityKeyOutcome<CommunityPriceSummary>
        do { price = .value(try await fetchLatestPrice(forNormalizedStationKey: key)) } catch { price = .failed }
        let ethanol: CommunityKeyOutcome<CommunityEthanolSummary>
        do { ethanol = .value(try await fetchLatestEthanolReport(forNormalizedStationKey: key)) } catch { ethanol = .failed }
        return (price, ethanol)
    }

    private enum CanonicalChunkOutcome {
        case rows([CommunityStationLatestRow])
        case missingFunction
        case failed
    }

    private func fetchCanonicalLatest(chunk: [String]) async -> CanonicalChunkOutcome {
        do {
            var components = try endpointComponents(path: "rpc/community_station_latest")
            components.queryItems = [URLQueryItem(name: "p_keys", value: CommunityIdentityRequest.postgresTextArray(chunk))]
            let (statusCode, data) = try await performRawRequest(components: components, method: "GET",
                                                                 functionName: "community_station_latest")
            guard (200...299).contains(statusCode) else {
                return CommunityIdentityRequest.isMissingFunction(statusCode: statusCode, postgrestCode: postgrestCode(in: data))
                    ? .missingFunction : .failed
            }
            return .rows(try decoder.decode([CommunityStationLatestRow].self, from: data))
        } catch {
            return .failed
        }
    }

    /// The community station record a report for this key is filed under.
    ///
    /// Asks `resolve_community_station` with the same name, address and coordinates the key was built from (the server only
    /// links a record whose key agrees with its own fields) and files under the returned `record_id`. If the backend has no
    /// resolver (404 / PGRST202), this uses the existing look-up-then-insert-by-key flow, which needs only the INSERT
    /// privilege the anon role already has, and the resolver is not asked again for ten minutes. Any other resolver failure
    /// throws, so no report is sent. Values the resolver would refuse outright (blank or over-long name or key) also use
    /// the existing flow, exactly as before 2.4.2. `externalID` is sent only when it is a positive catalogue id.
    func resolveStationRecordID(
        normalizedStationKey: String,
        name: String,
        streetAddress: String?,
        city: String?,
        state: String?,
        zip: String?,
        latitude: Double?,
        longitude: Double?,
        catalogueID: Int? = nil
    ) async throws -> UUID {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolverAccepts = normalizedStationKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            && normalizedStationKey.count <= 512 && trimmedName.isEmpty == false && trimmedName.count <= 200

        if resolverAccepts, identityAvailability.shouldTry(.resolver) {
            let payload = ResolveCommunityStationPayload(
                normalizedKey: normalizedStationKey, name: name, address: streetAddress, city: city, state: state, zip: zip,
                latitude: latitude, longitude: longitude, externalID: CommunityStationExternalID.validated(catalogueID))
            let (statusCode, data) = try await performRawRequest(
                components: try endpointComponents(path: "rpc/resolve_community_station"), method: "POST",
                functionName: "resolve_community_station", payload: AnyEncodable(payload))
            if (200...299).contains(statusCode) {
                guard let resolution = try decodeSingleOrArray(CommunityStationResolution.self, from: data),
                      let filingID = resolution.filingID else { throw CommunityPriceServiceError.invalidResponse }
                return filingID
            }
            guard CommunityIdentityRequest.isMissingFunction(statusCode: statusCode, postgrestCode: postgrestCode(in: data)) else {
                throw CommunityPriceServiceError.requestFailed(statusCode: statusCode, message: "Community station resolution failed.")
            }
            identityAvailability.markMissing(.resolver)
        }

        let station = try await upsertCommunityStation(normalizedStationKey: normalizedStationKey, name: name,
                                                       streetAddress: streetAddress, city: city, state: state, zip: zip,
                                                       latitude: latitude, longitude: longitude)
        guard let id = station.id else { throw CommunityPriceServiceError.stationLookupFailed }
        return id
    }

    private func postgrestCode(in data: Data) -> String? {
        (try? decoder.decode(SupabaseErrorResponse.self, from: data))?.code
    }

    func submitPriceReport(
        normalizedStationKey: String,
        stationID: UUID? = nil,
        price: Double,
        reportedAt: Date = .now,
        notes: String? = nil,
        appVersion: String? = nil
    ) async throws -> CommunityPriceReport {
        let resolvedStationID: UUID
        if let stationID {
            resolvedStationID = stationID
        } else {
            let station = try await upsertCommunityStation(
                normalizedStationKey: normalizedStationKey,
                name: normalizedStationKey,
                streetAddress: nil,
                city: nil,
                state: nil,
                zip: nil,
                latitude: nil,
                longitude: nil
            )
            guard let stationID = station.id else {
                throw CommunityPriceServiceError.stationLookupFailed
            }
            resolvedStationID = stationID
        }

        let limitedNotes = Self.limitedNote(from: notes)
        let payload = CommunityPriceReportPayload(
            stationID: resolvedStationID,
            price: roundedPrice(price),
            reportedAt: reportedAt,
            reporterID: Self.anonymousReporterID,
            note: limitedNotes,
            appVersion: appVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        let data = try await performRequestData(
            components: try reportsEndpointComponents(),
            method: "POST",
            functionName: "submitPriceReport",
            payload: AnyEncodable(payload),
            extraHeaders: [
                // 85Blends 2.4.2 — the write is acknowledged with an empty body; the confirmed
                // value comes from this submission, so no other reporter's data is returned.
                "Prefer": CommunityReportFields.minimalWritePreference
            ]
        )

        if isResponseBodyEmpty(data) {
            return CommunityPriceReport(
                id: nil,
                stationID: resolvedStationID,
                normalizedStationKey: normalizedStationKey,
                price: roundedPrice(price),
                reportedAt: reportedAt,
                reporterID: "",
                notes: limitedNotes,
                createdAt: nil
            )
        }

        if let report = try decodeSingleOrArray(CommunityPriceReport.self, from: data) {
            return report
        }

        throw CommunityPriceServiceError.invalidResponse
    }

    func submitEthanolReport(
        normalizedStationKey: String,
        stationID: UUID? = nil,
        ethanolPercentage: Double,
        reportedAt: Date = .now,
        notes: String? = nil,
        appVersion: String? = nil
    ) async throws -> CommunityEthanolReport {
        let resolvedStationID: UUID
        if let stationID {
            resolvedStationID = stationID
        } else {
            let station = try await upsertCommunityStation(
                normalizedStationKey: normalizedStationKey,
                name: normalizedStationKey,
                streetAddress: nil,
                city: nil,
                state: nil,
                zip: nil,
                latitude: nil,
                longitude: nil
            )
            guard let stationID = station.id else {
                throw CommunityPriceServiceError.stationLookupFailed
            }
            resolvedStationID = stationID
        }

        let normalizedPercentage = CommunityEthanolValidation.normalizedToOneDecimalPlace(
            ethanolPercentage
        )
        let limitedNotes = Self.limitedNote(from: notes)
        let payload = CommunityEthanolReportPayload(
            stationID: resolvedStationID,
            ethanolPercentage: normalizedPercentage,
            reportedAt: reportedAt,
            reporterID: Self.anonymousReporterID,
            note: limitedNotes,
            appVersion: appVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        let data = try await performRequestData(
            components: try ethanolReportsEndpointComponents(),
            method: "POST",
            functionName: "submitEthanolReport",
            payload: AnyEncodable(payload),
            extraHeaders: [
                // 85Blends 2.4.2 — the write is acknowledged with an empty body; the confirmed
                // value comes from this submission, so no other reporter's data is returned.
                "Prefer": CommunityReportFields.minimalWritePreference
            ]
        )

        if isResponseBodyEmpty(data) {
            return CommunityEthanolReport(
                id: nil,
                stationID: resolvedStationID,
                ethanolPercentage: normalizedPercentage,
                reportedAt: reportedAt,
                reporterID: "",
                notes: limitedNotes,
                createdAt: nil
            )
        }

        if let report = try decodeSingleOrArray(CommunityEthanolReport.self, from: data) {
            return report
        }

        throw CommunityPriceServiceError.invalidResponse
    }

    private func stationsEndpointComponents() throws -> URLComponents {
        try endpointComponents(path: "community_stations")
    }

    private func reportsEndpointComponents() throws -> URLComponents {
        try endpointComponents(path: "e85_price_reports")
    }

    private func ethanolReportsEndpointComponents() throws -> URLComponents {
        try endpointComponents(path: "e85_ethanol_reports")
    }

    private func fetchCommunityStation(forNormalizedStationKey normalizedStationKey: String) async throws -> CommunityStation? {
        var components = try stationsEndpointComponents()
        components.queryItems = [
            URLQueryItem(name: "select", value: "id,normalized_key,name,address,city,state,zip,latitude,longitude,created_at,updated_at"),
            URLQueryItem(name: "normalized_key", value: "eq.\(normalizedStationKey)"),
            URLQueryItem(name: "limit", value: "1")
        ]

        let stations: [CommunityStation] = try await performRequest(
            components: components,
            method: "GET",
            functionName: "fetchCommunityStation"
        )

        return stations.first
    }

    private func endpointComponents(path: String) throws -> URLComponents {
        let endpoint = try normalizedRESTBaseURL().appending(path: path)

        guard let components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw CommunityPriceServiceError.invalidBaseURL
        }

        return components
    }

    private func normalizedRESTBaseURL() throws -> URL {
        let pathComponents = config.url.pathComponents.filter { $0 != "/" }

        if pathComponents.suffix(2) == ["rest", "v1"] {
            return config.url
        }

        return config.url
            .appending(path: "rest")
            .appending(path: "v1")
    }

    private func performRequest<Response: Decodable>(
        components: URLComponents,
        method: String,
        functionName: String,
        payload: AnyEncodable? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> Response {
        let data = try await performRequestData(
            components: components,
            method: method,
            functionName: functionName,
            payload: payload,
            extraHeaders: extraHeaders
        )

        return try decoder.decode(Response.self, from: data)
    }

    private func performRequestData(
        components: URLComponents,
        method: String,
        functionName: String,
        payload: AnyEncodable? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> Data {
        let (statusCode, data) = try await performRawRequest(components: components, method: method, functionName: functionName,
                                                             payload: payload, extraHeaders: extraHeaders)
        guard (200...299).contains(statusCode) else {
            throw CommunityPriceServiceError.requestFailed(
                statusCode: statusCode,
                message: "Community price sync request failed."
            )
        }
        return data
    }

    /// The status and body of one request; a non-2xx status is returned, not thrown, so the identity functions can tell a
    /// missing function (404 / PGRST202) from any other failure. Transport errors still throw.
    private func performRawRequest(
        components: URLComponents,
        method: String,
        functionName: String,
        payload: AnyEncodable? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> (statusCode: Int, data: Data) {
        var components = components
        // 85Blends 2.4.2 — URLComponents leaves a literal "+" in a query value, and PostgREST decodes "+" as a space, so a
        // station key containing "+" never matched its own row. Encode it, like every other reserved character.
        if let query = components.percentEncodedQuery, query.contains("+") {
            components.percentEncodedQuery = query.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else {
            throw CommunityPriceServiceError.invalidBaseURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        config.publicRESTHeaders().forEach { request.setValue($1, forHTTPHeaderField: $0) }
        extraHeaders.forEach { request.setValue($1, forHTTPHeaderField: $0) }

        var debugPayloadKeys: [String] = []
        var debugPayloadValues: [String: String] = [:]
        if let payload {
            let requestBody = try encoder.encode(payload)
            request.httpBody = requestBody
            #if DEBUG
            let payloadSummary = debugPayloadSummary(from: requestBody)
            debugPayloadKeys = payloadSummary.keys
            debugPayloadValues = payloadSummary.values
            #endif
        }

        #if INTERNAL_BUILD
        // Second, independent barrier: no request leaves this service on a live transport in an Internal build.
        guard CommunityReportFixture.isInMemory(session) || ReferralAnalyticsSafetyPolicy.isInterceptedTestSession(session) else {
            throw CommunityPriceServiceError.notConfigured
        }
        #endif
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw CommunityPriceServiceError.invalidResponse
        }

        // 85Blends 2.4.2 (SEC-2) — a refused WRITE is its own error (one request, no retry). Reads and every
        // non-refusal status continue exactly as before.
        if method == "POST", (200...299).contains(httpResponse.statusCode) == false,
           let refusal = CommunityReportRefusal.classify(
               statusCode: httpResponse.statusCode, body: data,
               retryAfterHeader: httpResponse.value(forHTTPHeaderField: "Retry-After")) {
            switch refusal {
            case .rateLimited(let retryAfter): throw CommunityPriceServiceError.rateLimited(retryAfter: retryAfter)
            case .unavailable(let retryAfter): throw CommunityPriceServiceError.reportingUnavailable(retryAfter: retryAfter)
            }
        }

        #if DEBUG
        if (200...299).contains(httpResponse.statusCode) == false {
            logSupabaseFailure(
                functionName: functionName,
                method: method,
                statusCode: httpResponse.statusCode,
                data: data,
                url: url,
                payloadKeys: debugPayloadKeys,
                payloadValues: debugPayloadValues
            )
        }
        #endif

        return (httpResponse.statusCode, data)
    }

    private func roundedPrice(_ price: Double) -> Double {
        (price * 100).rounded() / 100
    }

    private static func limitedNote(from notes: String?) -> String? {
        guard let trimmedNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines),
              trimmedNotes.isEmpty == false else {
            return nil
        }

        return String(trimmedNotes.prefix(maximumNoteLength))
    }

    private func isResponseBodyEmpty(_ data: Data) -> Bool {
        guard data.isEmpty == false else { return true }
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty
    }

    private func decodeSingleOrArray<T: Decodable>(_ type: T.Type, from data: Data) throws -> T? {
        if let single = try? decoder.decode(T.self, from: data) {
            return single
        }

        if let array = try? decoder.decode([T].self, from: data) {
            return array.first
        }

        return nil
    }

    #if DEBUG
    private func logSupabaseFailure(
        functionName: String,
        method: String,
        statusCode: Int,
        data: Data,
        url: URL,
        payloadKeys: [String],
        payloadValues: [String: String]
    ) {
        let responseBody = String(data: data, encoding: .utf8) ?? "<non-UTF8 response body>"
        let decodedError = try? decoder.decode(SupabaseErrorResponse.self, from: data)
        let endpoint = fullEndpointPath(from: url)
        let payloadKeysText = payloadKeys.isEmpty ? "[]" : payloadKeys.joined(separator: ", ")
        let payloadValuesText = payloadValues.isEmpty
            ? "[:]"
            : payloadValues
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: ", ")

        print(
            """
            Supabase request failed
            - function: \(functionName)
            - method: \(method)
            - endpoint: \(endpoint)
            - status: \(statusCode)
            - body: \(responseBody)
            - payload keys: \(payloadKeysText)
            - payload values: \(payloadValuesText)
            - decoded message: \(decodedError?.message ?? "n/a")
            - decoded error: \(decodedError?.error ?? "n/a")
            - decoded details: \(decodedError?.details ?? "n/a")
            - decoded hint: \(decodedError?.hint ?? "n/a")
            - decoded code: \(decodedError?.code ?? "n/a")
            """
        )
    }

    private func fullEndpointPath(from url: URL) -> String {
        if let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery,
           query.isEmpty == false {
            return "\(url.path)?\(query)"
        }
        return url.path
    }

    private func debugPayloadSummary(from data: Data) -> (keys: [String], values: [String: String]) {
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            return ([], [:])
        }

        if let dictionary = json as? [String: Any] {
            return sanitizedPayload(dictionary)
        }

        if let array = json as? [[String: Any]], let first = array.first {
            return sanitizedPayload(first)
        }

        return ([], [:])
    }

    private func sanitizedPayload(_ dictionary: [String: Any]) -> (keys: [String], values: [String: String]) {
        let keys = dictionary.keys.sorted()
        let values = Dictionary(
            uniqueKeysWithValues: dictionary.map { key, value in
                (key, sanitizedPayloadValue(value, for: key))
            }
        )
        return (keys, values)
    }

    private func sanitizedPayloadValue(_ value: Any, for key: String) -> String {
        if key == "anonymous_reporter_id", let reporterID = value as? String {
            return maskedReporterID(reporterID)
        }

        if let string = value as? String {
            return string
        }

        if let number = value as? NSNumber {
            return number.stringValue
        }

        if value is NSNull {
            return "null"
        }

        return String(describing: value)
    }

    private func maskedReporterID(_ reporterID: String) -> String {
        guard reporterID.count > 8 else { return "***" }
        let prefix = reporterID.prefix(4)
        let suffix = reporterID.suffix(4)
        return "\(prefix)...\(suffix)"
    }
    #endif
}

private struct CommunityStationPayload: Encodable {
    let normalizedStationKey: String
    let name: String
    let streetAddress: String?
    let city: String?
    let state: String?
    let zip: String?
    let latitude: Double?
    let longitude: Double?
    let updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case normalizedStationKey = "normalized_key"
        case name
        case streetAddress = "address"
        case city
        case state
        case zip
        case latitude
        case longitude
        case updatedAt = "updated_at"
    }
}

/// `resolve_community_station`'s arguments. Every argument is sent (nil as JSON null), except the external source and id,
/// which are left out unless a positive catalogue id is known, as Android does.
private struct ResolveCommunityStationPayload: Encodable {
    let normalizedKey: String
    let name: String
    let address: String?
    let city: String?
    let state: String?
    let zip: String?
    let latitude: Double?
    let longitude: Double?
    let externalID: String?

    enum CodingKeys: String, CodingKey {
        case normalizedKey = "p_normalized_key", name = "p_name", address = "p_address", city = "p_city", state = "p_state"
        case zip = "p_zip", latitude = "p_latitude", longitude = "p_longitude"
        case externalSource = "p_external_source", externalID = "p_external_id"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(normalizedKey, forKey: .normalizedKey)
        try c.encode(name, forKey: .name)
        try c.encode(address, forKey: .address)
        try c.encode(city, forKey: .city)
        try c.encode(state, forKey: .state)
        try c.encode(zip, forKey: .zip)
        try c.encode(latitude, forKey: .latitude)
        try c.encode(longitude, forKey: .longitude)
        if let externalID {
            try c.encode(CommunityStationExternalID.source, forKey: .externalSource)
            try c.encode(externalID, forKey: .externalID)
        }
    }
}

private struct CommunityPriceReportPayload: Encodable {
    let stationID: UUID?
    let price: Double
    let reportedAt: Date
    let reporterID: String
    let note: String?
    let appVersion: String?

    enum CodingKeys: String, CodingKey {
        case stationID = "station_id"
        case price
        case reportedAt = "reported_at"
        case reporterID = "anonymous_reporter_id"
        case note
        case appVersion = "app_version"
    }
}

private struct CommunityEthanolReportPayload: Encodable {
    let stationID: UUID
    let ethanolPercentage: Double
    let reportedAt: Date
    let reporterID: String
    let note: String?
    let appVersion: String?

    enum CodingKeys: String, CodingKey {
        case stationID = "station_id"
        case ethanolPercentage = "ethanol_percentage"
        case reportedAt = "reported_at"
        case reporterID = "anonymous_reporter_id"
        case note
        case appVersion = "app_version"
    }
}

private struct SupabaseErrorResponse: Decodable {
    let message: String?
    let error: String?
    let details: String?
    let hint: String?
    let code: String?
}

private struct AnyEncodable: Encodable {
    private let encodeClosure: (Encoder) throws -> Void

    init(_ wrapped: some Encodable) {
        self.encodeClosure = wrapped.encode(to:)
    }

    func encode(to encoder: Encoder) throws {
        try encodeClosure(encoder)
    }
}
