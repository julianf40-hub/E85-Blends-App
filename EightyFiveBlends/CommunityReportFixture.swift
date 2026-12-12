import Foundation

/// 85Blends 2.4.2 — lets Stations' community report UI be exercised in the Simulator without
/// reaching the shared community backend.
///
/// Release builds: `makeService()` is exactly `CommunityPriceService()`.
/// Debug builds: the same, unless the app is launched with the environment variable
/// `E85_COMMUNITY_REPORT_FIXTURE=fail-once`. Then every community request in Stations is answered
/// in memory: the first price POST and the first ethanol POST fail with HTTP 503, later POSTs
/// succeed and are stored, and reads return what was stored. Nothing leaves the device.
/// CommunityPriceService's own networking configuration is untouched; only its injected session
/// differs.
enum CommunityReportFixture {
    static func makeService() throws -> CommunityPriceService {
        #if DEBUG
        if let session = fixtureSession {
            return try CommunityPriceService(session: session)
        }
        #endif
        return try CommunityPriceService()
    }

    #if DEBUG
    static let environmentKey = "E85_COMMUNITY_REPORT_FIXTURE"

    private static let fixtureSession: URLSession? = {
        guard ProcessInfo.processInfo.environment[environmentKey] == "fail-once" else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CommunityReportFixtureURLProtocol.self]
        return URLSession(configuration: configuration)
    }()
    #endif
}

#if DEBUG
/// In-memory stand-in for the three community REST tables Stations uses.
final class CommunityReportFixtureURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var stationIDs: [String: UUID] = [:]
    private static var reports: [String: [String: [String: Any]]] = [:]   // table -> station id -> row
    private static var failedOnce: Set<String> = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, body) = Self.respond(to: request, body: Self.body(of: request))
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func respond(to request: URLRequest, body: Data) -> (Int, Data) {
        lock.lock(); defer { lock.unlock() }
        let path = request.url?.path ?? ""
        let query = Dictionary(
            (URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
            uniquingKeysWith: { first, _ in first }
        )
        let posted = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]

        if path.hasSuffix("community_stations") {
            let key = request.httpMethod == "POST"
                ? posted["normalized_key"] as? String ?? ""
                : String((query["normalized_key"] ?? "").dropFirst(3))   // "eq.<key>"
            guard key.isEmpty == false else { return (200, json([])) }
            if request.httpMethod == "GET", stationIDs[key] == nil { return (200, json([])) }
            let id = stationIDs[key] ?? UUID()
            stationIDs[key] = id
            return (200, json([["id": id.uuidString, "normalized_key": key, "name": posted["name"] ?? key]]))
        }

        let table = path.hasSuffix("e85_ethanol_reports") ? "ethanol" : path.hasSuffix("e85_price_reports") ? "price" : nil
        // An unknown path, including `rpc/*`, answers like PostgREST for a function missing from the schema cache, so
        // the 2.4.2 identity functions take their documented fallback (a bare 404 is no longer enough to count).
        guard let table else {
            return (404, json(["code": "PGRST202", "message": "Fixture: function not found", "details": NSNull(), "hint": NSNull()]))
        }

        if request.httpMethod == "POST" {
            if failedOnce.contains(table) == false {
                failedOnce.insert(table)
                return (503, json(["message": "Fixture: first \(table) submission fails"]))
            }
            var row = posted
            row["id"] = UUID().uuidString
            row["created_at"] = ISO8601DateFormatter().string(from: .now)
            if let stationID = row["station_id"] as? String {
                reports[table, default: [:]][stationID] = row
            }
            // Honor `Prefer: return=minimal` like PostgREST: acknowledge with an empty body.
            if request.value(forHTTPHeaderField: "Prefer")?.contains("return=minimal") == true {
                return (201, Data())
            }
            return (201, json([row]))
        }

        let stationID = String((query["station_id"] ?? "").dropFirst(3))
        guard let row = reports[table]?[stationID] else { return (200, json([])) }
        // Return only the selected columns, like PostgREST, so a read never sees the stored reporter ID.
        let selected = Set((query["select"] ?? "").split(separator: ",").map(String.init))
        let projected = selected.isEmpty ? row : row.filter { selected.contains($0.key) }
        return (200, json([projected]))
    }

    private static func json(_ value: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: value)) ?? Data("[]".utf8)
    }

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var data = Data(); var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
#endif
