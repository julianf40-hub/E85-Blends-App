//
//  StationsMapFitTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — Stations map fit and station count use only stations within the selected
//  radius of the active search center.
//

import CoreLocation
import MapKit
import Testing
@testable import EightyFiveBlends

struct StationsMapFitTests {

    // Downtown Phoenix, the same home point NearbyE85AreaRelevanceTests uses.
    private let phoenix = CLLocationCoordinate2D(latitude: 33.4484, longitude: -112.0740)
    // Downtown Tucson — a typed search ~105 mi from the Phoenix device location.
    private let tucson = CLLocationCoordinate2D(latitude: 32.2226, longitude: -110.9747)

    // Phoenix-area stations from the live 25 mi results seen in the Simulator baseline.
    private let chevronBroadway = CLLocationCoordinate2D(latitude: 33.4075, longitude: -111.9790)   // ~6.2 mi
    private let mobilMcDowell = CLLocationCoordinate2D(latitude: 33.4655, longitude: -112.2026)     // ~7.5 mi
    private let scottsdale = CLLocationCoordinate2D(latitude: 33.6100, longitude: -111.8900)        // ~15.4 mi
    private let goodyear = CLLocationCoordinate2D(latitude: 33.4353, longitude: -112.5000)          // ~24.6 mi, just inside 25
    private let casaGrande = CLLocationCoordinate2D(latitude: 32.8795, longitude: -111.7574)        // ~43.4 mi
    // A previously reported California station (Los Angeles), ~357 mi away.
    private let losAngeles = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)

    private var allStations: [CLLocationCoordinate2D] {
        [chevronBroadway, mobilMcDowell, scottsdale, goodyear, casaGrande, losAngeles]
    }

    private func inRadius(_ center: CLLocationCoordinate2D, _ miles: Double) -> [CLLocationCoordinate2D] {
        StationsMapFit.stationsWithinRadius(allStations, coordinate: { $0 }, center: center, radiusMiles: miles)
    }

    private func milesBetween(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) / StationsMapFit.metersPerMile
    }

    // MARK: - Filtering by radius

    @Test("10, 25 and 50 mi around Phoenix keep only stations inside each radius")
    func phoenixRadii() {
        #expect(inRadius(phoenix, 10).count == 2)
        #expect(inRadius(phoenix, 25).count == 4)
        #expect(inRadius(phoenix, 50).count == 5)
    }

    @Test("A California station never counts toward a Phoenix search, even at 50 mi")
    func californiaStationExcluded() {
        for miles in [10.0, 25, 50] {
            #expect(inRadius(phoenix, miles).contains { $0.latitude == losAngeles.latitude } == false)
        }
    }

    @Test("A search centered away from the device measures from that center, not the driver")
    func typedSearchCenter() {
        // Nothing near Tucson in the fixture set; Phoenix stations must not leak in.
        #expect(inRadius(tucson, 50).isEmpty)
        // Casa Grande is ~64 mi from Tucson, so it stays outside a 50 mi Tucson search.
        #expect(milesBetween(tucson, casaGrande) > 50)
    }

    @Test("Filtering preserves input order")
    func preservesOrder() {
        let result = inRadius(phoenix, 25)
        #expect(result.map(\.latitude) == [chevronBroadway, mobilMcDowell, scottsdale, goodyear].map(\.latitude))
    }

    // MARK: - Fit region

    @Test("Zero stations keeps the whole selected search area visible around the search center")
    func zeroStationsShowsSearchArea() {
        for miles in [10.0, 25, 50] {
            let region = StationsMapFit.region(center: tucson, radiusMiles: miles, stationCoordinates: [])
            #expect(abs(region.center.latitude - tucson.latitude) < 0.0001)
            #expect(abs(region.center.longitude - tucson.longitude) < 0.0001)
            // Latitude span covers at least the full diameter (1° latitude ≈ 69 mi).
            let spanMiles = region.span.latitudeDelta * 69.0
            #expect(spanMiles >= miles * 2)
            #expect(spanMiles <= miles * 2 * 1.3)
        }
    }

    @Test("One station uses a readable local zoom centered on it")
    func oneStationLocalZoom() {
        let region = StationsMapFit.region(center: phoenix, radiusMiles: 25, stationCoordinates: [chevronBroadway])
        #expect(region.center.latitude == chevronBroadway.latitude)
        #expect(region.center.longitude == chevronBroadway.longitude)
        #expect(region.span.latitudeDelta == StationsMapFit.singleStationSpanDegrees)
        #expect(region.span.longitudeDelta == StationsMapFit.singleStationSpanDegrees)
    }

    @Test("Several stations are framed with padding and every one stays inside the region")
    func multipleStationsFramed() {
        let stations = inRadius(phoenix, 25)
        let region = StationsMapFit.region(center: phoenix, radiusMiles: 25, stationCoordinates: stations)
        for station in stations {
            #expect(abs(station.latitude - region.center.latitude) < region.span.latitudeDelta / 2)
            #expect(abs(station.longitude - region.center.longitude) < region.span.longitudeDelta / 2)
        }
        // Framing the Phoenix results must not stretch toward California.
        #expect(region.span.longitudeDelta < 2)
    }

    // MARK: - Count text

    @Test("Count text uses singular and plural correctly")
    func countText() {
        #expect(StationsMapFit.countText(count: 8, radiusMiles: 25) == "8 stations within 25 mi")
        #expect(StationsMapFit.countText(count: 1, radiusMiles: 10) == "1 station within 10 mi")
        #expect(StationsMapFit.countText(count: 0, radiusMiles: 50) == "0 stations within 50 mi")
    }

    @Test("The count and the fit use the same filtered list")
    func countMatchesFit() {
        let stations = inRadius(phoenix, 10)
        let text = StationsMapFit.countText(count: stations.count, radiusMiles: 10)
        #expect(text == "2 stations within 10 mi")
        let region = StationsMapFit.region(center: phoenix, radiusMiles: 10, stationCoordinates: stations)
        for station in stations {
            #expect(abs(station.latitude - region.center.latitude) < region.span.latitudeDelta / 2)
        }
    }

    // MARK: - Widening the radius

    private func inside(_ point: CLLocationCoordinate2D, _ region: MKCoordinateRegion) -> Bool {
        abs(point.latitude - region.center.latitude) <= region.span.latitudeDelta / 2
            && abs(point.longitude - region.center.longitude) <= region.span.longitudeDelta / 2
    }

    @Test("A station between 25 and 50 mi enters the count and fit at 50 and drops out at 25; California stays out of both")
    func wideningAddsTheFartherStation() {
        // Casa Grande (~43.4 mi) is the 25–50 mi station; Los Angeles is the saved California station.
        let at50 = inRadius(phoenix, 50)
        let region50 = StationsMapFit.region(center: phoenix, radiusMiles: 50, stationCoordinates: at50)
        #expect(at50.contains { $0.latitude == casaGrande.latitude })
        #expect(StationsMapFit.countText(count: at50.count, radiusMiles: 50) == "5 stations within 50 mi")
        #expect(inside(casaGrande, region50))
        #expect(inside(losAngeles, region50) == false)

        let at25 = inRadius(phoenix, 25)
        let region25 = StationsMapFit.region(center: phoenix, radiusMiles: 25, stationCoordinates: at25)
        #expect(at25.contains { $0.latitude == casaGrande.latitude } == false)
        #expect(StationsMapFit.countText(count: at25.count, radiusMiles: 25) == "4 stations within 25 mi")
        #expect(inside(casaGrande, region25) == false)
        #expect(inside(losAngeles, region25) == false)
    }

    @Test("Only widening past the searched radius starts a new search; narrowing never does")
    func radiusChangeSearchDecision() {
        let searched25 = StationsMapFit.LiveCoverage(searchedRadiusMiles: 25, coverageComplete: true,
                                                     cappedByLimit: false, farthestReturnedMiles: 24.6)
        #expect(StationsMapFit.needsSearchForRadiusChange(from: 25, to: 50, coverage: searched25))
        #expect(StationsMapFit.needsSearchForRadiusChange(from: 50, to: 100, coverage: searched25))
        #expect(StationsMapFit.needsSearchForRadiusChange(from: 25, to: 10, coverage: searched25) == false)
        // Back out to a radius the last search already covered: no new search.
        #expect(StationsMapFit.needsSearchForRadiusChange(from: 10, to: 25, coverage: searched25) == false)
        #expect(StationsMapFit.needsSearchForRadiusChange(from: 10, to: 25, coverage: nil))
    }

    @Test("The count only claims a total when the loaded list is complete at that radius")
    func countCompleteness() {
        let complete50 = StationsMapFit.LiveCoverage(searchedRadiusMiles: 50, coverageComplete: true,
                                                     cappedByLimit: false, farthestReturnedMiles: 43.4)
        #expect(StationsMapFit.isCountComplete(coverage: complete50, radiusMiles: 50))
        #expect(StationsMapFit.isCountComplete(coverage: complete50, radiusMiles: 25))
        // Wider than the last search (e.g. the widened search failed): not a total.
        #expect(StationsMapFit.isCountComplete(coverage: complete50, radiusMiles: 100) == false)

        // Result cap hit: 20 nearest came back, the farthest at 31 mi.
        let capped = StationsMapFit.LiveCoverage(searchedRadiusMiles: 50, coverageComplete: true,
                                                 cappedByLimit: true, farthestReturnedMiles: 31)
        #expect(StationsMapFit.isCountComplete(coverage: capped, radiusMiles: 50) == false)
        #expect(StationsMapFit.isCountComplete(coverage: capped, radiusMiles: 25), "everything inside 25 mi is closer than the farthest result")

        let partial = StationsMapFit.LiveCoverage(searchedRadiusMiles: 25, coverageComplete: false,
                                                  cappedByLimit: false, farthestReturnedMiles: 20)
        #expect(StationsMapFit.isCountComplete(coverage: partial, radiusMiles: 10) == false)
        #expect(StationsMapFit.isCountComplete(coverage: nil, radiusMiles: 25))

        #expect(StationsMapFit.countText(count: 20, radiusMiles: 50, isComplete: false) == "Showing 20 stations within 50 mi")
        #expect(StationsMapFit.countText(count: 1, radiusMiles: 10, isComplete: false) == "Showing 1 station within 10 mi")
    }

    @Test("The empty state's next radius steps up through the options and stops at the largest")
    func nextRadius() {
        let options = ["10 mi", "25 mi", "50 mi", "100 mi"]
        #expect(StationsMapFit.nextRadius(after: "10 mi", in: options) == "25 mi")
        #expect(StationsMapFit.nextRadius(after: "25 mi", in: options) == "50 mi")
        #expect(StationsMapFit.nextRadius(after: "50 mi", in: options) == "100 mi")
        #expect(StationsMapFit.nextRadius(after: "100 mi", in: options) == nil)
    }
}

// MARK: - Live search state (Retry, stale answers, wording after narrowing)

@MainActor
struct StationsLiveSearchStateTests {
    private let phoenix = CLLocationCoordinate2D(latitude: 33.4484, longitude: -112.0740)
    private let tucson = CLLocationCoordinate2D(latitude: 32.2226, longitude: -110.9747)
    private let freeOptions = ["10 mi", "25 mi", "50 mi", "100 mi"]

    /// Stands in for StationsView: a search "service" stub plus the same apply rule the view uses —
    /// results, count and status change only when the state accepts the answer.
    private final class Harness {
        var state = StationsLiveSearchState()
        var shownStations: [String] = []
        var radiusLabel = "25 mi"

        /// Mirrors fetchLiveStations: begin, await the stub, apply only if still current.
        func search(at center: CLLocationCoordinate2D, limit: Int = 20, radius: String? = nil,
                    answer: @escaping () async throws -> [String]) async {
            let request = state.begin(center: center, radiusLabel: radius ?? radiusLabel, limit: limit)
            do {
                let stations = try await answer()
                guard state.isCurrent(request) else { return }
                shownStations = stations
                state.succeed(request, stationCount: stations.count, coverageComplete: true,
                              cappedByLimit: false, farthestReturnedMiles: stations.isEmpty ? nil : 20)
            } catch {
                guard state.isCurrent(request) else { return }
                state.fail(request)
            }
        }

        var countText: String {
            StationsMapFit.countText(count: shownStations.count, radiusMiles: StationsMapFit.miles(radiusLabel),
                                     isComplete: state.isCountComplete(radiusMiles: StationsMapFit.miles(radiusLabel)))
        }
    }

    private struct StubFailure: Error {}

    @Test("A failed search offers Retry at the same center, radius and limit, and a successful Retry replaces the failure")
    func failedThenRetry() async {
        let harness = Harness()
        harness.radiusLabel = "50 mi"
        await harness.search(at: tucson, limit: 50) { throw StubFailure() }
        #expect(harness.state.outcome == .failed)
        #expect(StationsSearchEmptyState.isShown(outcome: harness.state.outcome, isSearching: false, stationsInSearchArea: 0))

        // Retry repeats exactly the failed request.
        let retry = try! #require(harness.state.lastRequest)
        #expect(retry.latitude == tucson.latitude && retry.longitude == tucson.longitude)
        #expect(retry.radiusLabel == "50 mi")
        #expect(retry.limit == 50)

        await harness.search(at: retry.center, limit: retry.limit, radius: retry.radiusLabel) { ["FastLane Chevron", "Quik Mart #27"] }
        #expect(harness.state.outcome == .found)
        #expect(harness.shownStations == ["FastLane Chevron", "Quik Mart #27"])
        #expect(harness.countText == "2 stations within 50 mi")
        #expect(StationsSearchEmptyState.isShown(outcome: harness.state.outcome, isSearching: false, stationsInSearchArea: 2) == false)
    }

    @Test("An older search that finishes after a newer one never replaces the newer results, count or status")
    func olderAnswerArrivingLateIsIgnored() async {
        let harness = Harness()
        // Older search (Phoenix, slow) starts first; newer search (Tucson, fast) starts while it runs.
        let older = Task { @MainActor in
            await harness.search(at: phoenix) {
                try? await Task.sleep(for: .milliseconds(300))
                return ["Phoenix A", "Phoenix B", "Phoenix C"]
            }
        }
        try? await Task.sleep(for: .milliseconds(20))
        let newer = Task { @MainActor in
            await harness.search(at: tucson) {
                try? await Task.sleep(for: .milliseconds(10))
                return ["Tucson A"]
            }
        }
        await newer.value
        #expect(harness.shownStations == ["Tucson A"])
        #expect(harness.state.outcome == .found)

        await older.value   // the late Phoenix answer arrives now
        #expect(harness.shownStations == ["Tucson A"])
        #expect(harness.countText == "1 station within 25 mi")
        #expect(harness.state.outcome == .found)
        #expect(harness.state.center?.latitude == tucson.latitude)
        #expect(harness.state.isSearching == false)
    }

    @Test("A late failure from an older search can't turn a newer success into Retry")
    func olderFailureArrivingLateIsIgnored() {
        var state = StationsLiveSearchState()
        let older = state.begin(center: phoenix, radiusLabel: "25 mi", limit: 20)
        let newer = state.begin(center: phoenix, radiusLabel: "50 mi", limit: 20)
        let newerApplied = state.succeed(newer, stationCount: 13, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 43)
        let olderFailureApplied = state.fail(older)
        let olderSuccessApplied = state.succeed(older, stationCount: 10, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 24)
        #expect(newerApplied)
        #expect(olderFailureApplied == false)
        #expect(olderSuccessApplied == false)
        #expect(state.outcome == .found)
        #expect(state.coverage?.searchedRadiusMiles == 50)
    }

    @Test("Narrowing after a capped search keeps 'Showing' until every loaded station inside the radius is certain")
    func narrowingAfterCappedSearch() {
        var state = StationsLiveSearchState()
        let request = state.begin(center: phoenix, radiusLabel: "50 mi", limit: 20)
        // 20 nearest came back; the farthest is 31 mi away.
        state.succeed(request, stationCount: 20, coverageComplete: true, cappedByLimit: true, farthestReturnedMiles: 31)
        #expect(StationsMapFit.countText(count: 20, radiusMiles: 50, isComplete: state.isCountComplete(radiusMiles: 50))
                == "Showing 20 stations within 50 mi")
        // Narrow to 25 mi: everything within 25 mi is closer than the farthest result, so it's a total.
        #expect(StationsMapFit.countText(count: 14, radiusMiles: 25, isComplete: state.isCountComplete(radiusMiles: 25))
                == "14 stations within 25 mi")
        // Narrowing never starts a search.
        #expect(state.needsSearchForRadiusChange(from: 50, to: 25) == false)
    }

    @Test("Narrowing after a partial search keeps 'Showing' at every radius, singular for one station")
    func narrowingAfterPartialSearch() {
        var state = StationsLiveSearchState()
        let request = state.begin(center: tucson, radiusLabel: "25 mi", limit: 50)
        state.succeed(request, stationCount: 4, coverageComplete: false, cappedByLimit: false, farthestReturnedMiles: 22)
        #expect(StationsMapFit.countText(count: 4, radiusMiles: 25, isComplete: state.isCountComplete(radiusMiles: 25))
                == "Showing 4 stations within 25 mi")
        #expect(StationsMapFit.countText(count: 1, radiusMiles: 10, isComplete: state.isCountComplete(radiusMiles: 10))
                == "Showing 1 station within 10 mi")
    }

    @Test("A failure after results keeps them on screen but stops calling them a total")
    func failureAfterResults() {
        var state = StationsLiveSearchState()
        let first = state.begin(center: phoenix, radiusLabel: "25 mi", limit: 20)
        state.succeed(first, stationCount: 10, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 24)
        #expect(state.isCountComplete(radiusMiles: 25))
        let refresh = state.begin(center: phoenix, radiusLabel: "25 mi", limit: 20)
        state.fail(refresh)
        #expect(state.isCountComplete(radiusMiles: 25) == false)
        #expect(state.outcome == .failed)
    }

    @Test("Zero results offer the next radius on both maps' options, and nothing at the largest")
    func zeroResultsOfferWidening() {
        var state = StationsLiveSearchState()
        let request = state.begin(center: phoenix, radiusLabel: "50 mi", limit: 20)
        state.succeed(request, stationCount: 0, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: nil)
        #expect(state.outcome == .empty)
        #expect(StationsSearchEmptyState.isShown(outcome: state.outcome, isSearching: false, stationsInSearchArea: 0))
        #expect(StationsMapFit.nextRadius(after: "50 mi", in: freeOptions) == "100 mi")
        #expect(StationsMapFit.nextRadius(after: "100 mi", in: freeOptions) == nil)
        // While a search runs, or once a station is in the area, the empty state steps aside.
        #expect(StationsSearchEmptyState.isShown(outcome: .empty, isSearching: true, stationsInSearchArea: 0) == false)
        #expect(StationsSearchEmptyState.isShown(outcome: .empty, isSearching: false, stationsInSearchArea: 1) == false)
    }

    @Test("A radius change that a running search already covers doesn't start a second search")
    func noDuplicateSearchWhileWiderSearchRuns() {
        var state = StationsLiveSearchState()
        let first = state.begin(center: phoenix, radiusLabel: "25 mi", limit: 20)
        state.succeed(first, stationCount: 10, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 24)
        _ = state.begin(center: phoenix, radiusLabel: "100 mi", limit: 20)  // e.g. Retry at 100 mi
        #expect(state.needsSearchForRadiusChange(from: 25, to: 100) == false)
        #expect(state.needsSearchForRadiusChange(from: 25, to: 50) == false)
    }

    @Test("Reset (Clear) forgets the typed search's center, coverage and status")
    func resetForgetsSearch() {
        var state = StationsLiveSearchState()
        let request = state.begin(center: tucson, radiusLabel: "25 mi", limit: 50)
        state.fail(request)
        state.reset()
        #expect(state.center == nil)
        #expect(state.coverage == nil)
        #expect(state.outcome == .none)
        #expect(state.lastRequest == nil)
    }
}
