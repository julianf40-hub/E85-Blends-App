//
//  StationsMapFitTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — Stations map fit and station count use only stations within the selected
//  radius of the active search center.
//

import CoreLocation
import MapKit
import SwiftData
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


// MARK: - 85Blends 2.4.2 Build 298 — radius-scoped live results and Pro local browsing

/// Build 298: live results, live pins, the Nearby/All lists and the Pro card swipe sequence use the
/// same search area as the station count. Synthetic Phoenix fixtures only; no network, no location.
struct StationsRadiusBrowsingTests {

    private struct Station: Equatable {
        let key: String
        let name: String
        let coordinate: CLLocationCoordinate2D
        /// The stored search distance (nil for a saved-only station, as in the app).
        let distanceMiles: Double?

        static func == (lhs: Station, rhs: Station) -> Bool { lhs.key == rhs.key }
    }

    private let phoenix = CLLocationCoordinate2D(latitude: 33.4484, longitude: -112.0740)
    private let tucson = CLLocationCoordinate2D(latitude: 32.2226, longitude: -110.9747)

    // Seven local Phoenix stations within 25 mi (owner repro shape), one farther Arizona station, and the
    // saved Southern California 76 (~340 mi) the owner reached by swiping in Build 297.
    private var local: [Station] {
        [
            station("chevron", "Chevron Broadway", 33.4075, -111.9790, 6.2),
            station("mobil", "Mobil McDowell", 33.4655, -112.2026, 7.5),
            station("tempe", "Circle K Tempe", 33.4255, -111.9400, nil),
            station("glendale", "QuikTrip Glendale", 33.5387, -112.1860, 8.8),
            station("mesa", "Shell Mesa", 33.4152, -111.8315, 14.2),
            station("scottsdale", "Sinclair Scottsdale", 33.6100, -111.8900, 15.4),
            station("goodyear", "Maverik Goodyear", 33.4353, -112.5000, 24.6),
        ]
    }
    private var casaGrande: Station { station("casagrande", "Pilot Casa Grande", 32.8795, -111.7574, 43.4) }
    private var california76: Station { station("ca76", "76 Crescent Ave", 33.8303, -117.9590, nil) }
    private var all: [Station] { local + [casaGrande, california76] }

    private func station(_ key: String, _ name: String, _ lat: Double, _ lon: Double, _ distance: Double?) -> Station {
        Station(key: key, name: name, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon), distanceMiles: distance)
    }

    private func miles(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) / StationsMapFit.metersPerMile
    }

    /// The Pro browse sequence as ProStationsMapView builds it: the search-area list, ordered from the center.
    private func browse(_ items: [Station], center: CLLocationCoordinate2D?, radius: Double) -> [Station] {
        let area = center.map { StationsMapFit.stationsWithinRadius(items, coordinate: \.coordinate, center: $0, radiusMiles: radius) }
        return StationsMapFit.browseOrder(area ?? items, center: area == nil ? nil : center, coordinate: \.coordinate,
                                          fallbackDistanceMiles: \.distanceMiles, name: \.name, tieKey: \.key)
    }

    private func liveInArea(_ items: [Station], center: CLLocationCoordinate2D?, radius: Double) -> [Station] {
        StationsMapFit.liveStationsInSearchArea(items, coordinate: { $0.coordinate }, center: center, radiusMiles: radius)
    }

    // MARK: A1–A3 browse order

    @Test("A1: Phoenix 25 mi browses the seven local stations nearest-first; the saved California 76 is never in the sequence")
    func phoenixSevenPlusCalifornia() {
        let order = browse(all, center: phoenix, radius: 25)
        #expect(order.count == 7)
        #expect(order.contains(california76) == false)
        #expect(order.contains(casaGrande) == false)
        let distances = order.map { miles(phoenix, $0.coordinate) }
        #expect(distances == distances.sorted())
        // The pager total equals the header's count for the same collection.
        #expect(order.count == StationsMapFit.stationsWithinRadius(all, coordinate: \.coordinate, center: phoenix, radiusMiles: 25).count)
    }

    @Test("A2: A saved-only station (no stored distance) nearest the center is browsed first, not last")
    func savedOnlyNearestFirst() {
        let savedNearest = station("saved-near", "Zeta Saved", 33.4500, -112.0700, nil)   // ~0.3 mi
        let order = browse(local + [savedNearest], center: phoenix, radius: 25)
        #expect(order.first == savedNearest)
    }

    @Test("A3: Equal distances fall back to name, then the stable key, and repeated calls give the same order")
    func tieBreaking() {
        let spot = (33.5000, -112.0000)
        let bravo = station("k2", "Bravo", spot.0, spot.1, 5)
        let alpha = station("k3", "alpha", spot.0, spot.1, 5)
        let alphaTwin = station("k1", "Alpha", spot.0, spot.1, 5)
        let expected = [alphaTwin, alpha, bravo]   // "alpha" == "Alpha" case-insensitively -> key k1 < k3
        for input in [[bravo, alpha, alphaTwin], [alpha, bravo, alphaTwin], [alphaTwin, bravo, alpha]] {
            #expect(browse(input, center: phoenix, radius: 25) == expected)
        }
    }

    // MARK: A4–A5, A11 stepping

    @Test("A4: Inside the sequence stepping wraps around; one station or none stays put")
    func wraparound() {
        #expect(StationsMapFit.browseStepIndex(currentIndex: 6, delta: 1, count: 7) == 0)
        #expect(StationsMapFit.browseStepIndex(currentIndex: 0, delta: -1, count: 7) == 6)
        #expect(StationsMapFit.browseStepIndex(currentIndex: 3, delta: 1, count: 7) == 4)
        #expect(StationsMapFit.browseStepIndex(currentIndex: 0, delta: 1, count: 1) == nil)
        #expect(StationsMapFit.browseStepIndex(currentIndex: 0, delta: 1, count: 0) == nil)
        #expect(StationsMapFit.browseStepIndex(currentIndex: 9, delta: 1, count: 7) == nil)
    }

    @Test("A5/A11: From a distant station Next enters the nearest local station and Previous the last; 1 local enters it; 0 does nothing")
    func enteringFromDistantSelection() {
        #expect(StationsMapFit.browseStepIndex(currentIndex: nil, delta: 1, count: 7) == 0)
        #expect(StationsMapFit.browseStepIndex(currentIndex: nil, delta: -1, count: 7) == 6)
        #expect(StationsMapFit.browseStepIndex(currentIndex: nil, delta: 1, count: 3) == 0)
        #expect(StationsMapFit.browseStepIndex(currentIndex: nil, delta: -1, count: 3) == 2)
        #expect(StationsMapFit.browseStepIndex(currentIndex: nil, delta: 1, count: 1) == 0)
        #expect(StationsMapFit.browseStepIndex(currentIndex: nil, delta: -1, count: 1) == 0)
        #expect(StationsMapFit.browseStepIndex(currentIndex: nil, delta: 1, count: 0) == nil)
        #expect(StationsMapFit.browseStepIndex(currentIndex: nil, delta: -1, count: 0) == nil)
        // Swiping from the California 76 in the Phoenix repro lands on the nearest Phoenix station.
        let order = browse(all, center: phoenix, radius: 25)
        let selectedIndex = order.firstIndex(of: california76)
        #expect(selectedIndex == nil)
        let next = StationsMapFit.browseStepIndex(currentIndex: selectedIndex, delta: 1, count: order.count)
        #expect(next.map { order[$0].key } == "chevron")
    }

    // MARK: A6 no center

    @Test("A6: With no search center every item is browsed in the stored-distance order, missing distances last")
    func noCenter() {
        let order = browse(all, center: nil, radius: 25)
        #expect(order.count == all.count)
        #expect(order.suffix(2).map(\.key) == ["ca76", "tempe"])   // both nil distance: name order "76 Crescent Ave" < "Circle K Tempe"
        #expect(liveInArea(all, center: nil, radius: 10).count == all.count)
    }

    // MARK: A7–A10 radius-scoped live results

    @Test("A7: Live results at 10/25/50/100 mi keep exactly the stations inside each radius; narrowing then widening back restores them")
    func liveResultsPerRadius() {
        for radius in [10.0, 25, 50, 100] {
            let expected = all.filter { miles(phoenix, $0.coordinate) <= radius }
            #expect(liveInArea(all, center: phoenix, radius: radius) == expected)
            #expect(liveInArea(all, center: phoenix, radius: radius).contains(california76) == false)
        }
        #expect(liveInArea(all, center: phoenix, radius: 25).count == 7)
        #expect(liveInArea(all, center: phoenix, radius: 50).contains(casaGrande))
        let wide = liveInArea(all, center: phoenix, radius: 50)
        _ = liveInArea(all, center: phoenix, radius: 10)
        #expect(liveInArea(all, center: phoenix, radius: 50) == wide)   // the loaded input is never changed
    }

    @Test("A8: With a known center, a result without a usable coordinate is not claimed to be inside the radius; with no center it is kept")
    func unknownCoordinate() {
        let unusable = station("nocoord", "No Coordinate", 0, 0, 3.0)
        let items = local + [unusable]
        let coordinate: (Station) -> CLLocationCoordinate2D? = { $0.key == "nocoord" ? nil : $0.coordinate }
        let inArea = StationsMapFit.liveStationsInSearchArea(items, coordinate: coordinate, center: phoenix, radiusMiles: 25)
        #expect(inArea.contains(unusable) == false)
        #expect(inArea.count == 7)
        let noCenter = StationsMapFit.liveStationsInSearchArea(items, coordinate: coordinate, center: nil, radiusMiles: 25)
        #expect(noCenter.contains(unusable))
    }

    @Test("A9: The list filter and the station count agree at every radius near a station's exact distance")
    func boundaryAgreement() {
        let goodyear = local.first { $0.key == "goodyear" }!
        let exact = miles(phoenix, goodyear.coordinate)
        for step in -20...20 {
            let radius = exact + Double(step) * 0.0001
            let listed = liveInArea(all, center: phoenix, radius: radius)
            let counted = StationsMapFit.stationsWithinRadius(all, coordinate: \.coordinate, center: phoenix, radiusMiles: radius)
            #expect(listed == counted)
        }
    }

    @Test("A10: A typed Tucson search filters and orders from Tucson, not from the driver in Phoenix")
    func typedCenter() {
        let tucsonStation = station("tucson", "Tucson E85", 32.2300, -110.9800, 0.6)
        let items = all + [tucsonStation]
        #expect(liveInArea(items, center: tucson, radius: 25) == [tucsonStation])
        #expect(browse(items, center: tucson, radius: 25).map(\.key) == ["tucson"])
        #expect(browse(items, center: tucson, radius: 50).first == tucsonStation)
    }

    // MARK: A12 selection reconciliation

    @Test("A12: A browsed station that leaves the area is dismissed; a distant pick, a station still inside, or an unknown area is kept")
    func reconciliation() {
        let same: (String, String) -> Bool = { $0 == $1 }
        #expect(StationsMapFit.shouldDismissSelection("mesa", previousArea: ["chevron", "mesa"], currentArea: ["chevron"], isSameStation: same))
        #expect(StationsMapFit.shouldDismissSelection("ca76", previousArea: ["chevron", "mesa"], currentArea: ["chevron"], isSameStation: same) == false)
        #expect(StationsMapFit.shouldDismissSelection("chevron", previousArea: ["chevron", "mesa"], currentArea: ["chevron"], isSameStation: same) == false)
        #expect(StationsMapFit.shouldDismissSelection("mesa", previousArea: nil, currentArea: ["chevron"], isSameStation: same) == false)
        #expect(StationsMapFit.shouldDismissSelection("mesa", previousArea: ["mesa"], currentArea: nil, isSameStation: same) == false)
        #expect(StationsMapFit.shouldDismissSelection(String?.none, previousArea: ["mesa"], currentArea: [], isSameStation: same) == false)
        // An identity change (a live station saved from its card) is not "leaving the area".
        let sameStation: (String, String) -> Bool = { candidate, selected in
            candidate == selected || candidate == "merged:" + selected
        }
        #expect(StationsMapFit.shouldDismissSelection("mesa", previousArea: ["mesa"], currentArea: ["merged:mesa"],
                                                       isSameStation: sameStation) == false)
        // Narrowing Phoenix 50 -> 10 with Mesa (~14 mi) open dismisses it; the California pick stays.
        let area50 = liveInArea(all, center: phoenix, radius: 50).map(\.key)
        let area10 = liveInArea(all, center: phoenix, radius: 10).map(\.key)
        #expect(StationsMapFit.shouldDismissSelection("mesa", previousArea: area50, currentArea: area10, isSameStation: same))
        #expect(StationsMapFit.shouldDismissSelection("ca76", previousArea: area50, currentArea: area10, isSameStation: same) == false)
        // Switching the search center from Phoenix to Tucson dismisses a Phoenix station that was being browsed.
        let tucsonArea = liveInArea(all, center: tucson, radius: 25).map(\.key)
        #expect(StationsMapFit.shouldDismissSelection("chevron", previousArea: area10, currentArea: tucsonArea, isSameStation: same))
    }

    // MARK: A13 "Outside search radius" condition

    @Test("A13: Only a selection outside a known search area has no position in the sequence (the label's condition)")
    func outsideLabelCondition() {
        let withCenter = browse(all, center: phoenix, radius: 25)
        #expect(withCenter.firstIndex(of: california76) == nil)          // known area, outside -> label
        #expect(withCenter.firstIndex(where: { $0.key == "mesa" }) != nil) // inside -> "N of M"
        let noCenter = browse(all, center: nil, radius: 25)
        #expect(noCenter.firstIndex(of: california76) != nil)            // no center -> no label, as before
    }

    // MARK: Count semantics (owner clarification 1)

    @Test("Each count describes its own collection: map header and Pro pager (saved + live, deduplicated) vs Nearby (live only)")
    func countSemantics() {
        // Saved stations: one local saved-only station, one saved station that is also a live result (merged), the California 76.
        let savedLocal = station("saved-local", "Saved Local", 33.5000, -112.0500, nil)
        let mergedLive = local[0]                       // Chevron is both saved and a live result
        let saved: [Station] = [savedLocal, mergedLive, california76]
        let live: [Station] = local                      // 7 live results (Chevron included)
        let liveArea = liveInArea(live, center: phoenix, radius: 25)
        // Map items: saved + live, a merged station once (the app's unifiedItems rule).
        let mapItems = saved + liveArea.filter { candidate in saved.contains(candidate) == false }
        let header = StationsMapFit.stationsWithinRadius(mapItems, coordinate: \.coordinate, center: phoenix, radiusMiles: 25).count
        let pager = browse(mapItems, center: phoenix, radius: 25).count
        let nearby = liveArea.count
        let allList = saved.count + liveArea.filter { saved.contains($0) == false }.count
        #expect(header == 8)          // 7 live (Chevron counted once) + the local saved-only station
        #expect(pager == header)      // same collection, same count
        #expect(nearby == 7)          // live results only: the saved-only station is not a Nearby result
        #expect(allList == 9)         // every saved station (California included) + the 6 live-only results
        #expect(Set(saved.map(\.key)).count == 3)   // Saved list unchanged by the radius
    }
}

// MARK: - 85Blends 2.4.2 Build 298 — Pro selection identity

/// Selection identity uses SwiftData identifiers and live keys, never coordinates.
@MainActor
struct PremiumStationSelectionIdentityTests {

    private func savedIDs() throws -> (PersistentIdentifier, PersistentIdentifier, ModelContainer) {
        let container = try ModelContainer(for: Schema([FuelStation.self]),
                                           configurations: [ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
        let context = container.mainContext
        let first = FuelStation(name: "Synthetic One", latitude: 33.45, longitude: -112.07)
        let second = FuelStation(name: "Synthetic Two", latitude: 33.83, longitude: -117.96)
        context.insert(first)
        context.insert(second)
        try context.save()
        return (first.persistentModelID, second.persistentModelID, container)
    }

    @Test("A live station saved from its card, and a saved station gaining or losing its live match, stay the same station")
    func identityTransitions() throws {
        let (one, two, container) = try savedIDs()
        _ = container
        let live = PremiumStationMapSelection.live("key-1")
        let merged = PremiumStationMapSelection.merged(saved: one, liveKey: "key-1")
        let saved = PremiumStationMapSelection.saved(one)
        #expect(live.refersToSameStation(as: merged))
        #expect(saved.refersToSameStation(as: merged))
        #expect(merged.refersToSameStation(as: saved))
        #expect(saved.refersToSameStation(as: saved))
        // Unchanged from Build 297: a merged selection does not follow to a live-only item.
        #expect(merged.refersToSameStation(as: live) == false)
        // Different stations never match.
        #expect(PremiumStationMapSelection.saved(two).refersToSameStation(as: merged) == false)
        #expect(PremiumStationMapSelection.live("key-2").refersToSameStation(as: merged) == false)
        #expect(saved.refersToSameStation(as: .saved(two)) == false)
    }
}
