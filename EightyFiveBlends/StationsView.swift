//
//  StationsView.swift
//  EightyFiveBlends
//
//  Created by Codex on 4/27/26.
//

import SwiftUI
import SwiftData
import MapKit
import CoreLocation
import UIKit

struct StationsView: View {
    // Neutral continental-US overview — used only when no location or station data exists.
    private static let neutralUSRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 38.5, longitude: -96.0),
        span: MKCoordinateSpan(latitudeDelta: 28.0, longitudeDelta: 50.0)
    )

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \FuelStation.updatedAt, order: .reverse)
    private var stations: [FuelStation]

    @State private var searchText = ""
    @State private var stationListFilter: StationListFilter = .all
    @State private var selectedRadius = "25 mi"
    @State private var sheetStation: FuelStation?
    @State private var priceUpdateContext: StationPriceUpdateContext?
    @State private var stationPendingDeletion: FuelStation?
    @State private var infoMessage: String?
    @State private var mapPosition: MapCameraPosition = .region(StationsView.neutralUSRegion)
    @State private var selectedMapStationID: PersistentIdentifier?
    // Follow-on polish — the premium map's floating Trip Planner button pushes onto this same
    // NavigationStack via .navigationDestination(isPresented:) below, reusing TripPlannerView()
    // exactly as ProFeatureGate already does for the Classic/More entry points (never a second
    // Trip Planner implementation).
    @State private var isTripPlannerPresented = false
    // PR #53 — tracks the premium map's one-time initial nearby framing (user + nearest
    // station, ~10-mile-radius minimum) so it never repeatedly snaps the camera back after
    // the user has panned/zoomed. See applyInitialPremiumNearbyFramingIfNeeded()'s own header.
    @State private var premiumNearbyFramingState: PremiumNearbyFramingState = .pending
    @Environment(StationLocationManager.self) private var locationManager
    @Environment(AutomaticPumpDetectionService.self) private var pumpDetectionService
    @Environment(RecentLiveStationCache.self) private var recentLiveStationCache
    // Stations instant-loading foundation (2.3.2, PR A) — deliberately separate from
    // recentLiveStationCache above; see StationsRecentSearchStore's header for why. Owns the
    // last successful current-location search snapshot AND the shared auto-search cooldown
    // timestamp (formerly the view-local lastNearbySearchDate below), so both survive
    // StationsView being recreated instead of resetting on every appearance.
    @Environment(StationsRecentSearchStore.self) private var stationsSearchStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var locationDeniedAlert = false
    @State private var liveStations: [LiveFuelStation] = []
    @State private var isSearchingLive = false
    @State private var liveSearchError: String?
    // Identifies WHY a location fix is currently being awaited, so one flow (e.g. the map's
    // "locate me" button, which only wants to recenter) can never silently cancel an unrelated
    // flow's genuinely pending search — see the map locate-me button and
    // PendingLiveSearchReason's own doc comment below.
    @State private var pendingLiveSearchReason: PendingLiveSearchReason?
    // Cross-launch cache (2.3.2, PR #54) — true only while `liveStations` reflects an
    // UNVALIDATED cold-launch disk preview (StationsRecentSearchStore.SnapshotOrigin.
    // restoredFromDisk, shown before a real current-location GPS fix has confirmed it still
    // describes "here" — see hydrateFromRecentSearchCacheIfNeeded()/
    // validateProvisionalPersistedPreviewIfNeeded(against:)). Deliberately explicit, transient
    // @State — never persisted, never inferred from liveStations.isEmpty/snapshot age/map
    // position (section 63: "Explicit is safer"). Cleared the instant the preview is
    // validated by a real coordinate, replaced by a fresh network fetch, or invalidated by a
    // location mismatch or an authorization change.
    @State private var isShowingUnvalidatedPersistedStations = false
    @State private var liveSearchTask: Task<Void, Never>?
    @AppStorage(AppPreferenceKey.appExperienceMode) private var appExperienceModeRaw = AppExperienceMode.normal.rawValue
    // PR D — Pro Stations layout preference (Map vs Classic). Deliberately independent of
    // appExperienceMode: this key alone (plus Pro entitlement) decides the Stations
    // presentation now, in both Simple and Normal mode. See ProStationsLayout/AppPreferenceKey
    // in AppPreferences.swift and usesPremiumStationsMapPresentation below.
    @AppStorage(AppPreferenceKey.proStationsLayout) private var proStationsLayoutRaw = ProStationsLayout.map.rawValue
    @State private var priceInput = ""
    @State private var priceValidationMessage: String?
    // Pre-commit fix (validation pass) — inline "could not report to the community, try
    // again" text for the compact post-navigation reporter only (see savePriceUpdate). The
    // full sheet never sets this; it keeps using the existing dismiss-then-alert(infoMessage)
    // path unchanged.
    @State private var remoteReportFailureMessage: String?
    /// 85Blends 2.4.2 (SEC-2) — shown in the Report sheet after "Save on This Device" during a reporting restriction.
    @State private var localSaveNotice: String?
    @State private var isSubmittingCommunityPrice = false
    @State private var ethanolInput = ""
    @State private var ethanolValidationMessage: String?
    @State private var isSubmittingCommunityEthanol = false
    @State private var pendingOutOfRangeEthanolPercentage: Double?
    @State private var communityPriceSummaries: [String: CommunityPriceSummary] = [:]
    @State private var communityPriceSyncMessage: String?
    @State private var communityPriceTask: Task<Void, Never>?
    @State private var communityEthanolSummaries: [String: CommunityEthanolSummary] = [:]
    @State private var communityEthanolSyncMessage: String?
    @State private var communityEthanolTask: Task<Void, Never>?
    // Dedicated presentation state for the post-submission celebration — deliberately separate
    // from `infoMessage` (the generic error/info alert) so a successful community report can
    // never be confused with, or collide with, an unrelated info/error alert. Set only at the
    // exact point a Save & Report submission is confirmed to have succeeded remotely; see
    // `presentCommunityReportSuccess()`/`savePriceUpdate`. Identical for Nearby- and
    // Saved-Station-originated reports — this state carries no station provenance. The pure
    // present/dismiss transitions live in CommunityReportCelebrationLifecycle so they're directly
    // unit-testable; see CommunityReportCelebrationPresentationTests.swift.
    @State private var communityReportCelebration = CommunityReportCelebrationLifecycle()
    // 85Blends 2.4.2 — "Reported $3.29/gal." for the celebration card, from the confirmed report.
    @State private var confirmedCommunityPriceText: String?
    // Tracks the pending 2s auto-dismiss so a manual "Awesome" tap, a new price-update flow, or
    // this view disappearing can all cancel it cleanly with no leaked Task and no double dismiss.
    @State private var communityReportSuccessDismissTask: Task<Void, Never>?

    // Trip-planner / typed-location search
    @State private var locationSearchText = ""
    @State private var locationSearchValidationMessage: String?
    @State private var isGeocodingLocation = false
    @State private var stationSearchSource: StationSearchSource = .currentLocation
    // 85Blends 2.4.2 — the live search's center, radius, limit, coverage and outcome, plus which
    // request is newest (see StationsLiveSearchState). The map-fit buttons and the station count
    // measure the selected radius from its center, so a search in another area keeps its own
    // center; My Location stays the explicit way back to the driver.
    @State private var liveSearch = StationsLiveSearchState()
    // 85Blends 2.4.2 — TabView keeps StationsView mounted, so .onAppear runs again every time the
    // driver returns from another tab. The Classic map's initial fit belongs to the first
    // appearance only; later appearances keep whatever camera the driver left.
    @State private var hasFramedClassicMapThisSession = false
    // 85Blends 2.4.2 — which events may move the camera (see StationsCameraState). Explicit searches arm one fit
    // for their own request id; a pan cancels it; GPS, saved-station, CloudKit and stale-response events never move it.
    @State private var cameraState = StationsCameraState()
    // The Pro map's measured overlay insets, so fits keep pins clear of the header, bottom card and control column.
    @State private var premiumViewport = StationsMapViewport.zero
    /// 85Blends 2.4.2 — the Free map's measured size and control insets, for the marker-aware fit.
    @State private var classicMapViewport = StationsMapViewport.zero
    /// 85Blends 2.4.2 — the last search-area fit: the viewport it was computed for and the region it set. Lets the
    /// same fit be re-applied when the space it was computed for changes underneath it (see
    /// refitSearchAreaIfViewportChanged).
    @State private var lastSearchAreaFit: StationsSearchAreaFitRecord?
    // My Location asked for a fresh fix; recentre once when it arrives (cleared by a pan).
    @State private var awaitingMyLocationFix = false
    // The typed city/ZIP the newest typed search used, so a radius change can tell "typed but not searched yet".
    @State private var lastSubmittedLocationText: String?
    // A new typed-location search (or this view disappearing) cancels a still-in-flight one,
    // preventing a stale geocode result from mutating state after the fact — see
    // searchStationsNearTypedLocation().
    @State private var typedLocationSearchTask: Task<Void, Never>?
    @FocusState private var isTripPlannerFieldFocused: Bool

    private let radiusOptions = ["10 mi", "25 mi", "50 mi", "100 mi"]

    /// Minimum time between automatic (tab-open-triggered) nearby searches — see
    /// shouldPerformAutomaticNearbySearch(). The manual "Find Nearby E85"/header-refresh
    /// buttons and pull-to-refresh never check this cooldown themselves (they always search
    /// immediately); they do update stationsSearchStore.lastCurrentLocationSearchAt like any
    /// other current-location search, which just means a later automatic trigger won't
    /// immediately re-fetch right behind them.
    private static let autoNearbySearchCooldown: TimeInterval = 5 * 60

    private var appVersionString: String? {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    private var appExperienceMode: AppExperienceMode {
        .resolved(from: appExperienceModeRaw)
    }

    private var proStationsLayout: ProStationsLayout {
        .resolved(from: proStationsLayoutRaw)
    }

    // PR D ("Pro Stations Preference + Favorite/Save Unification + Natural Card Paging") —
    // replaces PR B's Simple-Mode-only coupling. The premium map is now a Pro Stations LAYOUT
    // choice, independent of appExperienceMode: a Pro user sees it in BOTH Simple and Normal
    // mode when proStationsLayout == .map, and the existing Classic presentation (which still
    // branches internally on appExperienceMode exactly as before) otherwise. Free users always
    // get Classic regardless of the stored preference, which is left untouched so it returns
    // automatically if Pro is restored. Reads SubscriptionManager.shared.isProUser directly (no
    // second entitlement flag, no @State cache) — SubscriptionManager is @Observable, so a
    // purchase/downgrade or a Preferences change while this view is visible re-evaluates this
    // property and swaps presentation reactively, with no restart and no stale modal.
    // Deliberately does not touch AppExperienceNavigation.visibleTabs — tab sets for both modes
    // are unchanged; only what Stations itself renders differs.
    private var usesPremiumStationsMapPresentation: Bool {
        SubscriptionManager.shared.isProUser && proStationsLayout == .map
    }

    /// PR #50 final pre-merge gate — a premium-PRESENTATION-only "is station discovery
    /// currently in progress" signal. isSearchingLive alone only covers the network-fetch
    /// phase (set inside fetchLiveStations); it stays false for the whole location-wait phase
    /// of a pending automatic/manual nearby search (pendingLiveSearchReason != nil,
    /// requestUserLocation() called, no coordinate yet), so the premium map was previously
    /// telling the user nothing was happening at all during that window. Purely derived — no
    /// new stored state, no change to isSearchingLive's own semantics (the legacy list UI still
    /// reads it exactly as before), no change to pendingLiveSearchReason's lifecycle. PR #48
    /// already guarantees pendingLiveSearchReason clears on success, non-denied failure,
    /// denied/restricted, and view disappearance, so this naturally returns to false in every
    /// case with no separate reset needed.
    private var isPremiumStationsLoading: Bool {
        isSearchingLive || pendingLiveSearchReason != nil
    }

    // MARK: - Unified display model

    /// 85Blends 2.4.2 Build 298 — the live results that belong to the active search area: within
    /// the selected radius of mapFitCenter (the typed city/ZIP or the searched location, else the
    /// driver), using the same distance test as the station count (StationsMapFit). Build 297 kept
    /// listing, pinning and (Pro) swiping through the results of an earlier, wider search after the
    /// radius was narrowed, while the count above them already used the new radius.
    ///
    /// Derived on read only: `liveStations` itself is never changed, so the caches, search coverage,
    /// capped-result wording, community price previews and radius-change planning keep using the
    /// full loaded answer, and narrowing then widening back within the searched radius restores
    /// the same results with no network request. A result without a usable coordinate can't be
    /// verified as inside the radius and is left out while a center is known. With no center
    /// known, every result is kept, as before.
    private var liveStationsInSearchArea: [LiveFuelStation] {
        StationsMapFit.liveStationsInSearchArea(
            liveStations,
            coordinate: { station in
                isValidCoordinate(latitude: station.latitude, longitude: station.longitude)
                    ? CLLocationCoordinate2D(latitude: station.latitude, longitude: station.longitude) : nil
            },
            center: mapFitCenter,
            radiusMiles: selectedRadiusMiles
        )
    }

    private var unifiedItems: [StationDisplayItem] {
        var items: [StationDisplayItem] = []
        var mergedNearbyIDs = Set<UUID>()
        // 85Blends 2.4.2 Build 298 — search-area results only (computed once here); a saved station
        // whose live match is outside the radius stays listed as a saved station.
        let liveStations = liveStationsInSearchArea

        for saved in stations {
            if let nearby = liveStations.first(where: { matchesSavedStation(saved, liveStation: $0) }) {
                mergedNearbyIDs.insert(nearby.id)
                items.append(StationDisplayItem(saved: saved, nearby: nearby))
            } else {
                items.append(StationDisplayItem(saved: saved))
            }
        }

        for nearby in liveStations where !mergedNearbyIDs.contains(nearby.id) {
            items.append(StationDisplayItem(nearby: nearby))
        }

        return items
    }

    private var filteredUnifiedItems: [StationDisplayItem] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var items = unifiedItems

        switch stationListFilter {
        case .all:
            break
        case .saved:
            items = items.filter { $0.isSaved }
        case .nearby:
            items = items.filter { $0.isNearby }
        }

        if trimmed.isEmpty == false {
            let needle = trimmed.lowercased()
            items = items.filter { item in
                item.displayName.lowercased().contains(needle) ||
                item.displayAddress.lowercased().contains(needle) ||
                item.displayCity.lowercased().contains(needle) ||
                item.displayState.lowercased().contains(needle)
            }
        }

        switch stationListFilter {
        case .nearby:
            items.sort { ($0.distanceMiles ?? .infinity) < ($1.distanceMiles ?? .infinity) }
        case .all:
            items.sort { lhs, rhs in
                if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite }
                if lhs.isSaved != rhs.isSaved { return lhs.isSaved }
                if lhs.isSaved, rhs.isSaved,
                   let ls = lhs.savedStation, let rs = rhs.savedStation {
                    if ls.isFavorite != rs.isFavorite { return ls.isFavorite }
                    return ls.updatedAt > rs.updatedAt
                }
                return (lhs.distanceMiles ?? .infinity) < (rhs.distanceMiles ?? .infinity)
            }
        case .saved:
            items.sort { lhs, rhs in
                if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite }
                if let ls = lhs.savedStation, let rs = rhs.savedStation {
                    return ls.updatedAt > rs.updatedAt
                }
                return false
            }
        }

        return items
    }

    private var mappableStations: [SavedStationMapItem] {
        stations.compactMap { station in
            guard let latitude = station.latitude, let longitude = station.longitude else {
                return nil
            }

            return SavedStationMapItem(
                id: station.persistentModelID,
                name: station.name,
                coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                lastKnownE85Price: station.lastKnownE85Price,
                lastUpdated: station.lastUpdated
            )
        }
    }

    private var selectedMapStation: SavedStationMapItem? {
        guard let selectedMapStationID else { return nil }
        return mappableStations.first(where: { $0.id == selectedMapStationID })
    }

    private let stationCoordinateTolerance = 0.0005

    /// 85Blends 2.4.2 Build 298 — Classic live pins follow the search area too (saved pins don't).
    private var liveMapStations: [LiveFuelStation] {
        liveStationsInSearchArea.filter { isValidCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
    }

    /// 85Blends 2.4.2 Build 298 — Build 297's "any live pin loaded" test (every valid result, whatever the
    /// radius), kept for the Show All button and the map's "Enable location" hint so their behavior is unchanged.
    private var hasAnyLoadedLiveMapStation: Bool {
        liveStations.contains { isValidCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
    }

    // MARK: - Pro premium map presentation
    //
    // Everything below is presentation-layer plumbing for ProStationsMapView. It owns NO
    // business logic of its own — every derivation reads unifiedItems/stations/liveStations
    // (the SAME shared state the existing list/old map already read) and every action resolves
    // back to the SAME existing functions (saveLiveStation, toggleFavorite, beginPriceUpdate,
    // directionsMessage) used elsewhere in this file. This is deliberate: StationsView remains
    // the sole data owner/orchestrator; the premium view never calls NREL/Supabase/SwiftData
    // itself. The existing embedded 200pt map (mapSection), its StationMapPin/LiveStationMapPin,
    // and selectedMapStationID (PersistentIdentifier?) are completely untouched by any of this.

    /// Stable selection identity for the premium map, resolved the same way for every
    /// StationDisplayItem.Content case — factored into one function so premiumStationMapItems
    /// and resolveStationDisplayItem(for:) can never disagree about how a given item maps to a
    /// PremiumStationMapSelection.
    private func premiumSelection(for item: StationDisplayItem) -> PremiumStationMapSelection {
        switch item.content {
        case .savedOnly(let saved):
            return .saved(saved.persistentModelID)
        case .nearbyOnly(let nearby):
            return .live(canonicalLiveStationKey(for: nearby))
        case .merged(let saved, let nearby):
            return .merged(saved: saved.persistentModelID, liveKey: canonicalLiveStationKey(for: nearby))
        }
    }

    /// Durable identity for a live station that survives a background NREL refresh — deliberately
    /// NOT LiveFuelStation.id (a fresh UUID generated on every decode; see that type's own
    /// header). Delegates to the same canonical key NREL-vs-saved matching and community-price
    /// keying already use, so "the same physical station" means one consistent thing everywhere
    /// in this file. CommunityStationKey.canonicalKey can only return nil when name, address,
    /// city, state, zip, AND coordinate are ALL blank — practically unreachable for a real NREL
    /// result (name is always populated) — but per PR B's requirement to never silently fall back
    /// to UUID()/array position/hashValue, a smallest-deterministic fallback is implemented
    /// locally below (normalizedText + coordinate rounding reimplemented here since
    /// CommunityStationKey's own rounding helpers are file-private to CommunityPriceEligibility.swift).
    private func canonicalLiveStationKey(for station: LiveFuelStation) -> String {
        let coordinate = isValidCoordinate(latitude: station.latitude, longitude: station.longitude)
            ? (station.latitude, station.longitude)
            : nil
        if let key = CommunityStationKey.canonicalKey(
            name: station.name,
            streetAddress: station.address,
            city: station.city,
            state: station.state,
            zip: station.zip,
            latitude: coordinate?.0,
            longitude: coordinate?.1
        ) {
            return key
        }
        let roundedLatitude = coordinate.map { ($0.0 * 1000).rounded() } ?? 0
        let roundedLongitude = coordinate.map { ($0.1 * 1000).rounded() } ?? 0
        return "fallback|\(CommunityStationKey.normalizedText(station.name))|\(roundedLatitude),\(roundedLongitude)"
    }

    /// Coordinate priority for a merged item — prefers the live coordinate (the current API
    /// search result) when valid, falling back to the saved coordinate. Never fabricates a
    /// coordinate; an item with neither simply cannot appear as a premium map annotation (it
    /// still exists for saved/list purposes elsewhere, just not on this map).
    private func premiumMapCoordinate(for item: StationDisplayItem) -> CLLocationCoordinate2D? {
        func validSaved(_ saved: FuelStation) -> CLLocationCoordinate2D? {
            guard let latitude = saved.latitude, let longitude = saved.longitude,
                  isValidCoordinate(latitude: latitude, longitude: longitude) else { return nil }
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
        func validLive(_ live: LiveFuelStation) -> CLLocationCoordinate2D? {
            guard isValidCoordinate(latitude: live.latitude, longitude: live.longitude) else { return nil }
            return CLLocationCoordinate2D(latitude: live.latitude, longitude: live.longitude)
        }
        switch item.content {
        case .savedOnly(let saved):
            return validSaved(saved)
        case .nearbyOnly(let nearby):
            return validLive(nearby)
        case .merged(let saved, let nearby):
            return validLive(nearby) ?? validSaved(saved)
        }
    }

    /// PR #53 — the premium map's one-time initial nearby framing: user location + nearest
    /// available premium station, at least the minimumLocalRadiusMiles floor, expanding
    /// farther only if the nearest station requires it. `.pending` means no framing has
    /// happened yet this "current-location session"; `.framedWithoutStation` means the
    /// framing already ran with no station available (the ~10-mile user-only fallback) and
    /// may still upgrade exactly once if a station later arrives; `.framedWithStation` means
    /// a real station was already included and this feature never touches the camera again —
    /// user pan/zoom, Recenter, Show All, swipe-follow, and Favorites selection all remain
    /// completely unaffected and untouched by this state.
    private enum PremiumNearbyFramingState: Equatable {
        case pending
        case framedWithoutStation
        case framedWithStation
    }

    /// Minimum useful local viewport for the initial premium-map framing — a floor, never a
    /// ceiling (section 10: "Do NOT enforce a maximum 10-mile view that cuts off the
    /// station"). Not survey-grade; just a stable ~10-mile-radius visual minimum, per the
    /// task's own explicit permission to use MapKit/CoreLocation geometry rather than a
    /// hand-rolled degrees-per-mile constant for correctness across latitudes.
    private static let initialFramingMinimumRadiusMiles = 10.0
    private static let metersPerMile = 1609.34

    /// PR #53 — called from every place a fresh coordinate or a fresh nearby-fetch result
    /// could newly satisfy this one-time framing (StationsView.onAppear,
    /// .onChange(of: locationManager.latestCoordinate), performAutomaticNearbySearchIfNeeded(),
    /// and fetchLiveStations(at:limit:)'s completion) — safe to call redundantly from
    /// multiple sites since premiumNearbyFramingState makes every call after the first a
    /// cheap no-op. Applies ONLY to the premium map's ordinary current-location presentation
    /// (never Classic, never a typed-location/Trip-Planner search, which keeps its own
    /// existing centerMap(on:) camera behavior in searchStationsNearTypedLocation()
    /// untouched). Never sets selectedStationID/selectedMapStationID — the nearest station's
    /// pin is merely visible, no card opens automatically. No network, location, or cache
    /// call of its own; a pure camera-region computation from whatever premiumStationMapItems
    /// already holds at the moment it's called.
    private func applyInitialPremiumNearbyFramingIfNeeded() {
        guard usesPremiumStationsMapPresentation else { return }
        guard stationSearchSource == .currentLocation else { return }
        guard premiumNearbyFramingState != .framedWithStation else { return }
        // A driver who already panned or zoomed keeps their view; only a deliberate action reframes.
        guard cameraState.userMovedSinceFit == false else { return }
        // Mirrors recenterMap()'s own existing "latestCoordinate + isAuthorizedForUserLocation"
        // pairing — a cached coordinate from before authorization was revoked should not be
        // treated as a usable "current" location for this framing either.
        guard locationManager.isAuthorizedForUserLocation,
              let userCoordinate = locationManager.latestCoordinate?.clCoordinate else { return }

        let nearestStation = nearestPremiumStation(to: userCoordinate)
        if premiumNearbyFramingState == .framedWithoutStation, nearestStation == nil {
            // Already showed the no-station fallback; nothing new to upgrade to yet.
            return
        }

        let coordinates = [userCoordinate] + (nearestStation.map { [$0.coordinate] } ?? [])
        let region = initialFramingRegion(for: coordinates)

        withAnimation {
            mapPosition = .region(region)
        }
        premiumNearbyFramingState = nearestStation == nil ? .framedWithoutStation : .framedWithStation
    }

    /// PR #53 final pre-merge gate — the same "25 mi" -> 25.0 conversion already used verbatim
    /// at both fetchLiveStations(at:limit:) call sites (radiusValue), factored into one
    /// property so nearestPremiumStation(to:)'s saved-only eligibility check below can reuse
    /// the identical parsing rather than introducing a second one. Read-only; never mutates
    /// selectedRadius itself, and this initial-framing feature never mutates it either.
    private var selectedRadiusMiles: Double {
        Double(selectedRadius.replacingOccurrences(of: " mi", with: "")) ?? 25
    }

    /// 85Blends 2.4.2 — center the map fit and station count measure from: the latest search's
    /// own center, or the driver's last known location before any search has run (e.g. results
    /// restored from the nearby-search cache). nil only when neither is known, in which case
    /// both maps keep their pre-2.4.2 "fit every pin" behavior.
    private var mapFitCenter: CLLocationCoordinate2D? {
        if let center = liveSearch.center { return center }
        guard locationManager.isAuthorizedForUserLocation else { return nil }
        return locationManager.latestCoordinate?.clCoordinate
    }

    /// 85Blends 2.4.2 — the one list behind both maps' fit button, station count and empty state:
    /// premiumStationMapItems (saved + live, deduplicated, so a saved station that is also a live
    /// result counts once) limited to the selected radius of mapFitCenter. nil when no center is
    /// known yet, in which case both maps keep their old fit-every-pin behavior and show no count.
    private var stationsInSearchArea: [ProStationMapItem]? {
        guard let center = mapFitCenter else { return nil }
        return StationsMapFit.stationsWithinRadius(
            premiumStationMapItems, coordinate: \.coordinate, center: center, radiusMiles: selectedRadiusMiles
        )
    }

    /// The Free map's view of stationsInSearchArea.
    private var classicMapCoordinatesInRadius: [CLLocationCoordinate2D]? {
        stationsInSearchArea?.map(\.coordinate)
    }

    /// 85Blends 2.4.2 Build 298 — the saved stations (by SwiftData identity, never by coordinate) that
    /// are in the search area, with the same membership as stationsInSearchArea (each station's map
    /// coordinate, live-preferred for a merged station). Used only to reconcile the Classic map's
    /// selected saved station; skips the price/ethanol presentation work premiumStationMapItems does.
    /// nil when no center is known.
    private var savedStationIDsInSearchArea: [PersistentIdentifier]? {
        guard let center = mapFitCenter else { return nil }
        let candidates: [(id: PersistentIdentifier, coordinate: CLLocationCoordinate2D)] = unifiedItems.compactMap { item in
            guard let saved = item.savedStation, let coordinate = premiumMapCoordinate(for: item) else { return nil }
            return (saved.persistentModelID, coordinate)
        }
        return StationsMapFit.stationsWithinRadius(
            candidates, coordinate: \.coordinate, center: center, radiusMiles: selectedRadiusMiles
        ).map(\.id)
    }

    /// 85Blends 2.4.2 — widening the radius past what the latest search covered repeats that search
    /// (same center, same result limit) through fetchLiveStations(at:limit:), which cancels any
    /// in-flight search so an older, slower answer can never replace the newer one. Narrowing only
    /// filters what is already loaded. No search runs before a center is known.
    private func handleRadiusChange(from oldRadius: String, to newRadius: String) {
        let oldMiles = StationsMapFit.miles(oldRadius), newMiles = StationsMapFit.miles(newRadius)
        let trimmed = locationSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var driverCenter: CLLocationCoordinate2D?
        if locationManager.isAuthorizedForUserLocation, let fix = locationManager.latestCoordinate?.clCoordinate,
           isValidCoordinate(latitude: fix.latitude, longitude: fix.longitude) {
            driverCenter = fix
        }
        let plan = StationsRadiusChangePlan.resolve(
            state: liveSearch, oldRadiusMiles: oldMiles, newRadiusMiles: newMiles,
            typedTextIsUnsearched: trimmed.isEmpty == false && trimmed != lastSubmittedLocationText,
            lookupInFlight: isGeocodingLocation,
            hasDriverCenter: driverCenter != nil
        )
        switch plan {
        case .none:
            // Narrowing (or no centre yet): nothing to fetch, but the framing follows the new radius at once.
            if isGeocodingLocation == false, liveSearch.lastRequest != nil || driverCenter != nil {
                applyCameraCommand(cameraState.handle(.explicitFitNow(.radiusChange)))
            }
        case .repeatLastSearch:
            guard let request = liveSearch.lastRequest else { return }
            fetchLiveStations(at: request.center, limit: request.limit, camera: .explicit(.radiusChange))
        case .searchTypedText:
            // The typed place is kept and searched at the new radius, never the previous centre.
            searchStationsNearTypedLocation()
        case .searchAroundDriver:
            if let driverCenter { fetchLiveStations(at: driverCenter, camera: .explicit(.radiusChange)) }
        }
    }

    /// Retry after a failed live search: repeats it at the same center, radius and result limit,
    /// or starts a fresh nearby search when nothing was searched yet. If the radius was changed
    /// since, it goes back to the failed search's radius so the count and fit match what is retried.
    private func retryLiveSearch() {
        guard let request = liveSearch.lastRequest else {
            searchNearbyStations()
            return
        }
        fetchLiveStations(at: request.center, limit: request.limit, radiusLabel: request.radiusLabel, camera: .automatic)
        // Set after the search starts, so the radius change sees it in flight and doesn't search twice.
        selectedRadius = request.radiusLabel
    }

    /// Free map: the search area has no station and the last search found none or failed.
    private var showsMapSearchEmptyState: Bool {
        StationsSearchEmptyState.isShown(
            outcome: liveSearch.outcome,
            isSearching: isSearchingLive,
            stationsInSearchArea: (classicMapCoordinatesInRadius ?? premiumStationMapItems.map(\.coordinate)).count
        )
    }

    /// Geographically nearest LOCALLY RELEVANT premiumStationMapItems entry to the given
    /// coordinate. "Locally relevant" (final pre-merge gate correction) means: a live-only or
    /// merged result is always eligible — both are already constrained by the current nearby
    /// search's own radius/context, so being "nearest" among them is meaningful on its own. A
    /// saved-only station, which carries no such context (it could be anywhere in the user's
    /// entire saved history), is eligible only within the selected search radius
    /// (selectedRadiusMiles) — never unbounded. Without this cap, a single old saved station
    /// hundreds of miles away could become "nearest" whenever no live results exist yet,
    /// expanding the initial camera across the state/country; capping it means such a station
    /// is correctly excluded, nearestPremiumStation(to:) returns nil, and
    /// applyInitialPremiumNearbyFramingIfNeeded() falls back to the ~10-mile user-only view
    /// (never locking premiumNearbyFramingState into .framedWithStation) until a genuinely
    /// local candidate — live, merged, or a nearby saved-only station — actually exists. This
    /// affects camera-candidate selection ONLY: premiumStationMapItems/Show All/Favorites/the
    /// map's own pins are completely unaffected, and selectedRadius itself is never changed.
    /// Deliberately independent of ProStationMapItem.distanceMiles, which is nil for every
    /// savedOnly station and can be stale/zero for a live station outside the one
    /// cache-rehydration path that recomputes it — CLLocation distance from each item's own
    /// coordinate is the only source of truth that is correct for every kind, every time.
    private func nearestPremiumStation(to userCoordinate: CLLocationCoordinate2D) -> ProStationMapItem? {
        let userLocation = CLLocation(latitude: userCoordinate.latitude, longitude: userCoordinate.longitude)
        let radiusMiles = selectedRadiusMiles

        let eligible: [(item: ProStationMapItem, distance: CLLocationDistance)] = premiumStationMapItems.compactMap { item in
            let distance = CLLocation(latitude: item.coordinate.latitude, longitude: item.coordinate.longitude)
                .distance(from: userLocation)
            switch item.kind {
            case .liveOnly, .merged:
                return (item, distance)
            case .savedOnly:
                let distanceMiles = distance / Self.metersPerMile
                return distanceMiles <= radiusMiles ? (item, distance) : nil
            }
        }
        return eligible.min(by: { $0.distance < $1.distance })?.item
    }

    /// Bounding box over 1-2 coordinates (user alone, or user + nearest station) using the
    /// exact same padding shape already established by fitAllStations()/recenterMap() (0.35x
    /// padding factor, 0.05° floor) — then enforces the ~10-mile-radius minimum span on top,
    /// so a very close station (or no station at all) never zooms in tighter than that floor,
    /// while a station that genuinely needs more room (>10 miles away) always wins via the
    /// plain max(), never getting cut off.
    private func initialFramingRegion(for coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        let latitudes = coordinates.map(\.latitude)
        let longitudes = coordinates.map(\.longitude)
        guard
            let minLatitude = latitudes.min(), let maxLatitude = latitudes.max(),
            let minLongitude = longitudes.min(), let maxLongitude = longitudes.max()
        else {
            return MKCoordinateRegion(center: Self.neutralUSRegion.center, span: Self.neutralUSRegion.span)
        }

        let center = CLLocationCoordinate2D(
            latitude: (minLatitude + maxLatitude) / 2,
            longitude: (minLongitude + maxLongitude) / 2
        )
        let latitudePadding = max((maxLatitude - minLatitude) * 0.35, 0.05)
        let longitudePadding = max((maxLongitude - minLongitude) * 0.35, 0.05)
        let paddedSpan = MKCoordinateSpan(
            latitudeDelta: (maxLatitude - minLatitude) + latitudePadding,
            longitudeDelta: (maxLongitude - minLongitude) + longitudePadding
        )

        let minimumSpan = minimumLocalSpan(atLatitude: center.latitude, longitude: center.longitude)
        return MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(
                latitudeDelta: max(paddedSpan.latitudeDelta, minimumSpan.latitudeDelta),
                longitudeDelta: max(paddedSpan.longitudeDelta, minimumSpan.longitudeDelta)
            )
        )
    }

    /// The ~10-mile-radius minimum viewport, expressed as a span at the given center. Uses
    /// MapKit's own meters-based region initializer (latitudinalMeters/longitudinalMeters)
    /// rather than a hand-rolled degrees-per-mile conversion, so the correction for longitude
    /// degrees representing fewer real-world miles at higher latitudes is handled by MapKit
    /// itself instead of a manually-reasoned trig approximation.
    private func minimumLocalSpan(atLatitude latitude: Double, longitude: Double) -> MKCoordinateSpan {
        let diameterMeters = Self.initialFramingMinimumRadiusMiles * 2 * Self.metersPerMile
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            latitudinalMeters: diameterMeters,
            longitudinalMeters: diameterMeters
        )
        return region.span
    }

    /// Same saved/community price hierarchy StationRowCard/LiveStationRowCard already display —
    /// a saved/local price is primary whenever it exists; community is primary only when no
    /// saved price exists; a supporting community line may appear alongside a saved primary
    /// price without ever being averaged or mislabeled as the saved price's source. NREL/live
    /// data carries no price field at all (see LiveFuelStation's field list), so a "live price"
    /// is structurally impossible here — there is nothing to invent it from.
    private func premiumPricePresentation(for item: StationDisplayItem) -> PremiumStationPricePresentation {
        let community: CommunityPriceSummary?
        switch item.content {
        case .savedOnly(let saved), .merged(let saved, _):
            community = communitySummary(for: saved)
        case .nearbyOnly(let nearby):
            community = communitySummary(for: nearby)
        }

        if let saved = item.savedStation, saved.lastKnownE85Price > 0 {
            // 85Blends 2.4.2 — the saved price's own age, worded exactly like the Classic card.
            let freshnessLabel = StationSavedPriceAgeText.caption(lastUpdated: saved.lastUpdated)
            var supportingText: String?
            if let community, let latestPrice = community.latestPrice, let latestReportedAt = community.latestReportedAt {
                supportingText = "Community \(latestPrice.communityPriceText)/gal · \(latestReportedAt.communityReportedText)"
            }
            return PremiumStationPricePresentation(
                primaryText: String(format: "$%.2f/gal", saved.lastKnownE85Price),
                primarySource: "Saved",
                freshnessText: freshnessLabel,
                supportingText: supportingText,
                hasNoPriceAtAll: false
            )
        }

        if let community, let latestPrice = community.latestPrice, let latestReportedAt = community.latestReportedAt {
            return PremiumStationPricePresentation(
                primaryText: "\(latestPrice.communityPriceText)/gal",
                primarySource: "Community",
                freshnessText: latestReportedAt.communityReportedText,
                supportingText: nil,
                hasNoPriceAtAll: false
            )
        }

        return PremiumStationPricePresentation(
            primaryText: nil,
            primarySource: nil,
            freshnessText: nil,
            supportingText: nil,
            hasNoPriceAtAll: true
        )
    }

    /// Same community ethanol identity resolution premiumPricePresentation(for:) above already
    /// uses for community price — a merged item's ethanol comes from the saved station's
    /// community identity (communityEthanolSummary(for: saved)), matching StationRowCard's
    /// existing merged-item behavior in unifiedStationCard(for:). Reuses the existing
    /// communityEthanolSummaries dictionary/communityEthanolSummary(for:) lookups verbatim — no
    /// new network call or staleness threshold. `nil` when no report exists yet, letting the
    /// card show its own modest empty state rather than inventing placeholder copy here.
    private func premiumEthanolPresentation(for item: StationDisplayItem) -> PremiumStationEthanolPresentation? {
        let summary: CommunityEthanolSummary?
        switch item.content {
        case .savedOnly(let saved), .merged(let saved, _):
            summary = communityEthanolSummary(for: saved)
        case .nearbyOnly(let nearby):
            summary = communityEthanolSummary(for: nearby)
        }

        guard
            let percentage = summary?.latestPercentage,
            let reportedAt = summary?.latestReportedAt
        else {
            return nil
        }

        return PremiumStationEthanolPresentation(
            percentageText: percentage.e85EthanolLabelText,
            freshnessText: reportedAt.communityReportedText,
            isStale: reportedAt.communityPriceIsStale,
            isOutsideTypicalRange: CommunityEthanolValidation.requiresConfirmation(forPercentage: percentage)
        )
    }

    /// VoiceOver label, built conditionally so a missing price/distance never speaks as
    /// "$0.00"/"nil" junk — see PR B's accessibility requirements. Order: name, saved/favorite
    /// state, distance, price, freshness, community ethanol (when available).
    private func premiumAccessibilityDescription(
        name: String,
        isSaved: Bool,
        isFavorite: Bool,
        distanceMiles: Double?,
        price: PremiumStationPricePresentation,
        ethanol: PremiumStationEthanolPresentation?
    ) -> String {
        var parts: [String] = [name.isEmpty ? "Station" : name]
        if isFavorite {
            parts.append("Favorite")
        } else if isSaved {
            parts.append("Saved")
        }
        if let distanceMiles {
            parts.append(String(format: "%.1f miles away", distanceMiles))
        }
        if let primaryText = price.primaryText {
            parts.append("E85 \(primaryText)")
        }
        if let freshnessText = price.freshnessText {
            parts.append(freshnessText)
        }
        if let ethanol {
            // Deliberately never asserts verified/current pump composition — mirrors
            // CommunityEthanolPreview's own "not independently verified" framing.
            parts.append("Community reported ethanol \(ethanol.percentageText)")
            parts.append(ethanol.freshnessText)
        }
        return parts.joined(separator: ", ")
    }

    /// The full derived item list for the premium map — built fresh from unifiedItems every
    /// time that recomputes (a new fetch, a save, a favorite toggle, a community-price arrival).
    /// No separate @State copy of station data exists anywhere in this section.
    private var premiumStationMapItems: [ProStationMapItem] {
        unifiedItems.compactMap { item in
            guard let coordinate = premiumMapCoordinate(for: item) else { return nil }
            let price = premiumPricePresentation(for: item)
            let ethanol = premiumEthanolPresentation(for: item)
            let kind: ProStationKind = item.isSaved ? (item.isNearby ? .merged : .savedOnly) : .liveOnly
            // 2.3.2 gate fix — full postal address for Share, using StationDisplayItem's own
            // per-field, saved-preferred-but-nearby-completes Share resolution (see
            // StationDisplayItem.shareAddress) rather than rebuilding from displayAddress/
            // displayCity/displayState/displayZip here, which would silently drop a merged
            // item's fuller nearby-record fields whenever the saved record has that field
            // present but empty. Presentation-only: never touches the persisted station model.
            return ProStationMapItem(
                selection: premiumSelection(for: item),
                displayName: item.displayName,
                coordinate: coordinate,
                displayAddress: item.displayAddress,
                shareAddress: item.shareAddress,
                distanceMiles: item.distanceMiles,
                price: price,
                ethanol: ethanol,
                isSaved: item.isSaved,
                isFavorite: item.isFavorite,
                kind: kind,
                accessibilityDescription: premiumAccessibilityDescription(
                    name: item.displayName,
                    isSaved: item.isSaved,
                    isFavorite: item.isFavorite,
                    distanceMiles: item.distanceMiles,
                    price: price,
                    ethanol: ethanol
                )
            )
        }
    }

    private func resolveStationDisplayItem(for selection: PremiumStationMapSelection) -> StationDisplayItem? {
        unifiedItems.first { premiumSelection(for: $0) == selection }
    }

    /// Directions — reuses the exact existing per-source helper (and, for a merged station, the
    /// same saved-station variant the current app already uses for merged rows outside the
    /// Nearby filter — see unifiedStationCard(for:)), never a new routing path.
    private func premiumDirectionsMessage(for selection: PremiumStationMapSelection) -> String? {
        guard let item = resolveStationDisplayItem(for: selection) else { return nil }
        switch item.content {
        case .savedOnly(let saved), .merged(let saved, _):
            return directionsMessage(for: saved)
        case .nearbyOnly(let nearby):
            return directionsMessage(for: nearby)
        }
    }

    /// PR D — the single unified user-facing Favorite action for the premium map (section
    /// 23-27). A live-only station is saved AND favorited in one call — saveLiveStation(_:
    /// markFavorite:) sets isFavorite on the newly-created FuelStation at construction time, so
    /// there is no second lookup/search step and no window where the station exists but isn't
    /// yet favorite. The resulting selection identity migration (.live(key) -> .merged(id,
    /// key)) is handled entirely by ProStationsMapView's existing selectedItem
    /// live->merged fallback — unchanged by this PR, since it keys purely on the shared live
    /// key, not on which action triggered the identity change. A saved/merged station simply
    /// flips its existing isFavorite via toggleFavorite(_:), unchanged from before this PR.
    /// There is no separate "Save" path left anywhere on the premium map.
    private func premiumFavorite(for selection: PremiumStationMapSelection) {
        guard let item = resolveStationDisplayItem(for: selection) else { return }
        switch item.content {
        case .savedOnly(let saved), .merged(let saved, _):
            toggleFavorite(saved)
        case .nearbyOnly(let nearby):
            saveLiveStation(nearby, markFavorite: true)
        }
    }

    /// Report/Update Price — reuses the existing beginPriceUpdate(for:) overloads verbatim,
    /// which already drive the shared $priceUpdateContext sheet attached to stationsContent
    /// above; the premium map never presents a second price editor.
    private func premiumReportPrice(for selection: PremiumStationMapSelection) {
        guard let item = resolveStationDisplayItem(for: selection) else { return }
        switch item.content {
        case .savedOnly(let saved), .merged(let saved, _):
            beginPriceUpdate(for: saved)
        case .nearbyOnly(let nearby):
            beginPriceUpdate(for: nearby)
        }
    }

    /// PR C ("Simple Pro Stations — Interaction / Responsiveness Polish") — immediate-feedback
    /// recenter for the premium map. Root cause of the reported "Recenter feels slow": the old
    /// wiring called locationManager.requestUserLocation() directly, which ALWAYS waits for a
    /// brand-new GPS callback before the camera moves at all — even when a perfectly usable
    /// latestCoordinate already exists from moments ago. Fixes this by using the known
    /// coordinate for an IMMEDIATE visual anchor when one exists, then only requesting a fresh
    /// fix (silently, in the background) if StationsLocationFreshness — read here, never
    /// redefined — says the known one is old enough to be worth correcting. When a fresh fix
    /// does arrive, the existing, unmodified `.onChange(of: locationManager.latestCoordinate)`
    /// handler above already re-centers unconditionally, so no extra plumbing is needed for
    /// "map updates again when a fresh fix arrives." Never touches pendingLiveSearchReason —
    /// same precedent as the old map's own "locate me" button — so this can never fire an
    /// unrelated station re-search. No StationLocationManager change, no second CLLocationManager,
    /// no polling.
    private func premiumRecenterOnUser() {
        AppHaptics.selection()
        if let coordinate = locationManager.latestCoordinate {
            centerMap(on: coordinate.clCoordinate)
            _ = cameraState.handle(.explicitFitNow(.myLocation))
            let isFresh = StationsLocationFreshness.isCoordinateRecentEnough(
                fixTimestamp: locationManager.latestFixTimestamp,
                now: .now
            )
            if isFresh == false {
                awaitingMyLocationFix = true
                locationManager.requestUserLocation()
            }
        } else {
            awaitingMyLocationFix = true
            locationManager.requestUserLocation()
        }
    }

    private var premiumStationsMapView: some View {
        ProStationsMapView(
            items: premiumStationMapItems,
            isLoadingStations: isPremiumStationsLoading,
            liveSearchError: liveSearchError,
            isTypedLocationSearch: { if case .typedLocation = stationSearchSource { return true }; return false }(),
            typedLocationDisplayName: { if case .typedLocation(let name) = stationSearchSource { return name }; return nil }(),
            radiusOptions: radiusOptions,
            // Final pre-merge gate finding — the premium map was missing the current-location
            // marker the old embedded map already shows (mapSection's own
            // "if locationManager.isAuthorizedForUserLocation { UserAnnotation() }"). Computed
            // the identical way; the premium view receives only this Bool, never
            // locationManager itself.
            showsUserLocation: locationManager.isAuthorizedForUserLocation,
            fitCenter: mapFitCenter,
            fitRadiusMiles: selectedRadiusMiles,
            itemsInSearchRadius: stationsInSearchArea,
            countLabel: stationsInSearchArea.map { liveSearch.countLabel(shown: $0.count, radiusMiles: selectedRadiusMiles) },
            liveSearchOutcome: liveSearch.outcome,
            mapPosition: $mapPosition,
            viewport: $premiumViewport,
            onUserMovedMap: handleUserMovedMap,
            selectedRadius: $selectedRadius,
            locationSearchText: $locationSearchText,
            isGeocodingLocation: isGeocodingLocation,
            locationSearchValidationMessage: locationSearchValidationMessage,
            onSubmitLocationSearch: searchStationsNearTypedLocation,
            onClearLocationSearch: clearTrip,
            onRecenterUser: premiumRecenterOnUser,
            // PR C — Show All is now a premium-only fitAllStations() computed directly from
            // this view's own `items` (see ProStationsMapView) rather than reusing the
            // legacy recenterMap(), which does legacy-only work (mutating selectedMapStationID,
            // an old-map-only concept) irrelevant here. recenterMap() itself is untouched and
            // still backs the old embedded map's own "Show All" button exactly as before.
            onRefresh: searchNearbyStations,
            onRetrySearch: retryLiveSearch,
            onDirections: { premiumDirectionsMessage(for: $0) },
            // PR D — Save is gone as a separate premium-map action; Favorite now covers every
            // kind (live-only saves+favorites atomically, saved/merged toggles) — see
            // premiumFavorite(for:) above.
            onFavorite: { premiumFavorite(for: $0) },
            onReportPrice: { premiumReportPrice(for: $0) },
            onOpenTripPlanner: openTripPlannerFromPremiumMap
        )
    }

    /// Follow-on polish — the premium map's floating Trip Planner button only signals intent
    /// (ProStationsMapView presents nothing itself); this sets the same isTripPlannerPresented
    /// flag the stationsContent NavigationStack's own .navigationDestination(isPresented:)
    /// reads, pushing TripPlannerView() exactly as ProFeatureGate already does elsewhere — no
    /// second Trip Planner implementation, no new presentation mechanism.
    private func openTripPlannerFromPremiumMap() {
        AppHaptics.selection()
        isTripPlannerPresented = true
    }

    var body: some View {
        stationsContent
    }

    private var stationsContent: some View {
        NavigationStack {
            // GeometryReader pins the ScrollView and its content to the viewport
            // width and clips overflow so the entire page can never translate
            // horizontally — no two-finger / long-press drag can shift the screen.
            GeometryReader { proxy in
                // PR D — a Pro user gets the map-first premium presentation whenever their
                // stored Stations layout preference is .map, in BOTH Simple and Normal mode;
                // every other combination (any Free user, or a Pro user who chose Classic)
                // renders the exact same ScrollView content as before, byte-for-byte unchanged
                // below. This `if/else` is the only structural change to this GeometryReader —
                // see usesPremiumStationsMapPresentation's own header.
                // 85Blends 2.3.2 — entitlement-presentation fix: while this process's first
                // RevenueCat CustomerInfo answer hasn't arrived yet, "not Pro" is unknown, not
                // Free. Rendering the `else` (Classic/Free) branch below in that window is
                // exactly the bug this checks first — a neutral, entitlement-agnostic loading
                // shell instead, with NO Free-plan messaging, NO Pro-only controls, and NO ad
                // placement (see stationsEntitlementResolvingView's own header). This is purely a
                // presentation gate: .onAppear/.onChange below (hydration, GPS prewarm,
                // automatic nearby search, community pricing) are attached to this view's outer
                // NavigationStack, not nested inside this if/else, so none of that PR #54/#53
                // pipeline work is delayed by this branch existing.
                if SubscriptionManager.shared.isInitialEntitlementResolutionPending {
                    stationsEntitlementResolvingView
                        .frame(width: proxy.size.width, height: proxy.size.height)
                } else if usesPremiumStationsMapPresentation {
                    premiumStationsMapView
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .layoutDiagnosticsScreen("stations-pro")
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        // 85Blends 2.4.2 — adaptive layout: on a wide window the map, search and filters (left) sit
                        // beside the station list (right). It is the same single ScrollView, map, refresh control and
                        // lazy list either way — only their placement changes — so the map camera, search state,
                        // selection, counts and the lazily loaded ad rows are untouched by a fold, unfold or resize.
                        // Every compact width keeps the original single column and order.
                        //
                        // Phase 3C — the column split sits after the radius selector: the left column is the map and its
                        // nearby controls (the map is taller when expanded), the right column starts with the place search,
                        // station filter and filter chips directly above the list they act on. Compact order is unchanged
                        // (primary then secondary, the same sequence as before), so every compact width is identical.
                        // On an expanded window the Pro promotion follows the map and its nearby controls (same column,
                        // still always shown to Free users in Normal Mode), so the map leads the screen.
                        let classicExpanded = AdaptiveLayoutPolicy.layoutClass(
                            forContentWidth: proxy.size.width - 32, dynamicTypeSize: dynamicTypeSize) == .expanded
                        AdaptiveColumns(spacing: 16) {
                            headerSection
                            // The Trip Planner entry point is Normal Mode feature navigation — core
                            // station search, map, favorites, directions, and community pricing
                            // below remain fully functional in both modes.
                            if appExperienceMode == .normal, classicExpanded == false {
                                proFeaturesSection
                            }
                            mapSection(height: AdaptiveLayoutPolicy.classicStationsMapHeight(
                                contentWidth: proxy.size.width - 32, viewportHeight: proxy.size.height,
                                dynamicTypeSize: dynamicTypeSize))
                            findNearbyButton
                            radiusSelector
                            if appExperienceMode == .normal, classicExpanded {
                                proFeaturesSection
                            }
                        } secondary: {
                            locationSearchCard
                            activeTripBanner
                            searchCard
                            filterChipsRow
                            unifiedStationsSection
                        }
                        .padding(16)
                        .frame(width: proxy.size.width, alignment: .leading)
                    }
                    .scrollIndicators(.visible, axes: .vertical)
                    // Pull-to-refresh — forces an immediate nearby search regardless of the
                    // auto-search cooldown below (see performPullToRefresh()).
                    .refreshable {
                        await performPullToRefresh()
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                    .background(AppTheme.Colors.charcoal)
                    .layoutDiagnosticsScreen("stations-classic")
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .keyboardDoneToolbar()
            .dismissKeyboardOnTap()
            // Follow-on polish — the premium map's floating Trip Planner button pushes here,
            // onto this same NavigationStack. TripPlannerView() takes no arguments and sets its
            // own navigationTitle/back button, matching exactly how ProFeatureGate's
            // NavigationLink already presents it from proFeaturesSection/MoreView — this is a
            // second entry point to the identical destination, never a second implementation.
            .navigationDestination(isPresented: $isTripPlannerPresented) {
                TripPlannerView()
            }
        }
        .background(AppTheme.Colors.charcoal.ignoresSafeArea())
        .onAppear {
            // Stations instant-loading foundation (2.3.2, PR A) — hydrate liveStations from a
            // compatible recent-session snapshot BEFORE recenterMap()/refreshCommunityPricePreviews()
            // run, so the very first map fit and community-price fetch already account for it
            // instead of only catching up after a second pass. See
            // hydrateFromRecentSearchCacheIfNeeded()'s own header.
            hydrateFromRecentSearchCacheIfNeeded()
            // PR #53 — recenterMap()'s fit-all-saved-stations bounding box can zoom the
            // premium map out across the state/country around a single far-away saved
            // station (section 7's explicit "far saved station must not distort initial
            // view"); the premium map gets its own user+nearest-station framing instead.
            // Classic keeps recenterMap() exactly as before.
            let isFirstClassicAppearance = hasFramedClassicMapThisSession == false
            if usesPremiumStationsMapPresentation {
                applyInitialPremiumNearbyFramingIfNeeded()
            } else if isFirstClassicAppearance {
                recenterMap()
            }
            hasFramedClassicMapThisSession = true
            refreshCommunityPricePreviews()
            // UX improvement — auto-populate the Nearby E85 feed on tab open instead of
            // requiring a manual "Find Nearby E85" tap every time. See
            // performAutomaticNearbySearchIfNeeded()'s own header for the cooldown/denied-
            // permission handling that keeps this from spamming requests or interrupting the
            // user with an unprompted alert. This is also the stale-while-refresh step for any
            // cache hydration just above — its own cooldown check (now backed by
            // stationsSearchStore.lastCurrentLocationSearchAt) decides whether a quiet
            // background refresh is actually warranted right now.
            performAutomaticNearbySearchIfNeeded(movesClassicCamera: isFirstClassicAppearance)
        }
        .onDisappear {
            liveSearchTask?.cancel()
            communityPriceTask?.cancel()
            communityEthanolTask?.cancel()
            communityReportSuccessDismissTask?.cancel()
            typedLocationSearchTask?.cancel()
            isSearchingLive = false
            pendingLiveSearchReason = nil
            // The cancelled request must not keep counting as "already covering" a radius after the driver returns.
            liveSearch.cancelInFlight()
            // Nor may it hold the automatic-search cooldown: it never answered, so returning should search again.
            // Completed searches (success or failure) were settled and keep throttling.
            stationsSearchStore.withdrawUnsettledCurrentLocationSearchAttempt()
            awaitingMyLocationFix = false
            // Mirrors isSearchingLive's own reset above — without this, cancelling a
            // still-in-flight typed-location geocode here leaves isGeocodingLocation stuck
            // true forever (the task's own cancellation-guarded defer intentionally skips
            // resetting it, precisely so it can't clobber a NEWER task's spinner), permanently
            // disabling the Trip Planner Search button for the rest of the session.
            isGeocodingLocation = false
        }
        .onChange(of: mappableStations) { _, _ in
            // PR B adversarial audit finding — mappableStations changes on ANY saved-station
            // mutation SavedStationMapItem's Equatable compares (name/coordinate/price/
            // lastUpdated), including a bare favorite toggle (which bumps updatedAt). The
            // premium map manages its own camera via user pan/zoom plus explicit Recenter/Show
            // All controls (see PR B section 46 — "should not recenter on every render"), so
            // auto-recentering here would unexpectedly rezoom/jump the full-screen premium map
            // out from under a Pro user who just tapped Favorite. The OLD embedded map (Free
            // users, or a Pro user who chose Classic) keeps this exact recenter-on-change
            // behavior, unchanged.
            // 85Blends 2.4.2 — saved-station changes (a favorite toggle, an edit, a CloudKit import) never move the
            // Classic camera either; the map keeps whatever the driver left. Show All still reframes on request.
            _ = cameraState.handle(.savedStationsChanged)
        }
        .onChange(of: selectedRadius) { oldRadius, newRadius in
            handleRadiusChange(from: oldRadius, to: newRadius)
        }
        // 85Blends 2.4.2 Build 298 — Classic map (Free and Pro Classic): the same rule as the Pro map's
        // card. When the search area changes, a selected saved station that was in the previous area
        // and isn't in the new one is deselected; one picked from outside the area stays selected.
        // Identity is the saved station's PersistentIdentifier. No camera move, search or radius change.
        .onChange(of: savedStationIDsInSearchArea) { previousArea, currentArea in
            if StationsMapFit.shouldDismissSelection(
                selectedMapStationID, previousArea: previousArea, currentArea: currentArea, isSameStation: ==
            ) {
                selectedMapStationID = nil
            }
        }
        .onChange(of: usesPremiumStationsMapPresentation) { _, _ in
            // PR B adversarial audit finding — selectedMapStationID only has meaning for the
            // OLD embedded map's own tap-to-select UI (selectedMapStationCard); recenterMap()
            // (shared by both presentations' "Show All"/fetch-completion paths) can set it as a
            // side effect. Resetting it on every premium/legacy transition prevents a stale
            // auto-selection picked up while one presentation was active from surfacing as an
            // unexpected selectedMapStationCard when switching back to the other (e.g. a Pro
            // subscription lapsing, or a Preferences change between Map and Classic, while this
            // view stays mounted) — see PR B section 43's "no stale modal" requirement. The
            // premium view's own local state (selectedStationID, Favorites panel) needs no
            // equivalent reset here — SwiftUI already tears it down when this if/else branch
            // swaps away from it and creates it fresh (default @State) on the way back.
            selectedMapStationID = nil
            // PR #53 — a fresh entry into the premium presentation (Classic -> Map, or Pro
            // regained while this view stays mounted) deserves its own fresh initial framing,
            // per section 14's explicit reset trigger. Immediately re-applies (mirroring
            // clearTrip()'s identical reset-then-reapply pattern below) rather than only
            // arming the flag for some later trigger — otherwise, if a coordinate and premium
            // items are already known at the moment this transition happens (e.g. Pro just
            // regained via a purchase sheet, with no new location update or fetch about to
            // fire on its own), the map would keep showing whatever stale camera the OTHER
            // presentation last left it at until some unrelated trigger happened to fire.
            premiumNearbyFramingState = .pending
            applyInitialPremiumNearbyFramingIfNeeded()
        }
        .onChange(of: searchText) { _, _ in
            refreshCommunityPricePreviews()
        }
        .onChange(of: stationListFilter) { _, _ in
            refreshCommunityPricePreviews()
        }
        .onChange(of: premiumViewport) { _, newViewport in
            refitSearchAreaIfViewportChanged(newViewport, premium: true)
        }
        .onChange(of: classicMapViewport) { _, newViewport in
            refitSearchAreaIfViewportChanged(newViewport, premium: false)
        }
        .onChange(of: locationManager.latestCoordinate) { _, coordinate in
            guard let coordinate else { return }
            // Cross-launch cache (2.3.2, PR #54, section 28) — CRITICAL ordering: resolve any
            // provisional disk-restored preview against this real coordinate before any other
            // camera/fetch logic below runs.
            validateProvisionalPersistedPreviewIfNeeded(against: coordinate)
            // PR #53 — an ordinary location update must not let the premium map's
            // established camera get overwritten by a tight, user-only recenter every time a
            // fresh fix arrives; the one-time initial framing (or its no-station-yet ->
            // has-station upgrade) is the only thing this triggers for the premium map now.
            // Classic keeps centerMap(on:) exactly as before.
            // 85Blends 2.4.2 — a GPS fix never repositions an established camera. It may centre the map once when nothing
            // has framed it yet; My Location recentres on its own fresh fix.
            if awaitingMyLocationFix {
                awaitingMyLocationFix = false
                centerMap(on: coordinate.clCoordinate)
                _ = cameraState.handle(.explicitFitNow(.myLocation))
            } else if usesPremiumStationsMapPresentation {
                applyInitialPremiumNearbyFramingIfNeeded()
            } else {
                applyCameraCommand(cameraState.handle(.gpsFix))
            }
            if let waiting = pendingLiveSearchReason {
                // The explicit Find Nearby tap that was waiting on this fix frames its own results; an automatic one
                // frames only the very first time.
                fetchLiveStations(at: coordinate.clCoordinate, camera: waiting == .manualNearby ? .explicit(.newSearch) : .automatic)
            } else if shouldRefreshNearbyE85ForLocationChange(coordinate) {
                // The user travelled meaningfully since the last published widget snapshot
                // while Stations happened to be mounted — reuses the exact same live-fetch +
                // publish pipeline as every other trigger here, just gated by
                // NearbyE85LocationAcceptance instead of a tab-open/cooldown reason.
                fetchLiveStations(at: coordinate.clCoordinate)
            }
            refreshPumpDetectionMonitoredStations(reason: "Location updated")
        }
        .onChange(of: locationManager.authorizationStatus) { _, status in
            handleAuthorizationStatusChange(status)
            refreshPumpDetectionMonitoredStations(reason: "Location authorization changed")
        }
        .onChange(of: locationManager.locationFailureRevision) { _, _ in
            handlePendingLocationFailureIfNeeded()
        }
        .onChange(of: stations) { _, _ in
            refreshPumpDetectionMonitoredStations(reason: "Saved stations changed")
        }
        .sheet(item: $sheetStation) { station in
            AddEditStationView(station: station) { draft in
                updateStation(station, from: draft)
            }
        }
        .sheet(item: $priceUpdateContext) { context in
            StationPriceUpdateSheet(
                context: context,
                priceInput: $priceInput,
                validationMessage: $priceValidationMessage,
                isSubmittingCommunityPrice: isSubmittingCommunityPrice,
                saveAndReportAction: { savePriceUpdate(for: context, reportToCommunity: true) },
                cancelAction: { handlePriceUpdateCancel(for: context) },
                remoteReportFailureMessage: $remoteReportFailureMessage,
                localSaveNotice: $localSaveNotice,
                saveLocallyAction: { saveLocallyDuringRestriction(for: context) },
                ethanolInput: $ethanolInput,
                ethanolValidationMessage: $ethanolValidationMessage,
                isSubmittingCommunityEthanol: isSubmittingCommunityEthanol,
                canReportEthanol: context.canReportToCommunity,
                submitEthanolAction: { attemptSubmitEthanolReport(for: context) }
            )
            // Pre-commit fix (2.4.0 Stations readability pass) — a native `.confirmationDialog`
            // here is standard system chrome: translucent/vibrancy material the app can't
            // restyle, which device testing found made the explanatory text and the affirmative
            // action hard to read. Replaced with the same fully-opaque overlay-card architecture
            // DestructiveConfirmationOverlay already established for this exact class of problem
            // — see EthanolRangeConfirmationOverlay's own header. Validation/submission
            // semantics below are completely unchanged: still gated on the same
            // pendingOutOfRangeEthanolPercentage state, still calls the same
            // submitEthanolReport(for:percentage:).
            .accessibilityHidden(pendingOutOfRangeEthanolPercentage != nil)
            .overlay {
                if let percentage = pendingOutOfRangeEthanolPercentage {
                    EthanolRangeConfirmationOverlay(
                        title: "\(percentage.e85EthanolLabelText) is outside the typical E85 range",
                        message: "You entered \(percentage.e85EthanolLabelText). E85 is typically \(CommunityEthanolValidation.expectedRangeLowerBound.e85EthanolLabelText)–\(CommunityEthanolValidation.expectedRangeUpperBound.e85EthanolLabelText). Double-check your measurement before submitting.",
                        submitActionTitle: "Submit \(percentage.e85EthanolLabelText) Anyway",
                        cancelAction: { pendingOutOfRangeEthanolPercentage = nil },
                        submitAction: {
                            pendingOutOfRangeEthanolPercentage = nil
                            submitEthanolReport(for: context, percentage: percentage)
                        }
                    )
                }
            }
            .animation(.easeInOut(duration: 0.18), value: pendingOutOfRangeEthanolPercentage != nil)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .interactiveDismissDisabled(isSubmittingCommunityPrice || isSubmittingCommunityEthanol)
        }
        // 85Blends 2.4.0 post-navigation price-contribution prompt — the narrow bridge that
        // lets ContentView's banner open this view's otherwise-private community-reporting
        // sheet (see PriceContributionPresentationRequest's own header for why this pattern,
        // not a wider access-level change or a duplicated submission pipeline). Consumed
        // (set back to nil) the instant it's read, so a later, unrelated change to the same
        // singleton can never re-open this sheet a second time for the same request.
        .onChange(of: PriceContributionPresentationRequest.shared.pendingRequest) { _, newValue in
            guard let newValue else { return }
            PriceContributionPresentationRequest.shared.pendingRequest = nil
            beginPriceUpdate(fromPendingContribution: newValue)
        }
        .alert("Location Access Denied", isPresented: $locationDeniedAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Location access is turned off. Enable it in Settings → Privacy → Location Services to find E85 stations near you.")
        }
        .alert("Stations", isPresented: infoAlertBinding) {
            Button("OK", role: .cancel) {
                infoMessage = nil
            }
        } message: {
            Text(infoMessage ?? "")
        }
        // Background content is inert/hidden to VoiceOver while the delete confirmation below
        // is active — see DestructiveConfirmationOverlay's own .isModal trait.
        .accessibilityHidden(stationPendingDeletion != nil)
        .overlay {
            if stationPendingDeletion != nil {
                DestructiveConfirmationOverlay(
                    title: "Delete Station?",
                    message: "This saved station will be removed from your local list.",
                    destructiveActionTitle: "Delete",
                    cancelAction: { stationPendingDeletion = nil },
                    destructiveAction: confirmDeletion
                )
            }
        }
        .overlay {
            // Presentation-only: never touches Community Price persistence, local price-save
            // behavior, or refresh semantics — those already happened before this is shown. Lives
            // above the sheet's presenting content, not inside the sheet itself, since the price
            // update sheet is already dismissed (see savePriceUpdate) by the time this can show.
            if communityReportCelebration.isPresented {
                CommunityReportSuccessOverlay(confirmedText: confirmedCommunityPriceText) {
                    dismissCommunityReportSuccess()
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: communityReportCelebration.isPresented)
    }

    // Automatic Pump Detection's toggle/status/privacy UI now lives in
    // AutomaticPumpDetectionPreferenceCard, reached via More → Preferences. Stations keeps only
    // the production hooks below (refreshPumpDetectionMonitoredStations and its three
    // .onChange call sites in the NavigationStack modifiers above) — those keep background
    // monitoring synchronized with this screen's saved-station/location data and are not UI.

    // 85Blends Pro entry points. Free users see locked preview cards (tapping opens the
    // paywall); Pro users get the live feature shells. Basic station search, favorites, and
    // saved stations below remain fully free.
    private var proFeaturesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // "Smarter E85 route planning." (was "Smarter planning and price tracking.") —
            // price tracking/alerts isn't available yet, so this section only describes what
            // Trip Planner (the one feature actually in it now) delivers today.
            SectionHeader(title: "85Blends Pro", subtitle: "Smarter E85 route planning.")

            ProFeatureGate(
                icon: "map.fill",
                title: "Trip Planner",
                description: "Plan E85 routes with intelligent fuel stops and range estimates."
            ) {
                TripPlannerView()
            }
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                stationHeaderIcon

                VStack(alignment: .leading, spacing: 4) {
                    Text("E85 Stations")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    Text("Saved stations stay local. Nearby live E85 search is available on demand.")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                refreshButton
            }

        }
    }

    /// 85Blends 2.3.2 — the ONLY thing rendered while
    /// SubscriptionManager.shared.isInitialEntitlementResolutionPending is true (see
    /// stationsContent's own header on the if/else this belongs to). Deliberately neutral: no
    /// "Unlock 85Blends Pro"/locked Trip Planner (would misrepresent an unresolved entitlement as
    /// Free — proFeaturesSection is never reached from this branch), no premium-only controls
    /// (would misrepresent it as Pro — premiumStationsMapView is never reached either), and no
    /// NativeAdView (an ad must never be requested merely because isProUser currently defaults to
    /// false while entitlement is still unknown). Reuses stationHeaderIcon verbatim — plain
    /// branding, no entitlement logic of its own. Normally on screen for only a few frames; none
    /// of the station-cache/GPS/NREL/community-price pipeline is gated on this view existing —
    /// see this branch's own comment in stationsContent.
    private var stationsEntitlementResolvingView: some View {
        VStack(spacing: 16) {
            Spacer()
            stationHeaderIcon
            Text("E85 Stations")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.Colors.textPrimary)
            ProgressView()
                .tint(AppTheme.Colors.primaryGreen)
            Text("Loading Stations…")
                .font(.subheadline)
                .foregroundStyle(AppTheme.Colors.textSecondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.Colors.charcoal)
    }

    private var stationHeaderIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppTheme.Colors.softGreenBackground.opacity(0.72))

            Image(systemName: "map.fill")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(AppTheme.Colors.primaryGreen)
        }
        .frame(width: 58, height: 58)
    }

    private var refreshButton: some View {
        Button {
            searchNearbyStations()
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.headline.weight(.bold))
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .frame(width: 44, height: 44)
                .background(AppTheme.Colors.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var searchCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(AppTheme.Colors.textSecondary)

            TextField("Filter stations", text: $searchText)
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(AppTheme.Colors.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var filterChipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(StationListFilter.allCases, id: \.rawValue) { filter in
                    filterChip(filter)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func filterChip(_ filter: StationListFilter) -> some View {
        let isSelected = stationListFilter == filter
        return Button {
            stationListFilter = filter
            AppHaptics.selection()
        } label: {
            Text(filter.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? AppTheme.Colors.textPrimary : AppTheme.Colors.textSecondary)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .background(isSelected ? AppTheme.Colors.primaryGreen.opacity(0.22) : AppTheme.Colors.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(isSelected ? AppTheme.Colors.primaryGreen : AppTheme.Colors.borderColor, lineWidth: 1)
                )
                .scaleEffect(isSelected ? 1.03 : 1)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.28, dampingFraction: 0.76), value: stationListFilter)
    }

    @ViewBuilder
    private var unifiedStationsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: sectionTitle, subtitle: sectionSubtitle)

            if stations.count >= SubscriptionManager.freeSavedStationLimit, !SubscriptionManager.shared.isPro {
                ProLimitBannerView(message: "Pro supports more saved stations.")
            }

            if let communityPriceSyncMessage {
                communitySyncMessageRow(communityPriceSyncMessage)
            }

            if let communityEthanolSyncMessage {
                communitySyncMessageRow(communityEthanolSyncMessage)
            }

            // The Free map's empty state already shows this message with its action.
            if let liveSearchError, showsMapSearchEmptyState == false {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(AppTheme.Colors.stationYellow)

                    Text(liveSearchError)
                        .font(.caption)
                        .foregroundStyle(AppTheme.Colors.textSecondary)
                }
                .padding(.horizontal, 2)
            }

            // UX fix: previously `isSearchingLive` fully replaced this section with just
            // liveSearchLoadingCard, hiding any already-loaded saved stations for the whole
            // duration of a search. Now that a search can also start automatically on tab
            // open (see performAutomaticNearbySearchIfNeeded()), that would mean saved
            // stations disappearing every single time the tab is opened — so the existing
            // list now stays visible, with the loading card appended below it instead of
            // replacing it. Only the true empty case (nothing saved or nearby yet) still
            // shows the loading card alone.
            if filteredUnifiedItems.isEmpty {
                if isSearchingLive {
                    liveSearchLoadingCard
                } else {
                    emptyStateForCurrentFilter
                }
            } else {
                stationRowsWithNativeAd

                if isSearchingLive {
                    liveSearchLoadingCard
                }
            }
        }
    }

    // AdMob Phase 3 — 85Blends Stations Native placement, now repeating after every group of 3
    // station cards instead of appearing only once. Placement math lives in the pure, testable
    // StationsNativeAdPlacement below (see its own header) — this property only turns that
    // result into rows.
    //
    // Each ad slot's SwiftUI identity is its logical position ("stations-native-ad-slot-<N>"),
    // never a neighboring station's id (StationsNativeAdRow.id). This preserves the guarantee
    // the original single-ad implementation established (see git history on this file for the
    // original validation-audit fix): a filter toggle, live search refresh, or favorite/sort
    // update can move stations around freely without SwiftUI ever reading a given ad slot as "a
    // new element", which would tear down and recreate its NativeAdLoader — and fire an unwanted
    // fresh ad request — for no reason. "Never end the list with an ad" is enforced inside
    // StationsNativeAdPlacement.rows(_:). Free users only, and only once entitlement resolution
    // has completed — see StationsNativeAdPlacement.adSlotCount's header.
    //
    // AdMob Phase 4 — LazyVStack (not VStack) so rows past the visible viewport, including every
    // downstream NativeAdView, are only constructed as the user scrolls near them. NativeAdView's
    // own `.task` (see that file) is what actually calls loader.loadIfNeeded() — since `.task`
    // only fires once a view is mounted, deferring construction via LazyVStack defers the ad
    // request itself, not just its visual appearance. This still works nested one level inside
    // stationsContent's outer eager VStack (see that property): LazyVStack negotiates laziness
    // with the nearest ancestor ScrollView through the layout system, not through being its
    // direct child, so header/map/filter chrome above this list stays eager while only this row
    // sequence becomes lazy.
    @ViewBuilder
    private var stationRowsWithNativeAd: some View {
        let items = filteredUnifiedItems
        let itemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let rows = StationsNativeAdPlacement.rows(
            stationIDs: items.map(\.id),
            isProUser: SubscriptionManager.shared.isProUser,
            isEntitlementResolutionPending: SubscriptionManager.shared.isInitialEntitlementResolutionPending
        )

        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(rows) { row in
                switch row {
                case .station(let id):
                    if let item = itemsByID[id] {
                        unifiedStationCard(for: item)
                    }
                case .nativeAd(let slotIndex):
                    // Explicit, fixed identity — independent of every station's own id, so nothing
                    // about the stations around this slot (reordering, refreshing, growing,
                    // shrinking) can ever cause this specific view to be torn down and recreated.
                    NativeAdView(placement: .stations)
                        .id("stations-native-ad-slot-\(slotIndex)")
                }
            }
        }
    }

    private var sectionTitle: String {
        switch stationListFilter {
        case .all: return "Stations"
        case .saved: return "Saved Stations"
        case .nearby: return "Nearby E85"
        }
    }

    private var sectionSubtitle: String {
        switch stationListFilter {
        case .all:
            var parts: [String] = []
            if stations.count > 0 { parts.append("\(stations.count) saved") }
            // 85Blends 2.4.2 Build 298 — the nearby results actually listed (search area only).
            let nearbyCount = liveStationsInSearchArea.count
            if nearbyCount > 0 { parts.append("\(nearbyCount) nearby") }
            return parts.isEmpty ? "Find and save E85 stations." : parts.joined(separator: " · ")
        case .saved:
            return "Favorites pinned first, then recently updated."
        case .nearby:
            if liveStations.isEmpty {
                // Loading-state polish: a search (automatic or manual) may already be in
                // flight the first time this filter is visible — "Tap Find Nearby E85" would
                // be stale/confusing in that moment.
                if isSearchingLive {
                    return "Searching nearby E85 stations…"
                }
                return "Tap Find Nearby E85 or search an area above."
            }
            // 85Blends 2.4.2 Build 298 — counts the results listed below (within the selected radius), not every result
            // an earlier, wider search loaded.
            return "\(liveStationsInSearchArea.count) results near \(stationSearchSource.displayName) within \(selectedRadius)."
        }
    }

    @ViewBuilder
    private func unifiedStationCard(for item: StationDisplayItem) -> some View {
        switch item.content {
        case .savedOnly(let saved):
            StationRowCard(
                station: saved,
                communitySummary: communitySummary(for: saved),
                communityEthanolSummary: communityEthanolSummary(for: saved),
                directionsAction: { directionsMessage(for: saved) },
                updatePriceAction: { beginPriceUpdate(for: saved) },
                favoriteAction: { toggleFavorite(saved) },
                editAction: { sheetStation = saved },
                deleteAction: { stationPendingDeletion = saved },
                // No live counterpart to borrow a missing field from — Share derives the
                // address purely from `saved`, unchanged from this feature's original behavior.
                shareAddressOverride: nil
            )
        case .nearbyOnly(let live):
            LiveStationRowCard(
                station: live,
                isSaved: false,
                communitySummary: communitySummary(for: live),
                communityEthanolSummary: communityEthanolSummary(for: live),
                directionsAction: { directionsMessage(for: live) },
                reportPriceAction: { beginPriceUpdate(for: live) },
                // PR D — the Classic nearby-station action is now Favorite, matching the
                // premium map: one tap saves the station AND marks it favorite.
                saveAction: { saveLiveStation(live, markFavorite: true) }
            )
        case .merged(let saved, let live):
            if stationListFilter == .nearby {
                LiveStationRowCard(
                    station: live,
                    isSaved: true,
                    communitySummary: communitySummary(for: saved),
                    communityEthanolSummary: communityEthanolSummary(for: saved),
                    directionsAction: { directionsMessage(for: live) },
                    reportPriceAction: { beginPriceUpdate(for: saved) },
                    saveAction: { }
                )
            } else {
                StationRowCard(
                    station: saved,
                    communitySummary: communitySummary(for: saved),
                    communityEthanolSummary: communityEthanolSummary(for: saved),
                    directionsAction: { directionsMessage(for: saved) },
                    updatePriceAction: { beginPriceUpdate(for: saved) },
                    favoriteAction: { toggleFavorite(saved) },
                    editAction: { sheetStation = saved },
                    deleteAction: { stationPendingDeletion = saved },
                    // 2.3.2 gate fix — a merged item: pass the per-field-resolved Share
                    // address (item.shareAddress) so a saved record missing e.g. city/ZIP still
                    // shares the fuller address the matching live record has, rather than the
                    // truncated one `saved` alone would produce.
                    shareAddressOverride: item.shareAddress
                )
            }
        }
    }

    @ViewBuilder
    private var emptyStateForCurrentFilter: some View {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch stationListFilter {
        case .all:
            if trimmed.isEmpty == false {
                searchNoResultsCard
            } else if stations.isEmpty {
                allEmptyStateCard
            }
        case .saved:
            if trimmed.isEmpty == false {
                searchNoResultsCard
            } else {
                allEmptyStateCard
            }
        case .nearby:
            if trimmed.isEmpty == false {
                searchNoResultsCard
            } else if liveSearchError == nil {
                nearbyPromptCard
            }
        }
    }

    private var allEmptyStateCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.title2)
                    .foregroundStyle(AppTheme.Colors.stationYellow)
                    .frame(width: 44, height: 44)
                    .background(AppTheme.Colors.stationYellow.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text("No Saved Stations")
                        .font(.headline)
                        .foregroundStyle(AppTheme.Colors.textPrimary)

                    Text("Use Find Nearby E85 or Trip Planner to search for stations. Saved stations stay local on this device.")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Colors.textSecondary)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.elevatedCardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var nearbyPromptCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(AppTheme.Colors.primaryGreen)
                    .frame(width: 38, height: 38)
                    .background(AppTheme.Colors.primaryGreen.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text("No nearby results yet.")
                        .font(.headline)
                        .foregroundStyle(AppTheme.Colors.textPrimary)

                    Text("Tap Find Nearby E85 to search near your current location, or enter a city/state/ZIP in Trip Planner to plan ahead.")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Colors.textSecondary)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.elevatedCardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var searchNoResultsCard: some View {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(AppTheme.Colors.textMuted)
                    .frame(width: 38, height: 38)
                    .background(AppTheme.Colors.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text("No stations match your search.")
                        .font(.headline)
                        .foregroundStyle(AppTheme.Colors.textPrimary)

                    if trimmed.isEmpty == false {
                        Text("No results for \"\(trimmed)\".")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.Colors.textSecondary)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.elevatedCardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var radiusSelector: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(radiusOptions, id: \.self) { radius in
                    Button {
                        AppHaptics.selection()
                        selectedRadius = radius
                    } label: {
                        Text(radius)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selectedRadius == radius ? AppTheme.Colors.textPrimary : AppTheme.Colors.textSecondary)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .background(selectedRadius == radius ? AppTheme.Colors.primaryGreen.opacity(0.22) : AppTheme.Colors.cardBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(selectedRadius == radius ? AppTheme.Colors.primaryGreen : AppTheme.Colors.borderColor, lineWidth: 1)
                            )
                            .scaleEffect(selectedRadius == radius ? 1.03 : 1)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .animation(.spring(response: 0.28, dampingFraction: 0.76), value: selectedRadius)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func mapSection(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // 85Blends 2.4.2 — at accessibility text sizes "Show All" moves under the title instead of sharing its
            // row: squeezed beside the title it wrapped one letter per line. Default sizes keep the single row.
            let stacksHeader = dynamicTypeSize.isAccessibilitySize
            let headerLayout = stacksHeader
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            headerLayout {
                HStack(spacing: 8) {
                    Image(systemName: "map.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppTheme.Colors.primaryGreen)

                    Text("Station Map")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                }

                if stacksHeader == false {
                    Spacer()
                }

                // 85Blends 2.4.2 Build 298 — whether anything is loaded at all (every valid live result, not
                // only the search area's), so narrowing to a radius with no station keeps Show All as in 297.
                if mappableStations.isEmpty == false || hasAnyLoadedLiveMapStation {
                    Button {
                        recenterMap()
                        AppHaptics.selection()
                    } label: {
                        Label("Show All", systemImage: "scope")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(AppTheme.Colors.cardBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            if let inRadius = classicMapCoordinatesInRadius, isSearchingLive == false {
                Text(liveSearch.countLabel(shown: inRadius.count, radiusMiles: selectedRadiusMiles).text)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.Colors.textSecondary)
            }

            ZStack(alignment: .bottomLeading) {
                Map(position: $mapPosition, interactionModes: .all) {
                    if locationManager.isAuthorizedForUserLocation {
                        UserAnnotation()
                    }

                    ForEach(mappableStations) { station in
                        Annotation(station.name, coordinate: station.coordinate, anchor: .bottom) {
                            Button {
                                selectedMapStationID = station.id
                                AppHaptics.selection()
                            } label: {
                                StationMapPin(isSelected: selectedMapStationID == station.id)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    ForEach(liveMapStations) { station in
                        Annotation(station.name, coordinate: CLLocationCoordinate2D(latitude: station.latitude, longitude: station.longitude), anchor: .bottom) {
                            LiveStationMapPin()
                        }
                    }
                }
                .mapStyle(.standard)
                // A pan or zoom by the driver cancels any fit armed earlier (positionedByUser is false after a programmatic move).
                .onMapCameraChange(frequency: .onEnd) { _ in
                    if mapPosition.positionedByUser { handleUserMovedMap() }
                }

                if showsMapSearchEmptyState {
                    // 85Blends 2.4.2 — same no-results / Retry state as the Pro map, using
                    // this map's own radius options (Free can widen to 100 mi).
                    StationsSearchEmptyState(
                        outcome: liveSearch.outcome,
                        message: liveSearchError,
                        selectedRadius: $selectedRadius,
                        radiusOptions: radiusOptions,
                        onRetry: retryLiveSearch,
                        isCompact: true
                    )
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if mappableStations.isEmpty, hasAnyLoadedLiveMapStation == false {
                    Text("Enable location or search nearby E85 to center the map near you.")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.Colors.textSecondary)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(10)
                }
            }
            .frame(height: height)
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { updateClassicMapViewport(proxy.size) }
                    .onChange(of: proxy.size) { _, newSize in updateClassicMapViewport(newSize) }
            })
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
            )
            .overlay(alignment: .topTrailing) {
                Button {
                    // Deliberately does NOT touch pendingLiveSearchReason — this button only
                    // wants to recenter the map (via the unconditional centerMap(on:) in the
                    // .onChange(of: locationManager.latestCoordinate) handler above), never to
                    // silently cancel an unrelated automatic/manual search that may already be
                    // genuinely awaiting this exact same coordinate fix.
                    // 85Blends 2.4.2 — reuses the Pro map's recenter: centers on the known
                    // location right away (requesting a fresh fix only when it's stale), so My
                    // Location works even when the driver hasn't moved since the last fix.
                    premiumRecenterOnUser()
                } label: {
                    Image(systemName: "location.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppTheme.Colors.primaryGreen)
                        .frame(width: 32, height: 32)
                        .background(AppTheme.Colors.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                }
                .buttonStyle(.plain)
                .padding(8)
            }

            if let selectedMapStation {
                selectedMapStationCard(selectedMapStation)
            }

            if locationManager.authorizationDenied {
                Text("Location access is off. Enable it in Settings to center the map near you.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.Colors.textSecondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.elevatedCardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var locationSearchCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "map.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.Colors.primaryGreen)

                Text("Trip Planner")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.textSecondary)

                Text("· Plan E85 stops before you leave.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.Colors.textMuted)
            }

            // 85Blends 2.4.2: at accessibility text sizes the Search button goes under the field instead of
            // beside it; squeezed beside the field it broke mid-word ("Searc/h"). Default sizes keep one row.
            let searchRowLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            searchRowLayout {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Colors.textSecondary)

                    TextField("Search city, state, or ZIP", text: $locationSearchText)
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($isTripPlannerFieldFocused)
                        .onSubmit { searchStationsNearTypedLocation() }

                    if locationSearchText.isEmpty == false {
                        Button {
                            locationSearchText = ""
                            locationSearchValidationMessage = nil
                            isTripPlannerFieldFocused = false
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(AppTheme.Colors.textMuted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search text")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(AppTheme.Colors.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(
                            locationSearchValidationMessage != nil
                                ? AppTheme.Colors.warningRed.opacity(0.6)
                                : AppTheme.Colors.borderColor,
                            lineWidth: 1
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                Button {
                    isTripPlannerFieldFocused = false
                    searchStationsNearTypedLocation()
                } label: {
                    Group {
                        if isGeocodingLocation {
                            ProgressView()
                                .tint(AppTheme.Colors.textPrimary)
                                .frame(width: 20, height: 20)
                        } else {
                            Text("Search")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .foregroundStyle(AppTheme.Colors.textPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(AppTheme.Colors.primaryGreen)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isGeocodingLocation || isSearchingLive)
            }

            if let msg = locationSearchValidationMessage {
                Text(msg)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.Colors.warningRed)
                    .padding(.horizontal, 2)
            }
        }
        .padding(14)
        .background(AppTheme.Colors.surfaceElevated)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private var activeTripBanner: some View {
        if case .typedLocation(let name) = stationSearchSource {
            HStack(spacing: 10) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.primaryGreen)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Searching Near")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.textSecondary)

                    Text(name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    clearTrip()
                } label: {
                    Text("Clear Trip")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(AppTheme.Colors.cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.Colors.primaryGreen.opacity(0.10))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(AppTheme.Colors.primaryGreen.opacity(0.35), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func clearTrip() {
        liveSearchTask?.cancel()
        typedLocationSearchTask?.cancel()
        liveStations = []
        liveSearchError = nil
        isSearchingLive = false
        pendingLiveSearchReason = nil
        // See the identical fix/comment in .onDisappear -- cancelling typedLocationSearchTask
        // here without this would leave isGeocodingLocation stuck true if a typed-location
        // geocode was still in flight when Clear Trip was tapped.
        isGeocodingLocation = false
        stationSearchSource = .currentLocation
        // 85Blends 2.4.2 — the typed search's center no longer applies; fall back to the driver.
        liveSearch.reset()
        stationListFilter = .all
        AppHaptics.selection()
        // PR #53 — returning to current-location mode after an explicit typed-location
        // search deserves a fresh initial framing (section 14); liveStations was just
        // cleared above, so this immediately reapplies the ~10-mile user-only fallback view
        // rather than leaving the old typed-location camera in place.
        premiumNearbyFramingState = .pending
        applyInitialPremiumNearbyFramingIfNeeded()
        // 85Blends 2.4.2 — Clear returns to the driver: empty the typed place and load nearby
        // results through the normal nearby search, so the count and fit describe the driver's
        // area instead of an empty list that would read as "0 stations".
        locationSearchText = ""
        lastSubmittedLocationText = nil
        awaitingMyLocationFix = false
        // Clear never requests location permission and never raises "Location Access Denied" — that belongs only to
        // the explicit Find Nearby / My Location controls (see ClearSearchOutcome).
        let outcome = ClearSearchOutcome.resolve(
            authorization: .init(locationManager.authorizationStatus),
            hasUsableFix: locationManager.latestCoordinate.map { isValidCoordinate(latitude: $0.latitude, longitude: $0.longitude) } ?? false,
            hasCachedNearby: stationsSearchStore.snapshot != nil
        )
        switch outcome {
        case .loadNearby:
            searchNearbyStations()
        case .awaitFix:
            // Already authorized, so this cannot prompt. Treated like the explicit nearby wait so the fix, when it
            // arrives, searches and frames the driver's area.
            pendingLiveSearchReason = .manualNearby
            locationManager.requestUserLocation()
        case .restoreCached:
            hydrateFromRecentSearchCacheIfNeeded()
            applyCameraCommand(cameraState.handle(.explicitFitNow(.newSearch)))
        case .showTypedSearchPrompt:
            _ = cameraState.handle(.explicitFitNow(.newSearch))
        }
    }

    private func searchStationsNearTypedLocation() {
        let trimmed = locationSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            locationSearchValidationMessage = "Enter a city, state, or ZIP code to search."
            return
        }

        // A new typed-location search always supersedes a still-in-flight one — mirrors
        // fetchLiveStations()'s own cancel-then-check pattern below, so a stale geocode result
        // can never mutate state after being superseded or after this view disappears.
        typedLocationSearchTask?.cancel()

        locationSearchValidationMessage = nil
        lastSubmittedLocationText = trimmed
        isGeocodingLocation = true
        liveSearchError = nil
        AppHaptics.selection()

        typedLocationSearchTask = Task { @MainActor in
            defer {
                // Runs on every exit from this closure (fall-through, or any early `return`
                // below) — guaranteeing the task handle is always cleared on a genuine
                // completion. Skipped when cancelled, so a superseded task's cleanup can never
                // stop a NEWER task's still-in-progress spinner or clear the newer task's own
                // handle out from under it.
                if Task.isCancelled == false {
                    isGeocodingLocation = false
                    typedLocationSearchTask = nil
                }
            }
            do {
                let placemarks = try await CLGeocoder().geocodeAddressString(trimmed)
                guard Task.isCancelled == false else { return }
                guard let placemark = placemarks.first, let location = placemark.location else {
                    liveSearchError = "Couldn't find that location. Try a city/state or ZIP code."
                    return
                }
                let coordinate = location.coordinate
                guard isValidCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude) else {
                    liveSearchError = "The location returned invalid coordinates. Try a different search."
                    return
                }
                let parts = [placemark.locality, placemark.administrativeArea]
                    .compactMap { $0 }
                    .filter { $0.isEmpty == false }
                let displayName = parts.isEmpty ? trimmed : parts.joined(separator: ", ")
                stationSearchSource = .typedLocation(name: displayName)
                stationListFilter = .nearby
                centerMap(on: coordinate)
                // Deliberately typed-location, not current-location — fetchLiveStations() below
                // only records into stationsSearchStore (the current-location nearby-search
                // cache) when stationSearchSource == .currentLocation, so this can never poison
                // that cache with a typed-location result. See stationsSearchStore's own header.
                fetchLiveStations(at: coordinate, limit: 50, camera: .explicit(.newSearch))
            } catch let clError as CLError {
                guard Task.isCancelled == false else { return }
                switch clError.code {
                case .geocodeFoundNoResult:
                    liveSearchError = "We couldn't find \"\(trimmed)\". Try a city, state, or ZIP code."
                case .network:
                    liveSearchError = "Location search failed. Check your connection and try again."
                default:
                    liveSearchError = "We couldn't find that location. Try a city, state, or ZIP code."
                }
            } catch {
                guard Task.isCancelled == false else { return }
                liveSearchError = "We couldn't find that location. Try a city, state, or ZIP code."
            }
        }
    }

    private var findNearbyButton: some View {
        Button {
            searchNearbyStations()
        } label: {
            HStack(spacing: 8) {
                if isSearchingLive {
                    ProgressView()
                        .tint(AppTheme.Colors.textPrimary)
                } else {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                }
                Text(isSearchingLive ? "Searching…" : "Find Nearby E85")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppTheme.Colors.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(AppTheme.Colors.primaryGreen)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isSearchingLive)
    }

    private var liveSearchLoadingCard: some View {
        HStack(spacing: 12) {
            ProgressView()
                .tint(AppTheme.Colors.primaryGreen)

            VStack(alignment: .leading, spacing: 4) {
                Text("Searching nearby E85 stations")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.textPrimary)

                Text("Using your current location and the \(selectedRadius) radius.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.Colors.textSecondary)
            }

            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.elevatedCardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func communitySyncMessageRow(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "person.3.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(AppTheme.Colors.stationYellow)

            Text(message)
                .font(.caption)
                .foregroundStyle(AppTheme.Colors.textSecondary)
        }
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private func selectedMapStationCard(_ station: SavedStationMapItem) -> some View {
        let community = selectedMapStationCommunityPrice(for: station)
        // 85Blends 2.4.2: at accessibility text sizes the date goes under the name instead of beside it, where
        // the station name broke mid-word ("Chevr/on"). Default sizes keep the single row.
        let stacksPreview = dynamicTypeSize.isAccessibilitySize
        let previewLayout = stacksPreview
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))

        previewLayout {
            VStack(alignment: .leading, spacing: 4) {
                Text(station.name.isEmpty ? "Unnamed Station" : station.name)
                    .font(.headline)
                    .foregroundStyle(AppTheme.Colors.textPrimary)

                if station.lastKnownE85Price > 0 {
                    Text("Last E85 \(station.lastKnownE85Price.currencyText)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.primaryGreen)

                    if let community {
                        Text("Community \(community.price.currencyText) · \(community.daysAgoText)")
                            .font(.caption)
                            .foregroundStyle(AppTheme.Colors.textSecondary)
                    }
                } else if let community {
                    Text("Community E85 \(community.price.currencyText)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.primaryGreen)

                    Text("Reported \(community.daysAgoText)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.Colors.textSecondary)
                } else {
                    Text("No E85 price saved yet")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Colors.textSecondary)
                }
            }

            if stacksPreview == false {
                Spacer()
            }

            Text(station.lastUpdated.formatted(date: .abbreviated, time: .omitted))
                .font(.caption)
                .foregroundStyle(AppTheme.Colors.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(AppTheme.Colors.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func selectedMapStationCommunityPrice(for mapItem: SavedStationMapItem) -> (price: Double, daysAgoText: String)? {
        guard let fuelStation = stations.first(where: { $0.persistentModelID == mapItem.id }),
              let summary = communitySummary(for: fuelStation),
              let latestPrice = summary.latestPrice,
              let latestReportedAt = summary.latestReportedAt else {
            return nil
        }
        let days = Calendar.current.dateComponents([.day], from: latestReportedAt, to: .now).day ?? 0
        let daysText = days == 0 ? "today" : days == 1 ? "1 day ago" : "\(days) days ago"
        return (price: latestPrice, daysAgoText: daysText)
    }

    private var infoAlertBinding: Binding<Bool> {
        Binding(
            get: { infoMessage != nil },
            set: { isPresented in
                if isPresented == false {
                    infoMessage = nil
                }
            }
        )
    }

    private func updateStation(_ station: FuelStation, from draft: StationDraft) {
        if draft.lastKnownE85Price != 0, StationDataValidation.isValidPrice(draft.lastKnownE85Price) == false {
            infoMessage = "Enter a valid E85 price greater than $0 (or leave it at $0 if unknown)."
            return
        }

        if let latitude = draft.latitude, let longitude = draft.longitude,
           StationDataValidation.isValidCoordinate(latitude: latitude, longitude: longitude) == false {
            infoMessage = "Enter a valid latitude (-90 to 90) and longitude (-180 to 180)."
            return
        }

        station.name = draft.name
        station.address = draft.address
        station.city = draft.city
        station.state = draft.state
        station.zipCode = draft.zipCode
        station.latitude = draft.latitude
        station.longitude = draft.longitude
        // 85Blends 2.4.2 — only a changed price restarts the price's age.
        if StationSavedPriceAgeText.editRestartsPriceAge(oldPrice: station.lastKnownE85Price, newPrice: draft.lastKnownE85Price) {
            station.lastUpdated = .now
        }
        station.lastKnownE85Price = draft.lastKnownE85Price
        station.notes = draft.notes
        station.isFavorite = draft.isFavorite
        station.updatedAt = .now
        do {
            try modelContext.save()
            AppHaptics.success()
        } catch {
            #if DEBUG
            print("[85Blends] StationsView: station update save failed:", error)
            #endif
            infoMessage = "Couldn't save changes. Please try again."
        }
        refreshCommunityPricePreviews()
    }

    private func toggleFavorite(_ station: FuelStation) {
        station.isFavorite.toggle()
        station.updatedAt = .now
        do {
            try modelContext.save()
            AppHaptics.selection()
        } catch {
            #if DEBUG
            print("[85Blends] StationsView: favorite toggle save failed:", error)
            #endif
            infoMessage = "Couldn't save changes. Please try again."
        }
        refreshCommunityPricePreviews()
    }

    private func confirmDeletion() {
        guard let stationPendingDeletion else { return }
        modelContext.delete(stationPendingDeletion)
        do {
            try modelContext.save()
            AppHaptics.warning()
        } catch {
            #if DEBUG
            print("[85Blends] StationsView: station deletion save failed:", error)
            #endif
            infoMessage = "Couldn't save changes. Please try again."
        }
        self.stationPendingDeletion = nil
        refreshCommunityPricePreviews()
    }

    /// The location button (32 pt + 8 pt margin) is the only control over the Free map; its column stays clear.
    private func updateClassicMapViewport(_ size: CGSize) {
        let next = StationsMapViewport(size: size, topInset: 0, bottomInset: 0, leadingInset: 0, trailingInset: 40)
        if next != classicMapViewport { classicMapViewport = next }
    }

    private func recenterMap() {
        // 85Blends 2.4.2 — fit only the stations within the selected radius of the active
        // search center (the same list the station count shows). Falls through to the old
        // fit-every-pin behavior only when no center is known yet.
        if let center = mapFitCenter, let inRadius = classicMapCoordinatesInRadius {
            selectedMapStationID = nil
            mapPosition = .region(StationsMapFit.region(
                center: center,
                radiusMiles: selectedRadiusMiles,
                stationCoordinates: inRadius,
                viewport: classicMapViewport,
                marker: .classic
            ))
            return
        }

        // Union of saved station pins + live nearby pins.
        let allCoordinates: [CLLocationCoordinate2D] =
            mappableStations.map(\.coordinate) +
            liveMapStations.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }

        guard allCoordinates.isEmpty == false else {
            selectedMapStationID = nil
            // Fallback: user location → neutral US overview.
            if let userCoord = locationManager.latestCoordinate?.clCoordinate,
               locationManager.isAuthorizedForUserLocation {
                centerMap(on: userCoord)
            } else {
                mapPosition = .region(StationsView.neutralUSRegion)
            }
            return
        }

        if allCoordinates.count == 1 {
            mapPosition = .region(MKCoordinateRegion(
                center: allCoordinates[0],
                span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
            ))
            if mappableStations.count == 1 {
                selectedMapStationID = mappableStations.first?.id
            }
            return
        }

        let latitudes = allCoordinates.map(\.latitude)
        let longitudes = allCoordinates.map(\.longitude)

        guard
            let minLatitude = latitudes.min(),
            let maxLatitude = latitudes.max(),
            let minLongitude = longitudes.min(),
            let maxLongitude = longitudes.max()
        else { return }

        let latitudePadding = max((maxLatitude - minLatitude) * 0.35, 0.05)
        let longitudePadding = max((maxLongitude - minLongitude) * 0.35, 0.05)

        mapPosition = .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: (minLatitude + maxLatitude) / 2,
                longitude: (minLongitude + maxLongitude) / 2
            ),
            span: MKCoordinateSpan(
                latitudeDelta: (maxLatitude - minLatitude) + latitudePadding,
                longitudeDelta: (maxLongitude - minLongitude) + longitudePadding
            )
        ))
    }

    private func searchNearbyStations() {
        guard isSearchingLive == false else { return }
        // An explicit nearby search supersedes a typed-place lookup still running: its late answer must not replace this.
        typedLocationSearchTask?.cancel()
        isGeocodingLocation = false
        liveSearchError = nil
        // PR #53 — only reset the initial-framing state when this call is actually resuming
        // current-location mode from an active typed-location search (section 14); an
        // ordinary manual refresh that was already in current-location mode must not reset
        // it, or every tap of this button (also the premium map's own header refresh) would
        // re-snap the camera, violating the "no repeated snapping" requirement.
        if case .typedLocation = stationSearchSource {
            premiumNearbyFramingState = .pending
        }
        stationSearchSource = .currentLocation
        // 85Blends 2.4.2 — returning to a current-location search: measure from the driver
        // until fetchLiveStations(at:) records the new search center.
        liveSearch.reset()

        if let coordinate = locationManager.latestCoordinate {
            let userCoordinate = coordinate.clCoordinate
            guard isValidCoordinate(latitude: userCoordinate.latitude, longitude: userCoordinate.longitude) else {
                liveStations = []
                liveSearchError = "Current location is unavailable. Try again in a moment."
                liveSearch.failWithoutRequest()
                return
            }

            centerMap(on: userCoordinate)
            fetchLiveStations(at: userCoordinate, camera: .explicit(.newSearch))
            refreshPumpDetectionMonitoredStations(reason: "Find Nearby E85 tapped")
        } else if locationManager.authorizationDenied {
            pendingLiveSearchReason = nil
            locationDeniedAlert = true
        } else {
            pendingLiveSearchReason = .manualNearby
            locationManager.requestUserLocation()
        }
    }

    /// Whether the ordinary `latestCoordinate` `.onChange` above should treat this fix as
    /// meaningful travel, not GPS jitter, and trigger a live re-fetch — the "app active"
    /// half of the Nearby E85 widget's location-follow behavior (the background half is
    /// NearbyE85LocationRefreshCoordinator, which applies the exact same hybrid policy against
    /// the same cached snapshot). Deliberately compares against the widget's own last-published
    /// coordinate (not any StationsView-local state) so both paths agree on what's worth a
    /// refresh, and deliberately skips when a typed-location search is active or a fetch is
    /// already in flight — identical guards to shouldPerformAutomaticNearbySearch() below.
    ///
    /// Reuses NearbyE85LocationRefreshCoordinator.reposition(...) — the same cheap,
    /// network-free distance recompute the background path uses — purely to find out what the
    /// presentation *would* look like from here with the currently-known stations, so this can
    /// apply the exact same nearest-station/cluster/distance-change rules before deciding
    /// whether a full authoritative live re-fetch is actually worth doing.
    private func shouldRefreshNearbyE85ForLocationChange(_ coordinate: StationCoordinate) -> Bool {
        guard stationSearchSource == .currentLocation else { return false }
        guard isSearchingLive == false, pendingLiveSearchReason == nil else { return false }
        let now = Date.now
        let cached = NearbyE85Cache().read(now: now)
        let quality = NearbyE85LocationAcceptance.fixQuality(
            newLatitude: coordinate.latitude, newLongitude: coordinate.longitude,
            newHorizontalAccuracyMeters: locationManager.latestHorizontalAccuracyMeters ?? -1,
            newTimestamp: locationManager.latestFixTimestamp ?? now,
            previousLatitude: cached?.userLatitude, previousLongitude: cached?.userLongitude,
            previousAcceptedAt: cached?.locationAt, now: now)
        guard quality == .acceptable else { return false }
        guard let cached, cached.state == .ready else { return true } // nothing published yet — worth a first search
        guard let repositioned = NearbyE85LocationRefreshCoordinator.reposition(
            cached: cached, newLatitude: coordinate.latitude, newLongitude: coordinate.longitude,
            locationAt: locationManager.latestFixTimestamp ?? now) else {
            return true // moved out of range of every previously-known station — worth a full re-search
        }
        let movedMiles = cached.userCoordinate.map {
            NearbyE85LocationAcceptance.distanceMiles(fromLatitude: $0.latitude, longitude: $0.longitude,
                                                       toLatitude: coordinate.latitude, longitude: coordinate.longitude)
        }
        let decision = NearbyE85LocationAcceptance.publishDecision(
            movedMiles: movedMiles,
            timeSinceLastAccepted: cached.locationAt.map { now.timeIntervalSince($0) },
            timeSinceLastPublish: now.timeIntervalSince(cached.updatedAt),
            previousNearestStationID: cached.stations.first?.id, newNearestStationID: repositioned.stations.first?.id,
            previousNearestDistanceMiles: cached.stations.first?.distanceMiles,
            newNearestDistanceMiles: repositioned.stations.first?.distanceMiles,
            previousStationIDs: Set(cached.stations.map(\.id)), newStationIDs: Set(repositioned.stations.map(\.id)))
        return decision == .publish
    }

    /// Whether the tab-open auto-trigger (see performAutomaticNearbySearchIfNeeded()) should
    /// perform a nearby search right now. False whenever an explicit typed-location Trip
    /// Planner search is active (that's deliberate user intent this trigger must never
    /// override), a search is already in flight or pending, or the last current-location
    /// search happened within `autoNearbySearchCooldown`.
    private func shouldPerformAutomaticNearbySearch() -> Bool {
        guard stationSearchSource == .currentLocation else { return false }
        guard isSearchingLive == false, pendingLiveSearchReason == nil else { return false }
        // Backed by the shared, session-scoped store (not view-local @State) so this cooldown
        // survives Stations view-state churn — see StationsRecentSearchStore.
        // A search cancelled before it answered (the driver left the tab) has already withdrawn its stamp, so it does
        // not hold this cooldown — see StationsRecentSearchStore.withdrawUnsettledCurrentLocationSearchAttempt().
        return stationsSearchStore.suppressesAutomaticSearch(now: .now, cooldown: Self.autoNearbySearchCooldown) == false
    }

    /// UX improvement — automatically populates the Nearby E85 feed when the Stations tab
    /// becomes active, instead of requiring a manual "Find Nearby E85" tap every time. Mirrors
    /// searchNearbyStations()'s own location-availability branching (already-available
    /// coordinate vs. request-then-wait-for-the-.onChange-handler vs. denied), with the
    /// differences an automatic, non-user-initiated trigger needs:
    ///   1. Denied/restricted authorization silently no-ops instead of presenting
    ///      locationDeniedAlert — an alert popping up on every tab open, with no tap to
    ///      explain it, is exactly the kind of disruptive behavior this feature must avoid.
    ///      The existing "Find Nearby E85" button (and its alert, when tapped) is unchanged.
    ///   2. Gated by shouldPerformAutomaticNearbySearch()'s cooldown, so switching tabs
    ///      repeatedly reuses the existing results instead of re-fetching every time.
    ///   3. 2.3.2 release-prep fix — not-yet-determined authorization ALSO silently no-ops,
    ///      exactly like denied/restricted, rather than requesting user location. Only
    ///      `locationManager.isAuthorizedForUserLocation` (i.e. already `.authorizedWhenInUse`/
    ///      `.authorizedAlways`) may request a fresh fix from this automatic trigger — mirroring
    ///      CalculatorView.requestPumpModeLocationIfNeeded()'s existing guard for the identical
    ///      reason. Stations became the default launch tab in 2.3.2 (PR #55), so this function
    ///      now fires unconditionally on first appearance after onboarding/every cold launch,
    ///      not just when a user chose to tap into Stations — an automatic, non-tap-initiated
    ///      trigger must never itself produce the OS location-permission dialog. The explicit
    ///      "Find Nearby E85" button (searchNearbyStations(), above) is a real user action and
    ///      is unchanged: it still requests location — and therefore still prompts — regardless
    ///      of authorization status, including `.notDetermined`.
    /// `movesClassicCamera` is false when the driver returns to the tab: the refresh still runs on
    /// its normal schedule and updates stations and the count, but the Classic map keeps the
    /// camera the driver left (85Blends 2.4.2). The Pro map's framing has its own one-time guard.
    private func performAutomaticNearbySearchIfNeeded(movesClassicCamera: Bool = true) {
        guard shouldPerformAutomaticNearbySearch() else { return }

        if let coordinate = locationManager.latestCoordinate {
            let userCoordinate = coordinate.clCoordinate
            guard isValidCoordinate(latitude: userCoordinate.latitude, longitude: userCoordinate.longitude) else {
                return
            }
            // PR #53 — same premium/Classic split as the latestCoordinate onChange above.
            if usesPremiumStationsMapPresentation {
                applyInitialPremiumNearbyFramingIfNeeded()
            } else if movesClassicCamera, cameraState.allowsInitialAutoFrame {
                centerMap(on: userCoordinate)
            }
            fetchLiveStations(at: userCoordinate, camera: .automatic)
            refreshPumpDetectionMonitoredStations(reason: "Stations tab opened")
        } else if locationManager.isAuthorizedForUserLocation {
            pendingLiveSearchReason = .automaticNearby
            locationManager.requestUserLocation()
        }
        // Denied/restricted, or not yet determined: intentionally silent — see header comment
        // above. A not-yet-determined user must take an explicit action (e.g. "Find Nearby
        // E85") before this automatic tab-open trigger may prompt for location.
    }

    /// Stations instant-loading foundation (2.3.2, PR A) — hydrates `liveStations` synchronously
    /// from the shared, session-scoped StationsRecentSearchStore the moment this view appears,
    /// so a compatible recent nearby-search snapshot renders immediately instead of waiting for
    /// a fresh Core Location fix + network round trip. Only ever populates an EMPTY
    /// `liveStations` — never overwrites already-loaded in-memory results from earlier in this
    /// same view's lifetime, so this can only improve a cold/first appearance, never regress an
    /// already-populated one.
    ///
    /// Purely a display hydration: it never marks the automatic-search cooldown itself (only a
    /// real fetchLiveStations() call does that, via
    /// stationsSearchStore.recordCurrentLocationSearchAttempt(at:)), so
    /// performAutomaticNearbySearchIfNeeded() immediately after this call still runs its own
    /// unchanged cooldown/authorization logic and decides, independently, whether a quiet
    /// background refresh is actually warranted right now — that existing gated auto-trigger IS
    /// this feature's "stale-while-refresh" refresh step, not a second mechanism.
    private func hydrateFromRecentSearchCacheIfNeeded() {
        guard stationSearchSource == .currentLocation else { return }
        guard liveStations.isEmpty else { return }

        let radiusValue = selectedRadiusMiles
        let coordinate = locationManager.latestCoordinate

        switch stationsSearchStore.compatibleSnapshot(near: coordinate, radiusMiles: radiusValue, now: .now) {
        case .fresh(let snapshot):
            // `.fresh` is ONLY ever returned when a real coordinate was already supplied and
            // matched within radius (compatibleSnapshot's own no-coordinate branch below always
            // returns `.staleButUsable`, never `.fresh`) — already GPS-validated, disk-restored
            // or not. Existing PR A/#48 session-cache behavior — completely unchanged (section 20).
            liveStations = recomputedDistances(for: snapshot.stations, from: coordinate)
            liveSearch.markLoadedFromCache()
            return
        case .staleButUsable(let snapshot):
            // Gate-fix (adversarial audit finding) — compatibleSnapshot's own no-coordinate
            // branch returns `.staleButUsable` for ANY snapshot <=30 minutes old with no way to
            // tell "this process's own brief background gap" (PR A/#48's original, accepted
            // case — the process never stopped) apart from "this snapshot was restored from
            // disk after a full relaunch, possibly in a materially different place, minutes
            // ago" — only snapshotOrigin can. Trusting the latter outright here would let a
            // wrong-city preview slip past the persisted-preview tier's own GPS validation
            // entirely (isShowingUnvalidatedPersistedStations would never be set, so
            // validateProvisionalPersistedPreviewIfNeeded would later no-op even once real GPS
            // proved it wrong). A same-session snapshot (.currentSession) keeps the exact
            // existing PR A/#48 behavior, byte-identical; only a disk-restored snapshot with no
            // coordinate yet is redirected to the persisted-preview tier below instead —
            // compatibleSnapshot itself remains completely untouched either way (section 20).
            guard coordinate == nil, stationsSearchStore.snapshotOrigin == .restoredFromDisk else {
                liveStations = recomputedDistances(for: snapshot.stations, from: coordinate)
                liveSearch.markLoadedFromCache()
                return
            }
        case .incompatible, .none:
            break
        }

        // Cross-launch cache (2.3.2, PR #54, section 23) — no session-compatible snapshot was
        // available (most commonly: this IS a cold launch, and the restored disk snapshot is
        // older than compatibleSnapshot's own 30-minute session ceiling, though still within
        // the separate, more permissive persistentPreviewCeiling). Falls through to the
        // SEPARATE persisted-preview policy rather than ever widening compatibleSnapshot
        // itself. Section 26 — never show a persisted current-location preview once location
        // authorization is not currently granted, even though the file itself may still exist.
        guard locationManager.isAuthorizedForUserLocation else { return }

        switch stationsSearchStore.persistedPreviewCompatibility(near: coordinate, radiusMiles: radiusValue) {
        case .validated(let snapshot):
            // A coordinate was already known (e.g. the app-foreground prewarm) AND it matches
            // the restored snapshot's search center — hydrate immediately, already validated,
            // exactly like a normal session-compatible hit (section 24). The subsequent
            // applyInitialPremiumNearbyFramingIfNeeded()/recenterMap() call in .onAppear
            // already has both a real coordinate and populated station data at this point, so
            // no separate camera handling is needed here.
            liveStations = recomputedDistances(for: snapshot.stations, from: coordinate)
            liveSearch.markLoadedFromCache()
            isShowingUnvalidatedPersistedStations = false
        case .provisional(let snapshot):
            // The key cold-launch case (section 25): no coordinate yet to validate against.
            // Hydrate as PROVISIONAL — distances are shown using the persisted (uncorrected)
            // values, exactly as compatibleSnapshot's own no-coordinate branch already does for
            // the session cache; there is nothing better to compute against yet.
            liveStations = snapshot.stations
            liveSearch.markLoadedFromCache()
            isShowingUnvalidatedPersistedStations = true
            applyProvisionalPersistedPreviewFramingIfNeeded(center: snapshot.center.clCoordinate)
        case .incompatibleLocation:
            // A coordinate was already known and proves the restored snapshot belongs to a
            // materially different area (section 24) — never display it, and there is no
            // benefit to re-discovering the same known-wrong snapshot again this process
            // (section 30).
            stationsSearchStore.discardRestoredSnapshot()
        case .unavailable:
            break
        }
    }

    /// Cross-launch cache (2.3.2, PR #54, sections 33-34) — camera-PREVIEW-ONLY anchor for the
    /// moment between a provisional disk-restored preview appearing and a real GPS fix
    /// arriving, so the premium map's initial camera doesn't linger on the North America
    /// neutral region while nothing else is known yet. The persisted snapshot's search center
    /// is used SOLELY as a temporary anchor for PR #53's own bounding-box helpers — it is NEVER
    /// treated as a real location fix (never assigned to locationManager.latestCoordinate,
    /// never used for Pump Mode/refreshPumpDetectionMonitoredStations). Classic needs no
    /// equivalent: recenterMap() already fits a bounding box around whatever
    /// mappableStations/liveMapStations exist regardless of user coordinate, so the
    /// provisional stations hydrated just above are already included the moment it next runs
    /// (section 35).
    ///
    /// Critically (section 34), this deliberately leaves premiumNearbyFramingState == .pending
    /// — never .framedWithStation — so applyInitialPremiumNearbyFramingIfNeeded() still runs
    /// its own real, GPS-driven framing (or upgrade) exactly once when a genuine coordinate
    /// arrives; this call is never a substitute for that one, only a placeholder until then.
    private func applyProvisionalPersistedPreviewFramingIfNeeded(center: CLLocationCoordinate2D) {
        guard usesPremiumStationsMapPresentation else { return }
        guard premiumNearbyFramingState == .pending else { return }
        guard cameraState.userMovedSinceFit == false else { return }

        let nearestStation = nearestPremiumStation(to: center)
        let coordinates = [center] + (nearestStation.map { [$0.coordinate] } ?? [])
        let region = initialFramingRegion(for: coordinates)
        withAnimation {
            mapPosition = .region(region)
        }
        // premiumNearbyFramingState deliberately left untouched at .pending — see header above.
    }

    /// Cross-launch cache (2.3.2, PR #54, section 28) — resolves a provisional disk-restored
    /// preview against a REAL coordinate the moment one arrives. Called from
    /// .onChange(of: locationManager.latestCoordinate) BEFORE that handler's own premium
    /// framing/centerMap/fetch logic (the ordering the task calls out as CRITICAL), so a
    /// provisional preview is always resolved before anything downstream relies on it. A
    /// complete no-op whenever no provisional preview is currently onscreen — this never
    /// touches an ordinary already-live, already-validated, or typed-location `liveStations`.
    private func validateProvisionalPersistedPreviewIfNeeded(against coordinate: StationCoordinate) {
        guard isShowingUnvalidatedPersistedStations else { return }
        guard stationSearchSource == .currentLocation else { return }

        switch stationsSearchStore.persistedPreviewCompatibility(near: coordinate, radiusMiles: selectedRadiusMiles) {
        case .validated:
            // CASE A (section 28) — compatible: keep the provisional stations, just recompute
            // their distances from the now-known real coordinate, and clear the provisional
            // flag. The caller's own subsequent applyInitialPremiumNearbyFramingIfNeeded()/
            // centerMap(on:) then runs normally, with premiumNearbyFramingState still .pending
            // (see applyProvisionalPersistedPreviewFramingIfNeeded's header), so this is the
            // one real, GPS-driven PR #53 initial frame for this session.
            liveStations = recomputedDistances(for: liveStations, from: coordinate)
            isShowingUnvalidatedPersistedStations = false
        case .provisional, .incompatibleLocation, .unavailable:
            // CASE B (section 28) — a real coordinate was just supplied, so `.provisional`
            // itself is unreachable here in practice; grouped with the genuine mismatch/expiry
            // cases and handled identically and conservatively: clear ONLY the provisional
            // `liveStations` (never saved stations/favorites — section 29), clear the
            // provisional flag, discard the mismatched/expired restored snapshot from memory +
            // disk (section 30), and reset the premium map's one-time framing state so the
            // real current-location frame the caller runs immediately after this is never
            // mistaken for a redundant repeat (section 48's Phoenix -> Los Angeles case).
            liveStations = []
            liveSearch.clearCachedProvenance()
            isShowingUnvalidatedPersistedStations = false
            stationsSearchStore.discardRestoredSnapshot()
            premiumNearbyFramingState = .pending
        }
    }

    /// A cached snapshot can be reused after the user has moved (within the compatibility
    /// drift tolerance enforced by StationsRecentSearchStore.compatibleSnapshot), but every
    /// station's `distanceMiles` was computed by the NREL API relative to the OLD search
    /// center, not the user's current position — displaying it verbatim could understate or
    /// overstate a station's real distance by up to that same drift amount (and, since the
    /// nearby list sorts by this field, could even show the wrong station as "closest").
    /// Recomputing it here — straight-line distance from the current coordinate, matching the
    /// same meters-per-mile conversion StationsRecentSearchStore already uses — keeps both the
    /// displayed figures and the sort order accurate to the user's real position instead of
    /// silently showing a stale number with no staleness indication. Falls back to the cached
    /// (uncorrected) values only when no current coordinate is available at all — there is
    /// nothing better to compute against in that case.
    private func recomputedDistances(for stations: [LiveFuelStation], from coordinate: StationCoordinate?) -> [LiveFuelStation] {
        guard let coordinate else { return stations }
        let userLocation = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)

        return stations.map { station in
            guard isValidCoordinate(latitude: station.latitude, longitude: station.longitude) else {
                return station
            }
            let stationLocation = CLLocation(latitude: station.latitude, longitude: station.longitude)
            let recomputedMiles = userLocation.distance(from: stationLocation) / 1609.34
            return LiveFuelStation(
                name: station.name,
                address: station.address,
                city: station.city,
                state: station.state,
                zip: station.zip,
                latitude: station.latitude,
                longitude: station.longitude,
                distanceMiles: recomputedMiles,
                phone: station.phone,
                accessHours: station.accessHours,
                dateLastConfirmed: station.dateLastConfirmed,
                fuelTypeCode: station.fuelTypeCode
            )
        }
    }

    /// Pull-to-refresh — see the `.refreshable` modifier in `stationsContent`.
    /// searchNearbyStations() already always searches immediately regardless of
    /// stationsSearchStore.lastCurrentLocationSearchAt (only
    /// shouldPerformAutomaticNearbySearch() ever consults that cooldown), so this needs no
    /// separate bypass to satisfy "pull-to-refresh always forces a refresh."
    private func performPullToRefresh() async {
        searchNearbyStations()
        // .refreshable's own spinner only needs to bridge the moment until the existing
        // liveSearchLoadingCard takes over as the ongoing indicator — kept short so the two
        // never visibly stack into "repeated spinners."
        try? await Task.sleep(nanoseconds: 400_000_000)
    }

    /// Feeds the current saved-station list into Automatic Pump Detection's monitor
    /// refresh — the service itself decides (via movement/authorization gates) whether a
    /// real rebuild is warranted, so this is safe to call from every location update.
    private func refreshPumpDetectionMonitoredStations(reason: String) {
        let snapshots = stations.map {
            SavedStationSnapshot(name: $0.name, latitude: $0.latitude, longitude: $0.longitude, address: $0.address)
        }
        pumpDetectionService.refreshMonitoredStations(savedStations: snapshots, reason: reason)
    }

    private func centerMap(on coordinate: CLLocationCoordinate2D) {
        let region = MKCoordinateRegion(
            center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
        )
        withAnimation {
            mapPosition = .region(region)
        }
    }

    private func handleAuthorizationStatusChange(_ status: CLAuthorizationStatus) {
        guard status == .denied || status == .restricted else { return }

        // Phase 3C — only an explicit Stations request still waiting on location may alert; a denial made elsewhere
        // (another tab's prompt, the Settings app) no longer arms an alert that appears on a later passive visit.
        let presentsAlert = StationsLocationDeniedAlertPolicy.presentsAlert(
            afterChangeTo: .init(status),
            explicitNearbySearchPending: pendingLiveSearchReason == .manualNearby,
            myLocationPending: awaitingMyLocationFix)
        pendingLiveSearchReason = nil
        awaitingMyLocationFix = false
        if presentsAlert {
            locationDeniedAlert = true
        }

        // Cross-launch cache (2.3.2, PR #54, section 42) — a provisional disk-restored preview
        // must not keep presenting as "nearby"/"current" once location authorization is no
        // longer granted, even though it was never GPS-validated or invalidated by a location
        // mismatch. Saved stations/favorites are completely untouched — only the provisional
        // current-location `liveStations`. Also discards the restored snapshot from disk:
        // once authorization is denied there is no near-term path back to validating it, and
        // section 42 itself prefers deleting it outright for privacy/simplicity.
        if isShowingUnvalidatedPersistedStations {
            liveStations = []
            liveSearch.clearCachedProvenance()
            isShowingUnvalidatedPersistedStations = false
            stationsSearchStore.discardRestoredSnapshot()
        }

        if locationManager.latestCoordinate == nil, mappableStations.isEmpty, liveStations.isEmpty {
            mapPosition = .region(StationsView.neutralUSRegion)
        }
    }

    /// PR #48 blocker fix — closes out a pending nearby-search wait when the `requestLocation()`
    /// it was waiting on fails instead of succeeding. Before this, only the success path
    /// (`.onChange(of: locationManager.latestCoordinate)` above) ever consumed
    /// `pendingLiveSearchReason`; a failure like `.locationUnknown` (no `.onChange`-visible
    /// mutation on `StationLocationManager` at all under the old code) left it set forever —
    /// permanently blocking `shouldPerformAutomaticNearbySearch()` for the rest of the session
    /// once triggered by an automatic tab-open search, since that gate requires
    /// `pendingLiveSearchReason == nil`. Driven by `locationFailureRevision`, not
    /// `lastLocationFailureCode` alone, so two consecutive identical failures (e.g.
    /// `.locationUnknown` while parked in a garage) are each independently observable — see
    /// that property's own header on `StationLocationManager`.
    ///
    /// No-op when nothing is pending (a failure from Pump Mode's or the app-foreground
    /// prewarm's own `requestLocation()` call — the same underlying `CLLocationManager`,
    /// see `StationLocationManager`'s header — must not touch Stations' state). When
    /// something IS pending, consumes it exactly once (mirrors the success path's own
    /// single-consumption via `fetchLiveStations()`'s `pendingLiveSearchReason = nil`) and
    /// never touches `liveStations`, `mappableStations`, saved stations, community-price
    /// data, `isSearchingLive` (never true here — mutually exclusive with a pending reason;
    /// only `fetchLiveStations()` sets it, and it clears `pendingLiveSearchReason` first),
    /// `StationsRecentSearchStore` (no cooldown/timestamp write — a failure recorded no
    /// results and must not poison a future compatible-snapshot check or suppress a real
    /// retry), or `recentLiveStationCache`. Never auto-retries `requestUserLocation()`.
    ///
    /// A `.denied`/`.restricted` failure already flips `authorizationStatus`, which fires the
    /// separate `.onChange(of: locationManager.authorizationStatus)` above into
    /// `handleAuthorizationStatusChange()` — that path already clears
    /// `pendingLiveSearchReason` and presents `locationDeniedAlert`. Deferring to it here
    /// (instead of alerting again) avoids a duplicate alert regardless of which `onChange`
    /// SwiftUI happens to dispatch first, since `locationManager.authorizationDenied` already
    /// reflects the final state by the time either fires (both properties are mutated
    /// synchronously within the same `didFailWithError` call, before either `onChange` runs).
    private func handlePendingLocationFailureIfNeeded() {
        guard let reason = pendingLiveSearchReason else { return }
        pendingLiveSearchReason = nil

        guard locationManager.authorizationDenied == false else { return }

        switch reason {
        case .automaticNearby:
            // Silent — matches performAutomaticNearbySearchIfNeeded()'s own denied-authorization
            // silence above; an unprompted alert on a background tab-open trigger the user never
            // asked for is exactly the disruptive behavior that function's header already rules out.
            break
        case .manualNearby:
            // Reuses the exact wording searchNearbyStations()/fetchLiveStations() already show for
            // an unavailable current location, rather than introducing a new message or modal.
            liveSearchError = "Current location is unavailable. Try again in a moment."
        }
    }

    /// `radiusLabel` defaults to the selected radius; Retry passes the failed search's own radius.
    private func fetchLiveStations(at coordinate: CLLocationCoordinate2D, limit: Int = 20, radiusLabel requestedRadius: String? = nil,
                                   camera: SearchCameraArm = .none) {
        liveSearchTask?.cancel()

        guard isValidCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude) else {
            liveStations = []
            liveSearchError = "Current location is unavailable. Try again in a moment."
            liveSearch.failWithoutRequest()
            pendingLiveSearchReason = nil
            isSearchingLive = false
            return
        }

        pendingLiveSearchReason = nil
        isSearchingLive = true
        liveSearchError = nil
        // Captured at request time so this search's messages always describe the radius it asked for.
        let radiusLabel = requestedRadius ?? selectedRadius
        // Only this request may apply its answer; starting a newer search makes it stale.
        let request = liveSearch.begin(center: coordinate, radiusLabel: radiusLabel, limit: limit)
        // Arm the camera for THIS request only: when it resolves (and only if it is still the newest) the map frames
        // its results; a pan, a newer search or a stale answer cancels that.
        switch camera {
        case .none: break
        case .explicit(let reason): _ = cameraState.handle(.explicitSearchStarted(requestID: request.id, reason: reason))
        case .automatic: _ = cameraState.handle(.automaticSearchStarted(requestID: request.id))
        }

        // Auto-search cooldown stamp — only for current-location searches (manual tap, header
        // refresh, pull-to-refresh, or the automatic tab-open trigger all funnel through here
        // with stationSearchSource == .currentLocation). An explicit Trip Planner search
        // targets a different place entirely and must never suppress a later current-location
        // auto-search — see shouldPerformAutomaticNearbySearch(). Stamped at request start (not
        // on success) so a failing/offline search still suppresses immediate auto-retry spam —
        // matches the exact prior timing, just relocated into the shared, session-scoped store
        // so this cooldown survives Stations view-state churn — see StationsRecentSearchStore.
        let isCurrentLocationSearch = stationSearchSource == .currentLocation
        let accuracy = locationManager.latestHorizontalAccuracyMeters ?? -1
        let searchLocationAt = isCurrentLocationSearch && accuracy.isFinite && accuracy >= 0
            ? locationManager.latestFixTimestamp : nil
        let cooldownAttempt = isCurrentLocationSearch ? stationsSearchStore.recordCurrentLocationSearchAttempt(at: .now) : nil

        let radiusValue = request.radiusMiles
        let service = NLRStationService()

        liveSearchTask = Task { @MainActor in
            do {
                // 85Blends 2.4.1 — proxy search: full candidate set filtered/sorted/limited on device.
                let search = try await service.search(
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude,
                    radiusMiles: radiusValue,
                    limit: limit
                )
                // An older request finishing after a newer one started must not touch anything.
                guard Task.isCancelled == false, liveSearch.isCurrent(request) else { return }
                if let cooldownAttempt { stationsSearchStore.settleCurrentLocationSearchAttempt(cooldownAttempt) }
                let results = search.stations
                if !Self.replacesPreviousResults(coverageComplete: search.coverageComplete, isEmpty: results.isEmpty,
                                                 hasWarning: search.warning != nil) {
                    // An empty answer that is incomplete or a stale fallback is "unknown": keep the current list, both
                    // caches and the widget publisher input exactly as they were — never an authoritative "no stations".
                    liveSearchError = Self.liveSearchMessage(coverageComplete: search.coverageComplete, isEmpty: true,
                                                             radius: radiusLabel, place: stationSearchSource.displayName,
                                                             hasWarning: search.warning != nil)
                    // Unknown, not "no stations": the empty map offers Retry, and the count keeps
                    // describing whatever was loaded before as possibly incomplete.
                    liveSearch.fail(request)
                    applyCameraCommand(cameraState.handle(.searchFailed(requestID: request.id, isCurrent: true)))
                    refreshCommunityPricePreviews()
                } else {
                    // This device's search time. The app caches record when THIS device searched; the catalogue's own
                    // source time (older for a proxy cache hit) is not persisted in them and is never relabeled as new.
                    let fetchedAt = Date()
                    liveStations = results
                    liveSearch.succeed(request, stationCount: results.count,
                                       coverageComplete: search.coverageComplete && search.warning == nil,
                                       cappedByLimit: search.isCappedByLimit,
                                       farthestReturnedMiles: results.map(\.distanceMiles).max(),
                                       inRadiusTotal: search.inRadiusCount)
                    // Cross-launch cache (2.3.2, PR #54, section 39) — a real, fresh network result
                    // always fully supersedes any provisional disk-restored preview; explicit here
                    // as a safety net even though every reachable path already resolves this flag
                    // before a fetch can start (see validateProvisionalPersistedPreviewIfNeeded).
                    isShowingUnvalidatedPersistedStations = false
                    if let message = Self.liveSearchMessage(coverageComplete: search.coverageComplete, isEmpty: results.isEmpty,
                                                            radius: radiusLabel, place: stationSearchSource.displayName,
                                                            hasWarning: search.warning != nil,
                                                            canWiden: StationsMapFit.nextRadius(after: radiusLabel, in: radiusOptions) != nil) {
                        liveSearchError = message
                    }
                    // Shares this completed search with manually opened Pump Mode, so a
                    // station the user just found (but hasn't saved) can still be recognized
                    // if they're standing at it — see RecentLiveStationCache/PumpStationContextResolver.
                    // Replaces (rather than merges with) any previous search's results, and
                    // is not persisted — see RecentLiveStationCache's own documentation.
                    recentLiveStationCache.replace(with: results, fetchedAt: fetchedAt)
                    // Stations instant-loading foundation (2.3.2, PR A) — a SEPARATE, Stations-only
                    // cache from the Pump-Mode-owned RecentLiveStationCache write above; additive,
                    // never a replacement for it. Only for current-location searches, mirroring the
                    // cooldown-stamp guard above — a typed-location search must never poison this
                    // cache. See StationsRecentSearchStore's own header.
                    if isCurrentLocationSearch {
                        stationsSearchStore.recordCurrentLocationSearchResult(
                            stations: results,
                            center: StationCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude),
                            radiusMiles: radiusValue,
                            fetchedAt: fetchedAt,
                            locationAt: searchLocationAt
                        )
                    }
                    applyCameraCommand(cameraState.handle(.searchResolved(requestID: request.id, isCurrent: true)))
                    refreshCommunityPricePreviews()
                }
            } catch {
                guard Task.isCancelled == false, liveSearch.isCurrent(request) else { return }
                if let cooldownAttempt { stationsSearchStore.settleCurrentLocationSearchAttempt(cooldownAttempt) }
                if case NRELServiceError.catalogueNotConfigured = error {
                    liveSearchError = "Live station search is not available right now. Saved stations still work offline."
                } else if let urlError = error as? URLError,
                          urlError.code == .timedOut || urlError.code == .notConnectedToInternet {
                    liveSearchError = "Live station search is temporarily unavailable. Saved stations still work offline."
                } else {
                    liveSearchError = "Live station search failed. Saved stations still work offline."
                }
                // Earlier results stay on screen, no longer counted as a complete total. Retry
                // repeats this request (same center, radius and limit).
                liveSearch.fail(request)
                applyCameraCommand(cameraState.handle(.searchFailed(requestID: request.id, isCurrent: true)))
                refreshCommunityPricePreviews()
            }
            // PR #53 — after either outcome, give the premium map's one-time initial nearby
            // framing a chance to run/upgrade now that liveStations reflects this fetch's
            // actual result (empty or not). A no-op via its own internal guards for Classic, a
            // typed-location search, or a framing that already included a station.
            applyInitialPremiumNearbyFramingIfNeeded()
            isSearchingLive = false
            liveSearchTask = nil
        }
    }

    /// How a search takes part in camera framing (see StationsCameraState).
    private enum SearchCameraArm {
        /// Background or repeat searches: never frame.
        case none
        /// The driver asked: frame this search's results when it resolves.
        case explicit(StationsCameraState.Reason)
        /// An automatic search: frames only while nothing has framed the map and the driver has not panned.
        case automatic
    }

    private func handleUserMovedMap() {
        awaitingMyLocationFix = false
        _ = cameraState.handle(.userGesture)
    }

    private func applyCameraCommand(_ command: StationsCameraState.Command) {
        switch command {
        case .none:
            break
        case .fit:
            fitCameraToSearchArea()
        case .centerOnFirstFix:
            if let fix = locationManager.latestCoordinate?.clCoordinate,
               locationManager.isAuthorizedForUserLocation, usesPremiumStationsMapPresentation == false {
                centerMap(on: fix)
            }
        }
    }

    /// Frames the in-radius stations plus the search centre, clear of the Pro map's overlays. Falls back to the whole
    /// search circle when the area has no station, and does nothing when no centre is known yet.
    private func fitCameraToSearchArea() {
        guard let center = mapFitCenter, let inRadius = classicMapCoordinatesInRadius else { return }
        let region = StationsMapFit.searchFitRegion(
            center: center, radiusMiles: selectedRadiusMiles, stationCoordinates: inRadius,
            viewport: usesPremiumStationsMapPresentation ? premiumViewport : classicMapViewport,
            marker: usesPremiumStationsMapPresentation ? .pro : .classic
        )
        withAnimation { mapPosition = .region(region) }
        lastSearchAreaFit = StationsSearchAreaFitRecord(
            viewport: usesPremiumStationsMapPresentation ? premiumViewport : classicMapViewport,
            premium: usesPremiumStationsMapPresentation,
            region: region
        )
        // The explicit fit supersedes the one-time user+nearest-station frame.
        premiumNearbyFramingState = .framedWithStation
    }

    /// 85Blends 2.4.2 — re-applies the last search-area fit when the map's usable area changed under it: the Pro
    /// header grew with a larger text size, the map was first measured after the fit, or the map changed size. At
    /// the largest text sizes the header covers most of the Pro map, so a fit computed for the old header left pins
    /// hidden behind it. This is the SAME fit re-solved for the new space, never a new frame. It does nothing once
    /// the driver has panned or zoomed, or once anything else has moved the camera since that fit, and a change of
    /// the bottom card alone (selecting a station) never refits.
    private func refitSearchAreaIfViewportChanged(_ newViewport: StationsMapViewport, premium: Bool) {
        guard let last = lastSearchAreaFit, last.premium == premium,
              premium == usesPremiumStationsMapPresentation,
              cameraState.userMovedSinceFit == false,
              last.stillShows(mapPosition.region),
              last.needsRefit(for: newViewport) else { return }
        fitCameraToSearchArea()
    }

    /// Whether a search answer may replace the current results and caches: any answer with stations, or a complete
    /// empty answer from a successful refresh. An empty answer that is incomplete or a stale fallback never does.
    nonisolated static func replacesPreviousResults(coverageComplete: Bool, isEmpty: Bool, hasWarning: Bool = false) -> Bool {
        !isEmpty || (coverageComplete && !hasWarning)
    }

    /// Only a complete, empty answer may say "no stations". An incomplete answer keeps whatever real stations
    /// it found but says coverage couldn't be confirmed. nil = complete with stations (no message).
    /// `canWiden` is false at the largest radius the map offers, where suggesting a larger one would be wrong.
    nonisolated static func liveSearchMessage(coverageComplete: Bool, isEmpty: Bool, radius: String, place: String,
                                              hasWarning: Bool = false, canWiden: Bool = true) -> String? {
        // A stale fallback: whatever is shown is the catalogue's saved answer, and live search is temporarily down.
        if hasWarning {
            return isEmpty
                ? "Live station search is temporarily unavailable. Saved stations still work offline."
                : "Showing saved station results — live station search is temporarily unavailable."
        }
        if !coverageComplete {
            return isEmpty
                ? "Couldn't confirm E85 stations near \(place) right now. Saved stations still work offline."
                : "Showing the E85 stations found so far — coverage near \(place) couldn't be confirmed."
        }
        guard isEmpty else { return nil }
        return canWiden
            ? "No E85 stations found within \(radius) of \(place). Try selecting a larger radius above."
            : "No E85 stations found within \(radius) of \(place)."
    }

    private func isValidCoordinate(latitude: Double, longitude: Double) -> Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude) && (latitude != 0 || longitude != 0)
    }

    /// PR #51 final gate — every current call site is a unified Favorite flow (both pass
    /// `markFavorite: true`; grepped and confirmed no other call site exists), so `markFavorite`
    /// has no default — a future caller must state its intent explicitly rather than silently
    /// creating a non-favorite station from what is now exclusively a Favorite-labeled action.
    /// `isFavorite: markFavorite` is set directly in FuelStation's own initializer, so the
    /// persisted station is favorite from the moment it's inserted — no second lookup/toggle
    /// call, no window where the station exists but isn't yet favorite.
    ///
    /// The final pre-merge gate's one required product fix: this function used to end with
    /// `beginPriceUpdate(for: saved)`, automatically opening the price-update sheet on every
    /// successful save — inherited from the old, separate "Save" workflow. Now that the
    /// user-facing action is explicitly Favorite, an automatic price prompt is no longer
    /// appropriate: Favorite and Report/Update Price are independent intentions, and a user who
    /// wants to report a price can already tap the card's own explicit Report/Update button
    /// (premiumReportPrice/beginPriceUpdate, untouched). Removed entirely — not made
    /// conditional — since both remaining call sites are Favorite flows with no legitimate
    /// save-then-prompt case left anywhere in this codebase.
    private func saveLiveStation(_ station: LiveFuelStation, markFavorite: Bool) {
        if isLiveStationSaved(station) {
            infoMessage = "This station is already saved."
            AppHaptics.selection()
            return
        }

        let saved = FuelStation(
            name: station.name,
            address: station.address,
            city: station.city,
            state: station.state,
            zipCode: station.zip,
            latitude: station.latitude == 0 ? nil : station.latitude,
            longitude: station.longitude == 0 ? nil : station.longitude,
            isFavorite: markFavorite
        )
        modelContext.insert(saved)
        do {
            try modelContext.save()
        } catch {
            #if DEBUG
            print("[85Blends] StationsView: live station save failed:", error)
            #endif
            infoMessage = "Couldn't save station. Please try again."
            return
        }
        AppHaptics.success()
        refreshCommunityPricePreviews()
    }

    private func isLiveStationSaved(_ station: LiveFuelStation) -> Bool {
        stations.contains { savedStation in
            matchesSavedStation(savedStation, liveStation: station)
        }
    }

    private func matchesSavedStation(_ savedStation: FuelStation, liveStation: LiveFuelStation) -> Bool {
        let savedName = normalizedStationText(savedStation.name)
        let savedAddress = normalizedStationText(savedStation.address)
        let liveName = normalizedStationText(liveStation.name)
        let liveAddress = normalizedStationText(liveStation.address)

        if savedName.isEmpty == false,
           savedAddress.isEmpty == false,
           savedName == liveName,
           savedAddress == liveAddress {
            return true
        }

        guard
            let savedLatitude = savedStation.latitude,
            let savedLongitude = savedStation.longitude,
            isValidCoordinate(latitude: savedLatitude, longitude: savedLongitude),
            isValidCoordinate(latitude: liveStation.latitude, longitude: liveStation.longitude)
        else {
            return false
        }

        return abs(savedLatitude - liveStation.latitude) <= stationCoordinateTolerance &&
            abs(savedLongitude - liveStation.longitude) <= stationCoordinateTolerance
    }

    private func normalizedStationText(_ value: String) -> String {
        CommunityStationKey.normalizedText(value)
    }

    private func normalizedStationKey(for station: FuelStation) -> String? {
        normalizedStationKey(
            name: station.name,
            streetAddress: station.address,
            city: station.city,
            state: station.state,
            zip: station.zipCode,
            latitude: station.latitude,
            longitude: station.longitude
        )
    }

    private func normalizedStationKey(for station: LiveFuelStation) -> String? {
        // Zero here means "no coordinate" (LiveFuelStation.init(from:) defaults to 0/0 when NREL
        // supplies none) — mirrors StationPriceUpdateContext.live(_:)'s existing 0→nil
        // normalization so canonicalKey never mistakes NREL's missing-coordinate sentinel for a
        // real Null Island location.
        normalizedStationKey(
            name: station.name,
            streetAddress: station.address,
            city: station.city,
            state: station.state,
            zip: station.zip,
            latitude: station.latitude == 0 ? nil : station.latitude,
            longitude: station.longitude == 0 ? nil : station.longitude
        )
    }

    /// Every Community Pricing read AND write path in this view funnels through here — see
    /// CommunityStationKey.canonicalKey's own doc comment (CommunityPriceEligibility.swift) for
    /// the full address-vs-coordinate identity rule this now applies uniformly.
    private func normalizedStationKey(
        name: String,
        streetAddress: String,
        city: String,
        state: String,
        zip: String,
        latitude: Double?,
        longitude: Double?
    ) -> String? {
        CommunityStationKey.canonicalKey(
            name: name,
            streetAddress: streetAddress,
            city: city,
            state: state,
            zip: zip,
            latitude: latitude,
            longitude: longitude
        )
    }

    private func communitySummary(for station: FuelStation) -> CommunityPriceSummary? {
        guard let key = normalizedStationKey(for: station) else { return nil }
        return communityPriceSummaries[key]
    }

    private func communitySummary(for station: LiveFuelStation) -> CommunityPriceSummary? {
        guard let key = normalizedStationKey(for: station) else { return nil }
        return communityPriceSummaries[key]
    }

    private func communityEthanolSummary(for station: FuelStation) -> CommunityEthanolSummary? {
        guard let key = normalizedStationKey(for: station) else { return nil }
        return communityEthanolSummaries[key]
    }

    private func communityEthanolSummary(for station: LiveFuelStation) -> CommunityEthanolSummary? {
        guard let key = normalizedStationKey(for: station) else { return nil }
        return communityEthanolSummaries[key]
    }

    /// Only validated current-session, current-location results may cross into the widget.
    /// Typed searches and cold-launch provisional previews cannot relocate "nearby".
    private func publishNearbyWidgetSnapshot() {
        let now = Date.now
        guard let snapshot = NearbyE85Publisher.eligibleSearch(
            from: stationsSearchStore, isCurrentLocationSearch: stationSearchSource == .currentLocation,
            authorized: locationManager.isAuthorizedForUserLocation, coordinate: locationManager.latestCoordinate,
            fixTimestamp: locationManager.latestFixTimestamp, now: now),
            let searchLocationAt = snapshot.locationAt else { return }
        let items = recomputedDistances(for: snapshot.stations, from: snapshot.center).compactMap { live -> NearbyE85Station? in
            guard let key = normalizedStationKey(for: live) else { return nil }
            let saved = stations.first { matchesSavedStation($0, liveStation: live) }
            let community = saved.flatMap { communitySummary(for: $0) } ?? communitySummary(for: live)
            // Matches Stations' saved-first hierarchy; never invent a price from NLR data.
            let localPrice = NearbyE85Price.validated(saved?.lastKnownE85Price, reportedAt: saved?.lastUpdated, source: .saved, now: now)
            let communityPrice = NearbyE85Price.validated(community?.latestPrice, reportedAt: community?.latestReportedAt, source: .community, now: now)
            // Ethanol has no "saved" tier — it's community-reported only. validated(...) applies
            // the same 14-day freshness bar StationsView already uses before showing a community
            // ethanol reading, so the widget only ever receives readings that already qualify.
            let communityEthanol = saved.flatMap { communityEthanolSummary(for: $0) } ?? communityEthanolSummary(for: live)
            let ethanol = NearbyE85Ethanol.validated(percentage: communityEthanol?.latestPercentage,
                                                     reportedAt: communityEthanol?.latestReportedAt, now: now)
            return NearbyE85Station(id: key, name: live.name,
                                   address: [live.address, live.city, live.state, live.zip].filter { !$0.isEmpty }.joined(separator: ", "),
                                   latitude: live.latitude, longitude: live.longitude, distanceMiles: live.distanceMiles,
                                   price: localPrice ?? communityPrice, ethanol: ethanol,
                                   addressParts: .make(street: live.address, city: live.city, state: live.state, zip: live.zip))
        }
        NearbyE85Publisher.publish(.make(stations: items, radiusMiles: snapshot.radiusMiles,
                                         updatedAt: snapshot.fetchedAt, locationAt: searchLocationAt,
                                         userLatitude: snapshot.center.latitude, userLongitude: snapshot.center.longitude))
    }

    /// Refreshes the community price AND ethanol summaries for every saved and live station key in one pass.
    ///
    /// 85Blends 2.4.2 — reads through `CommunityPriceService.fetchCommunityLatest(keys:)` (the shared identity function when
    /// the backend has it, else the existing table reads), and applies each key on its own: a key that failed keeps what it
    /// showed, so one bad key no longer blanks every price. The banner appears only when every key failed.
    private func refreshCommunityPricePreviews() {
        publishNearbyWidgetSnapshot()
        communityPriceTask?.cancel()
        communityEthanolTask?.cancel()

        let keys = Set(
            stations.compactMap(normalizedStationKey(for:)) +
            liveStations.compactMap(normalizedStationKey(for:))
        )

        guard keys.isEmpty == false else {
            communityPriceSummaries = [:]
            communityPriceSyncMessage = nil
            communityEthanolSummaries = [:]
            communityEthanolSyncMessage = nil
            return
        }

        communityPriceTask = Task {
            let service: CommunityPriceService
            do {
                service = try CommunityReportFixture.makeService()
            } catch {
                guard Task.isCancelled == false else { return }
                await MainActor.run {
                    communityPriceSummaries = [:]
                    communityEthanolSummaries = [:]
                    if let serviceError = error as? CommunityPriceServiceError, case .notConfigured = serviceError {
                        communityPriceSyncMessage = "Community prices are not available right now."
                    } else {
                        communityPriceSyncMessage = "Community prices are temporarily unavailable. Local prices are still shown."
                    }
                    communityEthanolSyncMessage = "Community ethanol reports are temporarily unavailable."
                }
                return
            }
            let result = await service.fetchCommunityLatest(keys: keys)
            guard Task.isCancelled == false else { return }
            await MainActor.run {
                communityPriceSummaries = CommunitySummaryMerge.merged(previous: communityPriceSummaries, outcomes: result.prices, keys: keys)
                communityEthanolSummaries = CommunitySummaryMerge.merged(previous: communityEthanolSummaries, outcomes: result.ethanol, keys: keys)
                communityPriceSyncMessage = result.allPricesFailed
                    ? "Community prices are temporarily unavailable. Local prices are still shown." : nil
                communityEthanolSyncMessage = result.allEthanolFailed
                    ? "Community ethanol reports are temporarily unavailable." : nil
                publishNearbyWidgetSnapshot()
            }
        }
    }

    /// Ethanol and price are read together (see refreshCommunityPricePreviews()).
    private func refreshCommunityEthanolPreviews() {
        refreshCommunityPricePreviews()
    }

    private func directionsMessage(for station: FuelStation) -> String? {
        let message = MapsRoutingHelper.openDirections(
            to: MapsRoutingDestination(
                name: station.name,
                streetAddress: station.address,
                city: station.city,
                state: station.state,
                zip: station.zipCode,
                latitude: station.latitude,
                longitude: station.longitude
            )
        )

        if message == nil {
            AppHaptics.selection()
        }

        return message
    }

    private func directionsMessage(for station: LiveFuelStation) -> String? {
        let destination = MapsRoutingDestination(
            name: station.name,
            streetAddress: station.address,
            city: station.city,
            state: station.state,
            zip: station.zip,
            latitude: station.latitude == 0 ? nil : station.latitude,
            longitude: station.longitude == 0 ? nil : station.longitude
        )
        let message = MapsRoutingHelper.openDirections(to: destination)

        if message == nil {
            AppHaptics.selection()
            // Price-prompt data-quality fix — `station` here always came from
            // NLRStationService.fetchNearbyE85Stations (queried with fuel_type=E85), so this is
            // affirmative E85 evidence — see recordPendingE85PriceContributionIfEligible's header.
            MapsRoutingHelper.recordPendingE85PriceContributionIfEligible(for: destination, evidence: .liveNRELSearch)
        }

        return message
    }

    private func beginPriceUpdate(for station: FuelStation) {
        // A celebration from a previous report shouldn't linger into an unrelated new operation.
        dismissCommunityReportSuccess()
        priceInput = station.lastKnownE85Price > 0 ? String(format: "%.2f", station.lastKnownE85Price) : ""
        priceValidationMessage = nil
        remoteReportFailureMessage = nil
        localSaveNotice = nil
        ethanolInput = ""
        ethanolValidationMessage = nil
        pendingOutOfRangeEthanolPercentage = nil
        priceUpdateContext = .saved(station)
    }

    private func beginPriceUpdate(for station: LiveFuelStation) {
        // Same as the saved-station overload above — Nearby and Saved share identical handling.
        dismissCommunityReportSuccess()
        priceInput = ""
        remoteReportFailureMessage = nil
        localSaveNotice = nil
        priceValidationMessage = nil
        ethanolInput = ""
        ethanolValidationMessage = nil
        pendingOutOfRangeEthanolPercentage = nil
        priceUpdateContext = .live(station)
    }

    /// 85Blends 2.4.0 — the post-navigation entry point (see PriceContributionPresentationRequest/
    /// ContentView's banner). Opens the exact same shared StationPriceUpdateSheet every other
    /// Stations entry point uses, in its compact `.postNavigation` mode, built directly from the
    /// persisted PendingPriceContribution's own scalar fields — never re-deriving or searching
    /// for a FuelStation/LiveFuelStation object, since one may not exist yet for this station (a
    /// not-yet-saved Nearby result the user never re-searches for is exactly the common case
    /// here). `communityPriceSummaries` is already keyed by the same canonical station key
    /// MapsRoutingHelper used when recording the contribution, so no new lookup logic is needed.
    private func beginPriceUpdate(fromPendingContribution contribution: PendingPriceContribution) {
        dismissCommunityReportSuccess()
        priceInput = ""
        priceValidationMessage = nil
        remoteReportFailureMessage = nil
        localSaveNotice = nil
        ethanolInput = ""
        ethanolValidationMessage = nil
        pendingOutOfRangeEthanolPercentage = nil
        priceUpdateContext = .postNavigation(
            contribution,
            existingCommunityPrice: communityPriceSummaries[contribution.stationKey]
        )
        // Pre-commit fix (validation pass) — entry_point is `.other`, not `.proximityPrompt`:
        // the live e85_analytics_entry_point_values CHECK constraint accepts `proximity_prompt`
        // but nothing in the schema/migrations documents it as meaning "post-navigation
        // return," and this flow is not a geographic-proximity trigger. `.other` is the
        // truthful classification until a dedicated value is worth a schema migration.
        AnalyticsService.track(.priceReportOpened, properties: AnalyticsEventProperties(entryPoint: .other))
    }

    private func dismissPriceUpdateSheet() {
        isSubmittingCommunityPrice = false
        isSubmittingCommunityEthanol = false
        priceUpdateContext = nil
        priceInput = ""
        priceValidationMessage = nil
        remoteReportFailureMessage = nil
        localSaveNotice = nil
        ethanolInput = ""
        ethanolValidationMessage = nil
        pendingOutOfRangeEthanolPercentage = nil
    }

    /// 85Blends 2.4.0 — Cancel from the post-navigation compact sheet deliberately consumes the
    /// pending contribution (same as tapping "Not Now" on the banner) rather than leaving it to
    /// reappear later: a user who opened the reporter and then explicitly backed out has already
    /// engaged with this exact prompt, so re-showing it again would be the "aggressive recurring
    /// nag" this feature is required to avoid. Full-mode Cancel is completely unaffected — this
    /// only does anything extra when context.presentationMode is .postNavigation.
    private func handlePriceUpdateCancel(for context: StationPriceUpdateContext) {
        if context.presentationMode == .postNavigation {
            PendingPriceContributionStore.shared.clear()
        }
        dismissPriceUpdateSheet()
    }

    /// The one and only call site for showing the celebration — invoked exactly where
    /// `savePriceUpdate` has already confirmed the remote community submission succeeded, never
    /// earlier in that async operation. Fires the success haptic immediately before presenting,
    /// matching the required "haptic → overlay presents" sequence.
    private func presentCommunityReportSuccess() {
        communityReportSuccessDismissTask?.cancel()
        AppHaptics.success()
        communityReportCelebration.present()
        communityReportSuccessDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard Task.isCancelled == false else { return }
            dismissCommunityReportSuccess()
        }
    }

    /// Cleanly cancels any pending auto-dismiss — called on manual "Awesome" tap, on auto-dismiss
    /// itself, when this view disappears, and when a new price-update flow begins — so the
    /// celebration can never double-dismiss or survive into an unrelated station operation.
    private func dismissCommunityReportSuccess() {
        communityReportSuccessDismissTask?.cancel()
        communityReportSuccessDismissTask = nil
        communityReportCelebration.dismiss()
    }

    /// 85Blends 2.4.2 (SEC-2) — while community reporting is paused, the price can still be saved on this device. It is
    /// saved exactly as before (local station price), is NOT reported, is NEVER queued or sent later, and the sheet stays
    /// open with the entered price so it can be reported by hand once reporting is available again.
    private func saveLocallyDuringRestriction(for context: StationPriceUpdateContext) {
        guard isSubmittingCommunityPrice == false else { return }
        savePriceUpdate(for: context, reportToCommunity: false, keepSheetOpen: true)
    }

    private func savePriceUpdate(for context: StationPriceUpdateContext, reportToCommunity: Bool, keepSheetOpen: Bool = false) {
        if reportToCommunity, CommunityReportRestriction.shared.isRestricted() { return }
        if reportToCommunity, isSubmittingCommunityPrice {
            return
        }

        // Pre-commit fix (validation pass) — clear any stale remote-failure text from a
        // previous attempt on this same sheet before a new one starts (compact mode only ever
        // sets this; harmless no-op otherwise).
        remoteReportFailureMessage = nil
        localSaveNotice = nil

        // CommunityPriceValidation.parseValidPrice matches production Supabase's own bound on
        // `e85_price_reports.price` exactly (see that file's header) — rejecting here, before
        // ever constructing a network request or touching this device's own saved data, applies
        // equally to "Save Locally" and "Save & Report" since a local-only absurd price would
        // otherwise sit uncaught in FuelStation.lastKnownE85Price and skew Trip Planner's cost
        // estimates.
        guard let parsedPrice = CommunityPriceValidation.parseValidPrice(from: priceInput) else {
            priceValidationMessage = "Enter an E85 price between $1.00 and $8.00."
            return
        }

        let roundedLocalPrice = roundedPrice(parsedPrice)
        _ = upsertLocalStation(for: context, price: roundedLocalPrice)
        do {
            try modelContext.save()
            // Save Locally gets its one success haptic right here. Save & Report defers success
            // feedback entirely to presentCommunityReportSuccess() below, which fires the single
            // haptic only once the remote community submission is confirmed to have succeeded —
            // see CommunityReportCelebrationDecision.shouldFireLocalSaveHaptic's doc comment.
            if CommunityReportCelebrationDecision.shouldFireLocalSaveHaptic(reportToCommunity: reportToCommunity) {
                AppHaptics.success()
            }
        } catch {
            #if DEBUG
            print("[85Blends] StationsView: price update save failed:", error)
            #endif
            infoMessage = "Couldn't save changes. Please try again."
        }
        refreshCommunityPricePreviews()

        guard reportToCommunity, context.canReportToCommunity else {
            if reportToCommunity {
                infoMessage = "Price saved locally. This station doesn't have enough location information to report to the community yet."
            }
            if keepSheetOpen {
                localSaveNotice = CommunityReportFailureMessage.localOnlySaved
                return
            }
            dismissPriceUpdateSheet()
            return
        }

        isSubmittingCommunityPrice = true

        Task {
            // nil only on the success path — the community submission is confirmed to have
            // succeeded (both requests below completed without throwing) at the point this stays
            // nil. Everything downstream of the do/catch branches on exactly this, so the
            // celebration can only ever be triggered by a genuine, already-confirmed success.
            var failureMessage: String?
            // 85Blends 2.4.0 — only ever set alongside failureMessage, from the same catch
            // block; used solely for the post-navigation price_report_failed analytics event
            // below, never for user-facing text.
            var analyticsFailureCategory: String?
            // 85Blends 2.4.2 — the price the service confirmed it stored, for the success message.
            var confirmedPrice: Double?

            do {
                let service = try CommunityReportFixture.makeService()
                let normalizedKey = normalizedStationKey(for: context)
                // 85Blends 2.4.2 — resolved through the shared identity resolver when the backend has it (else the
                // existing look-up-then-insert by key); the report is filed under this key's own record.
                let communityStationID = try await service.resolveStationRecordID(
                    normalizedStationKey: normalizedKey,
                    name: context.stationName,
                    streetAddress: context.optionalAddress,
                    city: context.optionalCity,
                    state: context.optionalState,
                    zip: context.optionalZipCode,
                    latitude: context.latitude,
                    longitude: context.longitude,
                    catalogueID: context.catalogueID
                )

                let report = try await service.submitPriceReport(
                    normalizedStationKey: normalizedKey,
                    stationID: communityStationID,
                    price: roundedLocalPrice,
                    reportedAt: .now,
                    appVersion: appVersionString
                )
                confirmedPrice = report.price
            } catch {
#if DEBUG
                print("Community price report failed:", error)
#endif
                analyticsFailureCategory = AnalyticsFailureCategory.category(for: error)
                await CommunityReportRestriction.shared.record(error)
                failureMessage = CommunityReportFailureMessage.message(for: error, surface: .stationsPrice)
            }

            await MainActor.run {
                refreshCommunityPricePreviews()
                let submissionSucceeded = failureMessage == nil

                // Pre-commit fix (validation pass) — the compact post-navigation reporter
                // stays open on a genuine remote failure so the user can retry immediately,
                // without waiting for another foreground activation to re-offer the prompt.
                // Every other outcome (success; any full-mode submission regardless of
                // outcome) keeps the pre-existing "always dismiss after the attempt" behavior
                // completely unchanged — this only ever takes the `if` branch when ALL THREE
                // of postNavigation mode, a community attempt, and a genuine failure hold.
                // 85Blends 2.4.2 — now both modes: the full sheet also stays open with the
                // entered price after a failed community report, so retry is one tap.
                let keepsSheetOpenForRetry = CommunityReportConfirmation.keepsSheetOpenForRetry(
                    reportToCommunity: reportToCommunity,
                    submissionSucceeded: submissionSucceeded
                )

                if keepsSheetOpenForRetry {
                    isSubmittingCommunityPrice = false
                    remoteReportFailureMessage = failureMessage
                } else {
                    dismissPriceUpdateSheet()
                    let shouldCelebrate = CommunityReportCelebrationDecision.shouldCelebrate(
                        reportToCommunity: reportToCommunity,
                        submissionSucceeded: submissionSucceeded
                    )
                    if shouldCelebrate {
                        confirmedCommunityPriceText = confirmedPrice.map(CommunityReportConfirmation.priceConfirmation)
                        presentCommunityReportSuccess()
                    } else if let failureMessage {
                        infoMessage = failureMessage
                    }
                }

                // 85Blends 2.4.0 — analytics for this pass are scoped to the post-navigation
                // entry point only (see AnalyticsEvent.swift's own header for why); the
                // pre-existing full-mode Save & Report flow is intentionally left
                // uninstrumented here, and none of the above local-save/celebration/failure/
                // retry behavior changes for it.
                if context.presentationMode == .postNavigation {
                    if submissionSucceeded {
                        // Consumed only on a CONFIRMED successful community submission — never
                        // merely because the sheet opened or a submission was attempted. See
                        // handlePriceUpdateCancel for the separate Cancel/Not-Now consumption
                        // path.
                        PendingPriceContributionStore.shared.clear()
                        AnalyticsService.track(
                            .priceReportSubmitted,
                            properties: AnalyticsEventProperties(entryPoint: .other)
                        )
                    } else {
                        // Deliberately NOT cleared: a community submission failure (the local
                        // save already succeeded, per the pipeline's existing, unchanged
                        // semantics above) leaves the pending contribution available so a
                        // later, still-eligible return to 85Blends can offer this same prompt
                        // again as a retry, rather than silently losing the opportunity to a
                        // transient network error. The sheet itself also already stayed open
                        // above (keepsSheetOpenForRetry), so an immediate in-sheet retry works
                        // too, without needing to wait for that later activation at all.
                        AnalyticsService.track(
                            .priceReportFailed,
                            properties: AnalyticsEventProperties(
                                entryPoint: .other,
                                failureCategory: analyticsFailureCategory
                            )
                        )
                    }
                }
            }
        }
    }

    private func attemptSubmitEthanolReport(for context: StationPriceUpdateContext) {
        guard isSubmittingCommunityEthanol == false else { return }
        guard CommunityReportRestriction.shared.isRestricted() == false else { return }

        guard let percentage = CommunityEthanolValidation.parseValidPercentage(from: ethanolInput) else {
            ethanolValidationMessage = "Enter an ethanol percentage between 0 and 100."
            return
        }

        ethanolValidationMessage = nil
        if CommunityEthanolValidation.requiresConfirmation(forPercentage: percentage) {
            pendingOutOfRangeEthanolPercentage = percentage
            return
        }

        submitEthanolReport(for: context, percentage: percentage)
    }

    private func submitEthanolReport(
        for context: StationPriceUpdateContext,
        percentage: Double
    ) {
        guard isSubmittingCommunityEthanol == false else { return }
        guard CommunityReportRestriction.shared.isRestricted() == false else { return }
        guard context.canReportToCommunity else {
            infoMessage = "This station doesn't have enough location information to report an ethanol percentage yet."
            return
        }

        isSubmittingCommunityEthanol = true

        Task {
            var failureMessage: String?
            var confirmedPercentage: Double?

            do {
                let service = try CommunityReportFixture.makeService()
                let normalizedKey = normalizedStationKey(for: context)
                // 85Blends 2.4.2 — resolved through the shared identity resolver when the backend has it (else the
                // existing look-up-then-insert by key); the report is filed under this key's own record.
                let communityStationID = try await service.resolveStationRecordID(
                    normalizedStationKey: normalizedKey,
                    name: context.stationName,
                    streetAddress: context.optionalAddress,
                    city: context.optionalCity,
                    state: context.optionalState,
                    zip: context.optionalZipCode,
                    latitude: context.latitude,
                    longitude: context.longitude,
                    catalogueID: context.catalogueID
                )

                let report = try await service.submitEthanolReport(
                    normalizedStationKey: normalizedKey,
                    stationID: communityStationID,
                    ethanolPercentage: percentage,
                    reportedAt: .now,
                    appVersion: appVersionString
                )
                confirmedPercentage = report.ethanolPercentage
            } catch {
#if DEBUG
                print("Community ethanol report failed:", error)
#endif
                await CommunityReportRestriction.shared.record(error)
                failureMessage = CommunityReportFailureMessage.message(for: error, surface: .stationsEthanol)
            }

            await MainActor.run {
                isSubmittingCommunityEthanol = false
                if let failureMessage {
                    // 85Blends 2.4.2 — shown inside the Report sheet. A Stations-level alert here
                    // dismissed the sheet and lost the entered percentage, so retry meant retyping.
                    ethanolValidationMessage = failureMessage
                } else {
                    ethanolInput = ""
                    ethanolValidationMessage = nil
                    refreshCommunityEthanolPreviews()
                    AppHaptics.success()
                    infoMessage = CommunityReportConfirmation.ethanolMessage(confirmedPercentage ?? percentage)
                }
            }
        }
    }

    private func roundedPrice(_ price: Double) -> Double {
        (price * 100).rounded() / 100
    }

    private func upsertLocalStation(
        for context: StationPriceUpdateContext,
        price: Double
    ) -> FuelStation {
        let station: FuelStation

        if let existingStation = context.station {
            station = existingStation
        } else if let matchedSavedStation = matchingSavedStation(for: context) {
            station = matchedSavedStation
        } else {
            let createdStation = FuelStation(
                name: context.stationName,
                address: context.address,
                city: context.city,
                state: context.state,
                zipCode: context.zipCode,
                latitude: context.latitude,
                longitude: context.longitude
            )
            modelContext.insert(createdStation)
            station = createdStation
        }

        station.name = context.stationName
        station.address = context.address
        station.city = context.city
        station.state = context.state
        station.zipCode = context.zipCode
        station.latitude = context.latitude
        station.longitude = context.longitude
        station.lastKnownE85Price = price
        station.lastUpdated = .now
        station.updatedAt = .now
        // 85Blends 2.4.2 — a price/ethanol report never reads or writes the station's private note.
        return station
    }

    private func matchingSavedStation(for context: StationPriceUpdateContext) -> FuelStation? {
        stations.first { savedStation in
            if normalizedStationText(savedStation.name) == normalizedStationText(context.stationName),
               normalizedStationText(savedStation.address) == normalizedStationText(context.address),
               normalizedStationText(savedStation.city) == normalizedStationText(context.city),
               normalizedStationText(savedStation.state) == normalizedStationText(context.state),
               normalizedStationText(savedStation.zipCode) == normalizedStationText(context.zipCode) {
                return true
            }

            guard
                let savedLatitude = savedStation.latitude,
                let savedLongitude = savedStation.longitude,
                let contextLatitude = context.latitude,
                let contextLongitude = context.longitude
            else {
                return false
            }

            return abs(savedLatitude - contextLatitude) <= stationCoordinateTolerance &&
                abs(savedLongitude - contextLongitude) <= stationCoordinateTolerance
        }
    }

    private func normalizedStationKey(for context: StationPriceUpdateContext) -> String {
        normalizedStationKey(
            name: context.stationName,
            streetAddress: context.address,
            city: context.city,
            state: context.state,
            zip: context.zipCode,
            latitude: context.latitude,
            longitude: context.longitude
        ) ?? normalizedStationText(context.stationName)
    }
}

#Preview {
    StationsView()
        .modelContainer(for: FuelStation.self, inMemory: true)
        .environment(StationLocationManager())
}

/// Identifies WHY a location fix is currently being awaited, so one flow can never silently
/// cancel or resume in place of another — see the map's "locate me" button (which deliberately
/// does NOT set this — it only wants to recenter) and every read/write site's own comment.
/// Deliberately small (no `.mapRecentering` case, no larger state machine) — derived only from
/// the searches that actually exist today; pull-to-refresh shares `.manualNearby` since it
/// literally calls the same `searchNearbyStations()` function.
private enum PendingLiveSearchReason: Equatable {
    case automaticNearby
    case manualNearby
}

private enum StationSearchSource: Equatable {
    case currentLocation
    case typedLocation(name: String)

    var displayName: String {
        switch self {
        case .currentLocation: return "your location"
        case .typedLocation(let name): return name
        }
    }
}

private enum StationListFilter: String, CaseIterable {
    case all = "All"
    case saved = "Saved"
    case nearby = "Nearby"

    var title: String { rawValue }
}

/// 85Blends 2.3.2 — centralized station-share formatting, used identically by the Pro Stations
/// map's selected-station card (ProStationsMapView.swift) and Classic's StationRowCard/
/// LiveStationRowCard below, so all three presentation paths produce byte-identical share text
/// from the same station data — never three competing string-builders. Deliberately internal
/// (not private): ProStationsMapView.swift is a separate file in the same module/target and
/// calls this directly, with no project.pbxproj change needed. Pure and stateless: every
/// function takes plain values and returns a plain String — no network call, no station-model
/// mutation, no SwiftUI/@State dependency, so it can never fail and never has a navigation/data
/// side effect regardless of which of the three call sites invokes it.
enum StationShareContent {
    /// One clean US-style postal address line: "<street>, <city>, <state> <zip>" — never the
    /// Classic cards' own bullet-separated on-screen style ("<street> • <city>, <state> •
    /// <zip>"), which reads fine on screen but is awkward to select/copy/paste into a
    /// navigation app. Omits any empty component and never produces a stray leading/trailing/
    /// doubled comma or a double space, for every combination of present/absent components (see
    /// this feature's own static payload tests). Each component is trimmed of leading/trailing
    /// whitespace before use; the underlying station model itself is never mutated — this is
    /// formatting only, computed fresh from whatever the caller already has in hand.
    static func fullAddress(street: String, city: String, state: String, zip: String) -> String {
        let street = street.trimmingCharacters(in: .whitespacesAndNewlines)
        let city = city.trimmingCharacters(in: .whitespacesAndNewlines)
        let state = state.trimmingCharacters(in: .whitespacesAndNewlines)
        let zip = zip.trimmingCharacters(in: .whitespacesAndNewlines)

        // "<city>, <state> <zip>" is built as one unit first (standard US postal punctuation —
        // a comma between city and state, a space, never a comma, before the ZIP), gracefully
        // degrading through every partial combination, before being joined to the street.
        let cityStateZip: String
        if city.isEmpty == false, state.isEmpty == false {
            cityStateZip = zip.isEmpty ? "\(city), \(state)" : "\(city), \(state) \(zip)"
        } else if city.isEmpty == false {
            cityStateZip = zip.isEmpty ? city : "\(city) \(zip)"
        } else if state.isEmpty == false {
            cityStateZip = zip.isEmpty ? state : "\(state) \(zip)"
        } else {
            cityStateZip = zip
        }

        return [street, cityStateZip]
            .filter { $0.isEmpty == false }
            .joined(separator: ", ")
    }

    /// 2.3.2 gate fix — Share-specific, per-field resolution for a merged saved+live station:
    /// "prefer a non-empty saved value, otherwise fall back to a non-empty nearby value."
    /// `saved`/`nearby` describe the same physical station, so borrowing a missing field from
    /// one to complete the other invents nothing. A whitespace-only saved value (e.g. `"   "`)
    /// is treated the same as an absent one so it cannot silently suppress a valid nearby
    /// fallback — this is the exact gap StationDisplayItem's plain `saved ?? nearby ?? ""`
    /// display* properties have, since `??` only falls through on `nil`, never on
    /// present-but-empty. Deliberately NOT used for those display* properties themselves — this
    /// is Share-only; on-screen presentation intentionally keeps preferring the saved record
    /// wholesale. Pure; never mutates either station.
    static func preferredValue(saved: String?, nearby: String?) -> String {
        let trimmedSaved = saved?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedSaved.isEmpty == false {
            return trimmedSaved
        }
        return nearby?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// The full deterministic share payload: station name, full postal address (omitted
    /// entirely — never a blank line — when `address` is empty), and a subtle plain-text
    /// attribution line. `address` is expected already-formatted, typically via
    /// fullAddress(street:city:state:zip:) above. Deliberately excludes price, distance, and
    /// Saved/Favorite state — all user-relative or time-sensitive — and deliberately excludes
    /// any URL at all: real-device 2.3.2 TestFlight testing showed that a station share
    /// containing the App Store listing URL made Messages render a large App Store rich
    /// preview that visually overwhelmed the actual station being shared, turning an ordinary
    /// station share into something that read as promotional. The plain-text postal address
    /// remains the universal, navigation-app-agnostic location representation; the recipient
    /// chooses whichever app (Apple Maps, Google Maps, Waze, or otherwise) they prefer. Never
    /// force-unwraps anything; this function cannot fail.
    static func text(name: String, address: String) -> String {
        var lines = [name]
        if address.isEmpty == false {
            lines.append(address)
        }
        lines.append("")
        lines.append("Shared from 85Blends")
        return lines.joined(separator: "\n")
    }
}

/// A single row in the Free Classic Stations list: either a station (by id) or a repeating
/// native ad slot. `id` is what ForEach uses to diff the list, so it is the load-bearing piece
/// of the "ad identity never depends on a neighboring station" guarantee described on
/// `stationRowsWithNativeAd` — a station's id always comes from `StationDisplayItem.id` (already
/// prefixed "s_"/"n_"), and an ad's id is always its slot index, so the two id spaces can never
/// collide.
enum StationsNativeAdRow: Identifiable {
    case station(id: String)
    case nativeAd(slotIndex: Int)

    var id: String {
        switch self {
        case .station(let id): return id
        case .nativeAd(let slotIndex): return "stations-native-ad-slot-\(slotIndex)"
        }
    }
}

/// Placement math for repeating Stations native ads: one ad slot after every complete group of
/// `groupSize` visible station cards, but only when at least one more station follows the group
/// — never a trailing ad with nothing after it. Pure and stateless (plain values in, plain values
/// out), so it is exhaustively unit-testable without needing `StationDisplayItem`, which is
/// private to this file. Deliberately internal (not private), same reasoning as
/// StationShareContent above — see EightyFiveBlendsTests/StationsNativeAdPlacementTests.swift for
/// the full count/ordering matrix this pins down.
enum StationsNativeAdPlacement {
    static let groupSize = 3

    /// Number of ad slots for `stationCount` visible stations. Always 0 for Pro users and while
    /// the initial RevenueCat entitlement read is still pending — an unresolved entitlement must
    /// never be treated as "definitely Free" (mirrors the same rule in AdManagerTests.swift for
    /// the centralized ad-readiness gate).
    static func adSlotCount(stationCount: Int, isProUser: Bool, isEntitlementResolutionPending: Bool) -> Int {
        guard stationCount > 0, !isProUser, !isEntitlementResolutionPending else { return 0 }
        return (stationCount - 1) / groupSize
    }

    /// Interleaves `stationIDs` with native ad markers per the rule above. Each ad marker's
    /// identity is its logical slot index only, computed from position in the input array —
    /// never from a neighboring station's id — so a station reorder can never change which ad
    /// slot a given `NativeAdView` instance represents.
    static func rows(stationIDs: [String], isProUser: Bool, isEntitlementResolutionPending: Bool) -> [StationsNativeAdRow] {
        let adSlotCount = adSlotCount(
            stationCount: stationIDs.count,
            isProUser: isProUser,
            isEntitlementResolutionPending: isEntitlementResolutionPending
        )
        guard adSlotCount > 0 else {
            return stationIDs.map { .station(id: $0) }
        }

        var rows: [StationsNativeAdRow] = []
        rows.reserveCapacity(stationIDs.count + adSlotCount)
        for (index, id) in stationIDs.enumerated() {
            rows.append(.station(id: id))
            let slotIndex = index / groupSize
            if index % groupSize == groupSize - 1, slotIndex < adSlotCount {
                rows.append(.nativeAd(slotIndex: slotIndex))
            }
        }
        return rows
    }
}

private struct StationDisplayItem: Identifiable {
    enum Content {
        case savedOnly(FuelStation)
        case nearbyOnly(LiveFuelStation)
        case merged(saved: FuelStation, nearby: LiveFuelStation)
    }

    let content: Content

    init(saved: FuelStation, nearby: LiveFuelStation? = nil) {
        if let nearby {
            content = .merged(saved: saved, nearby: nearby)
        } else {
            content = .savedOnly(saved)
        }
    }

    init(nearby: LiveFuelStation) {
        content = .nearbyOnly(nearby)
    }

    var id: String {
        switch content {
        case .savedOnly(let s): return "s_\(s.persistentModelID.hashValue)"
        case .nearbyOnly(let n): return "n_\(n.id.uuidString)"
        case .merged(let s, _): return "s_\(s.persistentModelID.hashValue)"
        }
    }

    var savedStation: FuelStation? {
        switch content {
        case .savedOnly(let s): return s
        case .merged(let s, _): return s
        case .nearbyOnly: return nil
        }
    }

    var nearbyStation: LiveFuelStation? {
        switch content {
        case .nearbyOnly(let n): return n
        case .merged(_, let n): return n
        case .savedOnly: return nil
        }
    }

    var isSaved: Bool { savedStation != nil }
    var isFavorite: Bool { savedStation?.isFavorite ?? false }
    var isNearby: Bool { nearbyStation != nil }

    var distanceMiles: Double? {
        guard let n = nearbyStation, n.distanceMiles > 0 else { return nil }
        return n.distanceMiles
    }

    var displayName: String { savedStation?.name ?? nearbyStation?.name ?? "" }
    var displayAddress: String { savedStation?.address ?? nearbyStation?.address ?? "" }
    var displayCity: String { savedStation?.city ?? nearbyStation?.city ?? "" }
    var displayState: String { savedStation?.state ?? nearbyStation?.state ?? "" }
    /// Added for Share (2.3.2) — same saved-preferred-over-nearby precedent every other
    /// display* property above already uses; FuelStation.zipCode and LiveFuelStation.zip are
    /// the same postal-code concept under different field names (see each model's own
    /// declaration). Not previously needed because no on-screen UI showed the ZIP on its own.
    var displayZip: String { savedStation?.zipCode ?? nearbyStation?.zip ?? "" }

    /// 2.3.2 gate fix — the canonical Share address for this item, resolved PER FIELD rather
    /// than reusing displayAddress/displayCity/displayState/displayZip above wholesale.
    /// Those display* properties are pre-existing ON-SCREEN presentation semantics that
    /// intentionally prefer the saved record in full whenever one exists — correct for display,
    /// but wrong for Share: a saved record with only a street and no city/ZIP would otherwise
    /// suppress a matching nearby (live) record's fuller address, even though both describe the
    /// same physical station and Share is meant to send the fullest truthful address available.
    /// StationShareContent.preferredValue(saved:nearby:) resolves each of street/city/state/zip
    /// independently — a non-empty (post-trim) saved value wins, an empty or whitespace-only one
    /// falls back to nearby, and both empty means that field is simply omitted, never invented.
    /// For a savedOnly or nearbyOnly item this is equivalent to the pre-existing behavior (only
    /// one side has any data to prefer). Presentation-only; never mutates either station.
    var shareAddress: String {
        StationShareContent.fullAddress(
            street: StationShareContent.preferredValue(saved: savedStation?.address, nearby: nearbyStation?.address),
            city: StationShareContent.preferredValue(saved: savedStation?.city, nearby: nearbyStation?.city),
            state: StationShareContent.preferredValue(saved: savedStation?.state, nearby: nearbyStation?.state),
            zip: StationShareContent.preferredValue(saved: savedStation?.zipCode, nearby: nearbyStation?.zip)
        )
    }
}

/// 2.4.0 Stations readability pass — whether a local saved price and a community-reported price
/// are the same at the precision a user actually sees at the pump ($X.XX), so
/// StationRowCard's community supporting line can say "Community confirmed" instead of
/// repeating an identical dollar amount. Compares through the exact same "$%.2f" formatting
/// already used to display each value (`Double.currencyText`/`communityPriceText`) — never raw
/// Double equality, which floating-point noise (2.789 vs. 2.79, both rendering as $2.79) could
/// fail to match even though the two prices are visually identical to the user. Internal (not
/// private) purely for direct test coverage — see EthanolDisplayFormattingTests.swift-style
/// pure-formatting tests.
enum CommunityPriceParity {
    static func matches(local: Double, community: Double) -> Bool {
        local.currencyText == community.communityPriceText
    }
}

private struct StationRowCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let station: FuelStation
    let communitySummary: CommunityPriceSummary?
    let communityEthanolSummary: CommunityEthanolSummary?
    let directionsAction: () -> String?
    let updatePriceAction: () -> Void
    let favoriteAction: () -> Void
    let editAction: () -> Void
    let deleteAction: () -> Void
    /// 2.3.2 gate fix — a pre-resolved Share address for a merged saved+live station (see
    /// StationDisplayItem.shareAddress), letting Share use the fuller of the two records
    /// field-by-field instead of `station` (the saved record) alone. `nil` for a true
    /// saved-only station, where there is no live counterpart to borrow a missing field from —
    /// `shareAddress` below then falls back to deriving the address purely from `station`,
    /// unchanged from this feature's original implementation. Presentation-only; never written
    /// back onto FuelStation.
    let shareAddressOverride: String?
    @State private var directionsMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // MARK: Header — icon, name, favorite star, address. No separate "Saved"/"Favorite"
            // text and no "YOUR SAVED E85" label: this card type only ever renders a station
            // that's already saved, and the star below already carries favorite state (visually
            // and via its own accessibility label) without a redundant text duplicate.
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(AppTheme.Colors.softGreenBackground)

                    Image(systemName: "fuelpump.fill")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(AppTheme.Colors.primaryGreen)
                }
                .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 8) {
                        Text(station.name.isEmpty ? "Unnamed Station" : station.name)
                            .font(.headline)
                            .foregroundStyle(AppTheme.Colors.textPrimary)

                        Spacer(minLength: 0)

                        Button(action: favoriteAction) {
                            Image(systemName: station.isFavorite ? "star.fill" : "star")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(station.isFavorite ? AppTheme.Colors.stationYellow : AppTheme.Colors.textMuted)
                                .frame(width: 30, height: 30)
                                .background(AppTheme.Colors.cardBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(station.isFavorite ? AppTheme.Colors.stationYellow.opacity(0.55) : AppTheme.Colors.borderColor, lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                // 44x44pt minimum tap target (release-readiness fix). This outer
                                // frame + contentShape grows only the tappable area — the visible
                                // 30x30 badge above is unchanged, so this card's design doesn't
                                // change, only how forgiving it is to tap.
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(station.isFavorite ? "Remove \(station.name) from Favorites" : "Favorite \(station.name)")
                    }

                    Text(locationLine)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Colors.textSecondary)
                }
            }

            if station.notes.isEmpty == false {
                Text(station.notes)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.textSecondary)
                    .lineLimit(2)
            }

            // MARK: Price + Ethanol — one two-column, two-line-per-column section replacing the
            // prior five-plus separate price/community/ethanol blocks. Scannable in ~1-2
            // seconds: value first, one compact freshness/status caption underneath, a single
            // shared community disclaimer beneath both columns instead of one per metric.
            // 85Blends 2.4.2: at accessibility text sizes the two columns stack (ethanol under price) instead of
            // sharing the row, where the headers broke mid-word ("ETHAN/OL"). Default sizes keep two columns.
            let stacksPriceColumns = dynamicTypeSize.isAccessibilitySize
            let priceColumnsLayout = stacksPriceColumns
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            priceColumnsLayout {
                VStack(alignment: .leading, spacing: 3) {
                    Text("E85 PRICE")
                        .font(.caption2.weight(.bold))
                        .tracking(0.9)
                        .foregroundStyle(AppTheme.Colors.textMuted)

                    Text(primaryPriceText ?? "No price yet")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(primaryPriceText == nil ? AppTheme.Colors.textMuted : AppTheme.Colors.textPrimary)

                    if let primaryPriceCaptionText {
                        HStack(spacing: 4) {
                            if let priceProvenanceLabel {
                                Text(priceProvenanceLabel)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(AppTheme.Colors.textMuted)
                            }
                            Text(primaryPriceCaptionText)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(primaryPriceCaptionColor)
                        }
                    }

                    if let supportingCommunityPriceText {
                        Text(supportingCommunityPriceText)
                            .font(.caption2)
                            .foregroundStyle(AppTheme.Colors.textMuted)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(priceAccessibilityLabel)

                if stacksPriceColumns == false {
                    Spacer(minLength: 0)
                }

                VStack(alignment: stacksPriceColumns ? .leading : .trailing, spacing: 3) {
                    Text("ETHANOL")
                        .font(.caption2.weight(.bold))
                        .tracking(0.9)
                        .foregroundStyle(AppTheme.Colors.textMuted)

                    Text(ethanolValueText ?? "No report")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(ethanolValueText == nil ? AppTheme.Colors.textMuted : AppTheme.Colors.textPrimary)

                    if let ethanolCaptionText {
                        Text(ethanolCaptionText)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(ethanolCaptionColor)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ethanolAccessibilityLabel)
            }

            if let communityDisclaimerText {
                Text(communityDisclaimerText)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.Colors.textMuted)
            }

            VStack(spacing: 10) {
                // 85Blends 2.4.2: at accessibility text sizes Directions and Price / E% stack full-width instead of
                // sharing the row, where their titles broke mid-word. Default sizes keep the side-by-side pair.
                (stacksPriceColumns
                    ? AnyLayout(VStackLayout(spacing: 10))
                    : AnyLayout(HStackLayout(spacing: 10))) {
                    Button {
                        directionsMessage = directionsAction()
                    } label: {
                        Label("Directions", systemImage: "location.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(AppTheme.Colors.primaryGreen.opacity(0.20))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(AppTheme.Colors.primaryGreen, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .accessibilityLabel("Get directions to \(station.name)")

                    Button(action: updatePriceAction) {
                        Label("Price / E%", systemImage: "tag.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.charcoal)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(AppTheme.Colors.stationYellow)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .accessibilityLabel("Report E85 price or ethanol percentage for \(station.name)")
                }

                HStack(spacing: 8) {
                    // 2.3.2 — Share is available to every user (Free and Pro alike), never
                    // gated behind ProFeatureGate/SubscriptionManager/RevenueCat; sharing a
                    // station's location is core, not a Pro feature. Self-contained — builds
                    // its payload directly from `station` (already in hand), so no new
                    // required initializer parameter/call-site change was needed here. Native
                    // ShareLink only; no action closure exists to call, so this cannot mutate
                    // Favorite/Saved/price/selection/SwiftData or start any network call —
                    // dismissing the sheet leaves this card exactly as it was. 44x44 (this
                    // control only) — Edit/Delete below keep their existing, untouched 42x42
                    // targets.
                    ShareLink(item: StationShareContent.text(name: station.name, address: shareAddress)) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.textSecondary)
                            .frame(width: 44, height: 44)
                            .background(AppTheme.Colors.cardBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .accessibilityLabel("Share \(station.name)")

                    Button(action: editAction) {
                        Image(systemName: "pencil")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.textSecondary)
                            .frame(width: 42, height: 42)
                            .background(AppTheme.Colors.cardBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .accessibilityLabel("Edit \(station.name)")

                    Button(action: deleteAction) {
                        Image(systemName: "trash")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.warningRed)
                            .frame(width: 42, height: 42)
                            .background(AppTheme.Colors.cardBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .accessibilityLabel("Delete \(station.name)")

                    Spacer()
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.elevatedCardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(station.isFavorite ? AppTheme.Colors.stationYellow.opacity(0.45) : AppTheme.Colors.borderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .alert("Directions Unavailable", isPresented: directionsAlertBinding) {
            Button("OK", role: .cancel) {
                directionsMessage = nil
            }
        } message: {
            Text(directionsMessage ?? "")
        }
    }

    private var locationLine: String {
        let cityState = [station.city, station.state]
            .filter { $0.isEmpty == false }
            .joined(separator: ", ")

        return [station.address, cityState, station.zipCode]
            .filter { $0.isEmpty == false }
            .joined(separator: " • ")
    }

    /// 2.3.2 — the full postal address used for Share, in the plain-text/comma-separated form
    /// meant to be copied elsewhere — deliberately NOT locationLine above, which is this same
    /// data in the on-screen bullet ("•") style meant to be read, not pasted into a navigation
    /// app. 2.3.2 gate fix — prefers `shareAddressOverride` (a merged item's fuller,
    /// per-field-resolved address) when one was supplied; falls back to deriving the address
    /// purely from `station` (the saved record) when it's nil, exactly as before this fix — the
    /// correct, and only possible, behavior for a true saved-only station.
    private var shareAddress: String {
        shareAddressOverride ?? StationShareContent.fullAddress(street: station.address, city: station.city, state: station.state, zip: station.zipCode)
    }

    private var daysSincePriceUpdate: Int {
        StationDataValidation.daysSince(station.lastUpdated)
    }

    private var priceFreshnessBadgeLabel: String {
        guard station.lastKnownE85Price > 0 else { return "No Price" }

        if daysSincePriceUpdate <= 7 {
            return "Fresh"
        }

        if daysSincePriceUpdate <= 14 {
            return "Check Price"
        }

        return "Stale"
    }

    private var priceFreshnessBadgeColor: Color {
        guard station.lastKnownE85Price > 0 else { return AppTheme.Colors.textMuted }

        if daysSincePriceUpdate <= 7 {
            return AppTheme.Colors.primaryGreen
        }

        if daysSincePriceUpdate <= 14 {
            return AppTheme.Colors.stationYellow
        }

        return AppTheme.Colors.warningRed
    }

    private var directionsAlertBinding: Binding<Bool> {
        Binding(
            get: { directionsMessage != nil },
            set: { isPresented in
                if isPresented == false {
                    directionsMessage = nil
                }
            }
        )
    }

    // MARK: - 2.4.0 readability pass: price/ethanol column data

    /// Same saved/community price precedence StationsView.premiumPricePresentation(for:)
    /// already established for the Pro map's card: a saved/local price is primary whenever one
    /// exists; community is primary only when no saved price exists. Never averaged together.
    private var localPriceIsPrimary: Bool {
        station.lastKnownE85Price > 0
    }

    private var communityPrice: (price: Double, reportedAt: Date)? {
        guard let latestPrice = communitySummary?.latestPrice,
              let latestReportedAt = communitySummary?.latestReportedAt else { return nil }
        return (latestPrice, latestReportedAt)
    }

    /// `nil` only when there is no price to show at all — never shown for the ethanol column,
    /// which has no local/saved concept (ethanol is always community-reported in this app).
    private var priceProvenanceLabel: String? {
        if localPriceIsPrimary { return "Local" }
        if communityPrice != nil { return "Community" }
        return nil
    }

    private var primaryPriceText: String? {
        if localPriceIsPrimary {
            return "\(station.lastKnownE85Price.currencyText)/gal"
        }
        if let communityPrice {
            return "\(communityPrice.price.communityPriceText)/gal"
        }
        return nil
    }

    /// One compact freshness/status line for whichever price is primary — reuses the exact same
    /// 7/14-day tiers (priceFreshnessBadgeLabel) as before for a local price, and the existing
    /// community freshness text for a community price. No new threshold. `nil` only when there
    /// is no price at all, so the view doesn't render a redundant second "No price yet" line
    /// underneath the "No price yet" placeholder already shown as the value.
    private var primaryPriceCaptionText: String? {
        if localPriceIsPrimary {
            return StationSavedPriceAgeText.caption(lastUpdated: station.lastUpdated)
        }
        if let communityPrice {
            return communityPrice.reportedAt.communityReportedText
        }
        return nil
    }

    private var primaryPriceCaptionColor: Color {
        if localPriceIsPrimary {
            return priceFreshnessBadgeColor
        }
        if let communityPrice, communityPrice.reportedAt.communityPriceIsStale {
            return AppTheme.Colors.stationYellow
        }
        return AppTheme.Colors.textMuted
    }

    /// True only when a supporting community price is actually showing (see
    /// supportingCommunityPriceText's own `localPriceIsPrimary` guard) and it matches the local
    /// price at display precision — see CommunityPriceParity's own header for why this compares
    /// formatted text rather than raw Doubles.
    private var communityPriceMatchesLocal: Bool {
        guard let communityPrice else { return false }
        return CommunityPriceParity.matches(local: station.lastKnownE85Price, community: communityPrice.price)
    }

    /// A saved price never hides a differing community price — the same "supporting line"
    /// StationsView.premiumPricePresentation(for:) already shows on the Pro map's card for the
    /// identical case, worded for this card's own voice. When the two prices are the same at
    /// pump precision, showing the identical dollar amount twice is pure redundancy — "Community
    /// confirmed" says the same thing without repeating it (see communityPriceMatchesLocal).
    private var supportingCommunityPriceText: String? {
        guard localPriceIsPrimary, let communityPrice else { return nil }
        if communityPriceMatchesLocal {
            return "Community confirmed · \(communityPrice.reportedAt.communityReportedText)"
        }
        return "Community \(communityPrice.price.communityPriceText)/gal · \(communityPrice.reportedAt.communityReportedText)"
    }

    private var ethanolPercentage: Double? {
        communityEthanolSummary?.latestPercentage
    }

    private var ethanolReportedAt: Date? {
        communityEthanolSummary?.latestReportedAt
    }

    private var ethanolValueText: String? {
        ethanolPercentage?.e85EthanolLabelText
    }

    /// `nil` only when there is no report at all, so the view doesn't render a redundant second
    /// "No report" line underneath the "No report" placeholder already shown as the value.
    private var ethanolCaptionText: String? {
        ethanolReportedAt?.communityReportedText
    }

    private var ethanolIsOutsideTypicalRange: Bool {
        guard let ethanolPercentage else { return false }
        return CommunityEthanolValidation.requiresConfirmation(forPercentage: ethanolPercentage)
    }

    private var ethanolCaptionColor: Color {
        guard let ethanolReportedAt else { return AppTheme.Colors.textMuted }
        if ethanolIsOutsideTypicalRange || ethanolReportedAt.communityPriceIsStale {
            return AppTheme.Colors.stationYellow
        }
        return AppTheme.Colors.textMuted
    }

    /// One shared disclaimer for the whole price/ethanol section, replacing a separate
    /// "Community reported — not independently verified" line under every individual
    /// community-sourced value. Conditionally worded so it never implies a LOCAL saved price
    /// was itself community reported when only the ethanol reading (or a merely-supporting
    /// community price) is.
    private var communityDisclaimerText: String? {
        let priceIsCommunityInvolved = (localPriceIsPrimary == false && communityPrice != nil) || supportingCommunityPriceText != nil
        let hasEthanolReport = ethanolPercentage != nil

        switch (priceIsCommunityInvolved, hasEthanolReport) {
        case (true, true):
            return "Community reported — not independently verified."
        case (true, false):
            return "Community price reported — not independently verified."
        case (false, true):
            return "Ethanol % community reported — not independently verified."
        case (false, false):
            return nil
        }
    }

    private var priceAccessibilityLabel: String {
        guard let primaryPriceText else { return "No E85 price saved yet" }
        var parts = [
            localPriceIsPrimary ? "Saved E85 price \(primaryPriceText)" : "Community reported E85 price \(primaryPriceText)"
        ]
        if let primaryPriceCaptionText {
            parts.append(primaryPriceCaptionText)
        }
        if let communityPrice, localPriceIsPrimary, communityPriceMatchesLocal {
            // A natural sentence instead of reading the visual "Community confirmed ·
            // Reported…" shorthand verbatim — same underlying fact (the two prices match),
            // said the way a person would say it aloud.
            let reportedPhrase = communityPrice.reportedAt.communityReportedText
                .replacingOccurrences(of: "Reported", with: "reported")
            parts.append("Community price confirms the local price, \(reportedPhrase)")
        } else if let supportingCommunityPriceText {
            parts.append(supportingCommunityPriceText)
        }
        return parts.joined(separator: ", ")
    }

    /// Mirrors CommunityEthanolPreview's own accessibilityLabel(percentage:reportedAt:) wording
    /// (used by LiveStationRowCard, untouched by this pass) so the same underlying data reads
    /// identically to VoiceOver regardless of which card is showing it.
    private var ethanolAccessibilityLabel: String {
        guard let ethanolPercentage, let ethanolReportedAt else {
            return "No community ethanol percentage reported yet"
        }
        var parts = [
            "Community reported ethanol percentage, \(String(format: "%.1f", ethanolPercentage)) percent",
            ethanolReportedAt.communityReportedText,
            "not independently verified"
        ]
        if ethanolReportedAt.communityPriceIsStale {
            parts.append("may be outdated")
        }
        if ethanolIsOutsideTypicalRange {
            parts.append("outside the typical 51 to 83 percent E85 range")
        }
        return parts.joined(separator: ", ")
    }
}

private struct SavedStationMapItem: Identifiable, Equatable {
    let id: PersistentIdentifier
    let name: String
    let coordinate: CLLocationCoordinate2D
    let lastKnownE85Price: Double
    let lastUpdated: Date

    static func == (lhs: SavedStationMapItem, rhs: SavedStationMapItem) -> Bool {
        lhs.id == rhs.id &&
        lhs.name == rhs.name &&
        lhs.coordinate.latitude == rhs.coordinate.latitude &&
        lhs.coordinate.longitude == rhs.coordinate.longitude &&
        lhs.lastKnownE85Price == rhs.lastKnownE85Price &&
        lhs.lastUpdated == rhs.lastUpdated
    }
}

private struct StationMapPin: View {
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle()
                    .fill(isSelected ? AppTheme.Colors.primaryGreen : AppTheme.Colors.cardBackground)
                    .frame(width: isSelected ? 34 : 30, height: isSelected ? 34 : 30)
                    .overlay(
                        Circle()
                            .stroke(isSelected ? AppTheme.Colors.primaryGreen : AppTheme.Colors.borderColor, lineWidth: 1.5)
                    )

                // 85Blends 2.4.2 — a fixed glyph size (the default-size .caption value) so the pin keeps the size the
                // marker-aware fit assumes (StationsMapMarkerMetrics.classic). A .caption glyph grew with Dynamic Type
                // and, at accessibility sizes, burst the circle: pins overlapped and heads were clipped at the card
                // edge. The station name under the pin (the annotation title) still scales. Same rule as ProStationMapPin.
                Image(systemName: "fuelpump.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(isSelected ? AppTheme.Colors.charcoal : AppTheme.Colors.primaryGreen)
            }

            Triangle()
                .fill(isSelected ? AppTheme.Colors.primaryGreen : AppTheme.Colors.cardBackground)
                .frame(width: 12, height: 8)
                .overlay(
                    Triangle()
                        .stroke(isSelected ? AppTheme.Colors.primaryGreen : AppTheme.Colors.borderColor, lineWidth: 1)
                )
                .offset(y: -1)
        }
        .shadow(color: Color.black.opacity(0.22), radius: 10, y: 6)
        .scaleEffect(isSelected ? 1.06 : 1)
        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isSelected)
    }
}

private struct LiveStationMapPin: View {
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle()
                    .fill(AppTheme.Colors.stationYellow)
                    .frame(width: 28, height: 28)

                // Fixed glyph size, as in StationMapPin above (the default-size .caption2 value).
                Image(systemName: "fuelpump.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppTheme.Colors.charcoal)
            }

            Triangle()
                .fill(AppTheme.Colors.stationYellow)
                .frame(width: 10, height: 7)
                .offset(y: -1)
        }
        .shadow(color: Color.black.opacity(0.22), radius: 8, y: 4)
    }
}

private struct LiveStationRowCard: View {
    let station: LiveFuelStation
    let isSaved: Bool
    let communitySummary: CommunityPriceSummary?
    let communityEthanolSummary: CommunityEthanolSummary?
    let directionsAction: () -> String?
    let reportPriceAction: () -> Void
    let saveAction: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var directionsMessage: String?

    private var distanceBadge: some View {
        Text(String(format: "%.1f mi", station.distanceMiles))
            .font(.caption.weight(.semibold))
            .foregroundStyle(AppTheme.Colors.primaryGreen)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(AppTheme.Colors.primaryGreen.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    var body: some View {
        // 85Blends 2.4.2: at accessibility text sizes the distance badge goes under the name and address instead
        // of taking a column beside them, where names and addresses broke mid-word ("Allianc/e", "Phoeni/x").
        let stacksDistance = dynamicTypeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(AppTheme.Colors.stationYellow.opacity(0.15))

                    Image(systemName: "fuelpump.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.Colors.stationYellow)
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 4) {
                    Text(station.name)
                        .font(.headline)
                        .foregroundStyle(AppTheme.Colors.textPrimary)

                    Text(locationLine)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Colors.textSecondary)

                    if stacksDistance, station.distanceMiles > 0 {
                        distanceBadge
                            .padding(.top, 4)
                    }
                }

                if stacksDistance == false {
                    Spacer()

                    if station.distanceMiles > 0 {
                        distanceBadge
                    }
                }
            }

            if station.accessHours.isEmpty == false {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.Colors.textMuted)
                    Text(station.accessHours)
                        .font(.caption)
                        .foregroundStyle(AppTheme.Colors.textMuted)
                        .lineLimit(2)
                }
            }

            communityPricePreview
            CommunityEthanolPreview(summary: communityEthanolSummary)

            // 85Blends 2.4.2: at accessibility text sizes the three actions stack full-width instead of sharing
            // the row, where their titles broke mid-word ("Directio/ns", "Favorit/e"). Default sizes keep one row.
            (stacksDistance
                ? AnyLayout(VStackLayout(spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))) {
                stationActionButton(
                    title: "Directions",
                    systemImage: "location.fill",
                    foreground: AppTheme.Colors.textPrimary,
                    background: AppTheme.Colors.cardBackground,
                    borderColor: AppTheme.Colors.borderColor,
                    action: { directionsMessage = directionsAction() }
                )
                .accessibilityLabel("Get directions to \(station.name)")

                stationActionButton(
                    title: "Price / E%",
                    systemImage: "tag.fill",
                    foreground: AppTheme.Colors.charcoal,
                    background: AppTheme.Colors.stationYellow,
                    borderColor: nil,
                    action: reportPriceAction
                )
                .accessibilityLabel("Report E85 price or ethanol percentage for \(station.name)")

                // PR D — unified Favorite wording/icon (saves + favorites in one tap). The
                // disabled "Saved" state for an already-merged station shown under the Nearby
                // filter (isSaved: true, saveAction: {}) is left as informational status copy
                // only — see section 30 — not a competing action.
                stationActionButton(
                    title: isSaved ? "Saved" : "Favorite",
                    systemImage: isSaved ? "checkmark.circle.fill" : "star",
                    foreground: isSaved ? AppTheme.Colors.textSecondary : AppTheme.Colors.textPrimary,
                    background: isSaved ? AppTheme.Colors.cardBackground : AppTheme.Colors.primaryGreen.opacity(0.20),
                    borderColor: isSaved ? AppTheme.Colors.borderColor : AppTheme.Colors.primaryGreen,
                    action: saveAction
                )
                .disabled(isSaved)
                .accessibilityLabel(isSaved ? "\(station.name) already saved" : "Favorite \(station.name)")
            }

            // 2.3.2 — Share as a compact secondary utility row rather than a fourth full-width
            // action (section 16): the three primary actions above stay exactly as wide/as they
            // were. Available to every user (Free and Pro), regardless of isSaved/price/
            // Favorite — never gated. Self-contained — builds its payload directly from
            // `station` (already in hand), so no new required initializer parameter was needed.
            // Native ShareLink only; no action closure exists to call, so this cannot mutate
            // Favorite/Saved/price/selection/SwiftData or start any network call — dismissing
            // the sheet leaves this card exactly as it was.
            HStack {
                ShareLink(item: StationShareContent.text(name: station.name, address: shareAddress)) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.textSecondary)
                        .frame(width: 44, height: 44)
                        .background(AppTheme.Colors.cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .accessibilityLabel("Share \(station.name)")

                Spacer()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.elevatedCardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AppTheme.Colors.stationYellow.opacity(0.25), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .alert("Directions Unavailable", isPresented: directionsAlertBinding) {
            Button("OK", role: .cancel) {
                directionsMessage = nil
            }
        } message: {
            Text(directionsMessage ?? "")
        }
    }

    // Compact card-action button — 2.3.0 UI polish pass: the three actions below previously
    // read as three full-size primary CTAs competing with the station info above them. Same
    // behavior/labels/colors, just sized and spaced like card actions rather than pills:
    // explicit 44pt minimum tap height, a smaller explicit icon size, tighter padding, and no
    // lineLimit/truncation on the label — at large Dynamic Type or narrow widths, the label
    // wraps to a second line instead of clipping "Price / E%"/"Save Station" into ambiguity.
    private func stationActionButton(
        title: String,
        systemImage: String,
        foreground: Color,
        background: Color,
        borderColor: Color?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 8)
            .padding(.vertical, 9)
            .background(background)
            .overlay {
                if let borderColor {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(borderColor, lineWidth: 1)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var locationLine: String {
        let cityState = [station.city, station.state]
            .filter { $0.isEmpty == false }
            .joined(separator: ", ")

        return [station.address, cityState, station.zip]
            .filter { $0.isEmpty == false }
            .joined(separator: " • ")
    }

    /// 2.3.2 — the full postal address used for Share, in the plain-text/comma-separated form
    /// meant to be copied elsewhere — deliberately NOT locationLine above, which is this same
    /// data in the on-screen bullet ("•") style meant to be read, not pasted into a navigation
    /// app.
    private var shareAddress: String {
        StationShareContent.fullAddress(street: station.address, city: station.city, state: station.state, zip: station.zip)
    }

    private var directionsAlertBinding: Binding<Bool> {
        Binding(
            get: { directionsMessage != nil },
            set: { isPresented in
                if isPresented == false {
                    directionsMessage = nil
                }
            }
        )
    }

    @ViewBuilder
    private var communityPricePreview: some View {
        if let communitySummary,
           let latestPrice = communitySummary.latestPrice,
           let latestReportedAt = communitySummary.latestReportedAt {
            VStack(alignment: .leading, spacing: 4) {
                Text("Community E85")
                    .font(.caption2.weight(.bold))
                    .tracking(0.9)
                    .foregroundStyle(AppTheme.Colors.stationYellow)

                HStack(spacing: 8) {
                    Text("\(latestPrice.communityPriceText)/gal")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.primaryGreen)

                    Text(latestReportedAt.communityReportedText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.Colors.textMuted)
                }

                if latestReportedAt.communityPriceIsStale {
                    Text("Community price may be stale")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.Colors.stationYellow)
                }
            }
        } else {
            Text("No community price yet")
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.Colors.textSecondary)
        }
    }
}

private struct CommunityEthanolPreview: View {
    let summary: CommunityEthanolSummary?

    var body: some View {
        if let percentage = summary?.latestPercentage,
           let reportedAt = summary?.latestReportedAt {
            VStack(alignment: .leading, spacing: 4) {
                Text("COMMUNITY ETHANOL")
                    .font(.caption2.weight(.bold))
                    .tracking(0.9)
                    .foregroundStyle(AppTheme.Colors.stationYellow)

                HStack(spacing: 8) {
                    Text(String(format: "%.1f%%", percentage))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.primaryGreen)

                    Text(reportedAt.communityReportedText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.Colors.textMuted)
                }

                if reportedAt.communityPriceIsStale {
                    Text("Ethanol percentage may be outdated")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.Colors.stationYellow)
                }

                if CommunityEthanolValidation.requiresConfirmation(forPercentage: percentage) {
                    Text("Outside the typical 51–83% E85 range")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.Colors.stationYellow)
                }

                Text("Community reported — not independently verified.")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.Colors.textMuted)
            }
            .padding(.top, 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel(percentage: percentage, reportedAt: reportedAt))
        } else {
            Text("No community ethanol % yet")
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.Colors.textMuted)
                .padding(.top, 2)
        }
    }

    private func accessibilityLabel(percentage: Double, reportedAt: Date) -> String {
        var parts = [
            "Community reported ethanol percentage: \(String(format: "%.1f", percentage)) percent",
            reportedAt.communityReportedText,
            "not independently verified"
        ]
        if reportedAt.communityPriceIsStale {
            parts.append("may be outdated")
        }
        if CommunityEthanolValidation.requiresConfirmation(forPercentage: percentage) {
            parts.append("outside the typical 51 to 83 percent E85 range")
        }
        return parts.joined(separator: ", ")
    }
}

/// 85Blends 2.4.0 post-navigation price-contribution prompt — which of StationPriceUpdateSheet's
/// two layouts a given StationPriceUpdateContext should present. `.full` (the default — every
/// pre-existing call site is unaffected) is the original price-and-ethanol sheet, unchanged.
/// `.postNavigation` is the compact, single-purpose price reporter opened from the "Did you
/// visit X?" banner — see StationPriceUpdateContext.postNavigation(_:existingCommunityPrice:)
/// and StationsView.beginPriceUpdate(fromPendingContribution:).
private enum StationPriceUpdatePresentationMode: Equatable {
    case full
    case postNavigation
}

private struct StationPriceUpdateContext: Identifiable {
    let id = UUID()
    let station: FuelStation?
    let stationName: String
    let address: String
    let city: String
    let state: String
    let zipCode: String
    let latitude: Double?
    let longitude: Double?
    /// 85Blends 2.4.2 — the catalogue (NLR) id of a live result, sent to the identity resolver only when positive
    /// (CommunityStationExternalID). nil for saved and post-navigation stations, which don't carry one.
    var catalogueID: Int? = nil
    let presentationMode: StationPriceUpdatePresentationMode
    /// Read-only context shown (never prefilled into the editable field) by the compact
    /// `.postNavigation` layout only — see StationPriceUpdateSheet.compactReportContent. `nil`
    /// for every `.full`-mode context, and for `.postNavigation` whenever no existing community
    /// price is available for this station.
    let existingCommunityPrice: Double?
    let existingCommunityPriceReportedAt: Date?

    // Fix-forward (Xcode Cloud Build 174) — a `let` property with a declaration-site default
    // value is excluded from Swift's synthesized memberwise initializer entirely, not merely
    // given a defaulted parameter; only the 8-argument `.saved`/`.live` calls below ever matched
    // the initializer that synthesis actually produced. This explicit initializer is what makes
    // presentationMode/existingCommunityPrice/existingCommunityPriceReportedAt real, overridable
    // parameters, so `.postNavigation` can supply them while `.saved`/`.live` keep omitting them.
    private init(
        station: FuelStation?,
        stationName: String,
        address: String,
        city: String,
        state: String,
        zipCode: String,
        latitude: Double?,
        longitude: Double?,
        presentationMode: StationPriceUpdatePresentationMode = .full,
        existingCommunityPrice: Double? = nil,
        existingCommunityPriceReportedAt: Date? = nil
    ) {
        self.station = station
        self.stationName = stationName
        self.address = address
        self.city = city
        self.state = state
        self.zipCode = zipCode
        self.latitude = latitude
        self.longitude = longitude
        self.presentationMode = presentationMode
        self.existingCommunityPrice = existingCommunityPrice
        self.existingCommunityPriceReportedAt = existingCommunityPriceReportedAt
    }

    static func saved(_ station: FuelStation) -> StationPriceUpdateContext {
        StationPriceUpdateContext(
            station: station,
            stationName: station.name,
            address: station.address,
            city: station.city,
            state: station.state,
            zipCode: station.zipCode,
            latitude: station.latitude,
            longitude: station.longitude
        )
    }

    static func live(_ station: LiveFuelStation) -> StationPriceUpdateContext {
        var context = StationPriceUpdateContext(
            station: nil,
            stationName: station.name,
            address: station.address,
            city: station.city,
            state: station.state,
            zipCode: station.zip,
            latitude: station.latitude == 0 ? nil : station.latitude,
            longitude: station.longitude == 0 ? nil : station.longitude
        )
        context.catalogueID = station.nlrID
        return context
    }

    /// 85Blends 2.4.0 — built directly from a persisted PendingPriceContribution's own scalar
    /// fields, never from a FuelStation/LiveFuelStation object: MapsRoutingHelper recorded this
    /// contribution from a plain MapsRoutingDestination, which may not correspond to any object
    /// currently held anywhere in this view (a not-yet-saved Nearby result is the common case).
    /// `station: nil` here means upsertLocalStation(for:price:) falls back to
    /// matchingSavedStation(for:) — exactly the same resolve-or-create path `.live(_:)` already
    /// relies on — so no special-case handling is needed anywhere downstream.
    static func postNavigation(
        _ contribution: PendingPriceContribution,
        existingCommunityPrice: CommunityPriceSummary?
    ) -> StationPriceUpdateContext {
        StationPriceUpdateContext(
            station: nil,
            stationName: contribution.stationName,
            address: contribution.streetAddress ?? "",
            city: contribution.city ?? "",
            state: contribution.state ?? "",
            zipCode: contribution.zip ?? "",
            latitude: contribution.latitude,
            longitude: contribution.longitude,
            presentationMode: .postNavigation,
            existingCommunityPrice: existingCommunityPrice?.latestPrice,
            existingCommunityPriceReportedAt: existingCommunityPrice?.latestReportedAt
        )
    }

    /// Whether this station carries enough identifying information to safely report an E85
    /// price to the community feed. A DATA-sufficiency check, not a provenance check — a saved
    /// station is exactly as reportable as a freshly-discovered one whenever it can be
    /// identified, matching the same rule that already determines whether this station can
    /// display an existing community price. See `CommunityPriceEligibility`.
    var canReportToCommunity: Bool {
        CommunityPriceEligibility.canReport(
            name: stationName,
            streetAddress: address,
            city: city,
            state: state,
            zip: zipCode,
            latitude: latitude,
            longitude: longitude
        )
    }

    var optionalAddress: String? {
        address.isEmpty ? nil : address
    }

    var optionalCity: String? {
        city.isEmpty ? nil : city
    }

    var optionalState: String? {
        state.isEmpty ? nil : state
    }

    var optionalZipCode: String? {
        zipCode.isEmpty ? nil : zipCode
    }
}

private struct StationPriceUpdateSheet: View {
    let context: StationPriceUpdateContext
    @Binding var priceInput: String
    @Binding var validationMessage: String?
    let isSubmittingCommunityPrice: Bool
    let saveAndReportAction: () -> Void
    let cancelAction: () -> Void
    /// 85Blends 2.4.0 post-navigation compact mode only — set when a community submission's
    /// local save already succeeded but the remote report failed, so the sheet can stay open
    /// (see StationsView.savePriceUpdate's `keepsSheetOpenForRetry`) and offer an immediate
    /// retry instead of silently dismissing. `.full` mode never sets this binding's source.
    @Binding var remoteReportFailureMessage: String?
    @Binding var localSaveNotice: String?
    let saveLocallyAction: () -> Void
    @Binding var ethanolInput: String
    @Binding var ethanolValidationMessage: String?
    let isSubmittingCommunityEthanol: Bool

    /// 85Blends 2.4.2 (SEC-2) — true only while a refusal with a valid retry time is in force (never for other failures).
    private var restriction: CommunityReportRestriction { .shared }
    private var reportingPaused: Bool { restriction.isRestricted() }

    @ViewBuilder
    private var pausedCaption: some View {
        if reportingPaused, let until = restriction.until {
            Text(CommunityReportFailureMessage.pausedCaption(until: until))
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("community-report-paused-caption")

        }
    }

    /// Local saving stays available during a restriction. It is not a report and is never sent later.
    @ViewBuilder
    private var localSaveControls: some View {
        if reportingPaused {
            // Local saving stays available. It is not a report and is never sent later.
            Button(action: saveLocallyAction) {
                Text("Save on This Device Only")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(AppTheme.Colors.border, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .disabled(isSubmittingCommunityPrice)
        }
        if let localSaveNotice {
            Text(localSaveNotice)
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("local-save-notice")
        }
    }
    let canReportEthanol: Bool
    let submitEthanolAction: () -> Void
    /// 2.4.0 Stations readability pass — one typed FocusState for every text-entry field in
    /// both presentation modes, so a single Done button/tap-outside gesture reliably dismisses
    /// whichever keyboard is active, in either mode. Wiring a field to this enum only makes its
    /// focus queryable/settable — it never auto-focuses anything by itself. Only
    /// compactReportContent's own `.onAppear` (below) ever assigns into this on its own;
    /// `.full` mode's existing manual-tap-to-focus behavior is otherwise unchanged.
    private enum FocusedReportField: Hashable {
        case price
        case ethanol
    }
    @FocusState private var focusedField: FocusedReportField?

    var body: some View {
        NavigationStack {
            Group {
                switch context.presentationMode {
                case .full:
                    fullReportContent
                case .postNavigation:
                    compactReportContent
                }
            }
            .background(AppTheme.Colors.charcoal)
            .navigationTitle(context.presentationMode == .full ? "Report Station" : "Report E85 Price")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: cancelAction)
                        .foregroundStyle(AppTheme.Colors.textSecondary)
                        .disabled(isSubmittingCommunityPrice || isSubmittingCommunityEthanol)
                }
                // 2.4.0 Stations readability pass — a Done button above the numeric
                // price/ethanol keyboards, driven by this sheet's own FocusState rather than
                // AppKeyboard.dismiss()'s app-wide resignFirstResponder call. Replaces
                // .keyboardDoneToolbar() (AppKeyboard.swift) for this one sheet only — every
                // other existing call site of that shared helper is untouched.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        focusedField = nil
                    }
                }
            }
        }
        // Tap a blank area of the sheet to dismiss the active keyboard.
        // `simultaneousGesture` (not a plain `.gesture`/`.onTapGesture` on a container) never
        // swallows a tap meant for a button, a field, or the scroll view beneath it — the same
        // non-interference property AppKeyboard.swift's own dismissKeyboardOnTap() already
        // relies on at its seven other call sites across the app; this sheet clears its own
        // typed FocusState instead of that helper's global resignFirstResponder call, since it
        // already has one to clear.
        .simultaneousGesture(
            TapGesture().onEnded {
                focusedField = nil
            }
        )
    }

    // MARK: - Full mode (unchanged behavior — every pre-existing call site uses this)

    @ViewBuilder
    private var fullReportContent: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.stationName.isEmpty ? "Station" : context.stationName)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(AppTheme.Colors.textPrimary)

                        Text("Update the E85 price, report the ethanol percentage, or do both.")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.Colors.textSecondary)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("E85 Price")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.Colors.textSecondary)

                            TextField("E85 Price", text: $priceInput)
                                .keyboardType(.decimalPad)
                                .font(.headline)
                                .foregroundStyle(AppTheme.Colors.textPrimary)
                                .focused($focusedField, equals: .price)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .background(AppTheme.Colors.surface)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(validationMessage == nil ? AppTheme.Colors.border : AppTheme.Colors.warningRed, lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }

                        if let validationMessage {
                            Text(validationMessage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color(red: 0.98, green: 0.54, blue: 0.54))
                        }

                        // 85Blends 2.4.x — "Save Locally" removed as a separate user choice: local
                        // persistence is now an automatic, implicit part of reporting rather than
                        // a distinct action. This button is the exact same saveAndReportAction
                        // closure (→ savePriceUpdate(for:reportToCommunity: true)) the old "Save &
                        // Report Price" button already called — the local-save step inside that
                        // function has always run unconditionally before the community-submission
                        // Task begins, so nothing about persistence, validation, eligibility, or
                        // analytics changes here.
                        //
                        // Gated on context.canReportToCommunity (unchanged eligibility rule) so an
                        // ineligible station never shows a "Report E85 Price" button that can only
                        // ever silently fall back to a local-only save — that would be exactly the
                        // misleading "says Report, does nothing communal" UX this button exists to
                        // avoid. Ineligible stations get the same explanatory text this section
                        // showed before this feature, and no price button at all — never a
                        // reintroduced "Save Locally" fallback, per this feature's whole point.
                        if context.canReportToCommunity {
                            Button(action: saveAndReportAction) {
                                HStack(spacing: 8) {
                                    if isSubmittingCommunityPrice {
                                        ProgressView()
                                            .tint(AppTheme.Colors.textPrimary)
                                    }
                                    Text(isSubmittingCommunityPrice ? "Reporting Price…" : "Report E85 Price")
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.Colors.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(AppTheme.Colors.primaryGreen)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(isSubmittingCommunityPrice || isSubmittingCommunityEthanol || reportingPaused)
                            pausedCaption
                            localSaveControls

                            // 85Blends 2.4.2 — a failed community report keeps the sheet open with
                            // the entered price, so tapping Report E85 Price again retries it.
                            if let remoteReportFailureMessage {
                                Text(remoteReportFailureMessage)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(Color(red: 0.98, green: 0.54, blue: 0.54))
                            }
                        } else {
                            Text("This station doesn't have enough location information for community reporting yet.")
                                .font(.caption)
                                .foregroundStyle(AppTheme.Colors.textSecondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.Colors.surfaceElevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(AppTheme.Colors.border, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                    ethanolReportCard
                }
                .padding(16)
            }
    }

    // MARK: - Compact post-navigation mode

    /// "Did you visit X?" -> Report Price opens exactly this: station already selected, E85
    /// price field auto-focused, no ethanol section, no note field, no Save-Locally-vs-Report
    /// choice (see StationsView.savePriceUpdate's own submission-semantics comment) — the sole
    /// purpose of this entry point is a community report, so its one button goes straight to
    /// `saveAndReportAction`, the exact same closure/pipeline the full sheet's "Save & Report
    /// Price" button already calls, never a duplicate. An existing community price, if one
    /// exists, is shown read-only as context, never copied into the editable field — a user
    /// should type what they actually saw, not blindly resubmit a possibly-stale prior value.
    @ViewBuilder
    private var compactReportContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(context.stationName.isEmpty ? "Station" : context.stationName)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(AppTheme.Colors.textPrimary)
                    .lineLimit(2)

                Label("E85", systemImage: "fuelpump.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.primaryGreen)
            }

            if let existingCommunityPrice = context.existingCommunityPrice,
               let existingCommunityPriceReportedAt = context.existingCommunityPriceReportedAt {
                VStack(alignment: .leading, spacing: 2) {
                    Text("CURRENT COMMUNITY PRICE")
                        .font(.caption2.weight(.bold))
                        .tracking(0.9)
                        .foregroundStyle(AppTheme.Colors.textMuted)
                    HStack(spacing: 8) {
                        Text("\(existingCommunityPrice.communityPriceText)/gal")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.textSecondary)
                        Text(existingCommunityPriceReportedAt.communityReportedText)
                            .font(.caption)
                            .foregroundStyle(AppTheme.Colors.textMuted)
                    }
                }
                .accessibilityElement(children: .combine)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("E85 price you saw")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.textSecondary)

                HStack(spacing: 4) {
                    Text("$")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                    TextField("0.00", text: $priceInput)
                        .keyboardType(.decimalPad)
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                        .focused($focusedField, equals: .price)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("E85 price in dollars per gallon")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(AppTheme.Colors.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(validationMessage == nil ? AppTheme.Colors.border : AppTheme.Colors.warningRed, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            if let validationMessage {
                Text(validationMessage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color(red: 0.98, green: 0.54, blue: 0.54))
            }

            Button(action: saveAndReportAction) {
                HStack(spacing: 8) {
                    if isSubmittingCommunityPrice {
                        ProgressView()
                            .tint(AppTheme.Colors.textPrimary)
                    }
                    Text(isSubmittingCommunityPrice ? "Reporting Price…" : "Submit Price")
                }
                .font(.headline.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(AppTheme.Colors.primaryGreen)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isSubmittingCommunityPrice || reportingPaused)
            pausedCaption
            localSaveControls

            if let remoteReportFailureMessage {
                Text(remoteReportFailureMessage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color(red: 0.98, green: 0.54, blue: 0.54))
            }

            Text("Community reported — not independently verified.")
                .font(.caption2)
                .foregroundStyle(AppTheme.Colors.textMuted)

            Spacer(minLength: 0)
        }
        .padding(20)
        .onAppear {
            focusedField = .price
        }
    }

    private var ethanolReportCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Report Ethanol %")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.textPrimary)

                Text("Independent of the price above — report either, both, or neither.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.Colors.textSecondary)
            }

            TextField("Ethanol percentage", text: $ethanolInput)
                .keyboardType(.decimalPad)
                .font(.headline)
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .focused($focusedField, equals: .ethanol)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(AppTheme.Colors.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(
                            ethanolValidationMessage == nil
                                ? AppTheme.Colors.border
                                : AppTheme.Colors.warningRed,
                            lineWidth: 1
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityLabel("Ethanol percentage")
                .accessibilityHint("Enter a value from 0 to 100 percent")

            Text("Community reported — not independently verified.")
                .font(.caption)
                .foregroundStyle(AppTheme.Colors.textSecondary)

            if let ethanolValidationMessage {
                Text(ethanolValidationMessage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color(red: 0.98, green: 0.54, blue: 0.54))
            }

            if canReportEthanol {
                Button(action: submitEthanolAction) {
                    HStack(spacing: 8) {
                        if isSubmittingCommunityEthanol {
                            ProgressView()
                                .tint(AppTheme.Colors.textPrimary)
                        }
                        Text(
                            isSubmittingCommunityEthanol
                                ? "Reporting Ethanol %…"
                                : "Report Ethanol %"
                        )
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Colors.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(AppTheme.Colors.primaryGreen)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isSubmittingCommunityEthanol || isSubmittingCommunityPrice || reportingPaused)
                pausedCaption
            } else {
                Text("This station doesn't have enough location information for community ethanol reporting yet.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.Colors.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.surfaceElevated)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AppTheme.Colors.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

extension Double {
    fileprivate var currencyText: String {
        String(format: "$%.2f", self)
    }

    fileprivate var communityPriceText: String {
        String(format: "$%.2f", self)
    }

    /// Normal E-fuel notation for a community-reported ethanol percentage ("E75", "E72.5") —
    /// never a trailing ".0" for a whole-number reading. Rounds the same way
    /// CommunityEthanolValidation already normalizes a submitted percentage, so a value that
    /// round-trips through submission and back displays identically to what was typed.
    /// 2.4.0 Stations readability pass — widened from `private` to module-visible (the
    /// individual `fileprivate` members above keep their original scope) purely so this file's
    /// own test target can exercise it directly — see EthanolDisplayFormattingTests.swift. No
    /// other file references it; production call sites are still all within StationsView.swift.
    var e85EthanolLabelText: String {
        let normalized = CommunityEthanolValidation.normalizedToOneDecimalPlace(self)
        if normalized == normalized.rounded() {
            return "E\(Int(normalized))"
        }
        return "E\(String(format: "%.1f", normalized))"
    }
}

/// 85Blends 2.4.2 — report confirmation and retry rules for the Report Station sheet: a success
/// names the exact value the service stored, and a failed community report keeps the sheet open
/// (with the entered value) in every presentation mode so the driver can retry.
enum CommunityReportConfirmation {
    static func priceConfirmation(_ price: Double) -> String {
        "Reported \(String(format: "$%.2f", price))/gal."
    }

    static func ethanolMessage(_ percentage: Double) -> String {
        "Reported \(String(format: "%.1f", percentage))% ethanol. Thanks for helping the E85 community."
    }

    static func keepsSheetOpenForRetry(reportToCommunity: Bool, submissionSucceeded: Bool) -> Bool {
        reportToCommunity && submissionSucceeded == false
    }
}

/// 85Blends 2.4.2 — the one wording for how old a SAVED (local) E85 price is, shared by the
/// Free/Classic station card and the Pro map card so both show the price's own age:
/// "Updated today", "1 day ago", "9 days ago · Check Price", "20 days ago · Stale".
/// Only the price's own timestamp (FuelStation.lastUpdated) is used; ethanol keeps its own.
enum StationSavedPriceAgeText {
    static func caption(lastUpdated: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let days = StationDataValidation.daysSince(lastUpdated, asOf: now, calendar: calendar)
        let dayText = days == 0 ? "Updated today" : "\(days) day\(days == 1 ? "" : "s") ago"
        switch StationDataValidation.priceFreshnessTier(hasPrice: true, daysSinceUpdate: days) {
        case .fresh, .noPrice: return dayText
        case .checkPrice: return "\(dayText) · Check Price"
        case .stale: return "\(dayText) · Stale"
        }
    }

    /// Whether saving a station edit should restart the price's age: only when the price itself
    /// changed. Renaming, moving or adding notes must not make an old price look new.
    static func editRestartsPriceAge(oldPrice: Double, newPrice: Double) -> Bool {
        abs(oldPrice - newPrice) >= 0.005
    }
}

private extension Date {
    var communityReportedText: String {
        if Calendar.current.isDateInToday(self) {
            return "Reported today"
        }

        if Calendar.current.isDateInYesterday(self) {
            return "Reported yesterday"
        }

        let days = StationDataValidation.daysSince(self)
        return "Reported \(days) day\(days == 1 ? "" : "s") ago"
    }

    var communityPriceIsStale: Bool {
        StationDataValidation.isStale(daysSince: StationDataValidation.daysSince(self))
    }
}
