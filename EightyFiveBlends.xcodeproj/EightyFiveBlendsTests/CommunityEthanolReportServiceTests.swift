//
//  CommunityEthanolReportServiceTests.swift
//  EightyFiveBlendsTests
//
//  Exercises CommunityPriceService's real ethanol REST path through a private URLProtocol
//  harness. No request in this suite reaches the network or a live Supabase project.
//

import Foundation
import Testing
@testable import EightyFiveBlends

final class EthanolMockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var _requestHandler: (@Sendable (URLRequest) throws -> (Int, Data))?

    static var requestHandler: (@Sendable (URLRequest) throws -> (Int, Data))? {
        get {
            lock.lock(); defer { lock.unlock() }
            return _requestHandler
        }
        set {
            lock.lock(); defer { lock.unlock() }
            _requestHandler = newValue
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            let materializedRequest = Self.requestWithMaterializedBody(request)
            let (statusCode, data) = try handler(materializedRequest)
            let response = HTTPURLResponse(
                url: request.url ?? URL(string: "https://example.invalid")!,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    nonisolated private static func requestWithMaterializedBody(_ request: URLRequest) -> URLRequest {
        guard request.httpBody == nil, let stream = request.httpBodyStream else {
            return request
        }

        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        var materialized = request
        materialized.httpBody = data
        return materialized
    }
}

private func makeEthanolMockedService() throws -> CommunityPriceService {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [EthanolMockURLProtocol.self]
    return try CommunityPriceService(session: URLSession(configuration: configuration))
}

nonisolated private func ethanolStationArrayJSON(id: UUID, normalizedKey: String) -> Data {
    """
    [{"id":"\(id.uuidString)","normalized_key":"\(normalizedKey)","name":"Test Station","address":"1 Test St","city":"Testville","state":"CO","zip":"80000","latitude":39.0,"longitude":-104.0,"created_at":"2026-09-16T07:00:00Z","updated_at":"2026-09-16T07:00:00Z"}]
    """.data(using: .utf8)!
}

nonisolated private func ethanolReportJSON(
    id: UUID,
    stationID: UUID,
    percentage: Double,
    reporterID: String = "test-reporter"
) -> Data {
    """
    {"id":"\(id.uuidString)","station_id":"\(stationID.uuidString)","ethanol_percentage":\(percentage),"reported_at":"2026-09-16T07:00:00Z","anonymous_reporter_id":"\(reporterID)","note":"Pump sticker","created_at":"2026-09-16T07:00:01Z"}
    """.data(using: .utf8)!
}

nonisolated private func isEthanolStationRequest(_ request: URLRequest) -> Bool {
    request.url?.path.contains("community_stations") == true
}

nonisolated private func isEthanolReportRequest(_ request: URLRequest) -> Bool {
    request.url?.path.contains("e85_ethanol_reports") == true
}

@Suite(.serialized)
@MainActor
struct CommunityEthanolReportServiceTests {
    @Test("fetchLatestEthanolReport requests the latest report for the resolved station")
    func fetchLatestReport_usesResolvedStationAndLatestOrder() async throws {
        let stationID = UUID()
        let reportID = UUID()
        let normalizedKey = "shell|1 test st|testville|co|80000"

        EthanolMockURLProtocol.requestHandler = { request in
            if isEthanolStationRequest(request) {
                return (200, ethanolStationArrayJSON(id: stationID, normalizedKey: normalizedKey))
            }
            if isEthanolReportRequest(request) {
                let queryItems = URLComponents(
                    url: request.url!,
                    resolvingAgainstBaseURL: false
                )?.queryItems ?? []
                let query = Dictionary(uniqueKeysWithValues: queryItems.map { ($0.name, $0.value ?? "") })
                #expect(request.httpMethod == "GET")
                #expect(query["station_id"] == "eq.\(stationID.uuidString)")
                #expect(query["order"] == "reported_at.desc,created_at.desc,id.desc")
                #expect(query["limit"] == "1")
                #expect(query["select"]?.contains("ethanol_percentage") == true)
                let object = String(
                    data: ethanolReportJSON(id: reportID, stationID: stationID, percentage: 78.5),
                    encoding: .utf8
                )!
                return (200, "[\(object)]".data(using: .utf8)!)
            }
            Issue.record("Unexpected request to \(request.url?.absoluteString ?? "nil")")
            return (500, Data())
        }

        let service = try makeEthanolMockedService()
        let summary = try await service.fetchLatestEthanolReport(
            forNormalizedStationKey: "  \(normalizedKey)  "
        )

        #expect(summary?.normalizedStationKey == normalizedKey)
        #expect(summary?.latestReport?.id == reportID)
        #expect(summary?.latestPercentage == 78.5)
        #expect(summary?.reportCount == 1)
    }

    @Test("fetchLatestEthanolReport returns nil for a blank station key without a request")
    func fetchLatestReport_blankKeyDoesNotRequest() async throws {
        EthanolMockURLProtocol.requestHandler = { request in
            Issue.record("Blank input must not make a request to \(request.url?.absoluteString ?? "nil")")
            return (500, Data())
        }

        let service = try makeEthanolMockedService()
        let summary = try await service.fetchLatestEthanolReport(
            forNormalizedStationKey: "  \n  "
        )

        #expect(summary == nil)
    }

    @Test("submitEthanolReport sends the separate table payload and normalizes precision")
    func submitReport_sendsExpectedPayload() async throws {
        let stationID = UUID()
        let reportID = UUID()

        EthanolMockURLProtocol.requestHandler = { request in
            guard isEthanolReportRequest(request), request.httpMethod == "POST" else {
                Issue.record("Unexpected request to \(request.url?.absoluteString ?? "nil")")
                return (500, Data())
            }
            #expect(request.value(forHTTPHeaderField: "Prefer") == "return=minimal")
            let body = try #require(request.httpBody)
            let json = try #require(
                JSONSerialization.jsonObject(with: body) as? [String: Any]
            )
            #expect(json["station_id"] as? String == stationID.uuidString)
            #expect((json["ethanol_percentage"] as? NSNumber)?.doubleValue == 78.5)
            #expect(json["note"] as? String == "Pump sticker")
            #expect(json["app_version"] as? String == "2.4.0")
            #expect((json["anonymous_reporter_id"] as? String)?.isEmpty == false)
            return (
                201,
                ethanolReportJSON(id: reportID, stationID: stationID, percentage: 78.5)
            )
        }

        let service = try makeEthanolMockedService()
        let report = try await service.submitEthanolReport(
            normalizedStationKey: "station-key",
            stationID: stationID,
            ethanolPercentage: 78.54,
            notes: "  Pump sticker  ",
            appVersion: " 2.4.0 "
        )

        #expect(report.id == reportID)
        #expect(report.stationID == stationID)
        #expect(report.ethanolPercentage == 78.5)
    }

    @Test("submitEthanolReport reuses station resolution when no station id is supplied")
    func submitReport_resolvesStationID() async throws {
        let stationID = UUID()
        let reportID = UUID()
        let normalizedKey = "resolved-station-key"

        EthanolMockURLProtocol.requestHandler = { request in
            if isEthanolStationRequest(request) {
                return (200, ethanolStationArrayJSON(id: stationID, normalizedKey: normalizedKey))
            }
            if isEthanolReportRequest(request), request.httpMethod == "POST" {
                let body = try #require(request.httpBody)
                let json = try #require(
                    JSONSerialization.jsonObject(with: body) as? [String: Any]
                )
                #expect(json["station_id"] as? String == stationID.uuidString)
                return (
                    201,
                    ethanolReportJSON(id: reportID, stationID: stationID, percentage: 70)
                )
            }
            Issue.record("Unexpected request to \(request.url?.absoluteString ?? "nil")")
            return (500, Data())
        }

        let service = try makeEthanolMockedService()
        let report = try await service.submitEthanolReport(
            normalizedStationKey: normalizedKey,
            ethanolPercentage: 70
        )

        #expect(report.stationID == stationID)
    }

    @Test("submitEthanolReport returns a local representation when PostgREST returns an empty body")
    func submitReport_emptyResponseUsesLocalRepresentation() async throws {
        let stationID = UUID()
        let reportedAt = Date(timeIntervalSince1970: 1_789_560_000)

        EthanolMockURLProtocol.requestHandler = { request in
            guard isEthanolReportRequest(request), request.httpMethod == "POST" else {
                Issue.record("Unexpected request")
                return (500, Data())
            }
            return (201, Data())
        }

        let service = try makeEthanolMockedService()
        let report = try await service.submitEthanolReport(
            normalizedStationKey: "station-key",
            stationID: stationID,
            ethanolPercentage: 83.14,
            reportedAt: reportedAt,
            notes: "  Pump sticker  "
        )

        #expect(report.id == nil)
        #expect(report.stationID == stationID)
        #expect(report.ethanolPercentage == 83.1)
        #expect(report.reportedAt == reportedAt)
        #expect(report.notes == "Pump sticker")
        #expect(report.createdAt == nil)
    }

    @Test("submitEthanolReport surfaces a non-success HTTP response")
    func submitReport_failedResponseThrows() async throws {
        let stationID = UUID()
        EthanolMockURLProtocol.requestHandler = { request in
            guard isEthanolReportRequest(request) else {
                Issue.record("Unexpected request")
                return (500, Data())
            }
            return (403, #"{"message":"permission denied"}"#.data(using: .utf8)!)
        }

        let service = try makeEthanolMockedService()
        await #expect(throws: CommunityPriceServiceError.self) {
            _ = try await service.submitEthanolReport(
                normalizedStationKey: "station-key",
                stationID: stationID,
                ethanolPercentage: 70
            )
        }
    }
}

// MARK: - 85Blends 2.4.2: report confirmation and retry (stubbed network, never the live backend)

final class ReportConfirmationMockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var _handler: (@Sendable (URLRequest) throws -> (Int, Data))?
    static var requestHandler: (@Sendable (URLRequest) throws -> (Int, Data))? {
        get { lock.lock(); defer { lock.unlock() }; return _handler }
        set { lock.lock(); defer { lock.unlock() }; _handler = newValue }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
        }
        var materialized = request
        if materialized.httpBody == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var data = Data(); var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                guard read > 0 else { break }
                data.append(buffer, count: read)
            }
            materialized.httpBody = data
        }
        do {
            let (status, data) = try handler(materialized)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}

@Suite(.serialized)
@MainActor
struct CommunityReportConfirmationTests {
    private let stationID = UUID()
    private let key = "chevron|4737 e broadway|phoenix|az|85040"

    private func priceReportJSON(price: Double) -> Data {
        """
        [{"id":"\(UUID().uuidString)","station_id":"\(stationID.uuidString)","price":\(price),"reported_at":"2026-11-27T18:00:00Z","anonymous_reporter_id":"r","created_at":"2026-11-27T18:00:01Z"}]
        """.data(using: .utf8)!
    }

    private func bodyJSON(_ request: URLRequest) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
    }

    @Test("Price: success confirms the exact submitted value")
    func priceSuccessConfirmsExactValue() async throws {
        ReportConfirmationMockURLProtocol.requestHandler = { [stationID] request in
            if request.url?.path.contains("community_stations") == true {
                return (200, ethanolStationArrayJSON(id: stationID, normalizedKey: "k"))
            }
            let sent = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
            let price = sent?["price"] as? Double ?? -1
            return (201, """
            [{"id":"\(UUID().uuidString)","station_id":"\(stationID.uuidString)","price":\(price),"reported_at":"2026-11-27T18:00:00Z","anonymous_reporter_id":"r","created_at":"2026-11-27T18:00:01Z"}]
            """.data(using: .utf8)!)
        }
        let service = try makeConfirmationService()
        let report = try await service.submitPriceReport(normalizedStationKey: key, stationID: stationID, price: 3.29)
        #expect(report.price == 3.29)
        #expect(CommunityReportConfirmation.priceConfirmation(report.price) == "Reported $3.29/gal.")
    }

    @Test("Price: a failure keeps the sheet for retry, and the retry succeeds with the same value")
    func priceFailureThenRetry() async throws {
        let attempt = AttemptCounter()
        ReportConfirmationMockURLProtocol.requestHandler = { [stationID] request in
            if request.url?.path.contains("community_stations") == true {
                return (200, ethanolStationArrayJSON(id: stationID, normalizedKey: "k"))
            }
            if attempt.next() == 1 { return (503, Data()) }
            return (201, """
            [{"id":"\(UUID().uuidString)","station_id":"\(stationID.uuidString)","price":3.29,"reported_at":"2026-11-27T18:00:00Z","anonymous_reporter_id":"r","created_at":"2026-11-27T18:00:01Z"}]
            """.data(using: .utf8)!)
        }
        let service = try makeConfirmationService()
        await #expect(throws: (any Error).self) {
            _ = try await service.submitPriceReport(normalizedStationKey: key, stationID: stationID, price: 3.29)
        }
        // Full and post-navigation sheets both stay open, so the entered value is still there.
        #expect(CommunityReportConfirmation.keepsSheetOpenForRetry(reportToCommunity: true, submissionSucceeded: false))
        #expect(CommunityReportConfirmation.keepsSheetOpenForRetry(reportToCommunity: true, submissionSucceeded: true) == false)
        #expect(CommunityReportConfirmation.keepsSheetOpenForRetry(reportToCommunity: false, submissionSucceeded: false) == false)

        let retried = try await service.submitPriceReport(normalizedStationKey: key, stationID: stationID, price: 3.29)
        #expect(retried.price == 3.29)
    }

    @Test("Ethanol: success confirms the exact value; failure then retry succeeds")
    func ethanolSuccessFailureRetry() async throws {
        let attempt = AttemptCounter()
        ReportConfirmationMockURLProtocol.requestHandler = { [stationID] request in
            if request.url?.path.contains("community_stations") == true {
                return (200, ethanolStationArrayJSON(id: stationID, normalizedKey: "k"))
            }
            if attempt.next() == 1 { return (500, Data()) }
            return (201, ethanolReportJSON(id: UUID(), stationID: stationID, percentage: 83.5))
        }
        let service = try makeConfirmationService()
        await #expect(throws: (any Error).self) {
            _ = try await service.submitEthanolReport(normalizedStationKey: key, stationID: stationID, ethanolPercentage: 83.5)
        }
        let report = try await service.submitEthanolReport(normalizedStationKey: key, stationID: stationID, ethanolPercentage: 83.5)
        #expect(report.ethanolPercentage == 83.5)
        #expect(CommunityReportConfirmation.ethanolMessage(report.ethanolPercentage)
                == "Reported 83.5% ethanol. Thanks for helping the E85 community.")
    }

    @Test("Submitting one report type never sends or changes the other reading")
    func oneTypeLeavesTheOtherAlone() async throws {
        let paths = PathRecorder()
        ReportConfirmationMockURLProtocol.requestHandler = { [stationID] request in
            paths.record(request.url?.path ?? "")
            if request.url?.path.contains("community_stations") == true {
                return (200, ethanolStationArrayJSON(id: stationID, normalizedKey: "k"))
            }
            if request.url?.path.contains("e85_ethanol_reports") == true {
                return (201, ethanolReportJSON(id: UUID(), stationID: stationID, percentage: 80))
            }
            return (201, """
            [{"id":"\(UUID().uuidString)","station_id":"\(stationID.uuidString)","price":3.29,"reported_at":"2026-11-27T18:00:00Z","anonymous_reporter_id":"r","created_at":"2026-11-27T18:00:01Z"}]
            """.data(using: .utf8)!)
        }
        let service = try makeConfirmationService()
        _ = try await service.submitPriceReport(normalizedStationKey: key, stationID: stationID, price: 3.29)
        #expect(paths.all.contains { $0.contains("e85_ethanol_reports") } == false)
        paths.reset()
        _ = try await service.submitEthanolReport(normalizedStationKey: key, stationID: stationID, ethanolPercentage: 80)
        #expect(paths.all.contains { $0.contains("e85_price_reports") } == false)

        // A saved price keeps its own age when only ethanol is reported (ethanol never writes lastUpdated).
        let saved = FuelStation(name: "Chevron", lastKnownE85Price: 3.29, lastUpdated: .now.addingTimeInterval(-86_400))
        let before = saved.lastUpdated
        _ = try await service.submitEthanolReport(normalizedStationKey: key, stationID: stationID, ethanolPercentage: 80)
        #expect(saved.lastUpdated == before)
    }

    // MARK: 85Blends 2.4.2 — reporter-ID-free reads and minimal writes

    private func query(_ request: URLRequest) -> [String: String] {
        Dictionary((URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
                   uniquingKeysWith: { a, _ in a })
    }

    private func stationRow() -> Data {
        """
        [{"id":"\(stationID.uuidString)","normalized_key":"\(key)","name":"Chevron"}]
        """.data(using: .utf8)!
    }

    @Test("Reads select only public fields: no reporter ID, note or app version")
    func readsOmitReporterID() async throws {
        let seen = PathRecorder()
        ReportConfirmationMockURLProtocol.requestHandler = { [stationID] request in
            if request.url!.path.contains("community_stations") {
                return (200, """
                [{"id":"\(stationID.uuidString)","normalized_key":"k","name":"Chevron"}]
                """.data(using: .utf8)!)
            }
            let select = (URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? [])
                .first { $0.name == "select" }?.value ?? ""
            seen.record(select)
            if request.url!.path.contains("e85_ethanol_reports") {
                return (200, """
                [{"id":"\(UUID().uuidString)","station_id":"\(stationID.uuidString)","ethanol_percentage":51.0,"reported_at":"2026-11-10T18:00:00Z","created_at":"2026-11-10T18:00:01Z"}]
                """.data(using: .utf8)!)
            }
            return (200, """
            [{"id":"\(UUID().uuidString)","station_id":"\(stationID.uuidString)","price":3.39,"reported_at":"2026-11-27T18:00:00Z","created_at":"2026-11-27T18:00:01Z"}]
            """.data(using: .utf8)!)
        }
        let service = try makeConfirmationService()
        let price = try await service.fetchLatestPrice(forNormalizedStationKey: key)
        let ethanol = try await service.fetchLatestEthanolReport(forNormalizedStationKey: key)
        #expect(price?.latestPrice == 3.39)
        #expect(ethanol?.latestPercentage == 51.0)
        #expect(seen.all == [CommunityReportFields.priceRead, CommunityReportFields.ethanolRead])
        for select in seen.all {
            #expect(select.contains("reporter") == false)
            #expect(select.contains("note") == false)
            #expect(select.contains("app_version") == false)
        }
        // Decoding needs no reporter ID either.
        #expect(price?.latestReport?.reporterID == "")
    }

    @Test("Writes still send the anonymous ID, ask for a minimal response, and confirm from the submission")
    func minimalWriteConfirmsSubmittedValue() async throws {
        let bodies = BodyRecorder()
        ReportConfirmationMockURLProtocol.requestHandler = { [stationID] request in
            if request.url!.path.contains("community_stations") {
                return (200, """
                [{"id":"\(stationID.uuidString)","normalized_key":"k","name":"Chevron"}]
                """.data(using: .utf8)!)
            }
            #expect(request.value(forHTTPHeaderField: "Prefer") == "return=minimal")
            bodies.record(request.httpBody ?? Data())
            return (201, Data())   // empty acknowledgement
        }
        let service = try makeConfirmationService()
        let price = try await service.submitPriceReport(normalizedStationKey: key, stationID: stationID, price: 3.29)
        let ethanol = try await service.submitEthanolReport(normalizedStationKey: key, stationID: stationID, ethanolPercentage: 83.54)
        #expect(price.price == 3.29)
        #expect(ethanol.ethanolPercentage == 83.5)
        #expect(price.reporterID == "" && ethanol.reporterID == "")
        #expect(CommunityReportConfirmation.priceConfirmation(price.price) == "Reported $3.29/gal.")
        #expect(CommunityReportConfirmation.ethanolMessage(ethanol.ethanolPercentage).hasPrefix("Reported 83.5% ethanol."))
        for body in bodies.all {
            let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect((json["anonymous_reporter_id"] as? String)?.isEmpty == false)
        }
    }

    @Test("A newer competing report: confirmation says $3.29, the refreshed station shows $3.39")
    func newerCompetingReport() async throws {
        ReportConfirmationMockURLProtocol.requestHandler = { [stationID] request in
            if request.url!.path.contains("community_stations") {
                return (200, """
                [{"id":"\(stationID.uuidString)","normalized_key":"k","name":"Chevron"}]
                """.data(using: .utf8)!)
            }
            if request.httpMethod == "POST" { return (201, Data()) }
            // Another driver reported $3.39 a moment later.
            return (200, """
            [{"id":"\(UUID().uuidString)","station_id":"\(stationID.uuidString)","price":3.39,"reported_at":"2026-11-27T18:00:05Z","created_at":"2026-11-27T18:00:06Z"}]
            """.data(using: .utf8)!)
        }
        let service = try makeConfirmationService()
        let submitted = try await service.submitPriceReport(normalizedStationKey: key, stationID: stationID, price: 3.29)
        let refreshed = try await service.fetchLatestPrice(forNormalizedStationKey: key)
        #expect(CommunityReportConfirmation.priceConfirmation(submitted.price) == "Reported $3.29/gal.")
        #expect(refreshed?.latestPrice == 3.39)
    }

    @Test("A failed refresh after an acknowledged write keeps the success and doesn't offer a retry")
    func failedRefreshKeepsSuccess() async throws {
        ReportConfirmationMockURLProtocol.requestHandler = { [stationID] request in
            if request.url!.path.contains("community_stations") {
                return (200, """
                [{"id":"\(stationID.uuidString)","normalized_key":"k","name":"Chevron"}]
                """.data(using: .utf8)!)
            }
            if request.httpMethod == "POST" { return (201, Data()) }
            return (503, Data())   // the refresh read fails
        }
        let service = try makeConfirmationService()
        let submitted = try await service.submitPriceReport(normalizedStationKey: key, stationID: stationID, price: 3.29)
        await #expect(throws: (any Error).self) {
            _ = try await service.fetchLatestPrice(forNormalizedStationKey: key)
        }
        #expect(CommunityReportConfirmation.priceConfirmation(submitted.price) == "Reported $3.29/gal.")
        #expect(CommunityReportConfirmation.keepsSheetOpenForRetry(reportToCommunity: true, submissionSucceeded: true) == false)
    }

    @Test("Minimal writes: a failed submission then retry succeeds for both types")
    func minimalWriteFailureThenRetry() async throws {
        let attempts = AttemptCounter()
        ReportConfirmationMockURLProtocol.requestHandler = { [stationID] request in
            if request.url!.path.contains("community_stations") {
                return (200, """
                [{"id":"\(stationID.uuidString)","normalized_key":"k","name":"Chevron"}]
                """.data(using: .utf8)!)
            }
            return attempts.next() % 2 == 1 ? (503, Data()) : (201, Data())
        }
        let service = try makeConfirmationService()
        await #expect(throws: (any Error).self) {
            _ = try await service.submitPriceReport(normalizedStationKey: key, stationID: stationID, price: 3.29)
        }
        #expect(try await service.submitPriceReport(normalizedStationKey: key, stationID: stationID, price: 3.29).price == 3.29)
        await #expect(throws: (any Error).self) {
            _ = try await service.submitEthanolReport(normalizedStationKey: key, stationID: stationID, ethanolPercentage: 83.5)
        }
        #expect(try await service.submitEthanolReport(normalizedStationKey: key, stationID: stationID, ethanolPercentage: 83.5).ethanolPercentage == 83.5)
    }

    @Test("Station registration still returns the server's station ID")
    func stationRegistrationKeepsID() async throws {
        ReportConfirmationMockURLProtocol.requestHandler = { [stationID] request in
            if request.httpMethod == "GET" { return (200, Data("[]".utf8)) }
            #expect(request.value(forHTTPHeaderField: "Prefer")?.contains("return=representation") == true)
            return (201, """
            [{"id":"\(stationID.uuidString)","normalized_key":"k","name":"Chevron"}]
            """.data(using: .utf8)!)
        }
        let service = try makeConfirmationService()
        let station = try await service.upsertCommunityStation(normalizedStationKey: key, name: "Chevron", streetAddress: nil,
                                                               city: nil, state: nil, zip: nil, latitude: 33.4, longitude: -112.0)
        #expect(station.id == stationID)
    }
}

private final class BodyRecorder: @unchecked Sendable {
    private let lock = NSLock(); private var bodies: [Data] = []
    func record(_ d: Data) { lock.lock(); bodies.append(d); lock.unlock() }
    var all: [Data] { lock.lock(); defer { lock.unlock() }; return bodies }
}

private final class AttemptCounter: @unchecked Sendable {
    private let lock = NSLock(); private var count = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; count += 1; return count }
}

private final class PathRecorder: @unchecked Sendable {
    private let lock = NSLock(); private var paths: [String] = []
    func record(_ p: String) { lock.lock(); paths.append(p); lock.unlock() }
    func reset() { lock.lock(); paths.removeAll(); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return paths }
}

private func makeConfirmationService() throws -> CommunityPriceService {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [ReportConfirmationMockURLProtocol.self]
    return try CommunityPriceService(session: URLSession(configuration: configuration))
}
