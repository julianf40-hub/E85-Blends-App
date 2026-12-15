//
//  AdTrackingPermissionTests.swift
//  EightyFiveBlendsTests
//
//  2.4.2 ATT branch: pins the pure rules in Services/AdTrackingPermission.swift — who may be
//  asked, when, and how each ATT state maps to restricted data processing (gad_rdp).
//

import Foundation
import Testing
@testable import EightyFiveBlends

@MainActor
struct AdTrackingPermissionTests {

    // MARK: Free-only eligibility (Pro, trial, pending and failed entitlement are never Free)

    @Test("Confirmed Free only when resolved, authoritative and not Pro")
    func confirmedFreeTruthTable() {
        #expect(AdEligibility.isConfirmedFree(isPro: false, isEntitlementResolutionPending: false, hasAuthoritativeProStatus: true))
        #expect(!AdEligibility.isConfirmedFree(isPro: true, isEntitlementResolutionPending: false, hasAuthoritativeProStatus: true))   // Pro or active trial
        #expect(!AdEligibility.isConfirmedFree(isPro: false, isEntitlementResolutionPending: true, hasAuthoritativeProStatus: false))  // still resolving
        #expect(!AdEligibility.isConfirmedFree(isPro: false, isEntitlementResolutionPending: false, hasAuthoritativeProStatus: false)) // failed/offline first fetch
        #expect(!AdEligibility.isConfirmedFree(isPro: true, isEntitlementResolutionPending: true, hasAuthoritativeProStatus: false))
    }

    // MARK: ATT state -> restricted data processing

    @Test("RDP stays on for notDetermined, denied and restricted")
    func rdpOnUnlessAuthorized() {
        for state: TrackingAuthorizationState in [.notDetermined, .denied, .restricted] {
            #expect(AdPrivacyPolicy.shouldRestrictDataProcessing(tracking: state, hasRecordedUSPrivacySignal: false))
            #expect(AdPrivacyPolicy.shouldRestrictDataProcessing(tracking: state, hasRecordedUSPrivacySignal: true))
        }
    }

    @Test("Authorized does not lift RDP when a US state privacy signal is recorded")
    func authorizedWithUSSignalStaysRestricted() {
        #expect(AdPrivacyPolicy.shouldRestrictDataProcessing(tracking: .authorized, hasRecordedUSPrivacySignal: true))
        #expect(!AdPrivacyPolicy.shouldRestrictDataProcessing(tracking: .authorized, hasRecordedUSPrivacySignal: false))
    }

    @Test("Policy writes gad_rdp for each ATT state, with and without a US signal")
    func policyWritesKey() {
        func run(_ state: TrackingAuthorizationState, gpp: String?, usp: String? = nil) -> Bool {
            let name = "AdTrackingTests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: name)!
            defaults.removePersistentDomain(forName: name)
            if let gpp { defaults.set(gpp, forKey: "IABGPP_HDR_GppString") }
            if let usp { defaults.set(usp, forKey: "IABUSPrivacy_String") }
            defaults.set(false, forKey: AdManager.restrictedDataProcessingKey) // a stale false must be overwritten
            AdManager.applyDataProcessingPolicy(tracking: state, to: defaults)
            return defaults.bool(forKey: AdManager.restrictedDataProcessingKey)
        }
        #expect(run(.notDetermined, gpp: nil))
        #expect(run(.denied, gpp: nil))
        #expect(run(.restricted, gpp: nil))
        #expect(run(.authorized, gpp: "DBABzw~1---"))
        #expect(run(.authorized, gpp: nil, usp: "1YNN"))
        #expect(run(.authorized, gpp: "") == false)       // empty string is not a recorded signal
        #expect(run(.authorized, gpp: nil) == false)
    }

    // MARK: When the prompt may appear

    private func allow(
        free: Bool = true, onboarded: Bool = true, justOnboarded: Bool = false, consentFlow: Bool = false,
        privacyForm: Bool = false, active: Bool = true, quiet: Bool = true,
        conflict: Bool = false, paywall: Bool = false, purchase: Bool = false,
        status: TrackingAuthorizationState = .notDetermined, asked: Bool = false
    ) -> Bool {
        AdPrivacyPolicy.shouldRequestTracking(
            isConfirmedFree: free, hasCompletedOnboarding: onboarded, onboardingJustCompletedThisLaunch: justOnboarded,
            isConsentFlowActive: consentFlow, isPresentingPrivacyOptionsForm: privacyForm,
            isAppActive: active, isQuietTab: quiet,
            hasConflictingPresentation: conflict, isPaywallPresented: paywall, isPurchaseActive: purchase,
            status: status, alreadyRequestedThisLaunch: asked
        )
    }

    @Test("The prompt is allowed only when every condition clears")
    func promptTruthTable() {
        #expect(allow())
        #expect(!allow(free: false))                    // Pro, trial, unknown entitlement
        #expect(!allow(onboarded: false))               // onboarding / safety acknowledgment
        #expect(!allow(justOnboarded: true))            // the launch onboarding completed in
        #expect(!allow(consentFlow: true))              // UMP / SDK start in flight: no overlapping dialogs
        #expect(!allow(privacyForm: true))              // UMP privacy-options form open
        #expect(!allow(active: false))
        #expect(!allow(quiet: false))                   // Calculator / At the Pump / Stations
        #expect(!allow(conflict: true))
        #expect(!allow(paywall: true))
        #expect(!allow(purchase: true))
        #expect(!allow(asked: true))                    // never twice in a launch
    }

    @Test("Never asks again once the user has answered (denied, restricted, authorized)")
    func noRepeatAfterAnswer() {
        #expect(!allow(status: .denied))
        #expect(!allow(status: .restricted))
        #expect(!allow(status: .authorized))
    }

    @Test("Calculator and Stations tabs are never quiet; Garage, Reminders and More are")
    func quietTabs() {
        #expect(!AdPrivacyPolicy.isQuietTab(.calculator))
        #expect(!AdPrivacyPolicy.isQuietTab(.stations))
        #expect(AdPrivacyPolicy.isQuietTab(.garage))
        #expect(AdPrivacyPolicy.isQuietTab(.reminders))
        #expect(AdPrivacyPolicy.isQuietTab(.more))
    }

    @Test("Pro users never request ads and are never prompted")
    func proNeverAdsNeverPrompt() {
        #expect(!AdManager.canRequestAds(isAdsEnabled: false, isEntitlementResolutionPending: false, consentAllowsAdRequests: true))
        #expect(!allow(free: false))
    }

    // MARK: Conservative placement model (what an existing ad slot renders)

    private func slot(
        pro: Bool = false, pending: Bool = false, authoritative: Bool = true,
        att: TrackingAuthorizationState = .authorized, consentUnresolved: Bool = false,
        consentAllows: Bool = true, ad: GoogleAdLoadState = .loaded
    ) -> AdPlacementContent {
        AdPlacementPolicy.content(
            isPro: pro, isEntitlementResolutionPending: pending, hasAuthoritativeProStatus: authoritative,
            tracking: att, isConsentUnresolved: consentUnresolved, consentAllowsAdRequests: consentAllows, googleAd: ad
        )
    }

    @Test("Free + every ATT state: only authorized can show Google; the rest get the local promo card")
    func freeEveryATTState() {
        #expect(slot(att: .authorized) == .googleAd)
        #expect(slot(att: .denied) == .proPromoCard)
        #expect(slot(att: .restricted) == .proPromoCard)
        #expect(slot(att: .notDetermined) == .proPromoCard)   // includes users who never reach Garage/Reminders/More
    }

    @Test("Pro purchase, restore, active trial: neither Google ad nor promo card, in every ATT state")
    func proSeesNothing() {
        for att: TrackingAuthorizationState in [.notDetermined, .restricted, .denied, .authorized] {
            #expect(slot(pro: true, att: att) == .nothing)
            #expect(slot(pro: true, att: att, ad: .failed) == .nothing)
        }
        // A cached Google ad is hidden the moment entitlement flips to Pro (same inputs, pro: true)
        #expect(slot(pro: false) == .googleAd)
        #expect(slot(pro: true) == .nothing)
    }

    @Test("Unresolved, offline or failed RevenueCat information suppresses ads and promos")
    func unresolvedEntitlementSuppressesAll() {
        for att: TrackingAuthorizationState in [.notDetermined, .denied, .authorized] {
            #expect(slot(pending: true, authoritative: false, att: att) == .nothing)
            #expect(slot(pending: false, authoritative: false, att: att) == .nothing)   // failed first fetch
        }
    }

    @Test("Expired entitlement / subscription lapse becomes confirmed Free and gets the fallback")
    func lapseBecomesFree() {
        #expect(slot(pro: false, att: .denied) == .proPromoCard)
        #expect(slot(pro: false, att: .authorized) == .googleAd)
    }

    @Test("Authorized: consent unresolved shows nothing; consent not established or UMP opt-out -> promo")
    func authorizedConsentCases() {
        #expect(slot(consentUnresolved: true) == .nothing)
        #expect(slot(consentUnresolved: false, consentAllows: false) == .proPromoCard)
    }

    @Test("Ad load failure, no fill and in-flight loads")
    func adLoadStates() {
        #expect(slot(ad: .failed) == .proPromoCard)      // failure and empty inventory both land here
        #expect(slot(ad: .notRequested) == .nothing)
        #expect(slot(ad: .loading) == .nothing)          // no promo flash, so no layout jump
    }

    @Test("ATT revoked after authorization: a cached or loaded Google ad is replaced by the promo card")
    func revocationReplacesCachedAd() {
        #expect(slot(att: .authorized, ad: .loaded) == .googleAd)
        #expect(slot(att: .denied, ad: .loaded) == .proPromoCard)
    }

    @Test("Google Mobile Ads / UMP may start only for confirmed Free + ATT authorized")
    func mayStartGoogleAds() {
        for att: TrackingAuthorizationState in [.notDetermined, .restricted, .denied] {
            #expect(!AdPlacementPolicy.mayStartGoogleAds(isConfirmedFree: true, tracking: att))
        }
        #expect(AdPlacementPolicy.mayStartGoogleAds(isConfirmedFree: true, tracking: .authorized))
        #expect(!AdPlacementPolicy.mayStartGoogleAds(isConfirmedFree: false, tracking: .authorized))
    }

    @Test("Promo card copy is exactly the approved wording and never mentions privacy or tracking")
    func promoCopy() {
        #expect(ProPromoCard.headline == "Unlock more with 85Blends Pro")
        #expect(ProPromoCard.message == "Manage unlimited vehicles, access advanced tools and remove Google ads.")
        #expect(ProPromoCard.callToAction == "Explore Pro →")
        let all = (ProPromoCard.headline + ProPromoCard.message + ProPromoCard.callToAction).lowercased()
        for banned in ["track", "privacy", "consent", "permission"] { #expect(!all.contains(banned)) }
    }

    @Test("Promo benefits match production entitlements")
    func promoBenefitsMatchEntitlements() {
        #expect(SubscriptionManager.freeVehicleLimit == 1)          // "unlimited vehicles" is a real Pro upgrade
    }

    // MARK: Promo card CTA contrast (WCAG 2.x)

    private func luminance(_ c: (r: Double, g: Double, b: Double)) -> Double {
        func f(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b)
    }
    private func ratio(_ a: (r: Double, g: Double, b: Double), _ b: (r: Double, g: Double, b: Double)) -> Double {
        let (hi, lo) = (max(luminance(a), luminance(b)), min(luminance(a), luminance(b)))
        return (hi + 0.05) / (lo + 0.05)
    }

    @Test("CTA text meets 4.5:1 in light (normal + Increased Contrast), dark and OLED")
    func ctaContrast() {
        let white = (r: 1.0, g: 1.0, b: 1.0)
        let darkCard = (r: 0.11, g: 0.11, b: 0.115)
        let oledCard = (r: 0.015, g: 0.015, b: 0.018)
        let yellow = (r: 0.98, g: 0.78, b: 0.20)   // AppTheme.Colors.stationYellow (unchanged, used in dark)
        #expect(ratio(ProPromoCard.lightAccentRGB, white) >= 4.5)
        #expect(ratio(ProPromoCard.lightAccentIncreasedContrastRGB, white) >= 4.5)
        #expect(ratio(ProPromoCard.lightAccentIncreasedContrastRGB, white) > ratio(ProPromoCard.lightAccentRGB, white))
        #expect(ratio(yellow, darkCard) >= 4.5)
        #expect(ratio(yellow, oledCard) >= 4.5)
        #expect(ratio(yellow, white) < 4.5)        // documents why light mode needed a different gold
    }
    @Test("View Pro banner text meets 4.5:1 on its own 8% yellow tint in light mode (normal + Increased Contrast)")
    func viewProBannerContrast() {
        // Banner background is stationYellow at 8% over the (white) light page.
        let y = (r: 0.98, g: 0.78, b: 0.20)
        let tint = (r: 0.92 + 0.08 * y.r, g: 0.92 + 0.08 * y.g, b: 0.92 + 0.08 * y.b)
        #expect(ratio(ProPromoCard.lightAccentRGB, tint) >= 4.5)
        #expect(ratio(ProPromoCard.lightAccentIncreasedContrastRGB, tint) >= 4.5)
        #expect(ratio(y, tint) < 4.5)   // the old colour failed
    }
}
