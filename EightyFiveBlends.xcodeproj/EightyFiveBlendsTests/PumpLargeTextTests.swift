//
//  PumpLargeTextTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — the Large Text rows match the standard At the Pump headline.
//

import Testing
@testable import EightyFiveBlends

struct PumpLargeTextTests {
    @Test("Two fuels: E85 then gas, one decimal like the headline")
    func twoFuels() {
        let rows = PumpResultRows.make(e85Gallons: 5.26, gasGallons: 9.74, gasLabel: "91",
                                       isE85Only: false, isNothingToPump: false, hasWarning: false)
        #expect(rows?.rows == [.init(fuel: "E85", gallons: "5.3 gal"), .init(fuel: "91", gallons: "9.7 gal")])
    }

    @Test("Gas only: one row, no empty E85 row")
    func gasOnly() {
        let rows = PumpResultRows.make(e85Gallons: 0, gasGallons: 19.5, gasLabel: "91",
                                       isE85Only: false, isNothingToPump: false, hasWarning: false)
        #expect(rows?.rows == [.init(fuel: "91", gallons: "19.5 gal")])
    }

    @Test("E85 only: one row")
    func e85Only() {
        let rows = PumpResultRows.make(e85Gallons: 12.04, gasGallons: 0, gasLabel: "91",
                                       isE85Only: true, isNothingToPump: false, hasWarning: false)
        #expect(rows?.rows == [.init(fuel: "E85", gallons: "12.0 gal")])
    }

    @Test("No large view while there's a warning (e.g. no tank size) or nothing to pump")
    func noResult() {
        #expect(PumpResultRows.make(e85Gallons: 6.9, gasGallons: 12.6, gasLabel: "91",
                                    isE85Only: false, isNothingToPump: false, hasWarning: true) == nil)
        #expect(PumpResultRows.make(e85Gallons: 0, gasGallons: 0, gasLabel: "91",
                                    isE85Only: false, isNothingToPump: true, hasWarning: false) == nil)
    }
}
