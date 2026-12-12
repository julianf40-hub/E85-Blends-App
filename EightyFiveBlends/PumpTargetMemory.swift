//
//  PumpTargetMemory.swift
//  EightyFiveBlends
//
//  85Blends 2.4.2 — At the Pump remembers its target blend per vehicle.
//
//  Before 2.4.2 the pump kept ONE target for the whole app (`lastPumpTargetBlend`), so switching vehicles carried the
//  previous vehicle's target over. Now every vehicle has its own remembered target, kept on this device in UserDefaults.
//  Nothing is added to the SwiftData/CloudKit schema, so Cloud Sync, vehicle identities and the Free/Pro limits are
//  untouched.
//
//  Identity: `VehicleProfile` has no stable ID, and a nickname can change or repeat, so a vehicle is keyed by its
//  `createdAt` (millisecond precision). It never changes after creation and Cloud Sync carries it to every device. Two
//  vehicles sharing one `createdAt` cannot be told apart, so neither remembers a target (they use their default).
//
//  Migration: the legacy global target is copied to exactly ONE vehicle, once: the active vehicle at the first pump
//  visit after updating. That is the vehicle the old value was written for. It is never copied to the others, and a
//  vehicle added later never inherits it. The legacy keys are left in place (rollback-safe, and still what the pump
//  uses with no vehicle at all).
//

import Foundation

struct PumpTargetMemory {
    struct Entry: Equatable {
        var percent: Double
        var isMaxE85: Bool
    }

    static let storageKey = "pumpTargetByVehicle.v1"
    static let migrationKey = "pumpTargetMigration.v1"
    static let targetRange: ClosedRange<Double> = 5...98

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Identity

    /// The vehicle's memory key, or nil when no other vehicle can be told apart from it.
    static func key(for vehicle: VehicleProfile, among vehicles: [VehicleProfile]) -> String? {
        let key = key(createdAt: vehicle.createdAt)
        let sharing = vehicles.filter { Self.key(createdAt: $0.createdAt) == key }.count
        return sharing <= 1 ? key : nil
    }

    static func key(createdAt: Date) -> String {
        "v\(Int64((createdAt.timeIntervalSinceReferenceDate * 1000).rounded()))"
    }

    // MARK: - Read / write

    func entry(forKey key: String) -> Entry? {
        guard let stored = defaults.dictionary(forKey: Self.storageKey)?[key] as? [String: Any],
              let percent = stored["percent"] as? Double,
              percent.isFinite, Self.targetRange.contains(percent) else { return nil }
        return Entry(percent: percent, isMaxE85: stored["max"] as? Bool ?? false)
    }

    /// Remembers `entry` for the vehicle. A value equal to what the vehicle would use anyway (`defaultPercent`, not Max E85)
    /// is not stored when nothing is stored yet, so restoring a default never freezes it. Out-of-range values are ignored.
    func record(_ entry: Entry, forKey key: String, defaultPercent: Double) {
        guard entry.percent.isFinite, Self.targetRange.contains(entry.percent) else { return }
        if self.entry(forKey: key) == nil, entry.isMaxE85 == false, entry.percent == defaultPercent { return }
        var all = defaults.dictionary(forKey: Self.storageKey) ?? [:]
        all[key] = ["percent": entry.percent, "max": entry.isMaxE85]
        defaults.set(all, forKey: Self.storageKey)
    }

    /// Forgets a deleted vehicle's target.
    func remove(forKey key: String) {
        guard var all = defaults.dictionary(forKey: Self.storageKey), all[key] != nil else { return }
        all[key] = nil
        defaults.set(all, forKey: Self.storageKey)
    }

    // MARK: - Migration

    /// Copies the legacy global target to the active vehicle, once. A no-op when there is no active vehicle yet (it waits
    /// for one), when the vehicle cannot be told apart, or when it already has a target. Always safe to call again.
    @discardableResult
    func migrateLegacyTarget(activeVehicle: VehicleProfile?, among vehicles: [VehicleProfile], pumpContentIsValid: Bool) -> Bool {
        guard defaults.bool(forKey: Self.migrationKey) == false,
              let activeVehicle, let key = Self.key(for: activeVehicle, among: vehicles) else { return false }
        defaults.set(true, forKey: Self.migrationKey)

        guard entry(forKey: key) == nil else { return false }
        let isMax = (defaults.object(forKey: AppPreferenceKey.lastPumpTargetIsMaxE85) as? Bool ?? false) && pumpContentIsValid
        let legacy = defaults.object(forKey: AppPreferenceKey.lastPumpTargetBlend) as? Double
        guard let legacy, legacy.isFinite, Self.targetRange.contains(legacy) else {
            // Only the Max E85 intent was saved: it still belongs to this vehicle.
            if isMax { record(Entry(percent: 85, isMaxE85: true), forKey: key, defaultPercent: -1) }
            return isMax
        }
        record(Entry(percent: legacy, isMaxE85: isMax), forKey: key, defaultPercent: -1)
        return true
    }

    // MARK: - Resolution

    /// The target the pump opens with for `vehicle`: its own remembered target, else `defaultPercent` (its configured
    /// Preferred Ethanol Target). `isMaxE85` is honoured only while a valid pump content is known. With no vehicle at all,
    /// the legacy global target is used, exactly as before 2.4.2. A vehicle that cannot be told apart uses its default.
    func resolvedTarget(
        for vehicle: VehicleProfile?,
        among vehicles: [VehicleProfile],
        defaultPercent: Double,
        pumpContentIsValid: Bool
    ) -> Entry {
        guard let vehicle else {
            let legacy = defaults.object(forKey: AppPreferenceKey.lastPumpTargetBlend) as? Double
            let isMax = (defaults.object(forKey: AppPreferenceKey.lastPumpTargetIsMaxE85) as? Bool ?? false) && pumpContentIsValid
            let valid = legacy.flatMap { $0.isFinite && Self.targetRange.contains($0) ? $0 : nil }
            return Entry(percent: valid ?? defaultPercent, isMaxE85: isMax)
        }
        guard let key = Self.key(for: vehicle, among: vehicles), let stored = entry(forKey: key) else {
            return Entry(percent: defaultPercent, isMaxE85: false)
        }
        return Entry(percent: stored.percent, isMaxE85: stored.isMaxE85 && pumpContentIsValid)
    }

    /// Persists the pump's current target for `vehicle` (the legacy global keys when there is no vehicle).
    func remember(_ entry: Entry, for vehicle: VehicleProfile?, among vehicles: [VehicleProfile], defaultPercent: Double) {
        guard let vehicle else {
            defaults.set(entry.percent, forKey: AppPreferenceKey.lastPumpTargetBlend)
            defaults.set(entry.isMaxE85, forKey: AppPreferenceKey.lastPumpTargetIsMaxE85)
            return
        }
        guard let key = Self.key(for: vehicle, among: vehicles) else { return }
        record(entry, forKey: key, defaultPercent: defaultPercent)
    }
}
