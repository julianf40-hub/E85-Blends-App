//
//  StationsSearchCooldownTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 Phase 2B — the automatic (tab-open) nearby-search cooldown. A current-location search stamps the
//  cooldown when it starts. Before this fix, leaving Stations cancelled the in-flight search but left that stamp in place,
//  so returning within five minutes skipped the automatic search even though no answer had ever arrived. A cancelled,
//  unanswered attempt is now withdrawn; an answered one (success or failure) keeps throttling exactly as before.
//

import Foundation
import Testing
@testable import EightyFiveBlends

@MainActor
struct StationsSearchCooldownTests {
    private static let cooldown: TimeInterval = 5 * 60
    private static let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private static func makeStore() -> StationsRecentSearchStore {
        StationsRecentSearchStore(persistenceURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("stations-cooldown-test-\(UUID().uuidString).json"))
    }

    @Test func cancelledSearchDoesNotSuppressTheSearchOnReturn() {
        let store = Self.makeStore()
        store.recordCurrentLocationSearchAttempt(at: Self.t0)
        #expect(store.suppressesAutomaticSearch(now: Self.t0.addingTimeInterval(1), cooldown: Self.cooldown))
        // Driver leaves Stations while the request is still in flight.
        store.withdrawUnsettledCurrentLocationSearchAttempt()
        // Returning 30 s later runs the automatic search that never completed.
        #expect(store.suppressesAutomaticSearch(now: Self.t0.addingTimeInterval(30), cooldown: Self.cooldown) == false)
        #expect(store.lastCurrentLocationSearchAt == nil)
    }

    @Test func successfulSearchStillThrottlesAfterLeavingTheTab() {
        let store = Self.makeStore()
        let attempt = store.recordCurrentLocationSearchAttempt(at: Self.t0)
        store.settleCurrentLocationSearchAttempt(attempt)
        store.withdrawUnsettledCurrentLocationSearchAttempt() // leaving after it answered changes nothing
        #expect(store.lastCurrentLocationSearchAt == Self.t0)
        #expect(store.suppressesAutomaticSearch(now: Self.t0.addingTimeInterval(60), cooldown: Self.cooldown))
        #expect(store.suppressesAutomaticSearch(now: Self.t0.addingTimeInterval(Self.cooldown), cooldown: Self.cooldown) == false)
    }

    @Test func failedSearchStillSuppressesAutoRetrySpam() {
        let store = Self.makeStore()
        let attempt = store.recordCurrentLocationSearchAttempt(at: Self.t0)
        store.settleCurrentLocationSearchAttempt(attempt) // the catch branch settles too
        store.withdrawUnsettledCurrentLocationSearchAttempt()
        #expect(store.suppressesAutomaticSearch(now: Self.t0.addingTimeInterval(10), cooldown: Self.cooldown))
    }

    @Test func cancellingARefreshRestoresTheEarlierSuccessfulStamp() {
        let store = Self.makeStore()
        let first = store.recordCurrentLocationSearchAttempt(at: Self.t0)
        store.settleCurrentLocationSearchAttempt(first)
        // A refresh two minutes later is cancelled by leaving the tab.
        store.recordCurrentLocationSearchAttempt(at: Self.t0.addingTimeInterval(120))
        store.withdrawUnsettledCurrentLocationSearchAttempt()
        // The successful search's throttle still applies — no extra request within its window.
        #expect(store.lastCurrentLocationSearchAt == Self.t0)
        #expect(store.suppressesAutomaticSearch(now: Self.t0.addingTimeInterval(200), cooldown: Self.cooldown))
        #expect(store.suppressesAutomaticSearch(now: Self.t0.addingTimeInterval(301), cooldown: Self.cooldown) == false)
    }

    @Test func supersededUnansweredAttemptsAreAllWithdrawn() {
        let store = Self.makeStore()
        store.recordCurrentLocationSearchAttempt(at: Self.t0)
        store.recordCurrentLocationSearchAttempt(at: Self.t0.addingTimeInterval(5)) // replaces the first, which never answers
        store.withdrawUnsettledCurrentLocationSearchAttempt()
        #expect(store.lastCurrentLocationSearchAt == nil)
    }

    @Test func aStaleAttemptCannotSettleTheNewerOne() {
        let store = Self.makeStore()
        let older = store.recordCurrentLocationSearchAttempt(at: Self.t0)
        store.recordCurrentLocationSearchAttempt(at: Self.t0.addingTimeInterval(5))
        store.settleCurrentLocationSearchAttempt(older) // late answer for a superseded request is ignored
        store.withdrawUnsettledCurrentLocationSearchAttempt()
        #expect(store.lastCurrentLocationSearchAt == nil)
    }

    @Test func withdrawingTwiceIsANoOp() {
        let store = Self.makeStore()
        let first = store.recordCurrentLocationSearchAttempt(at: Self.t0)
        store.settleCurrentLocationSearchAttempt(first)
        store.recordCurrentLocationSearchAttempt(at: Self.t0.addingTimeInterval(60))
        store.withdrawUnsettledCurrentLocationSearchAttempt()
        store.withdrawUnsettledCurrentLocationSearchAttempt()
        #expect(store.lastCurrentLocationSearchAt == Self.t0)
    }
}
