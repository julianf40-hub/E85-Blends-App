//
//  CommunityStationIdentity.swift
//  EightyFiveBlends
//
//  85Blends 2.4.2 — shared community station identity, client side. The contract is the Android repository's
//  backend/community-identity/migrations/20261206000000_community_station_identity.sql (merged in Android PR #52) and the
//  Android client that already uses it (SupabaseStationsRemoteSource, CanonicalReadAvailability, KtorReportRemoteSource):
//
//  * `GET rpc/community_station_latest?p_keys={...}` answers, per requested key, the newest price and — independently — the
//    newest ethanol report across every record linked to that key's physical station, each with its own timestamps.
//  * `POST rpc/resolve_community_station` returns the record of the submitted key (`record_id`), creating it when new; reports
//    are filed under that record, never under the canonical one, so a wrong link can be undone server-side exactly.
//
//  Whether production has the migration is not known to the client and does not need to be: PostgREST answers HTTP 404 /
//  PGRST202 for a function that does not exist, and the client then uses the existing table reads and key-based station
//  insert — the same anon-role requests 2.4.1 makes, never a broader path — and does not ask again for ten minutes. Any other
//  failure of a function is that request's failure: it never falls back to the tables, which could show one record's older
//  value as the station's.
//

import Foundation

/// Whether to try an identity function first. A missing function (404 / PGRST202) suppresses further tries for
/// `retryAfter`, so an undeployed backend costs at most one extra request per function per ten minutes, not one per read.
/// Process-wide by default (`shared`) so every Stations refresh and every report in this launch shares one probe result.
final class CommunityIdentityAvailability: @unchecked Sendable {
    enum Function: Hashable, Sendable { case latest, resolver }

    static let shared = CommunityIdentityAvailability()
    static let defaultRetryAfter: TimeInterval = 10 * 60

    private let lock = NSLock()
    private let retryAfter: TimeInterval
    private let now: @Sendable () -> Date
    private var missingUntil: [Function: Date] = [:]

    init(retryAfter: TimeInterval = CommunityIdentityAvailability.defaultRetryAfter, now: @escaping @Sendable () -> Date = { Date() }) {
        self.retryAfter = retryAfter
        self.now = now
    }

    func shouldTry(_ function: Function) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let until = missingUntil[function] else { return true }
        return now() >= until
    }

    func markMissing(_ function: Function) {
        lock.lock(); defer { lock.unlock() }
        missingUntil[function] = now().addingTimeInterval(retryAfter)
    }
}

/// The catalogue (NLR/AFDC) station id, as the resolver's `p_external_id`. Only a positive id is a real catalogue id: the
/// verified-station overlay uses negative ids (Monroe RaceTrac is -1) and 0/nil mean "unknown". The server's own check
/// (`^[A-Za-z0-9_-]{1,64}$`) would accept "-1", so the client must never send one.
enum CommunityStationExternalID {
    static let source = "AFDC"

    static func validated(_ catalogueID: Int?) -> String? {
        guard let catalogueID, catalogueID > 0 else { return nil }
        return String(catalogueID)
    }
}

/// Per-key answer of a community read. `.failed` means "unknown for now": the caller keeps what it already showed for that
/// key rather than blanking it, and other keys are unaffected.
enum CommunityKeyOutcome<Value> {
    case value(Value?)
    case failed
}

struct CommunityLatestResult {
    var prices: [String: CommunityKeyOutcome<CommunityPriceSummary>] = [:]
    var ethanol: [String: CommunityKeyOutcome<CommunityEthanolSummary>] = [:]

    var allPricesFailed: Bool { prices.isEmpty == false && prices.values.allSatisfy { if case .failed = $0 { true } else { false } } }
    var allEthanolFailed: Bool { ethanol.isEmpty == false && ethanol.values.allSatisfy { if case .failed = $0 { true } else { false } } }
}

enum CommunitySummaryMerge {
    /// The summaries to show after a refresh of `keys`. A key that answered takes its new value (or is removed when it has
    /// none); a key that failed keeps its previous value; a key no longer on screen is dropped, as before.
    static func merged<Value>(previous: [String: Value], outcomes: [String: CommunityKeyOutcome<Value>], keys: Set<String>) -> [String: Value] {
        var result: [String: Value] = [:]
        for key in keys {
            switch outcomes[key] {
            case .value(let value?): result[key] = value
            case .value(nil): break
            case .failed, nil: result[key] = previous[key]
            }
        }
        return result
    }
}

enum CommunityIdentityRequest {
    /// Android's chunk size (CommunityOverlayRepository.MAX_KEYS_PER_REQUEST); the function itself refuses more than 200.
    static let maximumKeysPerRequest = 40

    /// A PostgreSQL array literal: `{"a","b"}`, each key double-quoted with `\` and `"` escaped, so commas, braces, quotes and
    /// spaces in station names stay inside one element. Mirrors Android's `postgresTextArray`.
    static func postgresTextArray(_ values: [String]) -> String {
        "{" + values.map { "\"" + $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
            .joined(separator: ",") + "}"
    }

    /// Distinct, non-blank keys in a stable order, split into request-sized chunks.
    static func chunks(of keys: Set<String>) -> [[String]] {
        let sorted = keys.filter { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }.sorted()
        return stride(from: 0, to: sorted.count, by: maximumKeysPerRequest).map {
            Array(sorted[$0..<min($0 + maximumKeysPerRequest, sorted.count)])
        }
    }

    /// PostgREST's answer for a function that is not in the schema cache (`PGRST202`): the backend predates the identity
    /// migration. Only that code counts. A bare 404 (a proxy, captive portal or wrong host), 401/403 (authorization) and
    /// 5xx are not evidence the function is missing, so they never switch the app to the legacy path.
    static func isMissingFunction(statusCode: Int, postgrestCode: String?) -> Bool {
        postgrestCode == "PGRST202" && (statusCode == 404 || statusCode == 400)
    }
}

/// One row of `community_station_latest`. Only the fields the app shows are decoded; reporter data is never part of it.
struct CommunityStationLatestRow: Decodable {
    let requestedKey: String
    let stationID: UUID?
    let priceReportID: UUID?
    let price: Double?
    let priceReportedAt: Date?
    let priceCreatedAt: Date?
    let priceRecordID: UUID?
    let ethanolReportID: UUID?
    let ethanolPercentage: Double?
    let ethanolReportedAt: Date?
    let ethanolCreatedAt: Date?
    let ethanolRecordID: UUID?

    private enum CodingKeys: String, CodingKey {
        case requestedKey = "requested_key"
        case stationID = "station_id"
        case priceReportID = "price_report_id"
        case price
        case priceReportedAt = "price_reported_at"
        case priceCreatedAt = "price_created_at"
        case priceRecordID = "price_record_id"
        case ethanolReportID = "ethanol_report_id"
        case ethanolPercentage = "ethanol_percentage"
        case ethanolReportedAt = "ethanol_reported_at"
        case ethanolCreatedAt = "ethanol_created_at"
        case ethanolRecordID = "ethanol_record_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestedKey = try c.decode(String.self, forKey: .requestedKey)
        stationID = try? c.decodeIfPresent(UUID.self, forKey: .stationID)
        priceReportID = try? c.decodeIfPresent(UUID.self, forKey: .priceReportID)
        price = Self.decodeNumeric(c, .price)
        priceReportedAt = try c.decodeIfPresent(Date.self, forKey: .priceReportedAt)
        priceCreatedAt = try c.decodeIfPresent(Date.self, forKey: .priceCreatedAt)
        priceRecordID = try? c.decodeIfPresent(UUID.self, forKey: .priceRecordID)
        ethanolReportID = try? c.decodeIfPresent(UUID.self, forKey: .ethanolReportID)
        ethanolPercentage = Self.decodeNumeric(c, .ethanolPercentage)
        ethanolReportedAt = try c.decodeIfPresent(Date.self, forKey: .ethanolReportedAt)
        ethanolCreatedAt = try c.decodeIfPresent(Date.self, forKey: .ethanolCreatedAt)
        ethanolRecordID = try? c.decodeIfPresent(UUID.self, forKey: .ethanolRecordID)
    }

    /// PostgreSQL `numeric` arrives as a JSON number from PostgREST, but may be a string; anything else is "no value".
    private static func decodeNumeric(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
        if let number = try? c.decodeIfPresent(Double.self, forKey: key) { return number.isFinite ? number : nil }
        if let text = try? c.decodeIfPresent(String.self, forKey: key), let number = Double(text), number.isFinite { return number }
        return nil
    }

    /// The price, with its own report time; nil when the station has no price report.
    var priceSummary: CommunityPriceSummary? {
        guard let price, let priceReportedAt else { return nil }
        let report = CommunityPriceReport(id: priceReportID, stationID: priceRecordID, normalizedStationKey: requestedKey, price: price,
                                          reportedAt: priceReportedAt, reporterID: "", notes: nil, createdAt: priceCreatedAt)
        return CommunityPriceSummary(normalizedStationKey: requestedKey, latestReport: report, reportCount: 1)
    }

    /// The ethanol reading, with its own report time — never the price's; it may come from a different record.
    var ethanolSummary: CommunityEthanolSummary? {
        guard let ethanolPercentage, let ethanolReportedAt else { return nil }
        let report = CommunityEthanolReport(id: ethanolReportID, stationID: ethanolRecordID, ethanolPercentage: ethanolPercentage,
                                            reportedAt: ethanolReportedAt, reporterID: "", notes: nil, createdAt: ethanolCreatedAt)
        return CommunityEthanolSummary(normalizedStationKey: requestedKey, latestReport: report, reportCount: 1)
    }
}

/// `resolve_community_station`'s answer: `[{"station_id", "record_id", "resolution"}]`. The report is filed under `record_id`
/// (this key's own record); `station_id` (the canonical record) only stands in when `record_id` is absent, as on Android.
struct CommunityStationResolution: Decodable {
    let stationID: UUID?
    let recordID: UUID?
    let resolution: String?

    private enum CodingKeys: String, CodingKey {
        case stationID = "station_id"
        case recordID = "record_id"
        case resolution
    }

    var filingID: UUID? { recordID ?? stationID }
}
