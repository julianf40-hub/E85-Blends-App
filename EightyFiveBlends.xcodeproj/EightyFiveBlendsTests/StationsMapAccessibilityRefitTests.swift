//
//  StationsMapAccessibilityRefitTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — at the largest Dynamic Type sizes the Pro header covers most of the map. A search-area fit is
//  re-solved when the space it was computed for changes (header height, map size, control column, first
//  measurement), and never for the bottom card alone. These tests pin that rule and check that a fit solved for a
//  very tall header keeps every pin below it.
//

import CoreLocation
import MapKit
import Testing
@testable import EightyFiveBlends

struct StationsMapAccessibilityRefitTests {
    private let phoenix = CLLocationCoordinate2D(latitude: 33.4484, longitude: -112.0740)
    private let sevenStations: [CLLocationCoordinate2D] = [
        .init(latitude: 33.7430, longitude: -112.0050),
        .init(latitude: 33.6140, longitude: -112.2190),
        .init(latitude: 33.5330, longitude: -112.1730),
        .init(latitude: 33.4540, longitude: -111.9680),
        .init(latitude: 33.4120, longitude: -111.9380),
        .init(latitude: 33.4390, longitude: -111.8120),
        .init(latitude: 33.2760, longitude: -111.7500)
    ]
    private let mapSize = CGSize(width: 402, height: 874)

    private func viewport(top: CGFloat, bottom: CGFloat = 90, size: CGSize? = nil) -> StationsMapViewport {
        StationsMapViewport(size: size ?? mapSize, topInset: top, bottomInset: bottom, leadingInset: 0,
                            trailingInset: StationsMapViewport.controlColumnWidth)
    }

    private func record(_ v: StationsMapViewport) -> StationsSearchAreaFitRecord {
        StationsSearchAreaFitRecord(viewport: v, premium: true, region: MKCoordinateRegion(
            center: phoenix, span: MKCoordinateSpan(latitudeDelta: 0.6, longitudeDelta: 0.5)))
    }

    // MARK: When to refit

    @Test func headerGrowingWithTextSizeRefits() {
        #expect(record(viewport(top: 160)).needsRefit(for: viewport(top: 580)))
    }

    @Test func firstMeasurementAfterAnUnmeasuredFitRefits() {
        #expect(record(.zero).needsRefit(for: viewport(top: 160)))
    }

    @Test func mapSizeOrControlColumnChangeRefits() {
        #expect(record(viewport(top: 160)).needsRefit(for: viewport(top: 160, size: CGSize(width: 440, height: 956))))
        var narrower = viewport(top: 160)
        narrower.trailingInset = 90
        #expect(record(viewport(top: 160)).needsRefit(for: narrower))
    }

    @Test func bottomCardAloneNeverRefits() {
        // Selecting a station raises the bottom card; the camera stays where it is.
        #expect(record(viewport(top: 160, bottom: 90)).needsRefit(for: viewport(top: 160, bottom: 320)) == false)
        var strip = viewport(top: 160, bottom: 0)
        strip.leadingInset = 380
        #expect(record(viewport(top: 160, bottom: 0)).needsRefit(for: strip) == false)
    }

    @Test func subPointNoiseAndUnmeasuredViewportsNeverRefit() {
        #expect(record(viewport(top: 160)).needsRefit(for: viewport(top: 160.4)) == false)
        #expect(record(viewport(top: 160)).needsRefit(for: .zero) == false)
    }

    @Test func onlyTheUnmovedFitRegionCounts() {
        let r = record(viewport(top: 160))
        #expect(r.stillShows(r.region))
        var moved = r.region
        moved.center.latitude += 0.01
        #expect(r.stillShows(moved) == false)
        var zoomed = r.region
        zoomed.span.latitudeDelta *= 1.2
        #expect(r.stillShows(zoomed) == false)
        #expect(r.stillShows(nil) == false)
    }

    // MARK: The refit result

    /// Projects with Web Mercator, independently of the fit's own equirectangular solve.
    private func projectedY(_ coordinate: CLLocationCoordinate2D, region: MKCoordinateRegion, height: CGFloat) -> CGFloat {
        let c = MKMapPoint(region.center)
        let p = MKMapPoint(coordinate)
        let a = CLLocation(latitude: region.center.latitude - region.span.latitudeDelta / 2, longitude: region.center.longitude)
        let b = CLLocation(latitude: region.center.latitude + region.span.latitudeDelta / 2, longitude: region.center.longitude)
        let metersPerPixel = a.distance(from: b) / Double(height)
        let scale = MKMetersPerMapPointAtLatitude(region.center.latitude) / metersPerPixel
        return CGFloat(Double(height) / 2 + (p.y - c.y) * scale)
    }

    @Test(arguments: [CGFloat(160), 420, 580])
    func pinsStayBelowAVeryTallHeader(header: CGFloat) {
        let v = viewport(top: header)
        let region = StationsMapFit.searchFitRegion(center: phoenix, radiusMiles: 25, stationCoordinates: sevenStations,
                                                    viewport: v, marker: .pro)
        let marker = StationsMapMarkerMetrics.pro
        for station in sevenStations {
            let y = projectedY(station, region: region, height: v.size.height)
            #expect(y - marker.head >= header - 1.5, "pin head under the header (y \(y), header \(header))")
            #expect(y + marker.tail <= v.size.height - v.bottomInset + 1.5)
        }
    }

    @Test func aFitSolvedForTheOldHeaderHidesPinsUnderTheNewOne() {
        // The defect the refit removes: the region computed for a 160 pt header, shown under a 580 pt header.
        let stale = StationsMapFit.searchFitRegion(center: phoenix, radiusMiles: 25, stationCoordinates: sevenStations,
                                                   viewport: viewport(top: 160), marker: .pro)
        let hidden = sevenStations.filter {
            projectedY($0, region: stale, height: mapSize.height) - StationsMapMarkerMetrics.pro.head < 580
        }
        #expect(hidden.isEmpty == false)
    }
}
