//
//  StationsMapMarkerFitTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — the map fit keeps every pin's rendered body inside the usable map area. Each test projects the
//  resulting region back to points with an independent Web-Mercator projection and checks every pin's head, tail
//  and sides against the viewport.
//

import CoreLocation
import MapKit
import Testing
@testable import EightyFiveBlends

struct StationsMapMarkerFitTests {
    private let phoenix = CLLocationCoordinate2D(latitude: 33.4484, longitude: -112.0740)
    // The seven-station Phoenix 25 mi fixture's geometry (synthetic coordinates at the same spread: far N, W, E, S).
    private let sevenStations: [CLLocationCoordinate2D] = [
        .init(latitude: 33.7430, longitude: -112.0050),   // northernmost (the clipped one)
        .init(latitude: 33.6140, longitude: -112.2190),
        .init(latitude: 33.5330, longitude: -112.1730),
        .init(latitude: 33.4540, longitude: -111.9680),
        .init(latitude: 33.4120, longitude: -111.9380),
        .init(latitude: 33.4390, longitude: -111.8120),
        .init(latitude: 33.2760, longitude: -111.7500)    // southernmost / eastern
    ]
    private let classicSize = CGSize(width: 329, height: 200)

    private func viewport(_ size: CGSize, top: CGFloat = 0, bottom: CGFloat = 0, leading: CGFloat = 0, trailing: CGFloat = 40) -> StationsMapViewport {
        StationsMapViewport(size: size, topInset: top, bottomInset: bottom, leadingInset: leading, trailingInset: trailing)
    }

    /// Points from the view's top-left for `coordinate`, given the region the view shows. Independent of the fit code.
    private func project(_ coordinate: CLLocationCoordinate2D, region: MKCoordinateRegion, size: CGSize) -> CGPoint {
        let c = MKMapPoint(region.center)
        let p = MKMapPoint(coordinate)
        // metres per map point at the centre latitude, and region.latitudinalMeters across the view's height
        let metersPerPoint = MKMetersPerMapPointAtLatitude(region.center.latitude)
        let metersPerPixel = (region.span.latitudeDelta == 0 ? 1 : latitudinalMeters(region) / Double(size.height))
        let scale = metersPerPoint / metersPerPixel
        return CGPoint(x: Double(size.width) / 2 + (p.x - c.x) * scale, y: Double(size.height) / 2 + (p.y - c.y) * scale)
    }

    private func latitudinalMeters(_ r: MKCoordinateRegion) -> Double {
        let a = CLLocation(latitude: r.center.latitude - r.span.latitudeDelta / 2, longitude: r.center.longitude)
        let b = CLLocation(latitude: r.center.latitude + r.span.latitudeDelta / 2, longitude: r.center.longitude)
        return a.distance(from: b)
    }

    /// Largest overshoot (points) of any pin's body past the usable area; ≤ 0 means everything fits.
    private func worstOvershoot(_ coords: [CLLocationCoordinate2D], region: MKCoordinateRegion,
                                viewport v: StationsMapViewport, marker: StationsMapMarkerMetrics) -> CGFloat {
        var worst: CGFloat = -.infinity
        for c in coords {
            let pt = project(c, region: region, size: v.size)
            worst = max(worst, v.topInset - (pt.y - marker.head))
            worst = max(worst, (pt.y + marker.tail) - (v.size.height - v.bottomInset))
            worst = max(worst, v.leadingInset - (pt.x - marker.halfWidth))
            worst = max(worst, (pt.x + marker.halfWidth) - (v.size.width - v.trailingInset))
        }
        return worst
    }

    private func fit(_ coords: [CLLocationCoordinate2D], _ v: StationsMapViewport, _ m: StationsMapMarkerMetrics = .classic) -> MKCoordinateRegion {
        StationsMapFit.region(center: phoenix, radiusMiles: 25, stationCoordinates: coords, viewport: v, marker: m)
    }

    // (12-a) The original clipping, then its removal.
    @Test func phoenixSevenStationsWereClippedBeforeAndAreClearAfter() {
        let v = viewport(classicSize)
        let before = StationsMapFit.region(center: phoenix, radiusMiles: 25, stationCoordinates: sevenStations)
        let after = fit(sevenStations, v)
        let overBefore = worstOvershoot(sevenStations, region: before, viewport: v, marker: .classic)
        let overAfter = worstOvershoot(sevenStations, region: after, viewport: v, marker: .classic)
        #expect(overBefore > 1, "expected the coordinate-only fit to clip a pin head (overshoot \(overBefore))")
        #expect(overAfter <= 1.5, "marker-aware fit still clips (overshoot \(overAfter))")
        // zoom cost: the after view is wider than the before view, by a bounded factor
        let ratio = latitudinalMeters(after) / latitudinalMeters(before)
        #expect(ratio > 1 && ratio < 1.6, "zoom-out ratio \(ratio)")
    }

    @Test func fitIsTightNotWasteful() {
        let v = viewport(classicSize)
        let region = fit(sevenStations, v)
        // some pin body touches the usable edge (within 2 pt) on the governing axis
        let slack = -worstOvershoot(sevenStations, region: region, viewport: v, marker: .classic)
        #expect(slack >= -1.5 && slack < 2.5, "slack \(slack)")
    }

    @Test(arguments: [10.0, 25.0, 50.0])
    func phoenixRadiiClearEdges(radius: Double) {
        let all = sevenStations + [CLLocationCoordinate2D(latitude: 33.95, longitude: -112.40), CLLocationCoordinate2D(latitude: 32.95, longitude: -111.45)]
        let inside = StationsMapFit.stationsWithinRadius(all, coordinate: { $0 }, center: phoenix, radiusMiles: radius)
        guard inside.isEmpty == false else { return }
        let v = viewport(classicSize)
        #expect(worstOvershoot(inside, region: fit(inside, v), viewport: v, marker: .classic) <= 1.5)
    }

    @Test(arguments: [
        CGSize(width: 260, height: 200), CGSize(width: 329, height: 200), CGSize(width: 329, height: 380),
        CGSize(width: 620, height: 300), CGSize(width: 900, height: 700), CGSize(width: 300, height: 120)
    ])
    func sizesAndRotation(size: CGSize) {
        for marker in [StationsMapMarkerMetrics.classic, .pro] {
            let v = viewport(size)
            #expect(worstOvershoot(sevenStations, region: fit(sevenStations, v, marker), viewport: v, marker: marker) <= 1.5)
            let rotated = viewport(CGSize(width: size.height, height: size.width))
            #expect(worstOvershoot(sevenStations, region: fit(sevenStations, rotated, marker), viewport: rotated, marker: marker) <= 1.5)
        }
    }

    @Test func proOverlayInsetsAreHonoured() {
        // header 90 pt, bottom card 180 pt, control column 60 pt, leading strip 0
        let v = viewport(CGSize(width: 402, height: 700), top: 90, bottom: 180, leading: 0, trailing: 60)
        #expect(worstOvershoot(sevenStations, region: fit(sevenStations, v, .pro), viewport: v, marker: .pro) <= 1.5)
        let strip = viewport(CGSize(width: 900, height: 700), top: 90, bottom: 0, leading: 380, trailing: 60)
        #expect(worstOvershoot(sevenStations, region: fit(sevenStations, strip, .pro), viewport: strip, marker: .pro) <= 1.5)
    }

    @Test(arguments: ["north", "south", "east", "west"])
    func singleExtremeEachDirection(direction: String) {
        var coords = Array(sevenStations[1...5])
        let extra: CLLocationCoordinate2D = switch direction {
        case "north": .init(latitude: 33.95, longitude: -112.05)
        case "south": .init(latitude: 32.95, longitude: -112.05)
        case "east": .init(latitude: 33.45, longitude: -111.45)
        default: .init(latitude: 33.45, longitude: -112.70)
        }
        coords.append(extra)
        let v = viewport(classicSize)
        #expect(worstOvershoot(coords, region: fit(coords, v), viewport: v, marker: .classic) <= 1.5)
    }

    @Test func singleStationKeepsLocalSpanAndIsFullyVisible() {
        let station = [CLLocationCoordinate2D(latitude: 33.5, longitude: -112.1)]
        let v = viewport(classicSize)
        let region = fit(station, v)
        #expect(worstOvershoot(station, region: region, viewport: v, marker: .classic) <= 1.5)
        let shorter = min(classicSize.width, classicSize.height)
        let metersAcrossShortSide = latitudinalMeters(region) * Double(shorter / classicSize.height)
        #expect(abs(metersAcrossShortSide - StationsMapFit.singleStationFitSpanMeters) < 400)
    }

    @Test func closelySpacedStationsStayInsideAndDoNotZoomBeyondTheFloor() {
        let a = CLLocationCoordinate2D(latitude: 33.5000, longitude: -112.1000)
        let b = CLLocationCoordinate2D(latitude: 33.5004, longitude: -112.1003)
        let v = viewport(classicSize)
        let region = fit([a, b], v)
        #expect(worstOvershoot([a, b], region: region, viewport: v, marker: .classic) <= 1.5)
        let shorter = Double(min(classicSize.width, classicSize.height))
        let metersAcrossShortSide = latitudinalMeters(region) * shorter / Double(classicSize.height)
        #expect(metersAcrossShortSide >= StationsMapFit.minimumFitSpanMeters - 50)
    }

    @Test func largestAccessibilityTextGrowsTheTitleClearance() {
        let normal = StationsMapMarkerMetrics(head: 47, tail: 14, halfWidth: 18)
        let large = StationsMapMarkerMetrics(head: 47, tail: 40, halfWidth: 18)
        let v = viewport(classicSize)
        #expect(worstOvershoot(sevenStations, region: fit(sevenStations, v, large), viewport: v, marker: large) <= 1.5)
        #expect(latitudinalMeters(fit(sevenStations, v, large)) >= latitudinalMeters(fit(sevenStations, v, normal)))
    }

    @Test func selectedPinIsNeverTallerThanTheClearanceUsed() {
        // the selected classic pin (34 + 8 − 1, ×1.06) must fit inside the head clearance
        #expect(StationsMapMarkerMetrics.classic.head >= (34 + 8 - 1) * 1.06)
        #expect(StationsMapMarkerMetrics.pro.head >= 44)
    }

    @Test func unmeasuredViewportKeepsTheCoordinateOnlyFit() {
        let before = StationsMapFit.region(center: phoenix, radiusMiles: 25, stationCoordinates: sevenStations)
        let after = StationsMapFit.region(center: phoenix, radiusMiles: 25, stationCoordinates: sevenStations, viewport: .zero, marker: .classic)
        #expect(before.center.latitude == after.center.latitude && before.span.latitudeDelta == after.span.latitudeDelta)
    }

    @Test func stationsOutsideTheRadiusStillNeverWidenTheFit() {
        let losAngeles = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)
        let inside = StationsMapFit.stationsWithinRadius(sevenStations + [losAngeles], coordinate: { $0 }, center: phoenix, radiusMiles: 25)
        #expect(inside.count == sevenStations.count)
        let v = viewport(classicSize)
        #expect(latitudinalMeters(fit(inside, v)) < 120_000)
    }
}
