//
//  Phase3CRefinementTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 Phase 3C — the expanded-window refinements: Calculator independent columns, the At the Pump sheet
//  width, Classic Stations map height, the Pro station card width and camera viewport, accessibility chip wrapping, and
//  the Stations location-denied alert policy. The 700 pt breakpoint and larger-text thresholds are asserted unchanged.
//

import Testing
import SwiftUI
import UIKit
@testable import EightyFiveBlends

@Suite("Phase 3C adaptive refinements")
struct Phase3CRefinementTests {

    @Test("Breakpoint and larger-text thresholds are unchanged")
    func thresholdsUnchanged() {
        #expect(AdaptiveLayoutPolicy.twoColumnThreshold(for: .large) == 700)
        #expect(AdaptiveLayoutPolicy.twoColumnThreshold(for: .xLarge) == 780)
        #expect(AdaptiveLayoutPolicy.twoColumnThreshold(for: .xxxLarge) == 860)
        #expect(AdaptiveLayoutPolicy.twoColumnThreshold(for: .accessibility1) == nil)
    }

    // MARK: Calculator

    @Test("Calculator: independent columns only when expanded AND tall enough",
          arguments: [
            // Measured Duo states (window minus 2 × 42 pt safe area): unfolded landscape tab screen ~867 × 586.
            (CGSize(width: 867, height: 586), DynamicTypeSize.large, true),
            (CGSize(width: 732, height: 586), .large, true),       // exactly 700 pt of content
            (CGSize(width: 731, height: 586), .large, false),      // just below
            (CGSize(width: 382, height: 595), .large, false),      // folded
            (CGSize(width: 402, height: 780), .large, false),      // iPhone 18 Pro
            (CGSize(width: 867, height: 400), .large, false),      // short window: no forced side panel
            (CGSize(width: 867, height: 586), .xxxLarge, false),   // 835 < 860: AdaptiveColumns itself is compact
            (CGSize(width: 867, height: 586), .accessibility2, false),
          ])
    func calculatorIndependentColumns(size: CGSize, type: DynamicTypeSize, expected: Bool) {
        #expect(AdaptiveLayoutPolicy.usesIndependentColumns(screenSize: size, dynamicTypeSize: type) == expected)
    }

    // MARK: At the Pump presentation (Phase 4)

    @Test("Pump: full-window cover only when it gives two columns; folded and phone-width windows keep the sheet")
    func pumpPresentation() {
        func style(_ width: CGFloat, _ type: DynamicTypeSize = .large) -> AdaptiveLayoutPolicy.PumpPresentationStyle {
            AdaptiveLayoutPolicy.pumpPresentation(availableWidth: width, dynamicTypeSize: type)
        }
        // Unfolded Duo, landscape: 951 pt window, 84 pt trailing safe area → 867 pt screen → 835 pt of content.
        #expect(style(867) == .fullWindow)
        #expect(style(951) == .fullWindow)
        // Folded (350 pt of content = 382 pt screen), the 469 pt window, unfolded portrait (unverified), phones: sheet.
        for width in [CGFloat(382), 385, 402, 434, 466, 669] { #expect(style(width) == .sheet) }
        // Unfolded portrait on the Duo (669 × 951 window): Calculator/Garage report a 637 pt screen, Stations/Reminders
        // 669 pt. Pump content would be 605 / 637 pt, below the 700 pt breakpoint → the existing sheet, unchanged.
        #expect(style(637) == .sheet)
        #expect(style(669) == .sheet)
        // Not measured yet (0), and non-finite: the sheet.
        #expect(style(0) == .sheet)
        #expect(style(.infinity) == .sheet)
        // Accessibility sizes never use columns, so never a full-window cover.
        #expect(style(1_400, .accessibility1) == .sheet)
        // xxxLarge needs 860 pt of content: 867 pt is not enough.
        #expect(style(867, .xxxLarge) == .sheet)
        #expect(style(892, .xxxLarge) == .fullWindow)
        // The 700 pt breakpoint is unchanged: exactly 700 pt of content (732 pt screen) is the edge.
        #expect(style(732) == .fullWindow)
        #expect(style(731) == .sheet)
        // Never a full-window cover that is still one column.
        for width in stride(from: CGFloat(300), through: 1_400, by: 7) {
            for type in [DynamicTypeSize.large, .xLarge, .xxxLarge, .accessibility2] where style(width, type) == .fullWindow {
                #expect(AdaptiveLayoutPolicy.layoutClass(forContentWidth: width - 32, dynamicTypeSize: type) == .expanded)
            }
        }
    }

    // MARK: Stations

    @Test("Classic Stations map: 200 pt on every compact width, taller (200…380) when expanded")
    func classicMapHeight() {
        #expect(AdaptiveLayoutPolicy.classicStationsMapHeight(contentWidth: 350, viewportHeight: 595, dynamicTypeSize: .large) == 200)
        #expect(AdaptiveLayoutPolicy.classicStationsMapHeight(contentWidth: 370, viewportHeight: 780, dynamicTypeSize: .large) == 200)
        #expect(AdaptiveLayoutPolicy.classicStationsMapHeight(contentWidth: 835, viewportHeight: 586, dynamicTypeSize: .large) == 293)
        #expect(AdaptiveLayoutPolicy.classicStationsMapHeight(contentWidth: 835, viewportHeight: 300, dynamicTypeSize: .large) == 200)
        #expect(AdaptiveLayoutPolicy.classicStationsMapHeight(contentWidth: 1_100, viewportHeight: 1_200, dynamicTypeSize: .large) == 380)
        #expect(AdaptiveLayoutPolicy.classicStationsMapHeight(contentWidth: 835, viewportHeight: 586, dynamicTypeSize: .accessibility1) == 200)
    }

    @Test("Pro station card: readable width only on expanded widths")
    func proCardWidth() {
        #expect(AdaptiveLayoutPolicy.proStationDetailCardWidth(containerWidth: 867, dynamicTypeSize: .large) == 440)
        #expect(AdaptiveLayoutPolicy.proStationDetailCardWidth(containerWidth: 402, dynamicTypeSize: .large) == nil)
        #expect(AdaptiveLayoutPolicy.proStationDetailCardWidth(containerWidth: 382, dynamicTypeSize: .large) == nil)
        #expect(AdaptiveLayoutPolicy.proStationDetailCardWidth(containerWidth: 867, dynamicTypeSize: .accessibility3) == nil)
    }

    @Test("Pro map viewport: a narrow card clears a leading strip when that keeps more map visible")
    func proViewportOverlay() {
        let size = CGSize(width: 867, height: 640)
        // Wide window, 452 pt (440 + margin) card, 400 pt tall: leading strip keeps 355 × 580 visible vs band 807 × 180.
        let strip = StationsMapViewport.overlay(size: size, topInset: 60, hiddenBelow: 0, bottomSurface: 400,
                                                bottomSurfaceWidth: 452, trailingInset: 60)
        #expect(strip.leadingInset == 452)
        #expect(strip.bottomInset == 0)
        // A shorter card is cheaper as a bottom band (312 pt: band 807 × 268 beats strip 355 × 580).
        let band = StationsMapViewport.overlay(size: size, topInset: 60, hiddenBelow: 0, bottomSurface: 312,
                                               bottomSurfaceWidth: 452, trailingInset: 60)
        #expect(band.leadingInset == 0)
        #expect(band.bottomInset == 312)
        // Full-width surfaces (compact card, Favorites panel) are always the bottom band, exactly as before.
        let compact = StationsMapViewport.overlay(size: CGSize(width: 402, height: 700), topInset: 60, hiddenBelow: 34,
                                                  bottomSurface: 312, bottomSurfaceWidth: 402, trailingInset: 60)
        #expect(compact == StationsMapViewport(size: CGSize(width: 402, height: 700), topInset: 60, bottomInset: 346,
                                               leadingInset: 0, trailingInset: 60))
        let favorites = StationsMapViewport.overlay(size: size, topInset: 60, hiddenBelow: 0, bottomSurface: 312,
                                                    bottomSurfaceWidth: 0, trailingInset: 60)
        #expect(favorites.bottomInset == 312 && favorites.leadingInset == 0)
        // No surface: unchanged.
        let none = StationsMapViewport.overlay(size: size, topInset: 60, hiddenBelow: 10, bottomSurface: 0,
                                               bottomSurfaceWidth: 0, trailingInset: 60)
        #expect(none.bottomInset == 10 && none.leadingInset == 0)
    }

    // MARK: Contrast

    private static func luminance(_ color: UIColor) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func lin(_ c: CGFloat) -> Double { let c = Double(c); return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    private static func contrast(_ a: UIColor, _ b: UIColor) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test("Light mode: accent result text reaches 4.5:1 on white; the brand accent itself is unchanged")
    @MainActor
    func greenTextContrast() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let text = UIColor(AppTheme.Colors.primaryGreenText).resolvedColor(with: light)
        #expect(Self.contrast(text, .white) >= 4.5)
        // The fill colour stays the brand green (this is the ~1.6:1 value that motivated the text variant).
        #expect(Self.contrast(UIColor(AppAccentTheme.originalGreen.primaryColor), .white) < 3)
        #expect(Self.contrast(UIColor(AppAccentTheme.performanceBlue.primaryColor), .white) >= 4.5)
        #expect(AppTheme.Colors.readableText(for: AppTheme.Colors.gasOrange) == AppTheme.Colors.gasOrange)
    }

    // MARK: Location denied alert

    @Test("Location denied alert: only an explicit Stations request still waiting may alert",
          arguments: [ClearSearchOutcome.Authorization.notDetermined, .denied, .restricted, .authorized])
    func deniedAlertPolicy(authorization: ClearSearchOutcome.Authorization) {
        for nearby in [false, true] {
            for myLocation in [false, true] {
                let alerts = StationsLocationDeniedAlertPolicy.presentsAlert(
                    afterChangeTo: authorization, explicitNearbySearchPending: nearby, myLocationPending: myLocation)
                let denied = authorization == .denied || authorization == .restricted
                #expect(alerts == (denied && (nearby || myLocation)))
            }
        }
        // The reported case: a denial made elsewhere while Stations waits for nothing never alerts.
        #expect(StationsLocationDeniedAlertPolicy.presentsAlert(afterChangeTo: .denied, explicitNearbySearchPending: false,
                                                                 myLocationPending: false) == false)
    }
}

// MARK: - Wrapping chips

@MainActor
@Suite("Wrapping row layout", .serialized)
struct WrappingRowLayoutTests {
    private final class Frames { var frames: [String: CGRect] = [:] }

    private struct Chips: View {
        let frames: Frames
        var body: some View {
            WrappingRowLayout(spacing: 10, rowSpacing: 10) {
                ForEach(["E20", "E30", "E40", "E50", "E60", "E85"], id: \.self) { label in
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.frames[label] = $0 }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.dynamicTypeSize, .accessibility3)
        }
    }

    @Test("At accessibility sizes every chip is whole, inside the row, and the row wraps", arguments: [CGFloat(350), 402])
    func chipsWrapWithinWidth(width: CGFloat) throws {
        let frames = Frames()
        let harness = AdaptiveHarness(Chips(frames: frames), size: CGSize(width: width, height: 900))
        harness.settle()
        #expect(frames.frames.count == 6)
        let rows = Set(frames.frames.values.map { Int($0.minY.rounded()) })
        #expect(rows.count > 1)
        for (label, frame) in frames.frames {
            #expect(frame.maxX <= width + 0.5, "\(label) overflows: \(frame)")
            // Whole label: as wide as its unconstrained ideal (no truncation).
            let ideal = UIHostingController(rootView: Text(label).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 10).environment(\.dynamicTypeSize, .accessibility3))
                .sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
            #expect(abs(frame.width - ideal.width) < 1, "\(label) \(frame.width) vs ideal \(ideal.width)")
        }
        _ = harness
    }
}
