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
