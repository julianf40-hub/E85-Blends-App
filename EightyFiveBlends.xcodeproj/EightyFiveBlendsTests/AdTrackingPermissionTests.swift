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
        free: Bool = true, onboarded: Bool = true, justOnboarded: Bool = false, consentPending: Bool = false,
        privacyForm: Bool = false, consentAllows: Bool = true, active: Bool = true, quiet: Bool = true,
        conflict: Bool = false, paywall: Bool = false, purchase: Bool = false,
        status: TrackingAuthorizationState = .notDetermined, asked: Bool = false
    ) -> Bool {
        AdPrivacyPolicy.shouldRequestTracking(
            isConfirmedFree: free, hasCompletedOnboarding: onboarded, onboardingJustCompletedThisLaunch: justOnboarded,
            isConsentResolutionPending: consentPending, isPresentingPrivacyOptionsForm: privacyForm,
            consentAllowsAdRequests: consentAllows, isAppActive: active, isQuietTab: quiet,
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
        #expect(!allow(consentPending: true))           // UMP resolving: no overlapping dialogs
        #expect(!allow(privacyForm: true))              // UMP privacy-options form open
        #expect(!allow(consentAllows: false))           // UMP does not allow ad requests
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
}
