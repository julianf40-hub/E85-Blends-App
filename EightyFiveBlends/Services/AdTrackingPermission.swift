//
//  AdTrackingPermission.swift
//  EightyFiveBlends
//
//  85Blends 2.4.2 (branch feature/2.4.2-ios-att — LOCAL, not released): App Tracking Transparency
//  for Free users' Google advertising.
//
//  RULES THIS FILE ENCODES (all pure, unit-tested without any SDK):
//  - Only a CONFIRMED Free user is ever asked: entitlement resolved, not Pro (a trial is Pro),
//    and at least one authoritative RevenueCat answer received. A failed/unknown entitlement is
//    never treated as Free.
//  - Never during onboarding (or the launch onboarding completed in), the safety acknowledgment
//    (part of onboarding), active calculations / At the Pump (Calculator tab), the Stations tab
//    (community price reporting lives there), a paywall, a purchase, or while UMP consent UI is
//    resolving or the privacy-options form is on screen.
//  - The system prompt shows at most once per install after a decision; we additionally never
//    re-ask within a launch and never gate any feature or offer any incentive for the answer.
//  - Authorization NEVER by itself lifts restricted data processing: it is lifted only when
//    ATT is authorized AND no US state privacy signal has been recorded on the device.
//
//  Nothing here talks to Google. AdManager reads the policy and writes `gad_rdp` accordingly.
//

import Foundation
import AppTrackingTransparency

/// Plain-value mirror of `ATTrackingManager.AuthorizationStatus` so the policy is testable.
enum TrackingAuthorizationState: Equatable, Sendable {
    case notDetermined, restricted, denied, authorized

    init(_ status: ATTrackingManager.AuthorizationStatus) {
        switch status {
        case .authorized: self = .authorized
        case .denied: self = .denied
        case .restricted: self = .restricted
        case .notDetermined: self = .notDetermined
        @unknown default: self = .denied   // unknown future state: never assume permission
        }
    }
}

enum AdEligibility {
    /// "Confirmed Free": RevenueCat has answered, the answer is not Pro (including trials), and
    /// that answer came from a real CustomerInfo result rather than a failed first fetch.
    static func isConfirmedFree(
        isPro: Bool,
        isEntitlementResolutionPending: Bool,
        hasAuthoritativeProStatus: Bool
    ) -> Bool {
        isEntitlementResolutionPending == false && hasAuthoritativeProStatus && isPro == false
    }
}

enum AdPrivacyPolicy {
    /// UserDefaults keys the UMP SDK writes for US state privacy signals (GPP / US Privacy).
    nonisolated static let usPrivacySignalKeys = ["IABGPP_HDR_GppString", "IABUSPrivacy_String"]

    /// True when the device has ANY recorded US state privacy signal. Deliberately conservative:
    /// it does not parse the string, so any recorded signal keeps the restriction on.
    nonisolated static func hasRecordedUSPrivacySignal(defaults: UserDefaults = .standard) -> Bool {
        usPrivacySignalKeys.contains { key in
            guard let value = defaults.string(forKey: key) else { return false }
            return value.isEmpty == false
        }
    }

    /// OPTION A (2.4.2 conservative business decision, NOT a claim that the user opted out): true when
    /// the device records a privacy-framework signal that APPLIES to this user, so the local Pro card
    /// is shown instead of a Google ad. Reads only the standard IAB storage keys the UMP SDK writes;
    /// nothing is decoded. A GPP string alone does not trigger this — UMP writes a default header
    /// string with `IABGPP_GppSID = -1` ("no section applies") for ordinary users; only a positive
    /// applicable-section ID (US state or other regulated section), a legacy US-privacy string other
    /// than "1---", or `IABTCF_gdprApplies = 1` (outside our US scope) counts. An unreadable section
    /// value is treated as uncertain (disqualifying), never as approval.
    nonisolated static func hasApplicablePrivacySignal(defaults: UserDefaults = .standard) -> Bool {
        if let sid = defaults.object(forKey: "IABGPP_GppSID") {
            let text = "\(sid)".trimmingCharacters(in: .whitespaces)
            let tokens = text.split(whereSeparator: { $0 == "," || $0 == "_" || $0 == " " })
            for token in tokens {
                guard let id = Int(token) else { return true }
                if id > 0 { return true }
            }
        }
        if let legacy = defaults.string(forKey: "IABUSPrivacy_String"),
           legacy.isEmpty == false, legacy != "1---" {
            return true
        }
        if let gdpr = defaults.object(forKey: "IABTCF_gdprApplies"), "\(gdpr)" == "1" {
            return true
        }
        return false
    }

    /// Restricted data processing is ON unless ATT is authorized AND no US state privacy signal
    /// is recorded. Denied, restricted and notDetermined all keep it ON.
    nonisolated static func shouldRestrictDataProcessing(
        tracking: TrackingAuthorizationState,
        hasRecordedUSPrivacySignal: Bool
    ) -> Bool {
        (tracking == .authorized && hasRecordedUSPrivacySignal == false) == false
    }

    /// Whether the ATT system prompt may be presented right now. Every input must allow it.
    static func shouldRequestTracking(
        isConfirmedFree: Bool,
        hasCompletedOnboarding: Bool,
        onboardingJustCompletedThisLaunch: Bool,
        isConsentFlowActive: Bool,
        isPresentingPrivacyOptionsForm: Bool,
        isAppActive: Bool,
        isQuietTab: Bool,
        hasConflictingPresentation: Bool,
        isPaywallPresented: Bool,
        isPurchaseActive: Bool,
        status: TrackingAuthorizationState,
        alreadyRequestedThisLaunch: Bool
    ) -> Bool {
        isConfirmedFree
            && hasCompletedOnboarding && onboardingJustCompletedThisLaunch == false
            && isConsentFlowActive == false
            && isPresentingPrivacyOptionsForm == false
            && isAppActive
            && isQuietTab
            && hasConflictingPresentation == false
            && isPaywallPresented == false
            && isPurchaseActive == false
            && status == .notDetermined
            && alreadyRequestedThisLaunch == false
    }

    /// Tabs where an ATT prompt can't interrupt a fueling or reporting task. Calculator (which
    /// hosts the calculation and At the Pump) and Stations (community price reporting) are out.
    static func isQuietTab(_ tab: ContentView.Tab) -> Bool {
        switch tab {
        case .garage, .reminders, .more: return true
        case .calculator, .stations: return false
        }
    }
}

@MainActor
@Observable
final class TrackingPermissionManager {
    static let shared = TrackingPermissionManager()

    private(set) var status: TrackingAuthorizationState = .init(ATTrackingManager.trackingAuthorizationStatus)
    private(set) var isRequestInFlight = false
    private var requestedThisLaunch = false

    var alreadyRequestedThisLaunch: Bool { requestedThisLaunch || isRequestInFlight }

    private init() {}

    /// Re-reads the live system status (covers a change made in iOS Settings while backgrounded).
    /// Returns true if it changed.
    @discardableResult
    func refreshStatus() -> Bool {
        let live = TrackingAuthorizationState(ATTrackingManager.trackingAuthorizationStatus)
        guard live != status else { return false }
        status = live
        return true
    }

    /// Presents the system prompt. Callers must have already passed
    /// `AdPrivacyPolicy.shouldRequestTracking`. Never throws; never blocks any feature.
    func requestAuthorization() async {
        guard isRequestInFlight == false, requestedThisLaunch == false else { return }
        isRequestInFlight = true
        requestedThisLaunch = true
        _ = await ATTrackingManager.requestTrackingAuthorization()
        isRequestInFlight = false
        refreshStatus()
        AdManager.shared.refreshConsentEligibility()
        // Write the matching gad_rdp value for the next ad request.
        AdManager.applyCurrentDataProcessingPolicy()
        // Free + authorized: only now may UMP / the Mobile Ads SDK start (no-op otherwise).
        await AdManager.shared.configureIfNeeded()
    }
}

// MARK: - Ad placement decision (2.4.2 conservative model)

enum GoogleAdLoadState: Equatable { case notRequested, loading, loaded, failed }

enum AdPlacementContent: Equatable { case nothing, googleAd, proPromoCard }

enum AdPlacementPolicy {
    /// Google Mobile Ads / UMP may start ONLY for a confirmed Free user whose ATT status is authorized.
    static func mayStartGoogleAds(isConfirmedFree: Bool, tracking: TrackingAuthorizationState) -> Bool {
        isConfirmedFree && tracking == .authorized
    }

    /// What an existing ad placement renders. Pro (incl. trial) and unresolved/failed entitlement
    /// render nothing (no Google ad, no promo). Confirmed Free without ATT authorization gets the
    /// local promo card (no Google call at all). Authorized users get a Google ad only once consent
    /// is established; if consent is not established or the ad fails / has no fill, the promo card.
    static func content(
        isPro: Bool,
        isEntitlementResolutionPending: Bool,
        hasAuthoritativeProStatus: Bool,
        tracking: TrackingAuthorizationState,
        isConsentUnresolved: Bool,
        consentAllowsAdRequests: Bool,
        googleAd: GoogleAdLoadState
    ) -> AdPlacementContent {
        guard AdEligibility.isConfirmedFree(
            isPro: isPro,
            isEntitlementResolutionPending: isEntitlementResolutionPending,
            hasAuthoritativeProStatus: hasAuthoritativeProStatus
        ) else { return .nothing }
        func note(_ c: AdPlacementContent, _ why: String) -> AdPlacementContent { E85Diag.logContent("\(c) (\(why))"); return c }
        guard tracking == .authorized else { return note(.proPromoCard, "att-not-authorized") }
        if isConsentUnresolved { return note(.nothing, "consent-unresolved") }
        guard consentAllowsAdRequests else { return note(.proPromoCard, "ineligible") }
        switch googleAd {
        case .loaded: return note(.googleAd, "loaded")
        case .failed: return note(.proPromoCard, "load-failed")
        case .notRequested, .loading: return note(.nothing, "not-loaded-yet")
        }
    }
}
