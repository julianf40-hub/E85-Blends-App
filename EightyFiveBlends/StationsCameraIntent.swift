import CoreLocation
import MapKit
import SwiftUI

/// 85Blends 2.4.2 — which events may move the Stations map camera, decided from explicit user intent.
///
/// Before this, several background events repositioned the camera: a GPS fix and any saved-station change moved
/// the Classic map, and nothing framed the results of a typed search (iOS issue #156: the Monroe RaceTrac sat
/// outside the 0.08° view centred on ZIP 28110). The rule now:
///
/// - An explicit action (typed search, Find Nearby, Clear, a radius change, My Location) ARMS one fit. It is tied
///   to that search's request id and applies when that same search resolves, unless the driver moved the map after
///   it started. A deliberate action overrides an earlier manual pan; the pan flag is reset when it arms.
/// - A pan or zoom by the driver sets `userMovedSinceFit` and cancels any armed fit (Android A43-11).
/// - Everything else — GPS fixes, saved-station and CloudKit changes, returning to the tab, refreshes, answers of
///   superseded requests — never moves the camera. The one exception is the very first frame of a session
///   (nothing framed yet, nothing armed, no pan): a first GPS fix may centre the map once.
///
/// Pure value type: no MapKit view, no SwiftUI state, no network. The view feeds it events and applies the command.
struct StationsCameraState: Equatable {
    /// Why a fit was armed; used only to pick wording and to keep tests readable.
    enum Reason: Equatable {
        /// First automatic search of the session, eligible only while nothing has framed the map and the driver has not panned.
        case initial
        /// Typed city or ZIP search, Find Nearby, header refresh or Clear.
        case newSearch
        /// A radius change that widened (needs a new search) or narrowed (refits what is already loaded).
        case radiusChange
        /// The explicit My Location control.
        case myLocation
    }

    struct Pending: Equatable {
        /// The search whose resolution applies this fit; nil for an immediate fit that needs no search.
        var requestID: Int?
        var reason: Reason
    }

    enum Event: Equatable {
        /// An explicit action started a search (`requestID` from `StationsLiveSearchState.begin`).
        case explicitSearchStarted(requestID: Int, reason: Reason)
        /// The first automatic search of the session started. Arms only when nothing has framed the map yet.
        case automaticSearchStarted(requestID: Int)
        /// An explicit action that needs no search (narrowing the radius, My Location with a fresh fix, Clear with nothing to load).
        case explicitFitNow(Reason)
        /// The search finished. `isCurrent` is false for a superseded or cancelled request.
        case searchResolved(requestID: Int, isCurrent: Bool)
        /// The search failed or was too incomplete to trust. Same arming rules as a resolution.
        case searchFailed(requestID: Int, isCurrent: Bool)
        /// The driver panned or zoomed.
        case userGesture
        /// A GPS fix arrived.
        case gpsFix
        /// Saved stations changed (favorite toggle, edit, CloudKit import).
        case savedStationsChanged
        /// The Stations tab became visible again.
        case tabReturned
        /// A background refresh finished (cooldown refresh, travel refresh, community prices).
        case backgroundRefreshResolved
    }

    enum Command: Equatable {
        case none
        /// Frame the search area: results in the radius plus the search centre.
        case fit(Reason)
        /// Centre once on the first GPS fix (nothing framed yet).
        case centerOnFirstFix
    }

    private(set) var pending: Pending?
    /// The driver panned or zoomed since the last programmatic frame.
    private(set) var userMovedSinceFit = false
    /// Something (a fit, a first-fix centre, or a saved-station fit) has framed the map this session.
    private(set) var hasFramed = false

    /// True while the very first automatic frame is still allowed: nothing framed, nothing armed, no pan.
    var allowsInitialAutoFrame: Bool { hasFramed == false && userMovedSinceFit == false }

    /// Marks an external one-off frame (e.g. the Classic map's saved-station fit on first appearance) as done.
    mutating func noteFramedExternally() {
        hasFramed = true
        userMovedSinceFit = false
    }

    mutating func handle(_ event: Event) -> Command {
        switch event {
        case let .explicitSearchStarted(requestID, reason):
            pending = Pending(requestID: requestID, reason: reason)
            userMovedSinceFit = false
            return .none

        case let .automaticSearchStarted(requestID):
            guard allowsInitialAutoFrame, pending == nil else { return .none }
            pending = Pending(requestID: requestID, reason: .initial)
            return .none

        case let .explicitFitNow(reason):
            pending = nil
            userMovedSinceFit = false
            hasFramed = true
            return .fit(reason)

        case let .searchResolved(requestID, isCurrent), let .searchFailed(requestID, isCurrent):
            guard isCurrent, let armed = pending, armed.requestID == requestID else { return .none }
            pending = nil
            guard userMovedSinceFit == false else { return .none }
            hasFramed = true
            return .fit(armed.reason)

        case .userGesture:
            userMovedSinceFit = true
            pending = nil
            return .none

        case .gpsFix:
            guard pending == nil, allowsInitialAutoFrame else { return .none }
            hasFramed = true
            return .centerOnFirstFix

        case .savedStationsChanged, .tabReturned, .backgroundRefreshResolved:
            return .none
        }
    }
}

/// The map's usable area: the view size and how much of each edge is covered by controls and cards. Fits keep the
/// pins inside what the driver can actually see (Android: map controls kept outside fitted pins).
struct StationsMapViewport: Equatable {
    var size: CGSize = .zero
    var topInset: CGFloat = 0
    var bottomInset: CGFloat = 0
    var leadingInset: CGFloat = 0
    var trailingInset: CGFloat = 0

    static let zero = StationsMapViewport()

    /// Width of the floating map-control column (48pt buttons + 12pt margin) on the Pro map's trailing edge.
    static let controlColumnWidth: CGFloat = 60

    /// Phase 3C — the viewport left clear by the Pro map's overlays. A bottom surface narrower than the map (the detail
    /// card at its readable width on a wide window, `bottomSurfaceWidth` including its margin) is kept clear either as a
    /// band across the bottom or as a strip down the leading edge, whichever leaves the larger visible area. A
    /// full-width surface (`bottomSurfaceWidth` 0 or at least the map width) is always the bottom band, as before.
    static func overlay(size: CGSize, topInset: CGFloat, hiddenBelow: CGFloat, bottomSurface: CGFloat,
                        bottomSurfaceWidth: CGFloat, trailingInset: CGFloat) -> StationsMapViewport {
        let band = StationsMapViewport(size: size, topInset: topInset, bottomInset: bottomSurface + hiddenBelow,
                                       leadingInset: 0, trailingInset: trailingInset)
        guard bottomSurface > 0, bottomSurfaceWidth > 0, bottomSurfaceWidth < size.width else { return band }
        let strip = StationsMapViewport(size: size, topInset: topInset, bottomInset: hiddenBelow,
                                        leadingInset: bottomSurfaceWidth, trailingInset: trailingInset)
        return strip.visibleArea > band.visibleArea ? strip : band
    }

    var visibleArea: CGFloat {
        max(size.width - leadingInset - trailingInset, 0) * max(size.height - topInset - bottomInset, 0)
    }

    /// Fractions of the view that stay visible, clamped so a bad measurement can never collapse or explode a fit.
    var visibleFractions: (x: Double, y: Double)? {
        guard size.width > 1, size.height > 1 else { return nil }
        let x = Double((size.width - leadingInset - trailingInset) / size.width)
        let y = Double((size.height - topInset - bottomInset) / size.height)
        return (min(max(x, 0.35), 1), min(max(y, 0.35), 1))
    }
}

extension StationsMapFit {
    /// A fit never zooms closer than this half-span around its points (Android: minimum half-span of 1 mile).
    static let minimumFitHalfSpanMiles = 1.0
    /// Extra room around fitted points, as a share of their spread.
    static let fitPaddingShare = 0.35

    /// 85Blends 2.4.2 — the camera region for a resolved search: the in-radius stations PLUS the search centre, so a
    /// searched ZIP or city stays visible next to its results (the Monroe RaceTrac case), never closer than a ~2 mile
    /// view, with the pins kept clear of the map's overlays. With no stations it frames the whole search circle.
    static func searchFitRegion(
        center: CLLocationCoordinate2D,
        radiusMiles: Double,
        stationCoordinates: [CLLocationCoordinate2D],
        viewport: StationsMapViewport = .zero,
        marker: StationsMapMarkerMetrics? = nil
    ) -> MKCoordinateRegion {
        if let marker, stationCoordinates.isEmpty == false,
           let region = markerAwareRegion(
               points: stationCoordinates.map { FitPoint(coordinate: $0, marker: marker) } + [FitPoint(coordinate: center, marker: nil)],
               viewport: viewport) {
            return region
        }
        let base: MKCoordinateRegion
        if stationCoordinates.isEmpty {
            let diameter = radiusMiles * 2 * metersPerMile * emptySearchAreaPaddingFactor
            base = MKCoordinateRegion(center: center, latitudinalMeters: diameter, longitudinalMeters: diameter)
        } else {
            let points = stationCoordinates + [center]
            let minLat = points.map(\.latitude).min() ?? center.latitude
            let maxLat = points.map(\.latitude).max() ?? center.latitude
            let minLon = points.map(\.longitude).min() ?? center.longitude
            let maxLon = points.map(\.longitude).max() ?? center.longitude
            let midLat = (minLat + maxLat) / 2
            let minLatSpan = (minimumFitHalfSpanMiles * 2) / 69.0
            let minLonSpan = (minimumFitHalfSpanMiles * 2) / max(69.0 * cos(midLat * .pi / 180), 1)
            base = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: midLat, longitude: (minLon + maxLon) / 2),
                span: MKCoordinateSpan(
                    latitudeDelta: max((maxLat - minLat) * (1 + fitPaddingShare), minLatSpan),
                    longitudeDelta: max((maxLon - minLon) * (1 + fitPaddingShare), minLonSpan)
                )
            )
        }
        return inset(base, for: viewport)
    }

    /// Grows `region` so it fits inside the visible part of the viewport and shifts its centre so the region's own
    /// centre appears in the middle of that visible part (a tall top panel pushes the pins down, a bottom card up).
    static func inset(_ region: MKCoordinateRegion, for viewport: StationsMapViewport) -> MKCoordinateRegion {
        guard let fractions = viewport.visibleFractions else { return region }
        let latDelta = min(region.span.latitudeDelta / fractions.y, 170)
        let lonDelta = min(region.span.longitudeDelta / fractions.x, 350)
        // Screen y grows downward: a larger top inset moves the visible centre below the view centre, so the view
        // centre sits NORTH of the region centre by that share of the new span. Leading inset mirrors it on x.
        let yShift = Double((viewport.topInset - viewport.bottomInset) / 2 / viewport.size.height)
        let xShift = Double((viewport.leadingInset - viewport.trailingInset) / 2 / viewport.size.width)
        let center = CLLocationCoordinate2D(
            latitude: min(max(region.center.latitude + yShift * latDelta, -89), 89),
            longitude: region.center.longitude - xShift * lonDelta
        )
        return MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lonDelta))
    }
}

/// 85Blends 2.4.2 — the last search-area fit: the viewport it was solved for and the region it set.
struct StationsSearchAreaFitRecord {
    var viewport: StationsMapViewport
    var premium: Bool
    var region: MKCoordinateRegion

    /// Only changes to the space the pins were fitted into count: the map's size, the top overlay (the Pro header)
    /// and the side control column. The bottom card's height changes when a station is selected; that never refits.
    /// A sub-point change is measurement noise.
    func needsRefit(for newViewport: StationsMapViewport) -> Bool {
        guard newViewport.size.width > 1, newViewport.size.height > 1 else { return false }
        func moved(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) >= 1 }
        return moved(viewport.size.width, newViewport.size.width)
            || moved(viewport.size.height, newViewport.size.height)
            || moved(viewport.topInset, newViewport.topInset)
            || moved(viewport.trailingInset, newViewport.trailingInset)
    }

    /// True while the camera still shows the region this fit set, so nothing else (Show All, My Location, a typed
    /// search's own framing, a pan) has moved it since.
    func stillShows(_ current: MKCoordinateRegion?) -> Bool {
        guard let current else { return false }
        let tolerance = 1e-9
        return abs(current.center.latitude - region.center.latitude) < tolerance
            && abs(current.center.longitude - region.center.longitude) < tolerance
            && abs(current.span.latitudeDelta - region.span.latitudeDelta) < tolerance
            && abs(current.span.longitudeDelta - region.span.longitudeDelta) < tolerance
    }
}
