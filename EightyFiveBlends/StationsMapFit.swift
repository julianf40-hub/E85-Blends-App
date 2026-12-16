import CoreLocation
import MapKit

/// 85Blends 2.4.2 — one shared answer to "which stations does the Stations map fit, and how many
/// are there?" for both the Pro map and the Free embedded map.
///
/// Before 2.4.2 both fit buttons framed every pin on the map, including saved stations anywhere
/// in the driver's history (e.g. a California station seen from a Phoenix search), so the camera
/// could zoom out across several states. The fit now uses only stations within the selected
/// radius of the active search center, and the visible count is computed from that same filtered
/// list so the two can never disagree.
///
/// Pure functions only: no CoreLocation authorization, no network, no stored state.
enum StationsMapFit {
    static let metersPerMile = 1609.344

    /// Span used when exactly one station is in range — the same ~5-mile local view the map
    /// already uses for a single station or a Favorites selection.
    static let singleStationSpanDegrees = 0.08

    /// Extra room around the selected search circle when no station is in range, so the
    /// whole search area stays visible instead of the camera jumping somewhere else.
    static let emptySearchAreaPaddingFactor = 1.1

    /// Elements of `items` whose coordinate is within `radiusMiles` of `center` (inclusive).
    /// Order is preserved.
    static func stationsWithinRadius<Item>(
        _ items: [Item],
        coordinate: (Item) -> CLLocationCoordinate2D,
        center: CLLocationCoordinate2D,
        radiusMiles: Double
    ) -> [Item] {
        let centerLocation = CLLocation(latitude: center.latitude, longitude: center.longitude)
        let radiusMeters = radiusMiles * metersPerMile
        return items.filter { item in
            let point = coordinate(item)
            return CLLocation(latitude: point.latitude, longitude: point.longitude)
                .distance(from: centerLocation) <= radiusMeters
        }
    }

    /// Camera region for the fit button, given the stations already filtered by
    /// `stationsWithinRadius`:
    /// - none: the selected search area around `center`
    /// - one: a readable local view centered on that station
    /// - several: a padded box around them (35% padding, 0.05° floor, as before)
    static func region(
        center: CLLocationCoordinate2D,
        radiusMiles: Double,
        stationCoordinates: [CLLocationCoordinate2D],
        viewport: StationsMapViewport = .zero,
        marker: StationsMapMarkerMetrics? = nil
    ) -> MKCoordinateRegion {
        // Marker-aware fit (see StationsMapMarkerFit.swift) once the map's size is known; otherwise the
        // coordinate-only fit below, exactly as before.
        if let marker, stationCoordinates.isEmpty == false,
           let region = markerAwareRegion(points: stationCoordinates.map { FitPoint(coordinate: $0, marker: marker) },
                                          viewport: viewport) {
            return region
        }
        switch stationCoordinates.count {
        case 0:
            let diameterMeters = radiusMiles * 2 * metersPerMile * emptySearchAreaPaddingFactor
            return MKCoordinateRegion(
                center: center,
                latitudinalMeters: diameterMeters,
                longitudinalMeters: diameterMeters
            )
        case 1:
            return MKCoordinateRegion(
                center: stationCoordinates[0],
                span: MKCoordinateSpan(
                    latitudeDelta: singleStationSpanDegrees,
                    longitudeDelta: singleStationSpanDegrees
                )
            )
        default:
            let latitudes = stationCoordinates.map(\.latitude)
            let longitudes = stationCoordinates.map(\.longitude)
            let minLatitude = latitudes.min() ?? center.latitude
            let maxLatitude = latitudes.max() ?? center.latitude
            let minLongitude = longitudes.min() ?? center.longitude
            let maxLongitude = longitudes.max() ?? center.longitude
            let latitudePadding = max((maxLatitude - minLatitude) * 0.35, 0.05)
            let longitudePadding = max((maxLongitude - minLongitude) * 0.35, 0.05)
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(
                    latitude: (minLatitude + maxLatitude) / 2,
                    longitude: (minLongitude + maxLongitude) / 2
                ),
                span: MKCoordinateSpan(
                    latitudeDelta: (maxLatitude - minLatitude) + latitudePadding,
                    longitudeDelta: (maxLongitude - minLongitude) + longitudePadding
                )
            )
        }
    }

    /// Complete results: "8 stations within 25 mi", "1 station within 10 mi".
    /// Capped or partial results may be missing stations inside the radius, so the wording never
    /// claims a total: "Showing 20 stations within 50 mi", "Showing 1 station within 10 mi".
    static func countText(count: Int, radiusMiles: Double, isComplete: Bool = true) -> String {
        let noun = count == 1 ? "station" : "stations"
        let radius = "\(radiusMiles.formatted(.number.precision(.fractionLength(0...1)))) mi"
        return isComplete
            ? "\(count) \(noun) within \(radius)"
            : "Showing \(count) \(noun) within \(radius)"
    }

    /// What the latest live search actually covered — enough to know whether a count at some
    /// radius is a complete total or only the part that was loaded.
    struct LiveCoverage: Equatable {
        /// Radius the latest successful search asked for.
        var searchedRadiusMiles: Double
        /// The service confirmed complete coverage and this was a fresh answer (no stale fallback).
        var coverageComplete: Bool
        /// The search's result limit cut the in-radius list (only the nearest stations came back).
        var cappedByLimit: Bool
        /// Distance of the farthest station that came back, from the search center.
        var farthestReturnedMiles: Double?
        /// How many live stations the search returned (before saved-only stations are added to a map count).
        var liveCount: Int = 0
        /// Total in-radius stations the service saw, known ONLY for a complete answer the limit cut ("nearest 20 of 31").
        /// nil for a partial or unknown answer: a total is never invented.
        var inRadiusTotal: Int?
    }

    /// Where the loaded station list came from, so the count can say what it really is.
    enum ResultProvenance: Equatable {
        /// Nothing loaded from a search yet: the count covers saved stations only.
        case none
        /// A snapshot restored from the recent-search cache; no live answer has confirmed it.
        case cached
        /// Loaded by a search this session (complete, partial or capped — see `LiveCoverage`).
        case live
    }

    /// What the map's count line should say and how sure it can be.
    struct CountLabel: Equatable {
        enum Kind: Equatable { case complete, partial, capped, cached }
        let kind: Kind
        let text: String
    }

    /// 85Blends 2.4.2 — the one wording rule for the station count. "N stations within X mi" appears only when every
    /// station in the radius is loaded (a complete, uncapped live answer, or saved stations only). Otherwise:
    /// - cached snapshot: "Showing N saved results within X mi"
    /// - complete answer cut by the result limit, total known and the radius matches the search: "Showing the nearest 20 of 31 within 50 mi"
    /// - any other incomplete or capped answer: "Showing N stations within X mi" (no total claimed)
    static func countLabel(shown: Int, radiusMiles: Double, coverage: LiveCoverage?, provenance: ResultProvenance) -> CountLabel {
        let radius = "\(radiusMiles.formatted(.number.precision(.fractionLength(0...1)))) mi"
        if provenance == .cached {
            let noun = shown == 1 ? "saved result" : "saved results"
            return CountLabel(kind: .cached, text: "Showing \(shown) \(noun) within \(radius)")
        }
        if isCountComplete(coverage: coverage, radiusMiles: radiusMiles) {
            return CountLabel(kind: .complete, text: countText(count: shown, radiusMiles: radiusMiles, isComplete: true))
        }
        if let coverage, coverage.coverageComplete, coverage.cappedByLimit,
           let total = coverage.inRadiusTotal, radiusMiles == coverage.searchedRadiusMiles, total > coverage.liveCount {
            return CountLabel(kind: .capped, text: "Showing the nearest \(coverage.liveCount) of \(total) within \(radius)")
        }
        return CountLabel(kind: coverage?.cappedByLimit == true ? .capped : .partial,
                          text: countText(count: shown, radiusMiles: radiusMiles, isComplete: false))
    }

    /// Whether every station within `radiusMiles` of the search center is in the loaded list.
    /// nil coverage (no live search yet) counts as complete: the count then covers saved
    /// stations only, which are all loaded.
    static func isCountComplete(coverage: LiveCoverage?, radiusMiles: Double) -> Bool {
        guard let coverage else { return true }
        guard coverage.coverageComplete else { return false }
        // A wider radius than was searched can hide stations that were never requested.
        guard radiusMiles <= coverage.searchedRadiusMiles else { return false }
        // A capped list holds every station closer than its farthest result, nothing beyond it.
        if coverage.cappedByLimit {
            guard let farthest = coverage.farthestReturnedMiles else { return false }
            return radiusMiles < farthest
        }
        return true
    }

    /// The next larger radius option after `current`, e.g. "25 mi" after "10 mi"; nil at the largest.
    static func nextRadius(after current: String, in options: [String]) -> String? {
        let currentMiles = miles(current)
        return options
            .filter { miles($0) > currentMiles }
            .min { miles($0) < miles($1) }
    }

    /// "25 mi" -> 25. Unparseable labels fall back to 25, matching StationsView's own parsing.
    static func miles(_ radiusLabel: String) -> Double {
        Double(radiusLabel.replacingOccurrences(of: " mi", with: "")) ?? 25
    }

    /// Whether moving from `oldRadius` to `newRadius` needs a new search: only when widening past
    /// what the latest search already covered. Narrowing just filters the loaded list.
    static func needsSearchForRadiusChange(from oldRadius: Double, to newRadius: Double, coverage: LiveCoverage?) -> Bool {
        guard newRadius > oldRadius else { return false }
        guard let coverage else { return true }
        return newRadius > coverage.searchedRadiusMiles
    }
}

/// 85Blends 2.4.2 — the live station search's bookkeeping, shared by the Free and Pro maps and kept
/// free of SwiftUI and networking so it can be tested directly.
///
/// Every search gets a request id from `begin`. Only the newest request may change anything:
/// an older request that finishes late (after a newer search started) is ignored, so it can never
/// replace the newer search's results, count or status. The last request is kept so Retry can
/// repeat it at the same center, radius and result limit.
struct StationsLiveSearchState {
    struct Request: Equatable {
        let id: Int
        let latitude: Double
        let longitude: Double
        let radiusMiles: Double
        let radiusLabel: String
        let limit: Int

        var center: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    }

    private var lastID = 0
    /// The search currently running, if any.
    private(set) var inFlight: Request?
    /// The newest search started (running or finished) — Retry repeats this one.
    private(set) var lastRequest: Request?
    /// What the newest finished search covered; nil before any search or after reset().
    private(set) var coverage: StationsMapFit.LiveCoverage?
    private(set) var outcome: StationsLiveSearchOutcome = .none
    /// What the loaded list is: nothing, a restored cache snapshot, or a live answer.
    private(set) var provenance: StationsMapFit.ResultProvenance = .none

    /// Center of the newest search (the driver, or a typed city/ZIP).
    var center: CLLocationCoordinate2D? { lastRequest?.center }

    var isSearching: Bool { inFlight != nil }

    /// Starts a new search; any earlier request becomes stale.
    mutating func begin(center: CLLocationCoordinate2D, radiusLabel: String, limit: Int) -> Request {
        lastID += 1
        let request = Request(id: lastID, latitude: center.latitude, longitude: center.longitude,
                              radiusMiles: StationsMapFit.miles(radiusLabel), radiusLabel: radiusLabel, limit: limit)
        inFlight = request
        lastRequest = request
        return request
    }

    /// Whether `request` is still the newest search, i.e. allowed to apply its answer.
    func isCurrent(_ request: Request) -> Bool { inFlight?.id == request.id }

    /// Applies a successful answer. Returns false (and changes nothing) for a stale request.
    @discardableResult
    mutating func succeed(_ request: Request, stationCount: Int, coverageComplete: Bool,
                          cappedByLimit: Bool, farthestReturnedMiles: Double?, inRadiusTotal: Int? = nil) -> Bool {
        guard isCurrent(request) else { return false }
        inFlight = nil
        coverage = StationsMapFit.LiveCoverage(searchedRadiusMiles: request.radiusMiles,
                                               coverageComplete: coverageComplete,
                                               cappedByLimit: cappedByLimit,
                                               farthestReturnedMiles: farthestReturnedMiles,
                                               liveCount: stationCount,
                                               // A total is only meaningful for a complete answer the limit cut.
                                               inRadiusTotal: coverageComplete && cappedByLimit ? inRadiusTotal : nil)
        outcome = stationCount == 0 ? .empty : .found
        provenance = .live
        return true
    }

    /// The loaded list came from the recent-search cache, not from a search: counts must not claim a complete total.
    mutating func markLoadedFromCache() {
        guard provenance != .live else { return }
        provenance = .cached
    }

    /// The loaded list was emptied or replaced by something that is not a search answer (e.g. a discarded preview).
    mutating func clearCachedProvenance() {
        if provenance == .cached { provenance = .none }
    }

    /// The view disappeared or the search was abandoned: nothing is in flight any more, but the newest request stays
    /// so Retry can repeat it. Without this a cancelled request would keep blocking "already covered" radius checks.
    mutating func cancelInFlight() {
        inFlight = nil
    }

    /// Records a failure, or an answer too incomplete to trust as "no stations". Earlier results
    /// stay on screen, but are no longer counted as a complete total. Returns false for a stale request.
    @discardableResult
    mutating func fail(_ request: Request) -> Bool {
        guard isCurrent(request) else { return false }
        inFlight = nil
        coverage?.coverageComplete = false
        outcome = .failed
        return true
    }

    /// A search that couldn't start (e.g. no valid location).
    mutating func failWithoutRequest() {
        inFlight = nil
        outcome = .failed
    }

    /// Back to the driver with nothing searched yet (Clear, or a new current-location search).
    mutating func reset() {
        inFlight = nil
        lastRequest = nil
        coverage = nil
        outcome = .none
        provenance = .none
    }

    /// Whether the count at `radiusMiles` is a complete total.
    func isCountComplete(radiusMiles: Double) -> Bool {
        provenance != .cached && StationsMapFit.isCountComplete(coverage: coverage, radiusMiles: radiusMiles)
    }

    /// The count line for `shown` stations at `radiusMiles`; see `StationsMapFit.countLabel`.
    func countLabel(shown: Int, radiusMiles: Double) -> StationsMapFit.CountLabel {
        StationsMapFit.countLabel(shown: shown, radiusMiles: radiusMiles, coverage: coverage, provenance: provenance)
    }

    /// Whether changing the radius needs a new search: widening past what the newest finished
    /// search covered, unless a search already running covers the new radius.
    func needsSearchForRadiusChange(from oldRadius: Double, to newRadius: Double) -> Bool {
        if let inFlight, inFlight.radiusMiles >= newRadius { return false }
        return StationsMapFit.needsSearchForRadiusChange(from: oldRadius, to: newRadius, coverage: coverage)
    }
}

/// 85Blends 2.4.2 — what a radius change does. Never requests location permission, never clears typed text.
enum StationsRadiusChangePlan: Equatable {
    /// Nothing to search: narrowing only filters what is loaded, or no centre is known yet (the chosen radius is
    /// kept and the first search uses it).
    case none
    /// Repeat the newest search at its own centre and limit, now at the new radius.
    case repeatLastSearch
    /// Text typed in the city/ZIP field but never searched: search THAT place at the new radius, not the old centre.
    case searchTypedText
    /// No search has run yet but the driver's location is known: search around the driver at the new radius.
    case searchAroundDriver

    /// `typedTextIsUnsearched`: the field holds text that differs from the last submitted search and no lookup for
    /// it is running. `lookupInFlight`: a typed lookup is already running (it will read the new radius itself).
    static func resolve(state: StationsLiveSearchState, oldRadiusMiles: Double, newRadiusMiles: Double,
                        typedTextIsUnsearched: Bool, lookupInFlight: Bool, hasDriverCenter: Bool) -> StationsRadiusChangePlan {
        if lookupInFlight { return .none }
        if typedTextIsUnsearched { return .searchTypedText }
        if state.lastRequest != nil {
            return state.needsSearchForRadiusChange(from: oldRadiusMiles, to: newRadiusMiles) ? .repeatLastSearch : .none
        }
        // Before the first search: only widening has anything to search for, and only around a known driver centre.
        guard newRadiusMiles > oldRadiusMiles, hasDriverCenter else { return .none }
        return .searchAroundDriver
    }
}

/// 85Blends 2.4.2 — how the latest live station search ended, so an empty map can tell
/// "searched and found nothing" apart from "the search failed".
enum StationsLiveSearchOutcome: Equatable {
    /// No live search has finished yet.
    case none
    case found
    /// A successful, complete search with no stations in the radius.
    case empty
    /// The search failed, or returned an answer too incomplete to trust as "no stations".
    case failed
}
