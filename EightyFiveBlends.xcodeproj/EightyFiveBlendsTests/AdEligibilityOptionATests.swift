//
//  AdEligibilityOptionATests.swift
//  EightyFiveBlendsTests
//
//  2.4.2 Option A (conservative business decision): an APPLICABLE recorded privacy-framework signal
//  suppresses Google ads in favour of the local Pro card. A default GPP header (SID -1) does not.
//

import Foundation
import Testing
@testable import EightyFiveBlends

@MainActor
struct AdEligibilityOptionATests {

    private func defaults(_ values: [String: Any] = [:]) -> UserDefaults {
        let name = "AdEligibilityOptionATests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        for (k, v) in values { d.set(v, forKey: k) }
        return d
    }

    @Test("Ordinary US user: default GPP header with SID -1 is NOT a disqualifying signal")
    func ordinaryUSUser() {
        #expect(!AdPrivacyPolicy.hasApplicablePrivacySignal(defaults: defaults([
            "IABGPP_HDR_GppString": "DBABAw~BAAAAACA", "IABGPP_GppSID": "-1"
        ])))
    }

    @Test("Nothing recorded is not a disqualifying signal (UMP canRequestAds still decides)")
    func nothingRecorded() {
        #expect(!AdPrivacyPolicy.hasApplicablePrivacySignal(defaults: defaults()))
    }

    @Test("Applicable US state GPP section (with or without an explicit opt-out) disqualifies")
    func applicableUSSection() {
        for sid in ["7", "8", "9", "12", "8,2"] {
            #expect(AdPrivacyPolicy.hasApplicablePrivacySignal(defaults: defaults(["IABGPP_GppSID": sid])))
        }
    }

    @Test("Unreadable section value is uncertain and disqualifies")
    func uncertainSection() {
        #expect(AdPrivacyPolicy.hasApplicablePrivacySignal(defaults: defaults(["IABGPP_GppSID": "abc"])))
    }

    @Test("Legacy US privacy string: 1--- is not applicable; any other value disqualifies")
    func legacyUSPrivacy() {
        #expect(!AdPrivacyPolicy.hasApplicablePrivacySignal(defaults: defaults(["IABUSPrivacy_String": "1---"])))
        #expect(AdPrivacyPolicy.hasApplicablePrivacySignal(defaults: defaults(["IABUSPrivacy_String": "1YYN"])))
        #expect(AdPrivacyPolicy.hasApplicablePrivacySignal(defaults: defaults(["IABUSPrivacy_String": "1YNN"])))
    }

    @Test("GDPR applicable (outside US scope) disqualifies; not applicable does not")
    func gdpr() {
        #expect(AdPrivacyPolicy.hasApplicablePrivacySignal(defaults: defaults(["IABTCF_gdprApplies": 1])))
        #expect(!AdPrivacyPolicy.hasApplicablePrivacySignal(defaults: defaults(["IABTCF_gdprApplies": 0])))
    }

    @Test("Consent combination: UMP must allow AND no disqualifying signal")
    func combination() {
        #expect(AdManager.consentPermitsAds(umpCanRequestAds: true, hasDisqualifyingSignal: false))
        #expect(!AdManager.consentPermitsAds(umpCanRequestAds: true, hasDisqualifyingSignal: true))
        #expect(!AdManager.consentPermitsAds(umpCanRequestAds: false, hasDisqualifyingSignal: false))
        #expect(!AdManager.consentPermitsAds(umpCanRequestAds: false, hasDisqualifyingSignal: true))
    }

    private func content(
        pro: Bool = false, pending: Bool = false, authoritative: Bool = true,
        tracking: TrackingAuthorizationState = .authorized, consentPending: Bool = false,
        consent: Bool, ad: GoogleAdLoadState
    ) -> AdPlacementContent {
        AdPlacementPolicy.content(
            isPro: pro, isEntitlementResolutionPending: pending, hasAuthoritativeProStatus: authoritative,
            tracking: tracking, isConsentUnresolved: consentPending,
            consentAllowsAdRequests: consent, googleAd: ad)
    }

    @Test("Placement matrix: ineligible Free user gets the promo card, even with a loaded ad")
    func placementMatrix() {
        #expect(content(consent: true, ad: .loaded) == .googleAd)
        #expect(content(consent: false, ad: .loaded) == .proPromoCard)       // consent withdrawn / signal
        #expect(content(consent: true, ad: .failed) == .proPromoCard)       // failed / no fill
        #expect(content(consent: true, ad: .loading) == .nothing)
        for t: TrackingAuthorizationState in [.notDetermined, .denied, .restricted] {
            #expect(content(tracking: t, consent: true, ad: .loaded) == .proPromoCard)
        }
        #expect(content(consentPending: true, consent: false, ad: .notRequested) == .nothing)
    }

    @Test("Pro, trial (Pro) and unresolved subscription get neither a Google ad nor a promo card")
    func subscriptionStates() {
        #expect(content(pro: true, consent: true, ad: .loaded) == .nothing)
        #expect(content(pro: true, consent: false, ad: .failed) == .nothing)
        #expect(content(pending: true, consent: true, ad: .loaded) == .nothing)
        #expect(content(authoritative: false, consent: true, ad: .loaded) == .nothing)
    }

    @Test("Free-to-Pro while an ad is loading hides it; Pro-to-Free (expired) shows promo until a fresh load")
    func transitions() {
        #expect(content(pro: false, consent: true, ad: .loading) == .nothing)
        #expect(content(pro: true, consent: true, ad: .loading) == .nothing)
        #expect(content(pro: false, consent: true, ad: .notRequested) == .nothing)
    }

    @Test("Late callback and stale generation: reset discards a loaded ad")
    func loaderReset() {
        let loader = NativeAdLoader(adUnitID: "ca-app-pub-3940256099942544/3986624511")
        loader.reset()
        #expect(loader.googleAdLoadState == .notRequested)
        #expect(loader.nativeAd == nil)
    }
}
