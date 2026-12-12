//
//  InternalLayoutDiagnosticsTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 Phase 3C — the Internal diagnostics attribute what each adaptive container was really proposed to the
//  screen it belongs to (Phase 3B kept one last-writer value). INTERNAL_BUILD only: run with the Internal scheme.
//

#if INTERNAL_BUILD
import Testing
import SwiftUI
import UIKit
@testable import EightyFiveBlends

@MainActor
@Suite("Internal layout diagnostics (Internal scheme)", .serialized)
struct InternalLayoutDiagnosticsTests {
    private struct TwoScreens: View {
        var body: some View {
            VStack(spacing: 0) {
                AdaptiveColumns(spacing: 16) { Color.red.frame(height: 10) } secondary: { Color.blue.frame(height: 10) }
                    .padding(16)
                    .environment(\.internalLayoutScreen, "wide-test")
                Text("Readable").adaptiveReadableWidth()
                    .environment(\.internalLayoutScreen, "readable-test")
                AdaptiveColumns(spacing: 16) { Color.red.frame(height: 10) } secondary: { Color.blue.frame(height: 10) }
                    .frame(width: 400)
                    .environment(\.internalLayoutScreen, "narrow-test")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    @Test("Each container's proposal and chosen layout are recorded under its own screen label")
    func attributesPerScreen() {
        InternalLayoutRecorder.shared.reset()
        let harness = AdaptiveHarness(TwoScreens(), size: CGSize(width: 900, height: 600))
        harness.settle()
        let wide = InternalLayoutRecorder.shared.values(for: "wide-test")
        #expect(wide.columnsWidth == 868)
        #expect(wide.columnsExpanded == true)
        let narrow = InternalLayoutRecorder.shared.values(for: "narrow-test")
        #expect(narrow.columnsWidth == 400)
        #expect(narrow.columnsExpanded == false)
        #expect(InternalLayoutRecorder.shared.values(for: "readable-test").readableWidth == 900)
        #expect(InternalLayoutRecorder.shared.values(for: "readable-test").columnsWidth == nil)
        _ = harness
    }

    @Test("Screen samples carry no estimated content width")
    func noEstimatedWidth() throws {
        let sample = InternalScreenSample(
            screen: "calculator", presentation: "primary-window", windowWidth: 951, windowHeight: 669,
            screenWidth: 867, screenHeight: 586, screenSafeArea: InternalLayoutInsets(EdgeInsets(top: 0, leading: 42, bottom: 0, trailing: 42)),
            horizontalSizeClass: "regular", verticalSizeClass: "regular", dynamicType: "large", twoColumnThreshold: 700,
            columnsProposedWidth: 835, columnsLayout: "expanded", readableProposedWidth: nil)
        let json = String(decoding: try JSONEncoder().encode(sample), as: UTF8.self)
        #expect(json.contains("assumedContentWidth") == false)
        #expect(json.contains("derivedLayout") == false)
        #expect(json.contains("\"screen\":\"calculator\""))
        #expect(json.contains("\"presentation\":\"primary-window\""))
    }
}
#endif
