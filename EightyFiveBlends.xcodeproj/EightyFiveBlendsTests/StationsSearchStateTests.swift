import CoreLocation
import Testing
@testable import EightyFiveBlends

/// 85Blends 2.4.2 — counts that say what the loaded list really is, radius changes, and superseded-search protection.
struct StationsSearchStateTests {
    private let phoenix = CLLocationCoordinate2D(latitude: 33.4484, longitude: -112.074)
    private let monroe = CLLocationCoordinate2D(latitude: 35.011, longitude: -80.551)

    private func liveComplete(_ state: inout StationsLiveSearchState, radius: String = "25 mi", count: Int = 8) -> StationsLiveSearchState.Request {
        let request = state.begin(center: phoenix, radiusLabel: radius, limit: 20)
        state.succeed(request, stationCount: count, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 10)
        return request
    }

    // MARK: Count honesty

    @Test func completeLiveAnswerKeepsTheTotalWording() {
        var state = StationsLiveSearchState()
        _ = liveComplete(&state)
        let label = state.countLabel(shown: 8, radiusMiles: 25)
        #expect(label.kind == .complete && label.text == "8 stations within 25 mi")
        // Narrowing keeps it complete; widening past what was searched does not.
        #expect(state.countLabel(shown: 5, radiusMiles: 10).kind == .complete)
        #expect(state.countLabel(shown: 8, radiusMiles: 50).kind == .partial)
    }

    @Test func savedStationsOnlyBeforeAnySearchStillCountAsComplete() {
        let state = StationsLiveSearchState()
        #expect(state.countLabel(shown: 2, radiusMiles: 25).text == "2 stations within 25 mi")
    }

    @Test func aRestoredCacheSnapshotIsNeverCalledATotal() {
        var state = StationsLiveSearchState()
        state.markLoadedFromCache()
        let label = state.countLabel(shown: 6, radiusMiles: 25)
        #expect(label.kind == .cached && label.text == "Showing 6 saved results within 25 mi")
        #expect(state.countLabel(shown: 1, radiusMiles: 10).text == "Showing 1 saved result within 10 mi")
        #expect(state.isCountComplete(radiusMiles: 25) == false)
        // A live answer replaces it; marking the cache again afterwards must not downgrade a live list.
        _ = liveComplete(&state)
        state.markLoadedFromCache()
        #expect(state.provenance == .live && state.countLabel(shown: 8, radiusMiles: 25).kind == .complete)
    }

    @Test func discardingACachePreviewReturnsToNoProvenance() {
        var state = StationsLiveSearchState()
        state.markLoadedFromCache()
        state.clearCachedProvenance()
        #expect(state.provenance == .none)
        state.markLoadedFromCache()
        state.reset()
        #expect(state.provenance == .none, "a new current-location search starts clean")
    }

    @Test func aPartialAnswerSaysShowingNotTotal() {
        var state = StationsLiveSearchState()
        let request = state.begin(center: phoenix, radiusLabel: "25 mi", limit: 20)
        state.succeed(request, stationCount: 4, coverageComplete: false, cappedByLimit: false, farthestReturnedMiles: 12)
        let label = state.countLabel(shown: 4, radiusMiles: 25)
        #expect(label.kind == .partial && label.text == "Showing 4 stations within 25 mi")
    }

    @Test func aLimitedNearestListDoesNotClaimToBeEveryStationInTheRadius() {
        var state = StationsLiveSearchState()
        let request = state.begin(center: phoenix, radiusLabel: "50 mi", limit: 20)
        // Complete answer, but the 20-station limit cut 31 in-radius stations.
        state.succeed(request, stationCount: 20, coverageComplete: true, cappedByLimit: true, farthestReturnedMiles: 31, inRadiusTotal: 31)
        let label = state.countLabel(shown: 20, radiusMiles: 50)
        #expect(label.kind == .capped && label.text == "Showing the nearest 20 of 31 within 50 mi")
        // A narrower radius inside the farthest returned station is a complete count again.
        #expect(state.countLabel(shown: 12, radiusMiles: 25).kind == .complete)
    }

    @Test func aCappedAnswerThatIsNotCompleteNeverInventsATotal() {
        var state = StationsLiveSearchState()
        let request = state.begin(center: phoenix, radiusLabel: "50 mi", limit: 20)
        state.succeed(request, stationCount: 20, coverageComplete: false, cappedByLimit: true, farthestReturnedMiles: 31, inRadiusTotal: 31)
        #expect(state.coverage?.inRadiusTotal == nil)
        #expect(state.countLabel(shown: 20, radiusMiles: 50).text == "Showing 20 stations within 50 mi")
    }

    @Test func aFailureAfterACompleteAnswerStopsClaimingATotal() {
        var state = StationsLiveSearchState()
        _ = liveComplete(&state)
        let retry = state.begin(center: phoenix, radiusLabel: "25 mi", limit: 20)
        state.fail(retry)
        #expect(state.countLabel(shown: 8, radiusMiles: 25).kind == .partial)
    }

    // MARK: Radius change plan

    private func plan(_ state: StationsLiveSearchState, from old: Double, to new: Double, typedUnsearched: Bool = false,
                      lookup: Bool = false, driver: Bool = false) -> StationsRadiusChangePlan {
        StationsRadiusChangePlan.resolve(state: state, oldRadiusMiles: old, newRadiusMiles: new,
                                         typedTextIsUnsearched: typedUnsearched, lookupInFlight: lookup, hasDriverCenter: driver)
    }

    @Test func wideningBeforeTheFirstSearchSearchesAroundTheDriverWhenKnown() {
        let state = StationsLiveSearchState()
        #expect(plan(state, from: 25, to: 50, driver: true) == .searchAroundDriver)
        #expect(plan(state, from: 25, to: 50, driver: false) == .none, "no centre known: no request, no permission prompt")
        #expect(plan(state, from: 50, to: 25, driver: true) == .none, "narrowing has nothing to fetch")
    }

    @Test func typedButUnsearchedTextIsSearchedAtTheNewRadiusNotTheOldCentre() {
        var state = StationsLiveSearchState()
        _ = liveComplete(&state)
        #expect(plan(state, from: 25, to: 50, typedUnsearched: true, driver: true) == .searchTypedText)
        // Before any search too.
        #expect(plan(StationsLiveSearchState(), from: 25, to: 10, typedUnsearched: true) == .searchTypedText)
    }

    @Test func aLookupAlreadyRunningReadsTheNewRadiusItself() {
        var state = StationsLiveSearchState()
        _ = liveComplete(&state)
        #expect(plan(state, from: 25, to: 50, typedUnsearched: true, lookup: true) == .none)
    }

    @Test func afterASearchWideningRepeatsItAndNarrowingDoesNot() {
        var state = StationsLiveSearchState()
        _ = liveComplete(&state, radius: "25 mi")
        #expect(plan(state, from: 25, to: 50) == .repeatLastSearch)
        #expect(plan(state, from: 25, to: 10) == .none)
    }

    @Test func searchedTextIsKeptAndChangesOnlyTheRadiusAroundItsCentre() {
        var state = StationsLiveSearchState()
        let request = state.begin(center: monroe, radiusLabel: "10 mi", limit: 50)
        state.succeed(request, stationCount: 1, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 3)
        #expect(plan(state, from: 10, to: 25, typedUnsearched: false) == .repeatLastSearch)
        #expect(state.lastRequest?.center.latitude == monroe.latitude, "the repeat uses the typed place's own centre")
    }

    // MARK: Superseded searches (deterministic, no network)

    @Test func anOlderAnswerArrivingAfterANewerSearchChangesNothing() {
        var state = StationsLiveSearchState()
        let older = state.begin(center: monroe, radiusLabel: "25 mi", limit: 50)
        let newer = state.begin(center: phoenix, radiusLabel: "25 mi", limit: 20)
        let r26 = state.succeed(newer, stationCount: 3, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 8)
        #expect(r26 == true)
        let before = state.coverage
        let r27 = state.succeed(older, stationCount: 9, coverageComplete: false, cappedByLimit: true, farthestReturnedMiles: 40)
        #expect(r27 == false)
        let r28 = state.fail(older)
        #expect(r28 == false)
        #expect(state.coverage == before && state.outcome == .found && state.center?.latitude == phoenix.latitude)
    }

    @Test func anOlderAnswerArrivingBeforeTheNewerOneIsAlsoIgnored() {
        var state = StationsLiveSearchState()
        let older = state.begin(center: monroe, radiusLabel: "25 mi", limit: 50)
        let newer = state.begin(center: phoenix, radiusLabel: "25 mi", limit: 20)
        let r29 = state.succeed(older, stationCount: 1, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 2)
        #expect(r29 == false)
        #expect(state.isSearching && state.inFlight?.id == newer.id, "the newer search is still the one running")
        #expect(state.outcome == .none && state.coverage == nil)
        let r30 = state.fail(older)
        #expect(r30 == false && state.outcome == .none)
        let r31 = state.succeed(newer, stationCount: 2, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 4)
        #expect(r31 == true)
    }

    @Test func rapidRadiusChangesOnlyTheLastAnswerApplies() {
        var state = StationsLiveSearchState()
        let r10 = state.begin(center: phoenix, radiusLabel: "10 mi", limit: 20)
        let r25 = state.begin(center: phoenix, radiusLabel: "25 mi", limit: 20)
        let r50 = state.begin(center: phoenix, radiusLabel: "50 mi", limit: 20)
        let r32 = state.succeed(r25, stationCount: 4, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 20)
        #expect(r32 == false)
        let r33 = state.succeed(r50, stationCount: 9, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 45)
        #expect(r33 == true)
        let r34 = state.succeed(r10, stationCount: 1, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 5)
        #expect(r34 == false)
        #expect(state.coverage?.searchedRadiusMiles == 50 && state.coverage?.liveCount == 9)
    }

    @Test func aSearchAlreadyCoveringTheNewRadiusIsNotRepeated() {
        var state = StationsLiveSearchState()
        _ = state.begin(center: phoenix, radiusLabel: "50 mi", limit: 20)
        #expect(state.needsSearchForRadiusChange(from: 25, to: 50) == false, "the running 50 mi search covers it")
        #expect(state.needsSearchForRadiusChange(from: 50, to: 100) == true)
    }

    @Test func aCancelledRequestNoLongerBlocksAWideningSearch() {
        var state = StationsLiveSearchState()
        _ = state.begin(center: phoenix, radiusLabel: "50 mi", limit: 20)
        state.cancelInFlight()                      // the tab disappeared mid-search
        #expect(state.isSearching == false)
        #expect(state.lastRequest != nil, "Retry can still repeat the last request")
        #expect(state.needsSearchForRadiusChange(from: 25, to: 50) == true)
    }

    @Test func clearInvalidatesTheRunningSearchAndKeepsRequestIdsIncreasing() {
        var state = StationsLiveSearchState()
        let before = state.begin(center: monroe, radiusLabel: "25 mi", limit: 50)
        state.reset()
        let r35 = state.succeed(before, stationCount: 1, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 2)
        #expect(r35 == false)
        let after = state.begin(center: phoenix, radiusLabel: "25 mi", limit: 20)
        #expect(after.id > before.id, "ids never repeat, so a late answer can never match a newer request")
    }
}
