//
//  StationIdentityCompatibilityTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 Phase 2B — shared station identity, Stage 1 and Stage 2. SIMULATED BACKEND CONTRACT TESTS: every response
//  is a synthetic fixture shaped after the Android repository's migration
//  backend/community-identity/migrations/20261206000000_community_station_identity.sql and the Android client and tests that
//  use it (CanonicalStationReadsTest, KtorReportRemoteSourceTest). They prove what this client sends and how it reacts; they do
//  not prove what production answers. Station names and addresses are synthetic.
//

import CoreLocation
import Foundation
import Testing
@testable import EightyFiveBlends

final class IdentityMockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _handler: (@Sendable (URLRequest) -> (Int, Data))?
    nonisolated(unsafe) private static var _requests: [URLRequest] = []

    static var handler: (@Sendable (URLRequest) -> (Int, Data))? {
        get { lock.lock(); defer { lock.unlock() }; return _handler }
        set { lock.lock(); defer { lock.unlock() }; _handler = newValue; _requests = [] }
    }
    static var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return _requests }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var materialized = request
        if materialized.httpBody == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var data = Data(); var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: 4096); if n <= 0 { break }; data.append(buffer, count: n) }
            materialized.httpBody = data
        }
        Self.lock.lock(); Self._requests.append(materialized); let handler = Self._handler; Self.lock.unlock()
        let (status, body) = handler?(materialized) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// A manually advanced clock for the ten-minute re-probe.
final class IdentityTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSinceReferenceDate: 800_000_000)
    var now: Date { lock.lock(); defer { lock.unlock() }; return current }
    func advance(_ seconds: TimeInterval) { lock.lock(); current += seconds; lock.unlock() }
}

private func service(_ availability: CommunityIdentityAvailability = CommunityIdentityAvailability()) throws -> CommunityPriceService {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [IdentityMockURLProtocol.self]
    return try CommunityPriceService(session: URLSession(configuration: configuration), identityAvailability: availability)
}

nonisolated private func json(_ text: String) -> Data { Data(text.utf8) }
nonisolated private func path(_ r: URLRequest) -> String { r.url?.path ?? "" }
nonisolated private func query(_ r: URLRequest) -> [String: String] {
    Dictionary((URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
               uniquingKeysWith: { a, _ in a })
}
nonisolated private func body(_ r: URLRequest) -> [String: Any] {
    (r.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
}
nonisolated private func isRPC(_ r: URLRequest, _ name: String) -> Bool { path(r).hasSuffix("rpc/\(name)") }
nonisolated private func isTable(_ r: URLRequest) -> Bool {
    ["community_stations", "e85_price_reports", "e85_ethanol_reports"].contains { path(r).hasSuffix($0) }
}
nonisolated private func requestedKeys(_ r: URLRequest) -> [String] {
    // Inverse of postgresTextArray: each element is double-quoted, with \\ and \" escaped.
    let literal = query(r)["p_keys"] ?? ""
    var keys: [String] = [], current = "", inQuotes = false, escaped = false
    for ch in literal.dropFirst().dropLast() {
        if escaped { current.append(ch); escaped = false }
        else if ch == "\\" { escaped = true }
        else if ch == "\"" { if inQuotes { keys.append(current); current = "" }; inQuotes.toggle() }
        else if inQuotes { current.append(ch) }
    }
    return keys
}

nonisolated private let iso = ISO8601DateFormatter()
nonisolated private let stationUUID = "5a5a5a5a-0000-4000-8000-0000000000aa"
nonisolated private let addressRecord = "5a5a5a5a-0000-4000-8000-0000000000aa"
nonisolated private let coordinateRecord = "5a5a5a5a-0000-4000-8000-0000000000bb"
// The Valero case from the Android handoff, synthetic values: one physical station under an address key and a legacy
// coordinate key. The newest price (Dec 4) lives on one record, the newest ethanol (E88, Oct 30) on the other.
nonisolated private let valeroAddressKey = "valero|100 sample way|testville|az|85001"
nonisolated private let valeroCoordinateKey = "valero|33450,-112070"

nonisolated private func latestRow(key: String, price: String? = "3.19", priceAt: String? = "2026-12-04T15:00:00+00:00",
                                    ethanol: String? = "88", ethanolAt: String? = "2026-10-30T12:00:00+00:00") -> String {
    func q(_ v: String?) -> String { v.map { "\"\($0)\"" } ?? "null" }
    return """
    {"requested_key":"\(key)","station_id":"\(stationUUID)","record_ids":["\(addressRecord)","\(coordinateRecord)"],"name":"Valero",
     "external_source":"AFDC","external_id":null,"station_created_at":"2026-09-09T10:00:00+00:00","station_updated_at":null,
     "address":"100 Sample Way","city":"Testville","state":"AZ","zip":"85001","latitude":33.45,"longitude":-112.07,
     "price_report_id":"11111111-0000-4000-8000-000000000001","price":\(price ?? "null"),"price_payment_type":null,
     "price_reported_at":\(q(priceAt)),"price_created_at":"2026-12-04T15:00:01.123456+00:00","price_record_id":"\(coordinateRecord)",
     "ethanol_report_id":"22222222-0000-4000-8000-000000000002","ethanol_percentage":\(ethanol ?? "null"),
     "ethanol_reported_at":\(q(ethanolAt)),"ethanol_created_at":"2026-10-30T12:00:00.5+00:00","ethanol_record_id":"\(addressRecord)"}
    """
}

nonisolated private let missingFunctionBody = json(#"{"code":"PGRST202","details":"Searched for the function public.community_station_latest","hint":null,"message":"Could not find the function"}"#)

@Suite(.serialized)
@MainActor
struct StationIdentityCompatibilityTests {

    // MARK: - Stage 2: canonical reads

    @Test("Both keys of one station show the newest price and the newest ethanol, each with its own time")
    func canonicalReadKeepsIndependentTimestamps() async throws {
        IdentityMockURLProtocol.handler = { r in
            guard isRPC(r, "community_station_latest"), r.httpMethod == "GET" else { return (500, Data()) }
            return (200, json("[" + requestedKeys(r).map { latestRow(key: $0) }.joined(separator: ",") + "]"))
        }
        let result = try await service().fetchCommunityLatest(keys: [valeroAddressKey, valeroCoordinateKey])

        for key in [valeroAddressKey, valeroCoordinateKey] {
            guard case .value(let price?) = result.prices[key], case .value(let ethanol?) = result.ethanol[key] else {
                Issue.record("missing value for \(key)"); continue
            }
            #expect(price.normalizedStationKey == key)            // kept under the REQUESTED key, as the widget needs
            #expect(price.latestPrice == 3.19)
            #expect(price.latestReportedAt == iso.date(from: "2026-12-04T15:00:00Z"))
            #expect(ethanol.latestPercentage == 88)
            #expect(ethanol.latestReportedAt == iso.date(from: "2026-10-30T12:00:00Z")) // never the price's time
            #expect(price.latestReport?.stationID != ethanol.latestReport?.stationID)  // different records
            #expect(price.latestReport?.reporterID == "")           // no reporter data in the identity functions
        }
        #expect(IdentityMockURLProtocol.requests.count == 1)
        #expect(IdentityMockURLProtocol.requests.contains(where: isTable) == false)
    }

    @Test("A key with no row is an authoritative 'no community data', and a station with only a price has no ethanol")
    func canonicalReadMissingRowAndPartialRow() async throws {
        IdentityMockURLProtocol.handler = { _ in (200, json("[" + latestRow(key: valeroAddressKey, ethanol: nil, ethanolAt: nil) + "]")) }
        let result = try await service().fetchCommunityLatest(keys: [valeroAddressKey, "colton|9 other rd|testville|az|85001"])
        guard case .value(let none) = result.prices["colton|9 other rd|testville|az|85001"] else { Issue.record("expected value"); return }
        #expect(none == nil)
        guard case .value(let ethanol) = result.ethanol[valeroAddressKey] else { Issue.record("expected value"); return }
        #expect(ethanol == nil)
        guard case .value(let price?) = result.prices[valeroAddressKey] else { Issue.record("expected price"); return }
        #expect(price.latestPrice == 3.19)
    }

    @Test("A numeric sent as a string still decodes; a row with a price but no time is no price")
    func canonicalReadNumericAndTimeGuards() async throws {
        IdentityMockURLProtocol.handler = { _ in
            (200, json("[" + latestRow(key: valeroAddressKey, price: "\"3.05\"", ethanol: "\"85.0\"") + ","
                       + latestRow(key: valeroCoordinateKey, priceAt: nil) + "]"))
        }
        let result = try await service().fetchCommunityLatest(keys: [valeroAddressKey, valeroCoordinateKey])
        guard case .value(let price?) = result.prices[valeroAddressKey], case .value(let ethanol?) = result.ethanol[valeroAddressKey],
              case .value(let timeless) = result.prices[valeroCoordinateKey] else { Issue.record("unexpected outcome"); return }
        #expect(price.latestPrice == 3.05)
        #expect(ethanol.latestPercentage == 85.0)
        #expect(timeless == nil)
    }

    @Test("Backend without the function: tables answer, the function is not asked again for ten minutes, then re-probed")
    func missingFunctionFallsBackThenReprobes() async throws {
        let clock = IdentityTestClock()
        let availability = CommunityIdentityAvailability(now: { clock.now })
        let stationID = UUID()
        IdentityMockURLProtocol.handler = { r in
            if isRPC(r, "community_station_latest") { return (404, missingFunctionBody) }
            if path(r).hasSuffix("community_stations") {
                return (200, json(#"[{"id":"\#(stationID.uuidString)","normalized_key":"k","name":"Valero"}]"#))
            }
            if path(r).hasSuffix("e85_price_reports") {
                return (200, json(#"[{"id":"\#(UUID().uuidString)","station_id":"\#(stationID.uuidString)","price":3.09,"reported_at":"2026-09-09T10:00:00Z","created_at":"2026-09-09T10:00:00Z"}]"#))
            }
            return (200, json("[]"))
        }
        let svc = try service(availability)

        let first = await svc.fetchCommunityLatest(keys: [valeroAddressKey])
        guard case .value(let fallback?) = first.prices[valeroAddressKey] else { Issue.record("expected table value"); return }
        #expect(fallback.latestPrice == 3.09)
        #expect(IdentityMockURLProtocol.requests.filter { isRPC($0, "community_station_latest") }.count == 1)
        // The table read uses the fixed tie-break.
        #expect(IdentityMockURLProtocol.requests.contains { path($0).hasSuffix("e85_price_reports") && query($0)["order"] == "reported_at.desc,created_at.desc,id.desc" })

        IdentityMockURLProtocol.handler = IdentityMockURLProtocol.handler // resets the request log
        clock.advance(9 * 60)
        _ = await svc.fetchCommunityLatest(keys: [valeroAddressKey])
        #expect(IdentityMockURLProtocol.requests.contains { isRPC($0, "community_station_latest") } == false)

        IdentityMockURLProtocol.handler = { r in
            isRPC(r, "community_station_latest") ? (200, json("[" + latestRow(key: valeroAddressKey) + "]")) : (500, Data())
        }
        clock.advance(61)
        let reprobed = await svc.fetchCommunityLatest(keys: [valeroAddressKey])
        guard case .value(let canonical?) = reprobed.prices[valeroAddressKey] else { Issue.record("expected canonical value"); return }
        #expect(canonical.latestPrice == 3.19)
        #expect(IdentityMockURLProtocol.requests.contains(where: isTable) == false)
    }

    @Test("PGRST202 is recognised by its code too")
    func missingFunctionByCode() {
        #expect(CommunityIdentityRequest.isMissingFunction(statusCode: 404, postgrestCode: "PGRST202"))
        // A bare 404 or another code is not a confirmed missing function.
        #expect(CommunityIdentityRequest.isMissingFunction(statusCode: 404, postgrestCode: nil) == false)
        #expect(CommunityIdentityRequest.isMissingFunction(statusCode: 404, postgrestCode: "42883") == false)
        #expect(CommunityIdentityRequest.isMissingFunction(statusCode: 403, postgrestCode: "PGRST202") == false)
        #expect(CommunityIdentityRequest.isMissingFunction(statusCode: 400, postgrestCode: "PGRST202"))
        #expect(CommunityIdentityRequest.isMissingFunction(statusCode: 500, postgrestCode: nil) == false)
        #expect(CommunityIdentityRequest.isMissingFunction(statusCode: 401, postgrestCode: "42501") == false)
    }

    @Test("Mixed keys: a failing chunk fails only its own keys and is never retried against the tables")
    func nonMissingErrorFailsOnlyThatChunk() async throws {
        let keys = Set((0..<85).map { String(format: "station %03d|%d sample rd|testville|az|85001", $0, $0) })
        IdentityMockURLProtocol.handler = { r in
            guard isRPC(r, "community_station_latest") else { return (500, Data()) }
            let chunk = requestedKeys(r)
            if chunk.contains("station 040|40 sample rd|testville|az|85001") { return (503, json(#"{"message":"busy"}"#)) }
            return (200, json("[" + chunk.map { latestRow(key: $0) }.joined(separator: ",") + "]"))
        }
        let result = try await service().fetchCommunityLatest(keys: keys)

        let rpc = IdentityMockURLProtocol.requests.filter { isRPC($0, "community_station_latest") }
        #expect(rpc.map { requestedKeys($0).count } == [40, 40, 5])
        #expect(IdentityMockURLProtocol.requests.contains(where: isTable) == false)
        let failed = result.prices.filter { if case .failed = $0.value { true } else { false } }.map(\.key)
        #expect(failed.count == 40)
        #expect(failed.allSatisfy { $0 >= "station 040" && $0 < "station 080" })
        #expect(result.prices.count == 85 && result.ethanol.count == 85)
    }

    @Test("Table fallback: one key's failed read does not fail another key, and price and ethanol fail separately")
    func tableFallbackIsolatesKeysAndKinds() async throws {
        let availability = CommunityIdentityAvailability()
        availability.markMissing(.latest)
        let good = UUID(), bad = UUID()
        IdentityMockURLProtocol.handler = { r in
            let q = query(r)
            if path(r).hasSuffix("community_stations") {
                let key = String((q["normalized_key"] ?? "").dropFirst(3))
                let id = key == valeroAddressKey ? good : bad
                return (200, json(#"[{"id":"\#(id.uuidString)","normalized_key":"\#(key)","name":"x"}]"#))
            }
            let isBad = q["station_id"] == "eq.\(bad.uuidString)"
            if path(r).hasSuffix("e85_price_reports") {
                return isBad ? (500, Data()) : (200, json(#"[{"station_id":"\#(good.uuidString)","price":3.0,"reported_at":"2026-12-01T00:00:00Z"}]"#))
            }
            return (200, json(#"[{"station_id":"\#(bad.uuidString)","ethanol_percentage":82,"reported_at":"2026-12-02T00:00:00Z"}]"#))
        }
        let result = await try service(availability).fetchCommunityLatest(keys: [valeroAddressKey, valeroCoordinateKey])
        #expect(IdentityMockURLProtocol.requests.contains { isRPC($0, "community_station_latest") } == false)
        guard case .value(let goodPrice?) = result.prices[valeroAddressKey] else { Issue.record("good key failed"); return }
        #expect(goodPrice.latestPrice == 3.0)
        guard case .failed = result.prices[valeroCoordinateKey] else { Issue.record("bad key's price should fail"); return }
        guard case .value(let badEthanol?) = result.ethanol[valeroCoordinateKey] else { Issue.record("ethanol should still load"); return }
        #expect(badEthanol.latestPercentage == 82)
    }

    @Test("Station keys are sent as one escaped array literal, with '+' percent-encoded")
    func keysAreEscapedAndEncoded() async throws {
        let tricky = #"fuel "plus", {c}+go|1 a\b st|x|az|85001"#
        #expect(CommunityIdentityRequest.postgresTextArray([tricky, "b"]) == #"{"fuel \"plus\", {c}+go|1 a\\b st|x|az|85001","b"}"#)
        IdentityMockURLProtocol.handler = { _ in (200, json("[]")) }
        _ = try await service().fetchCommunityLatest(keys: [tricky, "  ", ""])
        let request = try #require(IdentityMockURLProtocol.requests.first)
        let encoded = try #require(request.url?.absoluteString)
        #expect(encoded.contains("+") == false)
        #expect(encoded.contains("%2B"))
        #expect(query(request)["p_keys"] == CommunityIdentityRequest.postgresTextArray([tricky])) // blank keys never sent
        #expect(requestedKeys(request) == [tricky])
    }

    @Test("Refreshing keeps a failed key's previous value, removes a key that now has none, drops keys no longer shown")
    func summaryMergeSemantics() {
        let previous = ["a": 1, "b": 2, "c": 3, "gone": 4]
        let outcomes: [String: CommunityKeyOutcome<Int>] = ["a": .value(10), "b": .failed, "c": .value(nil)]
        let merged = CommunitySummaryMerge.merged(previous: previous, outcomes: outcomes, keys: ["a", "b", "c", "new"])
        #expect(merged == ["a": 10, "b": 2])
    }

    // MARK: - Stage 2: resolver submissions

    @Test("Resolver: the report is filed under record_id; the key is built from the same fields that are sent")
    func resolverFilesUnderRecordID() async throws {
        let record = UUID(), canonical = UUID()
        IdentityMockURLProtocol.handler = { r in
            isRPC(r, "resolve_community_station")
                ? (200, json(#"[{"station_id":"\#(canonical.uuidString)","record_id":"\#(record.uuidString)","resolution":"matched"}]"#))
                : (500, Data())
        }
        let key = try #require(CommunityStationKey.canonicalKey(name: "Valero", streetAddress: "100 Sample Way", city: "Testville",
                                                                 state: "AZ", zip: "85001", latitude: 33.45, longitude: -112.07))
        let id = try await service().resolveStationRecordID(normalizedStationKey: key, name: "Valero", streetAddress: "100 Sample Way",
                                                            city: "Testville", state: "AZ", zip: "85001", latitude: 33.45,
                                                            longitude: -112.07, catalogueID: 12345)
        #expect(id == record)
        let sent = body(try #require(IdentityMockURLProtocol.requests.first))
        #expect(IdentityMockURLProtocol.requests.count == 1)
        #expect(sent["p_normalized_key"] as? String == key)
        #expect(sent["p_address"] as? String == "100 Sample Way")
        #expect(sent["p_zip"] as? String == "85001")
        #expect(sent["p_external_source"] as? String == "AFDC")
        #expect(sent["p_external_id"] as? String == "12345")
    }

    @Test("Resolver: station_id stands in only when record_id is missing; an unreadable answer is an error")
    func resolverStationIDFallbackAndGarbage() async throws {
        let canonical = UUID()
        IdentityMockURLProtocol.handler = { _ in (200, json(#"[{"station_id":"\#(canonical.uuidString)","resolution":"existing_key"}]"#)) }
        let id = try await service().resolveStationRecordID(normalizedStationKey: valeroAddressKey, name: "Valero", streetAddress: nil,
                                                            city: nil, state: nil, zip: nil, latitude: nil, longitude: nil)
        #expect(id == canonical)

        IdentityMockURLProtocol.handler = { _ in (200, json(#"[{"resolution":"created"}]"#)) }
        await #expect(throws: CommunityPriceServiceError.self) {
            _ = try await service().resolveStationRecordID(normalizedStationKey: valeroAddressKey, name: "Valero", streetAddress: nil,
                                                           city: nil, state: nil, zip: nil, latitude: nil, longitude: nil)
        }
    }

    @Test("Verified-overlay and unknown catalogue ids are never sent: only a positive id is")
    func negativeOrZeroCatalogueIDsAreNotSubmitted() async throws {
        #expect(CommunityStationExternalID.validated(-1) == nil)   // Monroe RaceTrac overlay id
        #expect(CommunityStationExternalID.validated(0) == nil)
        #expect(CommunityStationExternalID.validated(nil) == nil)
        #expect(CommunityStationExternalID.validated(Int.min) == nil)
        #expect(CommunityStationExternalID.validated(42) == "42")

        IdentityMockURLProtocol.handler = { _ in (200, json(#"[{"record_id":"\#(UUID().uuidString)"}]"#)) }
        for catalogueID in [-1, 0, -999] as [Int?] + [nil] {
            _ = try await service().resolveStationRecordID(normalizedStationKey: "racetrac|4060 w highway 74|monroe|nc|28110",
                                                           name: "RaceTrac", streetAddress: "4060 W Highway 74", city: "Monroe",
                                                           state: "NC", zip: "28110", latitude: 34.98, longitude: -80.6,
                                                           catalogueID: catalogueID)
            let sent = body(try #require(IdentityMockURLProtocol.requests.last))
            #expect(sent["p_external_id"] == nil)
            #expect(sent["p_external_source"] == nil)
        }
    }

    @Test("Backend without the resolver: the existing look-up-then-insert flow, and no resolver retry for ten minutes")
    func resolverMissingFallsBackToKeyContract() async throws {
        let clock = IdentityTestClock()
        let availability = CommunityIdentityAvailability(now: { clock.now })
        let created = UUID()
        IdentityMockURLProtocol.handler = { r in
            if isRPC(r, "resolve_community_station") { return (404, missingFunctionBody) }
            if path(r).hasSuffix("community_stations") {
                return r.httpMethod == "GET" ? (200, json("[]"))
                    : (201, json(#"[{"id":"\#(created.uuidString)","normalized_key":"\#(valeroAddressKey)","name":"Valero"}]"#))
            }
            return (500, Data())
        }
        let svc = try service(availability)
        let id = try await svc.resolveStationRecordID(normalizedStationKey: valeroAddressKey, name: "Valero", streetAddress: "100 Sample Way",
                                                      city: "Testville", state: "AZ", zip: "85001", latitude: nil, longitude: nil,
                                                      catalogueID: 7)
        #expect(id == created)
        let methods = IdentityMockURLProtocol.requests.map { "\($0.httpMethod ?? "") \(path($0).split(separator: "/").last ?? "")" }
        #expect(methods == ["POST resolve_community_station", "GET community_stations", "POST community_stations"])
        // The legacy insert carries only the columns anon may insert: no external id.
        let insert = body(IdentityMockURLProtocol.requests[2])
        #expect(insert["external_id"] == nil && insert["p_external_id"] == nil)
        #expect(IdentityMockURLProtocol.requests[2].value(forHTTPHeaderField: "Prefer") == "resolution=ignore-duplicates,return=representation")

        IdentityMockURLProtocol.handler = IdentityMockURLProtocol.handler
        clock.advance(60)
        _ = try await svc.resolveStationRecordID(normalizedStationKey: valeroAddressKey, name: "Valero", streetAddress: nil,
                                                 city: nil, state: nil, zip: nil, latitude: nil, longitude: nil)
        #expect(IdentityMockURLProtocol.requests.contains { isRPC($0, "resolve_community_station") } == false)
    }

    @Test("Any other resolver error fails the submission with nothing written and no fallback")
    func resolverOtherErrorSendsNothing() async throws {
        for status in [400, 401, 403, 409, 500, 503] {
            IdentityMockURLProtocol.handler = { r in
                isRPC(r, "resolve_community_station") ? (status, json(#"{"code":"P0001","message":"invalid key"}"#)) : (201, json("[]"))
            }
            await #expect(throws: CommunityPriceServiceError.self) {
                _ = try await service().resolveStationRecordID(normalizedStationKey: valeroAddressKey, name: "Valero", streetAddress: nil,
                                                               city: nil, state: nil, zip: nil, latitude: nil, longitude: nil)
            }
            #expect(IdentityMockURLProtocol.requests.count == 1, "status \(status) must not fall back to the tables")
        }
    }

    @Test("Values the resolver would refuse (blank or over-long name) keep the pre-2.4.2 flow")
    func resolverSkippedForValuesItWouldRefuse() async throws {
        let existing = UUID()
        IdentityMockURLProtocol.handler = { r in
            path(r).hasSuffix("community_stations")
                ? (200, json(#"[{"id":"\#(existing.uuidString)","normalized_key":"k","name":""}]"#)) : (500, Data())
        }
        for name in ["   ", String(repeating: "x", count: 201)] {
            let id = try await service().resolveStationRecordID(normalizedStationKey: "|33450,-112070", name: name, streetAddress: nil,
                                                                city: nil, state: nil, zip: nil, latitude: 33.45, longitude: -112.07)
            #expect(id == existing)
            #expect(IdentityMockURLProtocol.requests.contains { isRPC($0, "resolve_community_station") } == false)
        }
    }

    // MARK: - Stage 1: legacy identities stay exactly as stored

    @Test("Existing saved-station and community keys are unchanged (address, coordinate and name-only forms)")
    func legacyKeysAreStable() {
        #expect(CommunityStationKey.canonicalKey(name: "Valero", streetAddress: "100 Sample Way", city: "Testville", state: "AZ",
                                                 zip: "85001", latitude: 33.45, longitude: -112.07) == "valero|100 sample way|testville|az|85001")
        #expect(CommunityStationKey.canonicalKey(name: "Valero", streetAddress: "", city: "", state: "", zip: "",
                                                 latitude: 33.4504, longitude: -112.0696) == "valero|33450,-112070")
        #expect(CommunityStationKey.canonicalKey(name: "Valero", streetAddress: "", city: "", state: "", zip: "",
                                                 latitude: nil, longitude: nil) == "valero||||")
        // A legacy joined-address key (pre-2.4.2 widget path) still resolves to its own, unchanged coordinate key.
        #expect(CommunityStationKey.canonicalKey(name: "Valero", streetAddress: "100 Sample Way, Testville, AZ, 85001", city: "",
                                                 state: "", zip: "", latitude: 33.4504, longitude: -112.0696) == "valero|33450,-112070")
    }

    // MARK: - Stage 1: structured addresses from the widget

    private static func widgetStation(parts: NearbyE85AddressParts?) -> NearbyE85Station {
        NearbyE85Station(id: "valero|100 sample way|testville|az|85001", name: "Valero", address: "100 Sample Way, Testville, AZ, 85001",
                         latitude: 33.4504, longitude: -112.0696, distanceMiles: 2.1, price: nil, ethanol: nil, addressParts: parts)
    }

    @Test("Widget directions carry the separate address parts, so the price prompt keys the station like Stations does")
    func widgetDirectionsUseStructuredAddress() throws {
        let live = LiveFuelStation(nlrID: 12345, name: "Valero", address: "100 Sample Way", city: "Testville", state: "AZ", zip: "85001",
                                   latitude: 33.4504, longitude: -112.0696)
        let parts = try #require(NearbyE85AddressParts.make(street: live.address, city: live.city, state: live.state, zip: live.zip))
        let destination = NearbyE85WidgetRouting.mapsDestination(for: Self.widgetStation(parts: parts))
        #expect(destination.streetAddress == "100 Sample Way" && destination.city == "Testville" && destination.zip == "85001")

        let defaults = try #require(UserDefaults(suiteName: "identity-test-\(UUID().uuidString)"))
        let store = PendingPriceContributionStore(defaults: defaults)
        #expect(MapsRoutingHelper.recordPendingE85PriceContributionIfEligible(for: destination, evidence: .nearbyE85Widget, store: store))
        let stationsKey = CommunityStationKey.canonicalKey(name: live.name, streetAddress: live.address, city: live.city, state: live.state,
                                                           zip: live.zip, latitude: live.latitude, longitude: live.longitude)
        #expect(store.current?.stationKey == stationsKey)            // the address key — no coordinate-key duplicate
        #expect(store.current?.stationKey == "valero|100 sample way|testville|az|85001")
        #expect(store.current?.city == "Testville")
    }

    @Test("A snapshot written before 2.4.2 (no address parts) keeps its previous directions behavior")
    func legacyWidgetSnapshotKeepsPreviousBehavior() {
        let destination = NearbyE85WidgetRouting.mapsDestination(for: Self.widgetStation(parts: nil))
        #expect(destination.streetAddress == "100 Sample Way, Testville, AZ, 85001")
        #expect(destination.city.isEmpty && destination.state.isEmpty && destination.zip.isEmpty)
        #expect(destination.coordinate != nil)
        #expect(NearbyE85AddressParts.make(street: " ", city: "", state: "", zip: "") == nil)
    }

    @Test("Snapshot Codable: old JSON without address parts decodes; new JSON round-trips; oversized parts are rejected")
    func snapshotCodableCompatibility() throws {
        let now = Date()
        let withParts = NearbyE85Snapshot.make(stations: [Self.widgetStation(parts: .make(street: "100 Sample Way", city: "Testville", state: "AZ", zip: "85001"))],
                                               radiusMiles: 25, updatedAt: now, locationAt: now, userLatitude: 33.45, userLongitude: -112.07)
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let roundTripped = try decoder.decode(NearbyE85Snapshot.self, from: encoder.encode(withParts))
        #expect(roundTripped == withParts)
        #expect(roundTripped.stations.first?.addressParts?.zip == "85001")
        #expect(roundTripped.isValid(at: now))

        // Strip the new key: what a pre-2.4.2 app wrote.
        var object = try #require(JSONSerialization.jsonObject(with: encoder.encode(withParts)) as? [String: Any])
        var stations = try #require(object["stations"] as? [[String: Any]])
        stations[0].removeValue(forKey: "addressParts")
        object["stations"] = stations
        let legacy = try decoder.decode(NearbyE85Snapshot.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(legacy.stations.first?.addressParts == nil)
        #expect(legacy.stations.first?.id == withParts.stations.first?.id)
        #expect(legacy.isValid(at: now))

        let oversized = NearbyE85Snapshot.make(stations: [Self.widgetStation(parts: .make(street: String(repeating: "x", count: 600), city: "", state: "", zip: ""))],
                                               radiusMiles: 25, updatedAt: now, locationAt: now)
        #expect(oversized.isValid(at: now) == false)
    }

    @Test("Repositioning a cached snapshot keeps each station's address parts")
    func repositionKeepsAddressParts() throws {
        let now = Date()
        let cached = NearbyE85Snapshot.make(stations: [Self.widgetStation(parts: .make(street: "100 Sample Way", city: "Testville", state: "AZ", zip: "85001"))],
                                            radiusMiles: 25, updatedAt: now, locationAt: now, userLatitude: 33.45, userLongitude: -112.07)
        let moved = try #require(NearbyE85LocationRefreshCoordinator.reposition(cached: cached, newLatitude: 33.46, newLongitude: -112.08, locationAt: now))
        #expect(moved.stations.first?.addressParts == cached.stations.first?.addressParts)
    }
}
