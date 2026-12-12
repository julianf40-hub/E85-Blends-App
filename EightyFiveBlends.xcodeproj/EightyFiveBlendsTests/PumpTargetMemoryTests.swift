//
//  PumpTargetMemoryTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — At the Pump remembers its target per vehicle. Every test uses its own throwaway UserDefaults suite, so
//  nothing touches the app's real preferences.
//

import Foundation
import Testing
@testable import EightyFiveBlends

@MainActor
struct PumpTargetMemoryTests {
    private let suiteName = "PumpTargetMemoryTests.\(UUID().uuidString)"

    private func makeDefaults() -> UserDefaults {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    private func vehicle(_ name: String, created: TimeInterval, active: Bool = false) -> VehicleProfile {
        VehicleProfile(nickname: name, isActive: active, createdAt: Date(timeIntervalSinceReferenceDate: created))
    }

    private func seedLegacy(_ defaults: UserDefaults, percent: Double, max: Bool = false) {
        defaults.set(percent, forKey: AppPreferenceKey.lastPumpTargetBlend)
        defaults.set(max, forKey: AppPreferenceKey.lastPumpTargetIsMaxE85)
    }

    private func target(_ memory: PumpTargetMemory, _ v: VehicleProfile?, _ all: [VehicleProfile], default d: Double = 30) -> PumpTargetMemory.Entry {
        memory.resolvedTarget(for: v, among: all, defaultPercent: d, pumpContentIsValid: true)
    }

    // MARK: - Per-vehicle memory and switching

    @Test("Each vehicle keeps its own target, and switching restores it immediately")
    func switchingRestoresEachTarget() {
        let memory = PumpTargetMemory(defaults: makeDefaults())
        let mustang = vehicle("Mustang", created: 1_000, active: true), truck = vehicle("Truck", created: 2_000)
        let all = [mustang, truck]

        memory.remember(.init(percent: 50, isMaxE85: false), for: mustang, among: all, defaultPercent: 30)
        memory.remember(.init(percent: 70, isMaxE85: false), for: truck, among: all, defaultPercent: 30)

        #expect(target(memory, mustang, all).percent == 50)
        #expect(target(memory, truck, all).percent == 70)
        #expect(target(memory, mustang, all).percent == 50)
    }

    @Test("Changing one vehicle's target does not change another's")
    func isolation() {
        let memory = PumpTargetMemory(defaults: makeDefaults())
        let a = vehicle("A", created: 1_000), b = vehicle("B", created: 2_000)
        memory.remember(.init(percent: 60, isMaxE85: false), for: a, among: [a, b], defaultPercent: 30)
        memory.remember(.init(percent: 40, isMaxE85: false), for: b, among: [a, b], defaultPercent: 30)
        memory.remember(.init(percent: 55, isMaxE85: false), for: a, among: [a, b], defaultPercent: 30)
        #expect(target(memory, a, [a, b]).percent == 55)
        #expect(target(memory, b, [a, b]).percent == 40)
    }

    @Test("A vehicle with no remembered target uses its own default, not the previous vehicle's target")
    func unknownVehicleUsesItsDefault() {
        let memory = PumpTargetMemory(defaults: makeDefaults())
        let a = vehicle("A", created: 1_000), b = vehicle("B", created: 2_000)
        memory.remember(.init(percent: 70, isMaxE85: false), for: a, among: [a, b], defaultPercent: 30)
        #expect(target(memory, b, [a, b], default: 35).percent == 35)
    }

    @Test("Restoring a default does not freeze it: a later change of the default still applies")
    func defaultIsNotFrozen() {
        let memory = PumpTargetMemory(defaults: makeDefaults())
        let a = vehicle("A", created: 1_000)
        memory.remember(.init(percent: 30, isMaxE85: false), for: a, among: [a], defaultPercent: 30)
        #expect(target(memory, a, [a], default: 50).percent == 50)
        memory.remember(.init(percent: 60, isMaxE85: false), for: a, among: [a], defaultPercent: 30)
        memory.remember(.init(percent: 30, isMaxE85: false), for: a, among: [a], defaultPercent: 30)
        #expect(target(memory, a, [a], default: 50).percent == 30, "an explicit choice after a remembered one is kept")
    }

    @Test("Max E85 intent is per vehicle and needs a valid pump content")
    func maxE85PerVehicle() {
        let memory = PumpTargetMemory(defaults: makeDefaults())
        let a = vehicle("A", created: 1_000), b = vehicle("B", created: 2_000)
        memory.remember(.init(percent: 85, isMaxE85: true), for: a, among: [a, b], defaultPercent: 30)
        #expect(target(memory, a, [a, b]).isMaxE85)
        #expect(target(memory, b, [a, b]).isMaxE85 == false)
        let withoutContent = memory.resolvedTarget(for: a, among: [a, b], defaultPercent: 30, pumpContentIsValid: false)
        #expect(withoutContent.isMaxE85 == false)
    }

    @Test("Out-of-range and non-finite targets are ignored")
    func invalidValuesIgnored() {
        let defaults = makeDefaults()
        let memory = PumpTargetMemory(defaults: defaults)
        let a = vehicle("A", created: 1_000)
        memory.remember(.init(percent: 4, isMaxE85: false), for: a, among: [a], defaultPercent: 30)
        memory.remember(.init(percent: .nan, isMaxE85: false), for: a, among: [a], defaultPercent: 30)
        memory.remember(.init(percent: 99, isMaxE85: false), for: a, among: [a], defaultPercent: 30)
        #expect(target(memory, a, [a]).percent == 30)
        defaults.set(["v1000000": ["percent": 250.0, "max": false]], forKey: PumpTargetMemory.storageKey)
        #expect(target(memory, vehicle("Z", created: 1_000), [], default: 33).percent == 33)
    }

    // MARK: - Relaunch

    @Test("Targets survive app termination and relaunch")
    func survivesRelaunch() {
        let defaults = makeDefaults()
        let a = vehicle("A", created: 1_000), b = vehicle("B", created: 2_000)
        PumpTargetMemory(defaults: defaults).remember(.init(percent: 50, isMaxE85: false), for: a, among: [a, b], defaultPercent: 30)
        PumpTargetMemory(defaults: defaults).remember(.init(percent: 70, isMaxE85: false), for: b, among: [a, b], defaultPercent: 30)

        // A new store over the same defaults, and vehicles re-fetched as new objects with the same createdAt.
        let relaunched = PumpTargetMemory(defaults: defaults)
        let a2 = vehicle("A renamed", created: 1_000), b2 = vehicle("B", created: 2_000)
        #expect(target(relaunched, a2, [a2, b2]).percent == 50, "a rename does not lose the target")
        #expect(target(relaunched, b2, [a2, b2]).percent == 70)
    }

    // MARK: - Migration

    @Test("The legacy global target moves to the active vehicle only")
    func migrationTargetsActiveVehicleOnly() {
        let defaults = makeDefaults()
        seedLegacy(defaults, percent: 60)
        let memory = PumpTargetMemory(defaults: defaults)
        let a = vehicle("A", created: 1_000), b = vehicle("B", created: 2_000, active: true), c = vehicle("C", created: 3_000)
        let all = [a, b, c]

        #expect(memory.migrateLegacyTarget(activeVehicle: b, among: all, pumpContentIsValid: true))
        #expect(target(memory, b, all).percent == 60)
        #expect(target(memory, a, all, default: 30).percent == 30)
        #expect(target(memory, c, all, default: 30).percent == 30)
    }

    @Test("The migration runs once: it is not repeated for another vehicle, and later vehicles do not inherit")
    func migrationRunsOnce() {
        let defaults = makeDefaults()
        seedLegacy(defaults, percent: 60)
        let memory = PumpTargetMemory(defaults: defaults)
        let a = vehicle("A", created: 1_000, active: true), b = vehicle("B", created: 2_000)

        #expect(memory.migrateLegacyTarget(activeVehicle: a, among: [a, b], pumpContentIsValid: true))
        #expect(memory.migrateLegacyTarget(activeVehicle: b, among: [a, b], pumpContentIsValid: true) == false)
        #expect(target(memory, b, [a, b]).percent == 30)

        let newVehicle = vehicle("New", created: 4_000)
        #expect(memory.migrateLegacyTarget(activeVehicle: newVehicle, among: [a, b, newVehicle], pumpContentIsValid: true) == false)
        #expect(target(memory, newVehicle, [a, b, newVehicle], default: 40).percent == 40)
    }

    @Test("With no vehicle yet the migration waits, and the legacy target is still used")
    func migrationWaitsForAVehicle() {
        let defaults = makeDefaults()
        seedLegacy(defaults, percent: 55)
        let memory = PumpTargetMemory(defaults: defaults)
        #expect(memory.migrateLegacyTarget(activeVehicle: nil, among: [], pumpContentIsValid: true) == false)
        #expect(target(memory, nil, []).percent == 55, "no vehicle: unchanged pre-2.4.2 behaviour")

        let first = vehicle("First", created: 1_000, active: true)
        #expect(memory.migrateLegacyTarget(activeVehicle: first, among: [first], pumpContentIsValid: true))
        #expect(target(memory, first, [first]).percent == 55)
    }

    @Test("Migration keeps a target the vehicle already has, and ignores an invalid legacy value")
    func migrationEdgeCases() {
        let defaults = makeDefaults()
        seedLegacy(defaults, percent: 60)
        let memory = PumpTargetMemory(defaults: defaults)
        let a = vehicle("A", created: 1_000, active: true)
        memory.remember(.init(percent: 45, isMaxE85: false), for: a, among: [a], defaultPercent: 30)
        #expect(memory.migrateLegacyTarget(activeVehicle: a, among: [a], pumpContentIsValid: true) == false)
        #expect(target(memory, a, [a]).percent == 45)

        let other = makeDefaults()
        other.set(250.0, forKey: AppPreferenceKey.lastPumpTargetBlend)
        let b = vehicle("B", created: 2_000, active: true)
        let m2 = PumpTargetMemory(defaults: other)
        #expect(m2.migrateLegacyTarget(activeVehicle: b, among: [b], pumpContentIsValid: true) == false)
        #expect(target(m2, b, [b], default: 30).percent == 30)
    }

    @Test("The legacy Max E85 intent migrates with the target, only with a valid pump content")
    func migrationMaxE85() {
        let defaults = makeDefaults()
        seedLegacy(defaults, percent: 85, max: true)
        let a = vehicle("A", created: 1_000, active: true)
        _ = PumpTargetMemory(defaults: defaults).migrateLegacyTarget(activeVehicle: a, among: [a], pumpContentIsValid: true)
        #expect(target(PumpTargetMemory(defaults: defaults), a, [a]).isMaxE85)
    }

    @Test("Migration leaves the legacy keys in place")
    func migrationKeepsLegacyKeys() {
        let defaults = makeDefaults()
        seedLegacy(defaults, percent: 60)
        let a = vehicle("A", created: 1_000, active: true)
        _ = PumpTargetMemory(defaults: defaults).migrateLegacyTarget(activeVehicle: a, among: [a], pumpContentIsValid: true)
        #expect(defaults.object(forKey: AppPreferenceKey.lastPumpTargetBlend) as? Double == 60)
    }

    // MARK: - Deletion and identity

    @Test("Deleting a vehicle forgets only its target")
    func deletion() {
        let memory = PumpTargetMemory(defaults: makeDefaults())
        let a = vehicle("A", created: 1_000), b = vehicle("B", created: 2_000)
        memory.remember(.init(percent: 50, isMaxE85: false), for: a, among: [a, b], defaultPercent: 30)
        memory.remember(.init(percent: 70, isMaxE85: false), for: b, among: [a, b], defaultPercent: 30)
        memory.remove(forKey: PumpTargetMemory.key(for: a, among: [a, b])!)
        #expect(target(memory, a, [a, b]).percent == 30)
        #expect(target(memory, b, [a, b]).percent == 70)
        memory.remove(forKey: "v-does-not-exist")
        #expect(target(memory, b, [a, b]).percent == 70)
    }

    @Test("Two vehicles that cannot be told apart do not remember a target")
    func ambiguousIdentity() {
        let memory = PumpTargetMemory(defaults: makeDefaults())
        let a = vehicle("A", created: 1_000), twin = vehicle("Twin", created: 1_000)
        #expect(PumpTargetMemory.key(for: a, among: [a, twin]) == nil)
        memory.remember(.init(percent: 70, isMaxE85: false), for: a, among: [a, twin], defaultPercent: 30)
        #expect(target(memory, a, [a, twin], default: 35).percent == 35)
        #expect(target(memory, twin, [a, twin], default: 35).percent == 35)
    }

    // MARK: - Entitlement states

    @Test("Memory works for Free, grandfathered-over-limit and Pro garages, and survives a downgrade")
    func entitlementStates() {
        let limit = 1
        let memory = PumpTargetMemory(defaults: makeDefaults())
        let vehicles = (1...3).map { vehicle("V\($0)", created: Double($0) * 1_000, active: $0 == 1) }

        // Free, one vehicle.
        memory.remember(.init(percent: 40, isMaxE85: false), for: vehicles[0], among: [vehicles[0]], defaultPercent: 30)
        #expect(VehicleCreationPolicy.canAddVehicle(currentCount: 1, freeLimit: limit, canAccessUnlimitedVehicles: false) == false)
        // Pro, three vehicles.
        memory.remember(.init(percent: 50, isMaxE85: false), for: vehicles[1], among: vehicles, defaultPercent: 30)
        memory.remember(.init(percent: 60, isMaxE85: false), for: vehicles[2], among: vehicles, defaultPercent: 30)
        // Downgraded or grandfathered: all three vehicles stay usable and keep their targets.
        #expect(VehicleCreationPolicy.canAddVehicle(currentCount: 3, freeLimit: limit, canAccessUnlimitedVehicles: false) == false)
        #expect(vehicles.map { target(memory, $0, vehicles).percent } == [40, 50, 60])
    }

    // MARK: - Isolation

    @Test("The app's real preferences are never written by these tests")
    func standardDefaultsUntouched() {
        let before = UserDefaults.standard.dictionary(forKey: PumpTargetMemory.storageKey)?.count
        let memory = PumpTargetMemory(defaults: makeDefaults())
        let a = vehicle("A", created: 1_000, active: true)
        memory.remember(.init(percent: 50, isMaxE85: false), for: a, among: [a], defaultPercent: 30)
        _ = memory.migrateLegacyTarget(activeVehicle: a, among: [a], pumpContentIsValid: true)
        #expect(UserDefaults.standard.dictionary(forKey: PumpTargetMemory.storageKey)?.count == before)
    }
}
