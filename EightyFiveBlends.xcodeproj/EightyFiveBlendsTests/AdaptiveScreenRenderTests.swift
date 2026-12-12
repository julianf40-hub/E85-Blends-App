//
//  AdaptiveScreenRenderTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — renders the real screens at a compact and an expanded window width, with clearly synthetic data in an
//  in-memory store, as review evidence for the adaptive layouts. These are SIMULATED widths in a test window, not a
//  physical iPhone Duo: they show what the app does with a given width, not how a device reports its window.
//
//  Opt-in only, so regular and regression runs never render these screens:
//    TEST_RUNNER_E85_ADAPTIVE_OUT=/some/folder xcodebuild test -only-testing:EightyFiveBlendsTests/AdaptiveScreenRenderTests …
//
//  More is not rendered here: its `.task` refreshes the remote gear catalog. Its readable-width change is covered by the
//  frame tests in AdaptiveLayoutTests.
//

import Testing
import SwiftUI
import SwiftData
import UIKit
@testable import EightyFiveBlends

private let renderOutput = ProcessInfo.processInfo.environment["E85_ADAPTIVE_OUT"]

@MainActor
@Suite("Adaptive screen renders (opt-in evidence)", .serialized, .enabled(if: renderOutput != nil))
struct AdaptiveScreenRenderTests {
    static let compact = CGSize(width: 402, height: 1_900)    // an iPhone 18 Pro-width window, tall to show more content
    static let expanded = CGSize(width: 900, height: 1_250)   // a simulated wide window

    // MARK: Synthetic data

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([VehicleProfile.self, FuelLogEntry.self, MaintenanceReminder.self,
                             ReminderCompletionRecord.self, FuelStation.self])
        let container = try ModelContainer(for: schema,
                                           configurations: [ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
        let context = container.mainContext
        let reference = Date(timeIntervalSinceReferenceDate: 818_000_000)
        let truck = VehicleProfile(nickname: "Demo Truck", year: "2020", make: "Sample", model: "Hauler", tankSizeGallons: 26,
                                   currentOdometer: 41_250, isFlexFuel: true, isActive: true,
                                   createdAt: reference, preferredEthanolTargetPercent: 40,
                                   calculatorPreferenceSemanticsVersion: 1)
        let coupe = VehicleProfile(nickname: "Example Coupe", year: "2018", make: "Sample", model: "Sprint", tankSizeGallons: 16,
                                   currentOdometer: 63_900, isFlexFuel: true, createdAt: reference.addingTimeInterval(60),
                                   calculatorPreferenceSemanticsVersion: 1)
        context.insert(truck); context.insert(coupe)
        context.insert(MaintenanceReminder(vehicleName: "Demo Truck", title: "Oil Change", category: "Engine", mileageEnabled: true,
                                           dueMileage: 42_000, repeatMileageInterval: 5_000, reminderIdentifier: "demo-oil"))
        context.insert(MaintenanceReminder(vehicleName: "Demo Truck", title: "Tire Rotation", category: "Tires", mileageEnabled: true,
                                           dueMileage: 41_000, repeatMileageInterval: 7_500, reminderIdentifier: "demo-tires"))
        for (index, blend) in [30.0, 40, 50].enumerated() {
            context.insert(FuelLogEntry(vehicleName: "Demo Truck", date: reference.addingTimeInterval(Double(index) * -604_800),
                                        stationName: "Demo Fuel", odometer: 41_000 - index * 300, targetBlendPercent: blend,
                                        finalBlendPercent: blend, gallonsAdded: 18, e85Gallons: 8, gasGallons: 10,
                                        e85PricePerGallon: 2.89, gasPricePerGallon: 3.29, totalCost: 56.02, mpg: 17.5))
        }
        try context.save()
        return container
    }

    // MARK: Rendering

    private func render<V: View>(_ name: String, _ view: V, container: ModelContainer, dark: Bool = false,
                                 sizes: [(String, CGSize)] = [("compact", compact), ("expanded", expanded)]) throws {
        let folder = URL(fileURLWithPath: try #require(renderOutput))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let searchStore = StationsRecentSearchStore(
            persistenceURL: FileManager.default.temporaryDirectory.appendingPathComponent("adaptive-render-\(UUID().uuidString).json"))
        for (label, size) in sizes {
            let root = view
                .modelContainer(container)
                .environment(StationLocationManager())
                .environment(AutomaticPumpDetectionService())
                .environment(RecentLiveStationCache())
                .environment(searchStore)
            let harness = AdaptiveHarness(root, size: size)
            harness.controller.overrideUserInterfaceStyle = dark ? .dark : .light
            harness.settle(); harness.settle()
            let format = UIGraphicsImageRendererFormat(); format.scale = 2
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                harness.controller.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            let data = try #require(image.pngData())
            try data.write(to: folder.appendingPathComponent("\(name)-\(label)\(dark ? "-dark" : "")-\(Int(size.width))pt.png"))
        }
    }

    private func pump(_ container: ModelContainer) -> some View {
        let vehicles = (try? container.mainContext.fetch(FetchDescriptor<VehicleProfile>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        return AtThePumpView(
            initialTankSizeGallons: 26, initialCurrentFuelLevelPercent: 25, initialCurrentFuelEthanolPercent: 10,
            initialTargetEthanolPercent: 40, initialE85EthanolPercent: 85, initialGasEthanolPercent: 10, initialE85Octane: 100,
            initialGasOctane: 91, activeVehicle: vehicles.first, garageVehicles: vehicles, stationContext: .noMatch,
            locationAccessDenied: false, selectAmbiguousCandidateAction: { _ in }, logFillUpAction: { _, _ in }, closeAction: {})
    }

    @Test("Render the screens, light and dark, compact and expanded")
    func renderScreens() throws {
        let container = try makeContainer()
        for dark in [false, true] {
            try render("calculator", CalculatorView(isActiveTab: false), container: container, dark: dark)
            try render("at-the-pump", pump(container), container: container, dark: dark)
            try render("garage", GarageView(), container: container, dark: dark)
            try render("stations-classic", StationsView(), container: container, dark: dark)
            try render("reminders", RemindersView(), container: container, dark: dark)
            try render("fuel-log", NavigationStack { FuelLogView() }, container: container, dark: dark)
            try render("onboarding", OnboardingView(), container: container, dark: dark)
        }
    }

    @Test("Accessibility text stays single-column on a wide window")
    func renderAccessibilityText() throws {
        let container = try makeContainer()
        try render("calculator-ax2", CalculatorView(isActiveTab: false).environment(\.dynamicTypeSize, .accessibility2),
                   container: container, sizes: [("expanded", Self.expanded)])
        try render("at-the-pump-ax2", pump(container).environment(\.dynamicTypeSize, .accessibility2),
                   container: container, sizes: [("expanded", Self.expanded)])
    }

    @Test("Threshold: 731 pt stays compact, 732 pt (700 pt of content) splits")
    func renderThreshold() throws {
        let container = try makeContainer()
        try render("calculator-threshold", CalculatorView(isActiveTab: false), container: container,
                   sizes: [("below", CGSize(width: 731, height: 1_250)), ("at", CGSize(width: 732, height: 1_250))])
    }
}
