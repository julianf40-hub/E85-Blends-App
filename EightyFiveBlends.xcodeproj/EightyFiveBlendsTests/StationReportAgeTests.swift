//
//  StationReportAgeTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — price and ethanol each show their own report age.
//

import Foundation
import Testing
@testable import EightyFiveBlends

struct StationReportAgeTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = ISO8601DateFormatter().date(from: "2026-11-27T18:00:00Z")!

    private func daysAgo(_ days: Int) -> Date {
        calendar.date(byAdding: .day, value: -days, to: now)!
    }

    @Test("Saved price age uses the price's own timestamp, with the existing 7/14-day tiers")
    func savedPriceCaption() {
        #expect(StationSavedPriceAgeText.caption(lastUpdated: now, now: now, calendar: calendar) == "Updated today")
        #expect(StationSavedPriceAgeText.caption(lastUpdated: daysAgo(1), now: now, calendar: calendar) == "1 day ago")
        #expect(StationSavedPriceAgeText.caption(lastUpdated: daysAgo(7), now: now, calendar: calendar) == "7 days ago")
        #expect(StationSavedPriceAgeText.caption(lastUpdated: daysAgo(9), now: now, calendar: calendar) == "9 days ago · Check Price")
        #expect(StationSavedPriceAgeText.caption(lastUpdated: daysAgo(18), now: now, calendar: calendar) == "18 days ago · Stale")
    }

    @Test("A price from yesterday and an ethanol reading from 18 days ago keep separate ages")
    func priceAndEthanolAgesAreIndependent() {
        let station = FuelStation(name: "Chevron", lastKnownE85Price: 3.29, lastUpdated: daysAgo(1))
        let ethanolReportedAt = daysAgo(18)
        let priceText = StationSavedPriceAgeText.caption(lastUpdated: station.lastUpdated, now: now, calendar: calendar)
        let ethanolDays = StationDataValidation.daysSince(ethanolReportedAt, asOf: now, calendar: calendar)
        #expect(priceText == "1 day ago")
        #expect(ethanolDays == 18)
        #expect(StationDataValidation.isStale(daysSince: ethanolDays))
    }

    @Test("Editing a station restarts the price age only when the price changes")
    func editRestartsPriceAgeOnlyForNewPrice() {
        #expect(StationSavedPriceAgeText.editRestartsPriceAge(oldPrice: 3.29, newPrice: 3.29) == false)
        #expect(StationSavedPriceAgeText.editRestartsPriceAge(oldPrice: 3.29, newPrice: 3.19))
        #expect(StationSavedPriceAgeText.editRestartsPriceAge(oldPrice: 0, newPrice: 3.19))
        #expect(StationSavedPriceAgeText.editRestartsPriceAge(oldPrice: 0, newPrice: 0) == false)
    }
}
