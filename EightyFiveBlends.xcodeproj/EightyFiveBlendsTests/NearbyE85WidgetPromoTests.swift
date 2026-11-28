//
//  NearbyE85WidgetPromoTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — the More widget card is for confirmed Free users only.
//

import Testing
@testable import EightyFiveBlends

struct NearbyE85WidgetPromoTests {
    @Test("Shown only once access is resolved to Free")
    func visibility() {
        #expect(NearbyE85WidgetPromo.isShown(isEntitlementPending: false, isPro: false))
        #expect(NearbyE85WidgetPromo.isShown(isEntitlementPending: false, isPro: true) == false)
        #expect(NearbyE85WidgetPromo.isShown(isEntitlementPending: true, isPro: false) == false)
        #expect(NearbyE85WidgetPromo.isShown(isEntitlementPending: true, isPro: true) == false)
    }

    @Test("Preview uses the agreed line")
    func tagline() {
        #expect(NearbyE85WidgetPreviewView.tagline == "See nearby E85 stations from your Home Screen")
    }
}
