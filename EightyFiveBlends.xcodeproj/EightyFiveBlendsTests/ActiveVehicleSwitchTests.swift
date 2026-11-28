//
//  ActiveVehicleSwitchTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — At the Pump's vehicle switcher and Garage share one activation rule.
//

import Foundation
import SwiftData
import Testing
@testable import EightyFiveBlends

@MainActor
struct ActiveVehicleSwitchTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(for: VehicleProfile.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    @Test("Activating a vehicle leaves exactly one active and saves")
    func activateLeavesOneActive() throws {
        let context = try makeContext()
        let mustang = VehicleProfile(nickname: "Mustang", tankSizeGallons: 16, isActive: true)
        let truck = VehicleProfile(nickname: "Truck", tankSizeGallons: 26)
        context.insert(mustang); context.insert(truck)
        try context.save()

        try ActiveVehicleSwitch.activate(truck, among: [mustang, truck], modelContext: context)
        #expect(truck.isActive)
        #expect(mustang.isActive == false)

        try ActiveVehicleSwitch.activate(mustang, among: [mustang, truck], modelContext: context)
        #expect(mustang.isActive)
        #expect(truck.isActive == false)
        let active = try context.fetch(FetchDescriptor<VehicleProfile>(predicate: #Predicate { $0.isActive }))
        #expect(active.map(\.nickname) == ["Mustang"])
    }

    @Test("Switching vehicles changes the tank size the blend is calculated with")
    func tankSizeFollowsVehicle() {
        let mustang = VehicleProfile(nickname: "Mustang", tankSizeGallons: 16)
        let truck = VehicleProfile(nickname: "Truck", tankSizeGallons: 26)
        let unset = VehicleProfile(nickname: "Project car", tankSizeGallons: 0)
        #expect(TankSizeResolution.resolve(vehicleTankSizeGallons: mustang.tankSizeGallons, calculatorTankSizeGallons: 12) == 16)
        #expect(TankSizeResolution.resolve(vehicleTankSizeGallons: truck.tankSizeGallons, calculatorTankSizeGallons: 12) == 26)
        // No capacity on the vehicle: fall back to the Calculator's own tank size, never a guess.
        #expect(TankSizeResolution.resolve(vehicleTankSizeGallons: unset.tankSizeGallons, calculatorTankSizeGallons: 12) == 12)
    }

    @Test("Vehicle summary shows name and tank size, or that the size is not set")
    func summaryText() {
        #expect(ActiveVehicleSwitch.summary(for: VehicleProfile(nickname: "Mustang", tankSizeGallons: 16)) == "Mustang · 16 gal")
        #expect(ActiveVehicleSwitch.summary(for: VehicleProfile(nickname: "Truck", tankSizeGallons: 15.5)) == "Truck · 15.5 gal")
        #expect(ActiveVehicleSwitch.summary(for: VehicleProfile(nickname: " ", tankSizeGallons: 0)) == "Unnamed vehicle · tank size not set")
    }

    @Test("The tank line names the capacity the blend uses and where it came from")
    func tankSourceLine() {
        #expect(ActiveVehicleSwitch.tankSourceLine(vehicleTankSizeGallons: 26, effectiveGallons: 26) == "Tank: 26 gal · from Garage")
        #expect(ActiveVehicleSwitch.tankSourceLine(vehicleTankSizeGallons: 0, effectiveGallons: 16)
                == "Tank: 16 gal · from Calculator (no tank size in Garage)")
        #expect(ActiveVehicleSwitch.tankSourceLine(vehicleTankSizeGallons: 0, effectiveGallons: 0)
                == "Tank: not set · enter a tank size in Calculator or Garage")
    }
}
