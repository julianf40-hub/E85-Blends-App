//
//  Phase3CScreenRenderTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 Phase 3C — review renders at the iPhone Duo geometry measured on the device, with clearly synthetic
//  in-memory data. SIMULATED: a hosted test window, not the device and not the iPhone Duo simulator.
//  * Tab screens use the measured windows (folded 466 × 678, unfolded landscape 951 × 669) with 42 pt leading/trailing
//    safe-area insets, which reproduce the device's measured AdaptiveColumns widths: 350 folded, 835 unfolded.
//  * At the Pump is rendered at its folded sheet (382 pt, 350 pt of content), the 653 pt sheet the physical Duo gave
//    (621 pt of content, one column) and, from Phase 4, the full-window cover (951 pt window, 84 pt trailing safe area).
//  No tab bar is drawn (screens are hosted directly), so heights are slightly taller than on the device.
//
//  Opt-in only: TEST_RUNNER_E85_PHASE3C_OUT=/some/folder xcodebuild test -only-testing:EightyFiveBlendsTests/Phase3CScreenRenderTests
//

import Testing
import SwiftUI
import SwiftData
import UIKit
@testable import EightyFiveBlends

private let phase3COutput = ProcessInfo.processInfo.environment["E85_PHASE3C_OUT"]

@MainActor
@Suite("Phase 3C screen renders (opt-in evidence)", .serialized, .enabled(if: phase3COutput != nil))
struct Phase3CScreenRenderTests {
    struct Geometry {
        let label: String
        let size: CGSize
        let sideInset: CGFloat
        var trailingInset: CGFloat? = nil
    }

    static let folded = Geometry(label: "folded-350", size: CGSize(width: 466, height: 678), sideInset: 42)
    static let unfolded = Geometry(label: "unfolded-835", size: CGSize(width: 951, height: 669), sideInset: 42)
    static let foldedTall = Geometry(label: "folded-350-tall", size: CGSize(width: 466, height: 1_700), sideInset: 42)
    static let pumpFolded = Geometry(label: "sheet-350", size: CGSize(width: 382, height: 640), sideInset: 0)
    static let pumpBefore = Geometry(label: "sheet-621", size: CGSize(width: 653, height: 640), sideInset: 0)
    /// Phase 4: the full-window cover on the unfolded Duo: 951 × 669 window, 0 leading and 84 pt trailing safe area (as the
    /// device diagnostics report), 835 pt of content.
    static let pumpCover = Geometry(label: "cover-835", size: CGSize(width: 951, height: 669), sideInset: 0, trailingInset: 84)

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
        context.insert(truck)
        context.insert(MaintenanceReminder(vehicleName: "Demo Truck", title: "Oil Change", category: "Engine", mileageEnabled: true,
                                           dueMileage: 42_000, repeatMileageInterval: 5_000, reminderIdentifier: "demo-oil"))
        try context.save()
        return container
    }

    private func render<V: View>(_ name: String, _ view: V, container: ModelContainer, geometries: [Geometry],
                                 dark: Bool = false) throws {
        let folder = URL(fileURLWithPath: try #require(phase3COutput))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let searchStore = StationsRecentSearchStore(
            persistenceURL: FileManager.default.temporaryDirectory.appendingPathComponent("p3c-render-\(UUID().uuidString).json"))
        for geometry in geometries {
            let root = view
                .modelContainer(container)
                .environment(StationLocationManager())
                .environment(AutomaticPumpDetectionService())
                .environment(RecentLiveStationCache())
                .environment(searchStore)
            let harness = AdaptiveHarness(root, size: geometry.size)
            harness.controller.overrideUserInterfaceStyle = dark ? .dark : .light
            harness.controller.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: geometry.sideInset, bottom: 0,
                                                                       right: geometry.sideInset)
            harness.settle(); harness.settle(); harness.settle()
            let format = UIGraphicsImageRendererFormat(); format.scale = 2
            let image = UIGraphicsImageRenderer(size: geometry.size, format: format).image { _ in
                harness.controller.view.drawHierarchy(in: CGRect(origin: .zero, size: geometry.size), afterScreenUpdates: true)
            }
            try #require(image.pngData()).write(
                to: folder.appendingPathComponent("\(name)-\(geometry.label)\(dark ? "-dark" : "").png"))
        }
    }

    private func pump(_ container: ModelContainer) -> some View {
        let vehicles = (try? container.mainContext.fetch(FetchDescriptor<VehicleProfile>())) ?? []
        return AtThePumpView(
            initialTankSizeGallons: 26, initialCurrentFuelLevelPercent: 25, initialCurrentFuelEthanolPercent: 10,
            initialTargetEthanolPercent: 40, initialE85EthanolPercent: 85, initialGasEthanolPercent: 10, initialE85Octane: 100,
            initialGasOctane: 91, activeVehicle: vehicles.first, garageVehicles: vehicles, stationContext: .noMatch,
            locationAccessDenied: false, selectAmbiguousCandidateAction: { _ in }, logFillUpAction: { _, _ in }, closeAction: {})
    }

    @Test("Tab screens at the measured folded and unfolded widths, light and dark")
    func renderTabScreens() throws {
        let container = try makeContainer()
        for dark in [false, true] {
            try render("calculator", CalculatorView(isActiveTab: false), container: container,
                       geometries: [Self.folded, Self.unfolded], dark: dark)
            try render("stations-classic", StationsView(), container: container,
                       geometries: [Self.folded, Self.unfolded], dark: dark)
            try render("reminders", RemindersView(), container: container, geometries: [Self.folded, Self.unfolded], dark: dark)
        }
    }

    @Test("At the Pump at its folded sheet, the measured 653 pt sheet and the Phase 4 full-window cover")
    func renderPump() throws {
        let container = try makeContainer()
        for dark in [false, true] {
            try render("at-the-pump", pump(container), container: container,
                       geometries: [Self.pumpFolded, Self.pumpBefore, Self.pumpCover], dark: dark)
        }
    }

    @Test("Accessibility text: Calculator chips and header at the folded width")
    func renderAccessibility() throws {
        let container = try makeContainer()
        try render("calculator-ax3", CalculatorView(isActiveTab: false).environment(\.dynamicTypeSize, .accessibility3),
                   container: container, geometries: [Self.foldedTall, Self.unfolded])
        try render("reminders-ax1", RemindersView().environment(\.dynamicTypeSize, .accessibility1),
                   container: container, geometries: [Self.folded])
    }

    static let phone = Geometry(label: "phone-402", size: CGSize(width: 402, height: 1_500), sideInset: 0)
    static let foldedGear = Geometry(label: "folded-350", size: CGSize(width: 466, height: 1_500), sideInset: 42)
    static let unfoldedGear = Geometry(label: "unfolded-835", size: CGSize(width: 951, height: 1_500), sideInset: 42)

    @Test("Featured Partner: More banner and Recommended Gear card at phone, folded and unfolded widths")
    func renderFeaturedPartner() throws {
        let container = try makeContainer()
        for dark in [false, true] {
            try render("more", MoreView(), container: container, geometries: [Self.phone, Self.foldedGear, Self.unfoldedGear], dark: dark)
            try render("recommended-gear", RecommendedGearView(), container: container,
                       geometries: [Self.phone, Self.foldedGear, Self.unfoldedGear], dark: dark)
        }
        try render("recommended-gear-ax2", RecommendedGearView().environment(\.dynamicTypeSize, .accessibility2),
                   container: container, geometries: [Self.phone])
        try render("more-ax2", MoreView().environment(\.dynamicTypeSize, .accessibility2), container: container, geometries: [Self.phone])
        try render("recommended-gear-ax5", RecommendedGearView().environment(\.dynamicTypeSize, .accessibility5), container: container, geometries: [Self.phone])
        try render("about", NavigationStack { AboutView() }, container: container, geometries: [Self.phone, Self.unfoldedGear])
    }
}
