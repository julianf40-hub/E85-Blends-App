import Foundation
import SwiftData

/// 85Blends 2.4.2 — the one "make this the active vehicle" rule, shared by Garage's Set Active
/// action and At the Pump's vehicle switcher: exactly one vehicle is active, and every vehicle
/// whose flag changed gets a fresh `updatedAt` (so Cloud Sync carries the change).
@MainActor
enum ActiveVehicleSwitch {
    /// Marks `vehicle` active and every other vehicle inactive, then saves. Throws if the save
    /// fails; the caller decides how to report it.
    static func activate(_ vehicle: VehicleProfile, among vehicles: [VehicleProfile], modelContext: ModelContext) throws {
        for other in vehicles where other.persistentModelID != vehicle.persistentModelID && other.isActive {
            other.isActive = false
            other.updatedAt = .now
        }
        vehicle.isActive = true
        vehicle.updatedAt = .now
        try modelContext.save()
    }

    /// "Mustang · 16 gal", "Mustang · tank size not set".
    static func summary(for vehicle: VehicleProfile) -> String {
        let name = vehicle.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = name.isEmpty ? "Unnamed vehicle" : name
        return "\(displayName) · \(tankText(vehicle.tankSizeGallons))"
    }

    /// The At the Pump card's tank line: the capacity the blend actually uses and where it came
    /// from. The app works in US gallons throughout (no unit setting), so this does too.
    static func tankSourceLine(vehicleTankSizeGallons: Double, effectiveGallons: Double) -> String {
        if vehicleTankSizeGallons > 0 {
            return "Tank: \(tankText(effectiveGallons)) · from Garage"
        }
        guard effectiveGallons > 0 else {
            return "Tank: not set · enter a tank size in Calculator or Garage"
        }
        return "Tank: \(tankText(effectiveGallons)) · from Calculator (no tank size in Garage)"
    }

    /// "16 gal", "15.5 gal", or "tank size not set" for a vehicle without a real capacity.
    static func tankText(_ gallons: Double) -> String {
        guard gallons > 0 else { return "tank size not set" }
        return "\(gallons.formatted(.number.precision(.fractionLength(0...1)))) gal"
    }
}
