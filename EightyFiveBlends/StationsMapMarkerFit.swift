//
//  StationsMapMarkerFit.swift
//  EightyFiveBlends
//
//  85Blends 2.4.2 — marker-aware camera fit. A pin is drawn ABOVE its coordinate (anchor .bottom), so fitting the
//  coordinates alone clips the northernmost pin's head at the top edge. This solves the zoom and centre from the
//  pins' rendered extents and the map's usable area, in points, with no fixed padding fraction.
//

import CoreGraphics
import CoreLocation
import MapKit
import UIKit

/// How far a marker's rendered body reaches from its anchor coordinate, in points.
struct StationsMapMarkerMetrics: Equatable {
    /// Above the anchor (pin head, badge, shadow).
    var head: CGFloat
    /// Below the anchor (the annotation title the map draws under the pin).
    var tail: CGFloat
    /// Left and right of the anchor.
    var halfWidth: CGFloat

    /// Title line under a pin: one caption line at the current Dynamic Type size.
    static var titleLineHeight: CGFloat {
        ceil(UIFont.preferredFont(forTextStyle: .caption1).lineHeight)
    }

    /// Free-map `StationMapPin`: 34 pt selected circle + 8 pt tail − 1 pt overlap, scaled 1.06 when selected,
    /// plus the part of its 10 pt / y 6 pt shadow that rises above the body (10 − 6).
    static var classic: StationsMapMarkerMetrics {
        let selectedBody = (34 + 8 - 1) * 1.06
        return StationsMapMarkerMetrics(head: ceil(selectedBody + 4), tail: titleLineHeight, halfWidth: ceil(34 * 1.06 / 2))
    }

    /// Pro-map `ProStationMapPin`: a 44 × 44 pt frame sitting on the anchor.
    static var pro: StationsMapMarkerMetrics {
        StationsMapMarkerMetrics(head: 44, tail: titleLineHeight, halfWidth: 22)
    }
}

extension StationsMapFit {
    /// A point the fit must keep in view. `marker` nil = a bare point (a search centre) with no body to clear.
    struct FitPoint {
        var coordinate: CLLocationCoordinate2D
        var marker: StationsMapMarkerMetrics?
    }

    /// Smallest zoom (metres per point) ever used: a fit never closes in tighter than this around its points.
    static let minimumFitSpanMeters = 0.05 * 111_320.0
    /// The single-station view keeps the established ~5-mile local span.
    static let singleStationFitSpanMeters = singleStationSpanDegrees * 111_320.0

    /// One screen axis. `v` grows toward the trailing side. Returns the scale (metres per point) at which every
    /// point's body fits in `available` points, and the view-centre offset in metres from the reference.
    private static func axisFit(v: [Double], lead: [CGFloat], trail: [CGFloat],
                                available: CGFloat, floorScale: Double,
                                viewSize: CGFloat, leadingInset: CGFloat, trailingInset: CGFloat) -> (scale: Double, centre: Double) {
        var scale = floorScale
        for j in v.indices {
            for i in v.indices where v[j] > v[i] {
                let room = max(Double(available - trail[j] - lead[i]), 1)
                scale = max(scale, (v[j] - v[i]) / room)
            }
        }
        let leadEdge = zip(v.indices, v).map { $0.1 / scale - Double(lead[$0.0]) }.min() ?? 0
        let trailEdge = zip(v.indices, v).map { $0.1 / scale + Double(trail[$0.0]) }.max() ?? 0
        let contentCentre = (leadEdge + trailEdge) / 2
        let target = Double(leadingInset + (viewSize - trailingInset)) / 2
        let origin = target - contentCentre
        return (scale, (Double(viewSize) / 2 - origin) * scale)
    }

    /// The region that keeps every point's rendered body inside the viewport's usable area (view size minus the
    /// insets covered by controls and cards), as tight as that allows. nil when the viewport has no measured size:
    /// callers keep their coordinate-only fit then.
    static func markerAwareRegion(points: [FitPoint], viewport: StationsMapViewport) -> MKCoordinateRegion? {
        let size = viewport.size
        guard size.width > 1, size.height > 1, points.isEmpty == false else { return nil }
        let refLat = points.map(\.coordinate.latitude).reduce(0, +) / Double(points.count)
        let refLon = points.map(\.coordinate.longitude).reduce(0, +) / Double(points.count)
        let metersPerDegreeLat = 111_320.0
        let metersPerDegreeLon = max(111_320.0 * cos(refLat * .pi / 180), 1)
        let north = points.map { -($0.coordinate.latitude - refLat) * metersPerDegreeLat }   // grows downward, like y
        let east = points.map { ($0.coordinate.longitude - refLon) * metersPerDegreeLon }
        let heads = points.map { $0.marker?.head ?? 0 }
        let tails = points.map { $0.marker?.tail ?? 0 }
        let halves = points.map { $0.marker?.halfWidth ?? 0 }
        let markerCount = points.filter { $0.marker != nil }.count
        let floorMeters = markerCount == 1 && points.count <= 2 ? singleStationFitSpanMeters : minimumFitSpanMeters
        let floorScale = floorMeters / Double(min(size.width, size.height))

        let vertical = axisFit(v: north, lead: heads, trail: tails,
                               available: size.height - viewport.topInset - viewport.bottomInset,
                               floorScale: floorScale, viewSize: size.height,
                               leadingInset: viewport.topInset, trailingInset: viewport.bottomInset)
        let horizontal = axisFit(v: east, lead: halves, trail: halves,
                                 available: size.width - viewport.leadingInset - viewport.trailingInset,
                                 floorScale: floorScale, viewSize: size.width,
                                 leadingInset: viewport.leadingInset, trailingInset: viewport.trailingInset)
        // Both axes must hold, so the coarser scale governs; re-centre each axis at that scale.
        let scale = max(vertical.scale, horizontal.scale)
        let v2 = axisFit(v: north, lead: heads, trail: tails,
                         available: size.height - viewport.topInset - viewport.bottomInset,
                         floorScale: scale, viewSize: size.height,
                         leadingInset: viewport.topInset, trailingInset: viewport.bottomInset)
        let h2 = axisFit(v: east, lead: halves, trail: halves,
                         available: size.width - viewport.leadingInset - viewport.trailingInset,
                         floorScale: scale, viewSize: size.width,
                         leadingInset: viewport.leadingInset, trailingInset: viewport.trailingInset)
        let centreLat = min(max(refLat - v2.centre / metersPerDegreeLat, -85), 85)
        let centreLon = refLon + h2.centre / metersPerDegreeLon
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: centreLat, longitude: centreLon),
            latitudinalMeters: scale * Double(size.height),
            longitudinalMeters: scale * Double(size.width)
        )
    }
}
