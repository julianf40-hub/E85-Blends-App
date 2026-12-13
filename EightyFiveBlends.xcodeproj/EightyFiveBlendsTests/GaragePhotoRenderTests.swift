//
//  GaragePhotoRenderTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — opt-in review renders of the Garage vehicle photo with clearly synthetic photographs (portrait 3:4,
//  4:3 landscape and 16:9 landscape, each with a frame and corner markers so any cropping is visible). SIMULATED: a hosted
//  test window, not the physical iPhone Duo.
//
//  TEST_RUNNER_E85_GARAGEPHOTO_OUT=/folder TEST_RUNNER_E85_GARAGEPHOTO_STAGE=before xcodebuild test \
//      -only-testing:EightyFiveBlendsTests/GaragePhotoRenderTests
//

import Testing
import SwiftUI
import SwiftData
import UIKit
@testable import EightyFiveBlends

private let garagePhotoOutput = ProcessInfo.processInfo.environment["E85_GARAGEPHOTO_OUT"]
private let garagePhotoStage = ProcessInfo.processInfo.environment["E85_GARAGEPHOTO_STAGE"] ?? "stage"

@MainActor
@Suite("Garage photo renders (opt-in evidence)", .serialized, .enabled(if: garagePhotoOutput != nil))
struct GaragePhotoRenderTests {
    struct Shape { let label: String; let size: CGSize }
    struct Geo { let label: String; let size: CGSize; let side: CGFloat }

    static let photos = [Shape(label: "portrait-3x4", size: CGSize(width: 900, height: 1_200)),
                         Shape(label: "landscape-4x3", size: CGSize(width: 1_200, height: 900)),
                         Shape(label: "landscape-16x9", size: CGSize(width: 1_200, height: 675))]
    static let geos = [Geo(label: "folded-portrait", size: CGSize(width: 466, height: 900), side: 42),
                       Geo(label: "unfolded-portrait", size: CGSize(width: 669, height: 951), side: 0),
                       Geo(label: "unfolded-landscape", size: CGSize(width: 951, height: 669), side: 42)]
    static let modes: [(String, ThemePreferenceOption, UIUserInterfaceStyle)] =
        [("light", .light, .light), ("dark", .dark, .dark), ("oled", .oledDark, .dark)]

    /// A synthetic "vehicle photo": sky, road, a simple truck silhouette centred, a 14 pt red frame and four corner markers.
    static func syntheticPhoto(_ shape: Shape) -> Data {
        let size = shape.size
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            let c = ctx.cgContext
            UIColor(red: 0.55, green: 0.75, blue: 0.95, alpha: 1).setFill(); c.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.30, green: 0.32, blue: 0.34, alpha: 1).setFill()
            c.fill(CGRect(x: 0, y: size.height * 0.68, width: size.width, height: size.height * 0.32))
            let w = size.width * 0.74, h = w * 0.34, x = (size.width - w) / 2, y = size.height * 0.68 - h * 0.86
            UIColor(red: 0.10, green: 0.45, blue: 0.25, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: x, y: y + h * 0.28, width: w, height: h * 0.52), cornerRadius: h * 0.08).fill()
            UIBezierPath(roundedRect: CGRect(x: x + w * 0.18, y: y, width: w * 0.5, height: h * 0.4), cornerRadius: h * 0.1).fill()
            UIColor.black.setFill()
            for fx in [0.2, 0.78] { UIBezierPath(ovalIn: CGRect(x: x + w * fx - h * 0.17, y: y + h * 0.62, width: h * 0.34, height: h * 0.34)).fill() }
            UIColor.red.setStroke(); c.setLineWidth(14); c.stroke(CGRect(origin: .zero, size: size).insetBy(dx: 7, dy: 7))
            UIColor.yellow.setFill()
            for (cx, cy) in [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0)] {
                c.fill(CGRect(x: cx * (size.width - 60), y: cy * (size.height - 60), width: 60, height: 60))
            }
        }
        return image.jpegData(compressionQuality: 0.85)!
    }

    private func container(photo: Data) throws -> ModelContainer {
        let schema = Schema([VehicleProfile.self, FuelLogEntry.self, MaintenanceReminder.self, ReminderCompletionRecord.self, FuelStation.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
        let truck = VehicleProfile(nickname: "Demo Truck", year: "2020", make: "Sample", model: "Hauler", tankSizeGallons: 26,
                                   currentOdometer: 41_250, isFlexFuel: true, isActive: true,
                                   vehiclePhotoData: photo,
                                   createdAt: Date(timeIntervalSinceReferenceDate: 818_000_000), preferredEthanolTargetPercent: 40,
                                   calculatorPreferenceSemanticsVersion: 1)
        container.mainContext.insert(truck)
        try container.mainContext.save()
        return container
    }

    @Test("Render Garage with each photo shape in each geometry and appearance")
    func renderGarage() throws {
        let folder = URL(fileURLWithPath: try #require(garagePhotoOutput)).appendingPathComponent(garagePhotoStage)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = UserDefaults.standard
        let key = AppPreferenceKey.themePreference
        let previous = defaults.object(forKey: key)
        defer { if let previous { defaults.set(previous, forKey: key) } else { defaults.removeObject(forKey: key) } }
        for shape in Self.photos {
            let box = try container(photo: Self.syntheticPhoto(shape))
            for geo in Self.geos {
                for (modeName, preference, style) in Self.modes {
                    defaults.set(preference.rawValue, forKey: key)
                    let root = GarageView().modelContainer(box)
                    let harness = AdaptiveHarness(root, size: geo.size)
                    harness.controller.overrideUserInterfaceStyle = style
                    harness.controller.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: geo.side, bottom: 0, right: geo.side)
                    harness.settle(); harness.settle(); harness.settle()
                    let format = UIGraphicsImageRendererFormat(); format.scale = 2
                    let image = UIGraphicsImageRenderer(size: geo.size, format: format).image { _ in
                        harness.controller.view.drawHierarchy(in: CGRect(origin: .zero, size: geo.size), afterScreenUpdates: true)
                    }
                    try #require(image.pngData()).write(to: folder.appendingPathComponent("garage-\(shape.label)-\(geo.label)-\(modeName).png"))
                }
            }
        }
    }
}
