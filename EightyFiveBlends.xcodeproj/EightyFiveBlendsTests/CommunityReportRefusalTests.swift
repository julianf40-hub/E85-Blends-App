//
//  CommunityReportRefusalTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 (SEC-2): 429 / 401 / 400 refusals of community writes are told apart from ordinary failures, `Retry-After`
//  is honoured only when valid, nothing retries by itself, no failure reads as success, and the Report buttons are
//  disabled only while a verified restriction with a retry time is in force.
//

import Foundation
import Testing
@testable import EightyFiveBlends

private final class RefusalStubProtocol: URLProtocol {
    nonisolated(unsafe) static var status = 429
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var headers: [String: String] = [:]
    nonisolated(unsafe) static var requests: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.requests.append("\(request.httpMethod ?? "?") \(request.url?.path ?? "")")
        var fields = Self.headers; fields["Content-Type"] = "application/json"
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: fields)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func body(code: String?, message: String) -> Data {
    let codeField = code.map { "\"\($0)\"" } ?? "null"
    return Data("{\"code\":\(codeField),\"message\":\"\(message)\",\"details\":null,\"hint\":null}".utf8)
}

private let now = Date(timeIntervalSince1970: 1_800_000_000)

struct CommunityReportRefusalClassificationTests {
    @Test("429 is a rate limit by status alone; PT429 and a 400 'rate limit exceeded' message are too")
    func rateLimits() {
        #expect(CommunityReportRefusal.classify(statusCode: 429, body: Data(), retryAfterHeader: nil, now: now) == .rateLimited(retryAfter: nil))
        #expect(CommunityReportRefusal.classify(statusCode: 429, body: body(code: "PT429", message: "rate limit exceeded"), retryAfterHeader: nil) == .rateLimited(retryAfter: nil))
        #expect(CommunityReportRefusal.classify(statusCode: 400, body: body(code: "PT429", message: "x"), retryAfterHeader: nil) == .rateLimited(retryAfter: nil))
        // The live trigger today: plain `raise exception` -> HTTP 400 with this message (migration 20260918001839).
        #expect(CommunityReportRefusal.classify(statusCode: 400, body: body(code: "P0001", message: "community price report rate limit exceeded"), retryAfterHeader: nil) == .rateLimited(retryAfter: nil))
    }

    @Test("PT401 is the shutoff; a bare 401 is not")
    func shutoff() {
        #expect(CommunityReportRefusal.classify(statusCode: 401, body: body(code: "PT401", message: "disabled"), retryAfterHeader: nil) == .unavailable(retryAfter: nil))
        #expect(CommunityReportRefusal.classify(statusCode: 400, body: body(code: "PT401", message: "disabled"), retryAfterHeader: nil) == .unavailable(retryAfter: nil))
        #expect(CommunityReportRefusal.classify(statusCode: 401, body: body(code: nil, message: "JWT expired"), retryAfterHeader: "30") == nil)
        #expect(CommunityReportRefusal.classify(statusCode: 401, body: Data(), retryAfterHeader: nil) == nil)
    }

    @Test("Unrelated failures are not refusals")
    func unrelated() {
        for status in [400, 403, 404, 409, 422, 500, 502, 503] {
            #expect(CommunityReportRefusal.classify(statusCode: status, body: body(code: "23514", message: "new row violates check constraint"), retryAfterHeader: "60") == nil)
        }
        #expect(CommunityReportRefusal.classify(statusCode: 400, body: Data("not json".utf8), retryAfterHeader: nil) == nil)
        #expect(CommunityReportRefusal.classify(statusCode: 503, body: body(code: nil, message: "rate limit exceeded"), retryAfterHeader: nil) == nil)
    }

    @Test("Retry-After: valid seconds and HTTP dates are honoured; everything else is ignored")
    func retryAfter() {
        #expect(CommunityReportRefusal.parseRetryAfter("90", now: now) == now.addingTimeInterval(90))
        #expect(CommunityReportRefusal.parseRetryAfter(" 3600 ", now: now) == now.addingTimeInterval(3600))
        #expect(CommunityReportRefusal.parseRetryAfter("86400", now: now) == now.addingTimeInterval(86_400))
        for bad in [nil, "", "0", "-5", "1.5", "abc", "86401", "99999999999", "٣٠", "30s"] as [String?] {
            #expect(CommunityReportRefusal.parseRetryAfter(bad, now: now) == nil, "\(bad ?? "nil")")
        }
        let future = Date(timeIntervalSince1970: 1_800_000_000 + 600)
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        #expect(CommunityReportRefusal.parseRetryAfter(formatter.string(from: future), now: now) == formatter.date(from: formatter.string(from: future)))
        #expect(CommunityReportRefusal.parseRetryAfter(formatter.string(from: now.addingTimeInterval(-600)), now: now) == nil)
        #expect(CommunityReportRefusal.parseRetryAfter(formatter.string(from: now.addingTimeInterval(200_000)), now: now) == nil)
    }

    @Test("A Retry-After on a non-refusal is never used")
    func headerOnlyWithRefusal() {
        #expect(CommunityReportRefusal.classify(statusCode: 500, body: Data(), retryAfterHeader: "30", now: now) == nil)
        #expect(CommunityReportRefusal.classify(statusCode: 429, body: Data(), retryAfterHeader: "30", now: now) == .rateLimited(retryAfter: now.addingTimeInterval(30)))
    }
}

@Suite(.serialized)
struct CommunityReportRefusalServiceTests {
    private func service(status: Int, code: String?, message: String, retryAfter: String? = nil, resolverMissing: Bool = false) throws -> CommunityPriceService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RefusalStubProtocol.self]
        RefusalStubProtocol.status = status
        RefusalStubProtocol.body = body(code: code, message: message)
        RefusalStubProtocol.headers = retryAfter.map { ["Retry-After": $0] } ?? [:]
        RefusalStubProtocol.requests = []
        let availability = CommunityIdentityAvailability()
        if resolverMissing { availability.markMissing(.resolver) }
        return try CommunityPriceService(session: URLSession(configuration: configuration), identityAvailability: availability)
    }

    private func writes(_ service: CommunityPriceService) async -> [(String, Error)] {
        var out: [(String, Error)] = []
        do { _ = try await service.submitPriceReport(normalizedStationKey: "k", stationID: UUID(), price: 3.29); out.append(("price", CommunityPriceServiceError.invalidResponse)) } catch { out.append(("price", error)) }
        do { _ = try await service.submitEthanolReport(normalizedStationKey: "k", stationID: UUID(), ethanolPercentage: 85); out.append(("ethanol", CommunityPriceServiceError.invalidResponse)) } catch { out.append(("ethanol", error)) }
        do {
            _ = try await service.resolveStationRecordID(normalizedStationKey: "k", name: "Test", streetAddress: "1 Main", city: "X", state: "AZ", zip: "85000", latitude: 33, longitude: -112)
            out.append(("resolver", CommunityPriceServiceError.invalidResponse))
        } catch { out.append(("resolver", error)) }
        return out
    }

    @Test("429, 401/PT401 and 400 'rate limit exceeded' each become their own error on every write, with one request and no retry")
    func distinguishes() async throws {
        let cases: [(Int, String?, String, Bool)] = [   // status, code, message, expectsRateLimited
            (429, "PT429", "rate limit exceeded", true),
            (400, "P0001", "community price report rate limit exceeded", true),
            (401, "PT401", "reporting disabled", false)]
        for (status, code, message, isRate) in cases {
            let s = try service(status: status, code: code, message: message)
            for (_, error) in await writes(s) {
                switch (error as? CommunityPriceServiceError, isRate) {
                case (.rateLimited?, true), (.reportingUnavailable?, false): break
                default: Issue.record("HTTP \(status) \(code ?? "-") produced \(error)")
                }
            }
        }
    }

    @Test("Each attempt is exactly one request: no automatic retry")
    func noAutomaticRetry() async throws {
        let s = try service(status: 429, code: "PT429", message: "rate limit exceeded", retryAfter: "30")
        _ = try? await s.submitPriceReport(normalizedStationKey: "k", stationID: UUID(), price: 3.29)
        #expect(RefusalStubProtocol.requests == ["POST /rest/v1/e85_price_reports"])
        _ = try? await s.submitEthanolReport(normalizedStationKey: "k", stationID: UUID(), ethanolPercentage: 85)
        #expect(RefusalStubProtocol.requests.count == 2)
    }

    @Test("A valid Retry-After is carried on the error; an invalid one is dropped")
    func carriesRetryAfter() async throws {
        let before = Date()
        let good = try service(status: 429, code: nil, message: "", retryAfter: "120")
        do { _ = try await good.submitPriceReport(normalizedStationKey: "k", stationID: UUID(), price: 3.29); Issue.record("no throw") }
        catch CommunityPriceServiceError.rateLimited(let date) {
            let seconds = try #require(date).timeIntervalSince(before)
            #expect(seconds > 118 && seconds < 125)
        }
        let bad = try service(status: 429, code: nil, message: "", retryAfter: "soon")
        do { _ = try await bad.submitPriceReport(normalizedStationKey: "k", stationID: UUID(), price: 3.29); Issue.record("no throw") }
        catch CommunityPriceServiceError.rateLimited(let date) { #expect(date == nil) }
    }

    @Test("Unrelated 400 and 401 stay ordinary failures")
    func unrelatedStayGeneric() async throws {
        for (status, code, message) in [(400, "23514", "violates check constraint"), (401, nil, "JWT expired"), (403, nil, "forbidden"), (500, nil, "boom")] as [(Int, String?, String)] {
            let s = try service(status: status, code: code, message: message, retryAfter: "60")
            for (_, error) in await writes(s) {
                guard case CommunityPriceServiceError.requestFailed(let got, _) = error else { Issue.record("HTTP \(status) became \(error)"); continue }
                #expect(got == status)
            }
        }
    }

    @Test("A missing resolver (PGRST202) still falls back as before")
    func missingResolverStillFallsBack() async throws {
        let s = try service(status: 404, code: "PGRST202", message: "Could not find the function")
        _ = try? await s.resolveStationRecordID(normalizedStationKey: "k", name: "Test", streetAddress: "1 Main", city: "X", state: "AZ", zip: "85000", latitude: 33, longitude: -112)
        #expect(RefusalStubProtocol.requests.first == "POST /rest/v1/rpc/resolve_community_station")
        #expect(RefusalStubProtocol.requests.count > 1)
    }

    @Test("Analytics categories for the new errors are short and distinct")
    func analytics() {
        #expect(AnalyticsFailureCategory.category(for: CommunityPriceServiceError.rateLimited(retryAfter: nil)) == "rate_limited")
        #expect(AnalyticsFailureCategory.category(for: CommunityPriceServiceError.reportingUnavailable(retryAfter: nil)) == "reporting_unavailable")
    }
}

struct CommunityReportMessageTests {
    private let when = Date(timeIntervalSince1970: 1_800_000_900)

    @Test("Refusals never tell the user to retry now, and say what happened to their input")
    func refusalMessages() {
        for surface in [CommunityReportFailureMessage.Surface.stationsPrice, .stationsEthanol, .fuelLog] {
            let rate = CommunityReportFailureMessage.message(for: CommunityPriceServiceError.rateLimited(retryAfter: nil), surface: surface, now: now)
            let off = CommunityReportFailureMessage.message(for: CommunityPriceServiceError.reportingUnavailable(retryAfter: nil), surface: surface, now: now)
            #expect(rate.contains("limit") && rate.contains("try again later"))
            #expect(off.contains("temporarily unavailable") && off.contains("try again later"))
            for text in [rate, off] { #expect(text.contains("Tap ") == false); #expect(text.lowercased().contains("couldn") == false) }
        }
        let timed = CommunityReportFailureMessage.message(for: CommunityPriceServiceError.rateLimited(retryAfter: now.addingTimeInterval(900)), surface: .stationsPrice, now: now)
        #expect(timed.contains("after"))
        #expect(timed.contains("saved on this device"))
        #expect(CommunityReportFailureMessage.message(for: CommunityPriceServiceError.rateLimited(retryAfter: nil), surface: .stationsEthanol, now: now).contains("still here"))
    }

    @Test("Fuel Log no longer says it could not 'reach' reporting for a refusal or any other failure, and offers a manual retry")
    func fuelLogWording() {
        let generic = CommunityReportFailureMessage.message(for: CommunityPriceServiceError.requestFailed(statusCode: 500, message: ""), surface: .fuelLog)
        #expect(generic.lowercased().contains("couldn") == false && generic.lowercased().contains("reach community") == false)
        #expect(generic.contains("saved locally") && generic.contains("try again"))
    }

    @Test("A price saved during a restriction says it is local only, not reported, and not sent later")
    func localOnlyWording() {
        let text = CommunityReportFailureMessage.localOnlySaved
        #expect(text.contains("on this device only") && text.contains("not been reported") && text.contains("won't be sent automatically"))
        #expect(text.lowercased().contains("thank") == false && text.lowercased().contains("live") == false && text.lowercased().contains("published") == false)
    }

    @Test("Ordinary failures keep their existing Stations wording")
    func ordinaryUnchanged() {
        let e = CommunityPriceServiceError.requestFailed(statusCode: 400, message: "")
        #expect(CommunityReportFailureMessage.message(for: e, surface: .stationsPrice) == "Price saved on this device, but the community report didn't go through. Tap Report E85 Price to try again.")
        #expect(CommunityReportFailureMessage.message(for: e, surface: .stationsEthanol) == "The ethanol report didn't go through. Your entry is still here — tap Report Ethanol % to try again.")
        #expect(CommunityReportFailureMessage.message(for: CommunityPriceServiceError.notConfigured, surface: .stationsPrice) == "Price saved locally. Community reporting is not available right now.")
    }
}

@MainActor
struct CommunityReportRestrictionTests {
    @Test("Disabled only for a refusal with a retry time; cleared at expiry")
    func restriction() {
        let store = CommunityReportRestriction()
        store.record(CommunityPriceServiceError.rateLimited(retryAfter: nil), now: now)
        store.record(CommunityPriceServiceError.reportingUnavailable(retryAfter: nil), now: now)
        store.record(CommunityPriceServiceError.requestFailed(statusCode: 400, message: ""), now: now)
        store.record(URLError(.timedOut), now: now)
        #expect(store.isRestricted(now: now) == false)

        store.record(CommunityPriceServiceError.rateLimited(retryAfter: now.addingTimeInterval(60)), now: now)
        #expect(store.isRestricted(now: now))
        #expect(store.isRestricted(now: now.addingTimeInterval(59)))
        #expect(store.isRestricted(now: now.addingTimeInterval(61)) == false)
    }

    @Test("A later or shorter refusal never shortens an existing restriction")
    func keepsLongest() {
        let store = CommunityReportRestriction()
        store.record(CommunityPriceServiceError.rateLimited(retryAfter: now.addingTimeInterval(600)), now: now)
        store.record(CommunityPriceServiceError.reportingUnavailable(retryAfter: now.addingTimeInterval(30)), now: now)
        #expect(store.until == now.addingTimeInterval(600))
        store.clear()
        #expect(store.isRestricted(now: now) == false)
    }

    @Test("An already-passed retry time restricts nothing")
    func pastTime() {
        let store = CommunityReportRestriction()
        store.record(CommunityPriceServiceError.rateLimited(retryAfter: now.addingTimeInterval(-5)), now: now)
        #expect(store.until == nil)
    }
}
