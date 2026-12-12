import Testing
import CoreLocation
@testable import EightyFiveBlends

/// 85Blends 2.4.2 — Clear on a typed city/ZIP search must never request location permission or raise
/// "Location Access Denied". Only explicit Find Nearby / My Location may.
struct StationsClearSearchTests {
    private typealias Outcome = ClearSearchOutcome

    @Test func authorizationMapsEveryCLStatus() {
        #expect(Outcome.Authorization(.notDetermined) == .notDetermined)
        #expect(Outcome.Authorization(.denied) == .denied)
        #expect(Outcome.Authorization(.restricted) == .restricted)
        #expect(Outcome.Authorization(.authorizedWhenInUse) == .authorized)
        #expect(Outcome.Authorization(.authorizedAlways) == .authorized)
    }

    @Test func authorizedWithFixLoadsNearbyAndWithoutFixWaitsQuietly() {
        for cached in [true, false] {
            #expect(Outcome.resolve(authorization: .authorized, hasUsableFix: true, hasCachedNearby: cached) == .loadNearby)
            #expect(Outcome.resolve(authorization: .authorized, hasUsableFix: false, hasCachedNearby: cached) == .awaitFix)
        }
    }

    @Test func deniedRestrictedAndNotDeterminedNeverSearchOrRequest() {
        for authorization: Outcome.Authorization in [.denied, .restricted, .notDetermined] {
            for fix in [true, false] {
                // A stale fix from before authorization was revoked must not be used.
                #expect(Outcome.resolve(authorization: authorization, hasUsableFix: fix, hasCachedNearby: true) == .restoreCached)
                #expect(Outcome.resolve(authorization: authorization, hasUsableFix: fix, hasCachedNearby: false) == .showTypedSearchPrompt)
            }
        }
    }

    @Test func noOutcomeEverRequestsPermissionOrAlerts() {
        let all: [Outcome] = [.loadNearby, .awaitFix, .restoreCached, .showTypedSearchPrompt]
        for authorization: Outcome.Authorization in [.notDetermined, .denied, .restricted, .authorized] {
            for fix in [true, false] {
                for cached in [true, false] {
                    let outcome = Outcome.resolve(authorization: authorization, hasUsableFix: fix, hasCachedNearby: cached)
                    #expect(all.contains(outcome))
                    #expect(outcome.requestsLocationPermissionOrAlerts == false)
                }
            }
        }
    }

    /// Clearing an active typed search while the user denied location: the exact reported regression.
    @Test func clearingAnActiveTypedSearchWithLocationDeniedShowsThePromptStateNotAnAlert() {
        let outcome = Outcome.resolve(authorization: .denied, hasUsableFix: false, hasCachedNearby: false)
        #expect(outcome == .showTypedSearchPrompt)
    }
}
