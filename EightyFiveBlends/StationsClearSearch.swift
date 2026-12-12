import CoreLocation

/// 85Blends 2.4.2 — what Clear (the typed city/ZIP search's Clear button or "Clear Trip") does next.
///
/// Clear is not an explicit location request. In 2.4.2 Build 1 it reused `searchNearbyStations()`, the
/// "Find Nearby E85" / My Location path, so with location denied it raised "Location Access Denied" and with
/// permission not yet determined it raised the system prompt — on a button that only means "forget my typed
/// search". This decision never requests location and never alerts. Only the explicit Find Nearby, header
/// refresh, pull-to-refresh and My Location controls may do either.
///
/// Pure: no CoreLocation calls, no state.
enum ClearSearchOutcome: Equatable {
    /// Authorized and a usable fix is known: search around the driver.
    case loadNearby
    /// Authorized but no fix yet: wait quietly for the fix (the automatic, silent kind of wait). Never prompts, because
    /// authorization is already granted.
    case awaitFix
    /// Not authorized for location, but the session holds a nearby snapshot: show it as saved results.
    case restoreCached
    /// Not authorized and nothing cached: leave the map idle with the "search a city or ZIP" empty state.
    case showTypedSearchPrompt

    /// Authorization reduced to what Clear's decision needs.
    enum Authorization: Equatable {
        case notDetermined, denied, restricted, authorized

        init(_ status: CLAuthorizationStatus) {
            switch status {
            case .authorizedWhenInUse, .authorizedAlways: self = .authorized
            case .denied: self = .denied
            case .restricted: self = .restricted
            case .notDetermined: self = .notDetermined
            @unknown default: self = .notDetermined
            }
        }
    }

    static func resolve(authorization: Authorization, hasUsableFix: Bool, hasCachedNearby: Bool) -> ClearSearchOutcome {
        switch authorization {
        case .authorized:
            return hasUsableFix ? .loadNearby : .awaitFix
        case .notDetermined, .denied, .restricted:
            return hasCachedNearby ? .restoreCached : .showTypedSearchPrompt
        }
    }

    /// Whether this outcome may ever raise the permission-denied alert or the system permission prompt. Always false;
    /// a test pins it so a future outcome cannot quietly add one.
    var requestsLocationPermissionOrAlerts: Bool { false }
}
