//
//  NearbyE85WidgetPromoTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — the More widget card is for confirmed Free users only.
//

import Testing
@testable import EightyFiveBlends

struct NearbyE85WidgetPromoTests {
    @Test("Shown only once access is resolved to Free by a real answer")
    func visibility() {
        #expect(NearbyE85WidgetPromo.isShown(isEntitlementPending: false, isPro: false, hasAuthoritativeProStatus: true))
        #expect(NearbyE85WidgetPromo.isShown(isEntitlementPending: false, isPro: true, hasAuthoritativeProStatus: true) == false)
        #expect(NearbyE85WidgetPromo.isShown(isEntitlementPending: true, isPro: false, hasAuthoritativeProStatus: false) == false)
        #expect(NearbyE85WidgetPromo.isShown(isEntitlementPending: true, isPro: true, hasAuthoritativeProStatus: true) == false)
    }

    @Test("A failed first entitlement lookup (offline launch, nothing cached) never shows the Free promo")
    func failedLookupHidesPromo() {
        #expect(NearbyE85WidgetPromo.isShown(isEntitlementPending: false, isPro: false, hasAuthoritativeProStatus: false) == false)
    }

    @Test("The Developer Pro Override counts as an answer, so QA can still see the card as Free")
    func debugOverride() {
        #expect(NearbyE85WidgetPromo.isShown(isEntitlementPending: false, isPro: false, hasAuthoritativeProStatus: false, isDebugProOverrideActive: true))
        #expect(NearbyE85WidgetPromo.isShown(isEntitlementPending: false, isPro: true, hasAuthoritativeProStatus: false, isDebugProOverrideActive: true) == false)
    }

    @Test("Preview uses the agreed line")
    func tagline() {
        #expect(NearbyE85WidgetPreviewView.tagline == "See nearby E85 stations from your Home Screen")
    }
}

// MARK: - Live-manager overload (Release-compilation regression)
//
// `MoreView` used to read `SubscriptionManager.isDebugProOverrideActive` directly. That member exists only under
// `#if DEBUG || INTERNAL_BUILD`, so the Release configuration did not compile. The promo now resolves the override
// inside `NearbyE85WidgetPromo.isShown(for:)`, which supplies the constant `false` outside those configurations.
// The Release compile itself is the regression check for the `#else` branch (tests cannot run in Release).

#if DEBUG || INTERNAL_BUILD
@Suite(.serialized)
struct NearbyE85WidgetPromoLiveManagerTests {
    private func plainForm(_ manager: SubscriptionManager) -> Bool {
        NearbyE85WidgetPromo.isShown(isEntitlementPending: manager.isInitialEntitlementResolutionPending,
                                     isPro: manager.isProUser,
                                     hasAuthoritativeProStatus: manager.hasAuthoritativeProStatus,
                                     isDebugProOverrideActive: manager.isDebugProOverrideActive)
    }

    @Test("The live-manager overload matches the plain form for every override state")
    func matchesPlainFormForEveryOverride() {
        let manager = SubscriptionManager.shared
        let original = manager.debugProOverride
        defer { manager.debugProOverride = original }

        for override in SubscriptionManager.DebugProOverride.allCases {
            manager.debugProOverride = override
            #expect(NearbyE85WidgetPromo.isShown(for: manager) == plainForm(manager))
        }
    }

    @Test("Force Pro never shows the Free promo; Off with no authoritative status never counts as an override")
    func overrideSemanticsPreserved() {
        let manager = SubscriptionManager.shared
        let original = manager.debugProOverride
        defer { manager.debugProOverride = original }

        manager.debugProOverride = .forcePro
        #expect(NearbyE85WidgetPromo.isShown(for: manager) == false)

        manager.debugProOverride = .off
        #expect(manager.isDebugProOverrideActive == false)
    }
}
#endif
