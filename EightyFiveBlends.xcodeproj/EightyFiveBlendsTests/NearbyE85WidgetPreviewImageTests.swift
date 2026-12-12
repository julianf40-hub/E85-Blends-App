//
//  NearbyE85WidgetPreviewImageTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — the three Free-user "Nearby E85 widget" preview images in the asset catalog
//  (NearbyE85WidgetPreview{Small,,Large}, each with a light and a dark variant) are RENDERED from the real
//  `NearbyE85WidgetView` with the deterministic, clearly synthetic fixtures below. Nothing here is a real station, a real
//  place or a live price, and the map is a generated street grid with no labels.
//
//  To regenerate the images:
//    TEST_RUNNER_E85_PREVIEW_OUT=/some/folder xcodebuild test -only-testing:EightyFiveBlendsTests/NearbyE85WidgetPreviewImageTests …
//  Without that variable the render test only checks the output, and writes nothing.
//

import XCTest
import SwiftUI
import WidgetKit
import UIKit
@testable import EightyFiveBlends

enum NearbyE85PreviewFixtures {
    /// A fixed, local-noon "now": every report below lands on the same calendar day, so each price reads "Reported today".
    static let referenceDate: Date = {
        var parts = DateComponents(); parts.year = 2026; parts.month = 12; parts.day = 11; parts.hour = 12
        return Calendar.current.date(from: parts)!
    }()

    // Pixel sizes of the shipped images (3x): the widget family sizes of a current iPhone, in points.
    static let smallSize = CGSize(width: 492.0 / 3, height: 492.0 / 3)
    static let mediumSize = CGSize(width: 1046.0 / 3, height: 494.0 / 3)
    static let largeSize = CGSize(width: 1046.0 / 3, height: 1092.0 / 3)
    static let cornerRadius: CGFloat = 22

    static func size(for family: WidgetFamily) -> CGSize {
        switch family { case .systemMedium: mediumSize; case .systemLarge: largeSize; default: smallSize }
    }

    /// Synthetic, brand-free names; E85 prices a driver would plausibly see; three different ethanol blends.
    static let stations: [NearbyE85Station] = [
        station("example-1", "Demo Fuel", miles: 0.8, price: 2.89, hoursAgo: 1, ethanol: 85, ethanolHoursAgo: 2),
        station("example-2", "Sample Fuel Co", miles: 2.4, price: 3.09, hoursAgo: 3, ethanol: 70, ethanolHoursAgo: 4),
        station("example-3", "Example Fuel Stop", miles: 4.1, price: 2.99, hoursAgo: 2, ethanol: 51, ethanolHoursAgo: 1),
    ]

    private static func station(_ id: String, _ name: String, miles: Double, price: Double, hoursAgo: Double,
                                ethanol: Double, ethanolHoursAgo: Double) -> NearbyE85Station {
        NearbyE85Station(
            id: id, name: name, address: "Demonstration data", latitude: 0.001, longitude: 0.001, distanceMiles: miles,
            price: .init(dollarsPerGallon: price, reportedAt: referenceDate.addingTimeInterval(-hoursAgo * 3600), source: .community),
            ethanol: .init(percentage: ethanol, reportedAt: referenceDate.addingTimeInterval(-ethanolHoursAgo * 3600)))
    }

    static var snapshot: NearbyE85Snapshot {
        NearbyE85Snapshot.make(stations: stations, radiusMiles: 25, updatedAt: referenceDate.addingTimeInterval(-120),
                               locationAt: referenceDate.addingTimeInterval(-120), userLatitude: 0.0, userLongitude: 0.0)
    }

    static func entry(family: WidgetFamily, scheme: ColorScheme) -> NearbyE85Entry {
        var mapRender: NearbyE85MapRender?
        if family != .systemSmall {
            let size = NearbyE85MapRenderer.mapSize(for: self.size(for: family), heightFraction: family == .systemMedium ? 1.0 : 0.6)
            mapRender = self.mapRender(size: size, scheme: scheme, family: family)
        }
        return NearbyE85Entry(date: referenceDate, snapshot: snapshot, access: .pro, mapRender: mapRender, isDemonstration: true)
    }

    // MARK: - Synthetic map

    static func mapRender(size: CGSize, scheme: ColorScheme, family: WidgetFamily) -> NearbyE85MapRender {
        let dark = scheme == .dark
        let ground = dark ? UIColor(white: 0.17, alpha: 1) : UIColor(red: 0.94, green: 0.93, blue: 0.90, alpha: 1)
        let road = dark ? UIColor(white: 0.30, alpha: 1) : UIColor.white
        let casing = dark ? UIColor(white: 0.12, alpha: 1) : UIColor(red: 0.80, green: 0.80, blue: 0.80, alpha: 1)
        let park = dark ? UIColor(red: 0.17, green: 0.27, blue: 0.19, alpha: 1) : UIColor(red: 0.80, green: 0.90, blue: 0.78, alpha: 1)
        let water = dark ? UIColor(red: 0.13, green: 0.22, blue: 0.31, alpha: 1) : UIColor(red: 0.70, green: 0.83, blue: 0.93, alpha: 1)

        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            ground.setFill(); cg.fill(CGRect(origin: .zero, size: size))
            // A river band and two parks, placed by fraction so every size gets the same composition.
            water.setFill()
            let river = UIBezierPath()
            river.move(to: CGPoint(x: -10, y: size.height * 0.78))
            river.addCurve(to: CGPoint(x: size.width + 10, y: size.height * 0.52),
                           controlPoint1: CGPoint(x: size.width * 0.35, y: size.height * 0.95),
                           controlPoint2: CGPoint(x: size.width * 0.65, y: size.height * 0.40))
            river.addLine(to: CGPoint(x: size.width + 10, y: size.height * 0.64))
            river.addCurve(to: CGPoint(x: -10, y: size.height * 0.92),
                           controlPoint1: CGPoint(x: size.width * 0.65, y: size.height * 0.52),
                           controlPoint2: CGPoint(x: size.width * 0.35, y: size.height * 1.07))
            river.close(); river.fill()
            park.setFill()
            cg.fill(CGRect(x: size.width * 0.08, y: size.height * 0.10, width: size.width * 0.16, height: size.height * 0.26))
            cg.fill(CGRect(x: size.width * 0.70, y: size.height * 0.60, width: size.width * 0.14, height: size.height * 0.2))

            // Street grid: casing first, then the road fill, so crossings read as joined.
            func strokeRoad(_ points: [CGPoint], width: CGFloat) {
                let path = UIBezierPath(); path.move(to: points[0]); points.dropFirst().forEach { path.addLine(to: $0) }
                path.lineCapStyle = .round; path.lineJoinStyle = .round
                casing.setStroke(); path.lineWidth = width + 1.5; path.stroke()
                road.setStroke(); path.lineWidth = width; path.stroke()
            }
            let cell: CGFloat = max(size.width, size.height) / 7
            var x: CGFloat = cell * 0.4
            while x < size.width + cell { strokeRoad([CGPoint(x: x, y: -5), CGPoint(x: x + cell * 0.12, y: size.height + 5)], width: 4); x += cell }
            var y: CGFloat = cell * 0.35
            while y < size.height + cell { strokeRoad([CGPoint(x: -5, y: y), CGPoint(x: size.width + 5, y: y - cell * 0.1)], width: 4); y += cell * 0.8 }
            // Two wider avenues, one diagonal.
            strokeRoad([CGPoint(x: -5, y: size.height * 0.2), CGPoint(x: size.width + 5, y: size.height * 0.85)], width: 8)
            strokeRoad([CGPoint(x: size.width * 0.5, y: -5), CGPoint(x: size.width * 0.52, y: size.height + 5)], width: 8)
        }

        // Pins stay clear of the top-trailing refresh control (and Large's trailing zoom stack).
        func at(_ fx: CGFloat, _ fy: CGFloat) -> CGPoint { CGPoint(x: size.width * fx, y: size.height * fy) }
        let markers = [
            NearbyE85MapMarker(id: "example-1", kind: .nearestStation, point: at(0.60, 0.40),
                               price: stations[0].price),
            NearbyE85MapMarker(id: "example-2", kind: .station, point: at(0.24, 0.62), price: nil),
            NearbyE85MapMarker(id: "example-3", kind: .station, point: at(0.78, family == .systemMedium ? 0.76 : 0.80), price: nil),
            NearbyE85MapMarker(id: "user", kind: .user, point: at(0.44, 0.66), price: nil),
        ]
        return NearbyE85MapRender(image: image, size: size, markers: markers)
    }

    // MARK: - Rendering

    @MainActor
    static func render(family: WidgetFamily, scheme: ColorScheme) -> UIImage? {
        let size = self.size(for: family)
        let widgetBackground = scheme == .dark ? Color(red: 0.11, green: 0.11, blue: 0.118) : Color.white
        let view = NearbyE85WidgetView(entry: entry(family: family, scheme: scheme), family: family).content
            .environment(\.colorScheme, scheme)
            .frame(width: size.width, height: size.height)
            .background(widgetBackground)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        renderer.isOpaque = false
        return renderer.uiImage
    }

    static let assetNames: [(WidgetFamily, String)] = [
        (.systemSmall, "NearbyE85WidgetPreviewSmall"), (.systemMedium, "NearbyE85WidgetPreview"), (.systemLarge, "NearbyE85WidgetPreviewLarge"),
    ]
}

@MainActor
final class NearbyE85WidgetPreviewImageTests: XCTestCase {
    func testFixturesAreSyntheticFreshAndVaried() {
        let stations = NearbyE85PreviewFixtures.stations
        let now = NearbyE85PreviewFixtures.referenceDate
        XCTAssertEqual(stations.count, 3)
        // Varied ethanol percentages, and no two stations share one.
        let blends = stations.compactMap { $0.ethanol?.percentage }
        XCTAssertEqual(Set(blends).count, 3)
        XCTAssertTrue(blends.allSatisfy { (50...85).contains($0) })
        for station in stations {
            // Realistic E85 prices, never stale or "check price", every report from the same day.
            let price = try! XCTUnwrap(station.price)
            XCTAssertTrue((2.5...3.6).contains(price.dollarsPerGallon))
            XCTAssertEqual(price.status(at: now), "Reported today")
            XCTAssertTrue(price.isFreshEnoughForMapBadge(at: now))
            XCTAssertEqual(StationDataValidation.daysSince(try! XCTUnwrap(station.ethanol).reportedAt, asOf: now), 0)
            // Clearly synthetic: a generic name and no street address.
            XCTAssertTrue(["Example", "Sample", "Demo"].contains { station.name.hasPrefix($0) })
            XCTAssertEqual(station.address, "Demonstration data")
            XCTAssertEqual(station.latitude, 0.001, accuracy: 0.01, "no real location")
        }
        XCTAssertFalse(NearbyE85PreviewFixtures.snapshot.isStale(at: now), "no older-location warning")
    }

    func testRealEntriesAreNeverDemonstrations() {
        let entry = NearbyE85Entry(date: .now, snapshot: nil, access: .pro)
        XCTAssertFalse(entry.isDemonstration, "only the preview fixtures hide the live age counters")
    }

    /// Renders all six images. With TEST_RUNNER_E85_PREVIEW_OUT set, writes them there (see the file header).
    func testRendersAllPreviewImages() throws {
        let outputDirectory = ProcessInfo.processInfo.environment["E85_PREVIEW_OUT"]
        for (family, name) in NearbyE85PreviewFixtures.assetNames {
            for scheme in [ColorScheme.light, .dark] {
                let image = try XCTUnwrap(NearbyE85PreviewFixtures.render(family: family, scheme: scheme))
                let expected = NearbyE85PreviewFixtures.size(for: family)
                XCTAssertEqual(Int((image.size.width * image.scale).rounded()), Int((expected.width * 3).rounded()))
                XCTAssertEqual(Int((image.size.height * image.scale).rounded()), Int((expected.height * 3).rounded()))
                if let outputDirectory, let data = image.pngData() {
                    let file = URL(fileURLWithPath: outputDirectory).appendingPathComponent("\(name)\(scheme == .dark ? "-dark" : "").png")
                    try data.write(to: file)
                }
            }
        }
    }

    /// The shipped catalog images exist in both appearances at the expected pixel size.
    func testShippedAssetsHaveLightAndDarkVariants() throws {
        for (family, name) in NearbyE85PreviewFixtures.assetNames {
            let expected = NearbyE85PreviewFixtures.size(for: family)
            for style in [UIUserInterfaceStyle.light, .dark] {
                let image = try XCTUnwrap(UIImage(named: name, in: Bundle.main, compatibleWith: UITraitCollection(userInterfaceStyle: style)),
                                          "\(name) (\(style == .dark ? "dark" : "light"))")
                XCTAssertEqual(Int((image.size.width * image.scale).rounded()), Int((expected.width * 3).rounded()), name)
                XCTAssertEqual(Int((image.size.height * image.scale).rounded()), Int((expected.height * 3).rounded()), name)
            }
            let light = UIImage(named: name, in: Bundle.main, compatibleWith: UITraitCollection(userInterfaceStyle: .light))
            let dark = UIImage(named: name, in: Bundle.main, compatibleWith: UITraitCollection(userInterfaceStyle: .dark))
            XCTAssertNotEqual(light?.pngData(), dark?.pngData(), "\(name): the dark variant must differ from the light one")
        }
    }
}

