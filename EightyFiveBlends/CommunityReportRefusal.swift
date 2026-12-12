//
//  CommunityReportRefusal.swift
//  EightyFiveBlends
//
//  85Blends 2.4.2 (SEC-2) — telling a community-write REFUSAL from an ordinary failure.
//
//  The backend contract this recognises, and how much of it is verified:
//  * VERIFIED in this repository (supabase/migrations/20260918001839 / 20260918001857): the live rate-limit triggers
//    `raise exception 'community price|ethanol report|station rate limit exceeded'`, which PostgREST answers as HTTP 400
//    with that message. So "HTTP 400 whose message contains 'rate limit exceeded'" is a real, current rate limit.
//  * NOT in any migration or doc here (a draft only): PT429 -> HTTP 429 (new-station / per-reporter caps) and PT401 -> HTTP 401
//    (emergency shutoff), and any `Retry-After` header. The client therefore accepts them when they arrive but never relies on them:
//    a 429 is a rate limit by its status alone; a 401 is a shutoff ONLY when it carries PT401 (a bare 401 is an ordinary auth
//    failure and stays one); a header is honoured only when it is a valid number of seconds or HTTP date.
//
//  No time is ever invented. With no valid `Retry-After` the client shows "try again later" and leaves the buttons enabled
//  (one tap is one request; nothing retries by itself); with one, the buttons are disabled until that moment.
//

import Foundation

enum CommunityReportRefusal: Equatable, Sendable {
    /// A rate limit: HTTP 429, code PT429, or HTTP 400 whose message says "rate limit exceeded".
    case rateLimited(retryAfter: Date?)
    /// The emergency shutoff: code PT401 (HTTP 401, or 400).
    case unavailable(retryAfter: Date?)

    var retryAfter: Date? {
        switch self {
        case .rateLimited(let date), .unavailable(let date): return date
        }
    }

    /// The longest `Retry-After` honoured. A longer (or absurd) value is treated as invalid rather than disabling reporting for days.
    static let maximumRetryAfter: TimeInterval = 24 * 60 * 60

    /// `nil` for anything that is not a refusal: any other 400, a bare 401, 403, 404, 5xx and so on.
    static func classify(statusCode: Int, body: Data, retryAfterHeader: String?, now: Date = Date()) -> CommunityReportRefusal? {
        let fields = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let code = (fields?["code"] as? String)?.uppercased()
        let message = (fields?["message"] as? String)?.lowercased() ?? ""
        let retry = parseRetryAfter(retryAfterHeader, now: now)

        if code == "PT401" { return .unavailable(retryAfter: retry) }
        if statusCode == 429 || code == "PT429" { return .rateLimited(retryAfter: retry) }
        if statusCode == 400, message.contains("rate limit exceeded") { return .rateLimited(retryAfter: retry) }
        return nil
    }

    /// A positive whole number of seconds up to `maximumRetryAfter`, or an HTTP date in that window. Anything else is nil.
    static func parseRetryAfter(_ header: String?, now: Date = Date()) -> Date? {
        guard let trimmed = header?.trimmingCharacters(in: .whitespaces), trimmed.isEmpty == false else { return nil }
        if trimmed.allSatisfy(\.isASCII), trimmed.allSatisfy(\.isNumber) {
            guard let seconds = TimeInterval(trimmed), seconds >= 1, seconds <= maximumRetryAfter else { return nil }
            return now.addingTimeInterval(seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: trimmed) else { return nil }
        let interval = date.timeIntervalSince(now)
        guard interval >= 1, interval <= maximumRetryAfter else { return nil }
        return date
    }
}

/// Wording for a failed community write, per surface. Pure so it can be tested without a view.
enum CommunityReportFailureMessage {
    enum Surface { case stationsPrice, stationsEthanol, fuelLog }

    static func message(for error: Error, surface: Surface, now: Date = Date()) -> String {
        if let serviceError = error as? CommunityPriceServiceError {
            switch serviceError {
            case .notConfigured:
                switch surface {
                case .stationsPrice: return "Price saved locally. Community reporting is not available right now."
                case .stationsEthanol: return "Community ethanol reporting is not available right now."
                case .fuelLog: return "Community price reporting is not available right now. Your fill-up was saved locally."
                }
            case .rateLimited(let retryAfter):
                return "You've reached the community reporting limit for now. \(retry(retryAfter, now: now)) \(kept(surface))"
            case .reportingUnavailable(let retryAfter):
                return "Community reporting is temporarily unavailable. \(retry(retryAfter, now: now)) \(kept(surface))"
            default:
                break
            }
        }
        switch surface {
        case .stationsPrice:
            return "Price saved on this device, but the community report didn't go through. Tap Report E85 Price to try again."
        case .stationsEthanol:
            return "The ethanol report didn't go through. Your entry is still here — tap Report Ethanol % to try again."
        case .fuelLog:
            return "The community report didn't go through. Your fill-up was saved locally. Tap Report Price to try again."
        }
    }

    /// Shown after a price is saved during a restriction: it is local only, not a community report, and not queued.
    static let localOnlySaved = "Saved on this device only. It has not been reported to the community, and it won't be sent automatically."

    /// The caption shown beside a disabled Report button while a verified restriction with a known end is active.
    static func pausedCaption(until: Date) -> String {
        "Community reporting is paused. You can report again after \(until.formatted(date: .omitted, time: .shortened))."
    }

    private static func retry(_ date: Date?, now: Date) -> String {
        guard let date, date > now else { return "Please try again later." }
        return "You can try again after \(date.formatted(date: .omitted, time: .shortened))."
    }

    private static func kept(_ surface: Surface) -> String {
        switch surface {
        case .stationsPrice: return "Your price is saved on this device."
        case .stationsEthanol: return "Your entry is still here."
        case .fuelLog: return "Your fill-up was saved locally."
        }
    }
}

/// Whether Report buttons are disabled right now: only while a refusal with a valid `Retry-After` is in force.
/// In memory only; a relaunch starts clear (the server is the authority, and it answers again if still limited).
@MainActor @Observable
final class CommunityReportRestriction {
    static let shared = CommunityReportRestriction()

    private(set) var until: Date?
    private var expiryTask: Task<Void, Never>?

    init() {}

    func isRestricted(now: Date = Date()) -> Bool {
        guard let until else { return false }
        return until > now
    }

    /// Records a refusal that carries a retry time; anything else (no time, not a refusal) changes nothing.
    func record(_ error: Error, now: Date = Date()) {
        guard let serviceError = error as? CommunityPriceServiceError else { return }
        let date: Date?
        switch serviceError {
        case .rateLimited(let retryAfter), .reportingUnavailable(let retryAfter): date = retryAfter
        default: date = nil
        }
        guard let date, date > now else { return }
        if let until, until >= date { return }
        until = date
        expiryTask?.cancel()
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(date.timeIntervalSince(now)))
            guard Task.isCancelled == false else { return }
            self?.clear(ifNotLaterThan: date)
        }
    }

    func clear(ifNotLaterThan date: Date? = nil) {
        if let date, let until, until > date { return }
        until = nil
    }
}
