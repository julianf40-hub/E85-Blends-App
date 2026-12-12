import CoreLocation
import MapKit
import Testing
@testable import EightyFiveBlends

/// 85Blends 2.4.2 — the Stations camera moves only for explicit user intent. Pure tests: no MapKit view and no
/// network. View wiring (gesture detection, overlay measurement) still needs the device checks listed in the report.
struct StationsCameraIntentTests {
    private typealias Camera = StationsCameraState

    // MARK: Reducer — explicit searches

    @Test func explicitSearchFitsOnceWhenItsOwnRequestResolves() {
        var camera = Camera()
        let r1 = camera.handle(.explicitSearchStarted(requestID: 1, reason: .newSearch))
        #expect(r1 == .none)
        let r2 = camera.handle(.searchResolved(requestID: 1, isCurrent: true))
        #expect(r2 == .fit(.newSearch))
        // The same answer, or a refresh, never refits.
        let r3 = camera.handle(.searchResolved(requestID: 1, isCurrent: true))
        #expect(r3 == .none)
        let r4 = camera.handle(.backgroundRefreshResolved)
        #expect(r4 == .none)
    }

    @Test func aFailedOrUnconfirmedSearchStillFramesTheSearchedArea() {
        var camera = Camera()
        _ = camera.handle(.explicitSearchStarted(requestID: 4, reason: .newSearch))
        let r5 = camera.handle(.searchFailed(requestID: 4, isCurrent: true))
        #expect(r5 == .fit(.newSearch))
    }

    @Test func aPanAfterTheSearchStartedCancelsItsFit() {
        var camera = Camera()
        _ = camera.handle(.explicitSearchStarted(requestID: 1, reason: .newSearch))
        _ = camera.handle(.userGesture)
        #expect(camera.pending == nil && camera.userMovedSinceFit)
        let r6 = camera.handle(.searchResolved(requestID: 1, isCurrent: true))
        #expect(r6 == .none)
    }

    @Test func aDeliberateSearchOverridesAnEarlierPan() {
        var camera = Camera()
        _ = camera.handle(.userGesture)
        _ = camera.handle(.explicitSearchStarted(requestID: 2, reason: .newSearch))
        #expect(camera.userMovedSinceFit == false)
        let r7 = camera.handle(.searchResolved(requestID: 2, isCurrent: true))
        #expect(r7 == .fit(.newSearch))
        // …but a pan after that keeps its view through the next background refresh.
        _ = camera.handle(.userGesture)
        let r8 = camera.handle(.backgroundRefreshResolved)
        #expect(r8 == .none)
    }

    @Test func aSupersededOrStaleResponseNeverMovesTheCamera() {
        var camera = Camera()
        _ = camera.handle(.explicitSearchStarted(requestID: 1, reason: .newSearch))
        _ = camera.handle(.explicitSearchStarted(requestID: 2, reason: .newSearch))
        // Answer of request 1 arrives late: wrong id, and the live-search state says it is no longer current.
        let r9 = camera.handle(.searchResolved(requestID: 1, isCurrent: true))
        #expect(r9 == .none)
        let r10 = camera.handle(.searchResolved(requestID: 1, isCurrent: false))
        #expect(r10 == .none)
        let r11 = camera.handle(.searchFailed(requestID: 1, isCurrent: false))
        #expect(r11 == .none)
        #expect(camera.pending == .init(requestID: 2, reason: .newSearch), "the newest search's fit is still armed")
        let r12 = camera.handle(.searchResolved(requestID: 2, isCurrent: true))
        #expect(r12 == .fit(.newSearch))
    }

    @Test func radiusChangeAndMyLocationAreExplicit() {
        var camera = Camera()
        _ = camera.handle(.userGesture)
        _ = camera.handle(.explicitSearchStarted(requestID: 5, reason: .radiusChange))
        let r13 = camera.handle(.searchResolved(requestID: 5, isCurrent: true))
        #expect(r13 == .fit(.radiusChange))
        _ = camera.handle(.userGesture)
        // Narrowing needs no search: it fits right away and clears the pan.
        let r14 = camera.handle(.explicitFitNow(.radiusChange))
        #expect(r14 == .fit(.radiusChange))
        #expect(camera.userMovedSinceFit == false)
        _ = camera.handle(.userGesture)
        let r15 = camera.handle(.explicitFitNow(.myLocation))
        #expect(r15 == .fit(.myLocation))
    }

    // MARK: Reducer — background events

    @Test func backgroundEventsNeverMoveAFramedCamera() {
        var camera = Camera()
        _ = camera.handle(.explicitSearchStarted(requestID: 1, reason: .newSearch))
        _ = camera.handle(.searchResolved(requestID: 1, isCurrent: true))
        for event: Camera.Event in [.gpsFix, .savedStationsChanged, .tabReturned, .backgroundRefreshResolved] {
            let r16 = camera.handle(event)
            #expect(r16 == .none, "\(event)")
        }
    }

    @Test func aGPSFixCentresOnlyOnceAndOnlyWhenNothingHasFramedTheMap() {
        var camera = Camera()
        let r17 = camera.handle(.gpsFix)
        #expect(r17 == .centerOnFirstFix)
        let r18 = camera.handle(.gpsFix)
        #expect(r18 == .none, "a second fix never re-centres")

        var panned = Camera()
        _ = panned.handle(.userGesture)
        let r19 = panned.handle(.gpsFix)
        #expect(r19 == .none)

        var armed = Camera()
        _ = armed.handle(.automaticSearchStarted(requestID: 1))
        let r20 = armed.handle(.gpsFix)
        #expect(r20 == .none, "the armed search frames the results instead")
    }

    @Test func automaticSearchesFrameOnlyTheFirstTimeAndNeverAfterAPan() {
        var camera = Camera()
        _ = camera.handle(.automaticSearchStarted(requestID: 1))
        let r21 = camera.handle(.searchResolved(requestID: 1, isCurrent: true))
        #expect(r21 == .fit(.initial))
        _ = camera.handle(.automaticSearchStarted(requestID: 2))
        #expect(camera.pending == nil, "a later automatic search does not arm")

        var panned = Camera()
        _ = panned.handle(.userGesture)
        _ = panned.handle(.automaticSearchStarted(requestID: 1))
        #expect(panned.pending == nil)
    }

    @Test func returningToTheTabAndSavedStationChangesLeaveAnUnframedCameraAlone() {
        var camera = Camera()
        let r22 = camera.handle(.tabReturned)
        #expect(r22 == .none)
        let r23 = camera.handle(.savedStationsChanged)
        #expect(r23 == .none)
    }

    // MARK: Reducer + search state — deterministic overlapping searches

    @Test func typedSearchThenFindNearbyOnlyFramesTheNewestEvenIfTheOlderAnswerLandsLast() {
        var live = StationsLiveSearchState()
        var camera = Camera()
        let typed = live.begin(center: .init(latitude: 35.011, longitude: -80.551), radiusLabel: "25 mi", limit: 50)
        _ = camera.handle(.explicitSearchStarted(requestID: typed.id, reason: .newSearch))
        let nearby = live.begin(center: .init(latitude: 33.4484, longitude: -112.074), radiusLabel: "25 mi", limit: 20)
        _ = camera.handle(.explicitSearchStarted(requestID: nearby.id, reason: .newSearch))

        // The newest answer applies and frames.
        let newestIsCurrent = live.isCurrent(nearby)
        let applied = live.succeed(nearby, stationCount: 3, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 9)
        let newestCommand = camera.handle(.searchResolved(requestID: nearby.id, isCurrent: newestIsCurrent))
        #expect(applied && newestCommand == .fit(.newSearch))

        // The older answer lands last: neither the results state nor the camera accepts it.
        let lateIsCurrent = live.isCurrent(typed)
        let lateApplied = live.succeed(typed, stationCount: 1, coverageComplete: true, cappedByLimit: false, farthestReturnedMiles: 3)
        let lateCommand = camera.handle(.searchResolved(requestID: typed.id, isCurrent: lateIsCurrent))
        #expect(lateIsCurrent == false && lateApplied == false && lateCommand == .none)
        #expect(live.center?.latitude == 33.4484, "the newest search still owns the centre")
    }

    // MARK: Framing

    private func contains(_ region: MKCoordinateRegion, _ point: CLLocationCoordinate2D) -> Bool {
        abs(point.latitude - region.center.latitude) <= region.span.latitudeDelta / 2
            && abs(point.longitude - region.center.longitude) <= region.span.longitudeDelta / 2
    }

    @Test func emptySearchFramesTheWholeRadiusAroundTheCentre() {
        let center = CLLocationCoordinate2D(latitude: 39.25, longitude: -114.89)   // Ely, NV
        let region = StationsMapFit.searchFitRegion(center: center, radiusMiles: 10, stationCoordinates: [])
        #expect(abs(region.center.latitude - center.latitude) < 1e-9)
        #expect(region.span.latitudeDelta > 20.0 / 69.0, "10 mi radius is about 0.29° across")
    }

    @Test func aSingleStationIsFramedTogetherWithTheSearchCentreNeverStreetLevel() {
        let center = CLLocationCoordinate2D(latitude: 33.4484, longitude: -112.074)
        let station = CLLocationCoordinate2D(latitude: 33.4490, longitude: -112.0745)   // a block away
        let region = StationsMapFit.searchFitRegion(center: center, radiusMiles: 25, stationCoordinates: [station])
        #expect(contains(region, center) && contains(region, station))
        #expect(region.span.latitudeDelta >= 2.0 / 69.0 - 1e-9, "never closer than a ~2 mile view")
    }

    @Test func severalStationsAreFramedWithPaddingAndTheCentre() {
        let center = CLLocationCoordinate2D(latitude: 33.4484, longitude: -112.074)
        let stations = [CLLocationCoordinate2D(latitude: 33.30, longitude: -112.20), CLLocationCoordinate2D(latitude: 33.60, longitude: -111.90)]
        let region = StationsMapFit.searchFitRegion(center: center, radiusMiles: 25, stationCoordinates: stations)
        for point in stations + [center] { #expect(contains(region, point)) }
    }

    @Test func insetsKeepPinsClearOfOverlaysAndNeverCollapseOnABadMeasurement() {
        let base = MKCoordinateRegion(center: .init(latitude: 35, longitude: -80),
                                      span: .init(latitudeDelta: 0.1, longitudeDelta: 0.1))
        let viewport = StationsMapViewport(size: CGSize(width: 400, height: 800), topInset: 200, bottomInset: 100,
                                           leadingInset: 0, trailingInset: 60)
        let inset = StationsMapFit.inset(base, for: viewport)
        // Visible fractions: x = 340/400, y = 500/800.
        #expect(abs(inset.span.latitudeDelta - 0.1 / 0.625) < 1e-9)
        #expect(abs(inset.span.longitudeDelta - 0.1 / 0.85) < 1e-9)
        // The tall top panel pushes the visible centre down, so the view centre sits north of the box centre.
        #expect(inset.center.latitude > base.center.latitude)
        // The trailing control column pushes the visible centre left, so the view centre sits east of the box centre.
        #expect(inset.center.longitude > base.center.longitude)
        // Every corner of the original box lands inside the visible rectangle.
        let corners = [(0.05, 0.05), (0.05, -0.05), (-0.05, 0.05), (-0.05, -0.05)]
        for (dLat, dLon) in corners {
            let y = (inset.center.latitude + inset.span.latitudeDelta / 2 - (base.center.latitude + dLat)) / inset.span.latitudeDelta * 800
            let x = ((base.center.longitude + dLon) - (inset.center.longitude - inset.span.longitudeDelta / 2)) / inset.span.longitudeDelta * 400
            #expect(y >= 200 - 1e-6 && y <= 700 + 1e-6, "y \(y)")
            #expect(x >= 0 - 1e-6 && x <= 340 + 1e-6, "x \(x)")
        }
        // Unmeasured or absurd insets leave the region unchanged / bounded.
        let unchanged = StationsMapFit.inset(base, for: .zero)
        #expect(unchanged.center.latitude == base.center.latitude && unchanged.span.latitudeDelta == base.span.latitudeDelta)
        let absurd = StationsMapViewport(size: CGSize(width: 400, height: 800), topInset: 900, bottomInset: 900)
        #expect(StationsMapFit.inset(base, for: absurd).span.latitudeDelta <= 0.1 / 0.35 + 1e-9)
    }

    // MARK: Monroe RaceTrac (iOS issue #156) — local, synthetic data

    /// ZIP 28110 centre and the RaceTrac coordinates used by the Android backend's Monroe test
    /// (backend/verified-e85/tests/monroe.mjs and records/monroe-racetrac.sql). No network, no production data.
    private let zip28110 = CLLocationCoordinate2D(latitude: 35.011, longitude: -80.551)
    private let raceTrac = CLLocationCoordinate2D(latitude: 35.0382259, longitude: -80.6011038)

    @Test func monroeRaceTracWasOutsideTheOldCentredViewAndIsInsideTheNewFit() {
        let oldView = MKCoordinateRegion(center: zip28110, span: .init(latitudeDelta: 0.08, longitudeDelta: 0.08))
        #expect(contains(oldView, raceTrac) == false, "the #156 defect: centring on the ZIP at 0.08° hid the station")
        for radius in [10.0, 25.0] {
            let fit = StationsMapFit.searchFitRegion(center: zip28110, radiusMiles: radius, stationCoordinates: [raceTrac])
            #expect(contains(fit, raceTrac) && contains(fit, zip28110), "\(radius) mi")
            let withOverlays = StationsMapFit.searchFitRegion(
                center: zip28110, radiusMiles: radius, stationCoordinates: [raceTrac],
                viewport: StationsMapViewport(size: CGSize(width: 440, height: 900), topInset: 220, bottomInset: 140,
                                              trailingInset: StationsMapViewport.controlColumnWidth))
            #expect(contains(withOverlays, raceTrac) && contains(withOverlays, zip28110))
        }
    }

    @Test func monroeRaceTracDecodesFromAVerifiedRowInTheSharedResponseShape() throws {
        let cell = try #require(StationCatalogueCells.cell(latitude: zip28110.latitude, longitude: zip28110.longitude))
        let body: [String: Any] = [
            "v": 2, "lat_cell": cell.latCell, "lon_cell": cell.lonCell, "radius_miles": 10,
            "complete": true, "coverage": "complete", "total": 1, "returned_count": 1, "dropped": 0, "cache": "hit",
            "source_fetched_at": "2026-12-11T06:54:00.000Z", "served_at": "2026-12-11T07:00:00.000Z",
            "fuel_stations": [[
                "id": -1, "station_name": "RaceTrac", "street_address": "4060 W Highway 74", "city": "Monroe",
                "state": "NC", "zip": "28110", "latitude": raceTrac.latitude, "longitude": raceTrac.longitude,
            ]],
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        for radius in [10.0, 25.0] {
            let result = try NLRStationService.decode(data, cell: cell, bucket: 10, latitude: zip28110.latitude,
                                                      longitude: zip28110.longitude, radiusMiles: radius, limit: 50)
            #expect(result.stations.count == 1 && result.stations.first?.nlrID == -1)
            let miles = try #require(result.stations.first?.distanceMiles)
            #expect(miles > 2 && miles < 5, "about 3.4 mi from the ZIP centre")
        }
        // The same station on a partial page that dropped other records is still shown (returned_count 3, dropped 2).
        var partial = body
        partial["complete"] = false; partial["coverage"] = "partial"; partial["total"] = 3
        partial["returned_count"] = 3; partial["dropped"] = 2
        let partialResult = try NLRStationService.decode(try JSONSerialization.data(withJSONObject: partial), cell: cell, bucket: 10,
                                                         latitude: zip28110.latitude, longitude: zip28110.longitude,
                                                         radiusMiles: 10, limit: 50)
        #expect(partialResult.stations.map(\.nlrID) == [-1] && partialResult.coverageComplete == false)
    }
}
