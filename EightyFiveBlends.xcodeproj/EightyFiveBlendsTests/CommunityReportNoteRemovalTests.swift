//
//  CommunityReportNoteRemovalTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — community price/ethanol reports carry no user-entered note, and a saved station's private
//  note is never read into or written back from a report. Synthetic data only; requests go through a private
//  URLProtocol and never reach the network.
//

import Foundation
import Testing
@testable import EightyFiveBlends

private final class NoteRemovalMockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _bodies: [[String: Any]] = []
    nonisolated(unsafe) private static var _failFirstReport = false
    nonisolated(unsafe) private static var _reportAttempts = 0

    static func reset(failFirstReport: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        _bodies = []; _failFirstReport = failFirstReport; _reportAttempts = 0
    }
    static var reportBodies: [[String: Any]] { lock.lock(); defer { lock.unlock() }; return _bodies }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                guard n > 0 else { break }
                data.append(buffer, count: n)
            }
        }
        let path = request.url?.path ?? ""
        var status = 200
        var out = Data("[]".utf8)
        let stationID = "11111111-1111-1111-1111-111111111111"
        if path.contains("community_stations") {
            out = Data("[{\"id\":\"\(stationID)\",\"normalized_key\":\"k\"}]".utf8)
        } else if path.contains("e85_price_reports") || path.contains("e85_ethanol_reports") {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            Self.lock.lock()
            Self._reportAttempts += 1
            let shouldFail = Self._failFirstReport && Self._reportAttempts == 1
            if !shouldFail { Self._bodies.append(json) }
            Self.lock.unlock()
            if shouldFail { status = 500 } else {
                status = 201
                let price = json["price"] as? Double ?? 0
                let pct = json["ethanol_percentage"] as? Double ?? 0
                out = Data("[{\"id\":\"\(UUID().uuidString)\",\"station_id\":\"\(stationID)\",\"price\":\(price),\"ethanol_percentage\":\(pct),\"reported_at\":\"2026-11-27T18:00:00Z\",\"anonymous_reporter_id\":\"r\",\"created_at\":\"2026-11-27T18:00:01Z\"}]".utf8)
            }
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: out)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized)
struct CommunityReportNoteRemovalTests {
    private let privateMarker = "SYNTHETIC-PRIVATE-NOTE-7731"
    private let stationID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!

    private func service() throws -> CommunityPriceService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NoteRemovalMockURLProtocol.self]
        return try CommunityPriceService(session: URLSession(configuration: configuration))
    }

    private func assertNoNote(_ bodies: [[String: Any]]) {
        #expect(bodies.isEmpty == false)
        for body in bodies {
            #expect(body["note"] == nil || body["note"] is NSNull, "note key present: \(String(describing: body["note"]))")
            let raw = (try? JSONSerialization.data(withJSONObject: body)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            #expect(raw.contains(privateMarker) == false)
        }
    }

    @Test("Price report as the app now submits it carries no note and keeps its numeric fields")
    func priceReportHasNoNote() async throws {
        NoteRemovalMockURLProtocol.reset()
        _ = try await service().submitPriceReport(normalizedStationKey: "k", stationID: stationID, price: 3.29,
                                                  reportedAt: Date(), appVersion: "2.4.2")
        let bodies = NoteRemovalMockURLProtocol.reportBodies
        assertNoNote(bodies)
        #expect((bodies.first?["price"] as? NSNumber)?.doubleValue == 3.29)
        #expect(bodies.first?["station_id"] as? String == stationID.uuidString)
        #expect(bodies.first?["app_version"] as? String == "2.4.2")
        #expect((bodies.first?["anonymous_reporter_id"] as? String)?.isEmpty == false)
    }

    @Test("Ethanol report carries no note and keeps its numeric fields")
    func ethanolReportHasNoNote() async throws {
        NoteRemovalMockURLProtocol.reset()
        _ = try await service().submitEthanolReport(normalizedStationKey: "k", stationID: stationID,
                                                    ethanolPercentage: 78.5, reportedAt: Date(), appVersion: "2.4.2")
        let bodies = NoteRemovalMockURLProtocol.reportBodies
        assertNoNote(bodies)
        #expect((bodies.first?["ethanol_percentage"] as? NSNumber)?.doubleValue == 78.5)
    }

    @Test("A failed submission followed by a retry still carries no note")
    func retryAfterFailureHasNoNote() async throws {
        NoteRemovalMockURLProtocol.reset(failFirstReport: true)
        let s = try service()
        _ = try? await s.submitPriceReport(normalizedStationKey: "k", stationID: stationID, price: 3.19, reportedAt: Date())
        _ = try await s.submitPriceReport(normalizedStationKey: "k", stationID: stationID, price: 3.19, reportedAt: Date())
        assertNoNote(NoteRemovalMockURLProtocol.reportBodies)
    }

    /// Static guard: the report flow must not reintroduce the note field, the saved-note prefill or the write-back.
    @Test("StationsView no longer holds a report note field, prefill or write-back")
    func reportFlowSourceHasNoNotePlumbing() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("EightyFiveBlends/StationsView.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        for forbidden in ["priceNoteInput", "Optional local note", "noteInput", "station.notes = note", "= station.notes"] {
            #expect(source.contains(forbidden) == false, "found \(forbidden)")
        }
    }
}
