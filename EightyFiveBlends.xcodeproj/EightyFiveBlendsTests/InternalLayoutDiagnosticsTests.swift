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

    @Test("Dismissing a presented screen hands the badge back to the screen underneath it")
    func attributionAfterDismissal() {
        let board = InternalLayoutBoard.shared
        for key in ["base-test", "pump-test"] { board.disappeared(key) }
        board.appeared("base-test")
        board.appeared("pump-test")
        #expect(board.lastScreen == "pump-test")
        board.disappeared("pump-test")
        #expect(board.lastScreen == "base-test")
        board.disappeared("base-test")
    }

    @Test("A labelled presented screen registers while shown and is dropped when removed (modifier wiring)")
    func hostedSheetAttribution() {
        final class Model: @unchecked Sendable { var show: (Bool) -> Void = { _ in } }
        struct Host: View {
            let model: Model
            @State private var shown = true
            var body: some View {
                // The presented screen is modelled as a conditional overlay so removal is deterministic in a test
                // window (UIKit sheet dismissal does not complete there); the modifier's onAppear/onDisappear is
                // what a real sheet or cover drives.
                Color.clear
                    .layoutDiagnosticsScreen("base-hosted")
                    .overlay { if shown { Color.clear.layoutDiagnosticsScreen("pump-hosted", sheet: true) } }
                    .onAppear { model.show = { shown = $0 } }
            }
        }
        let board = InternalLayoutBoard.shared
        let model = Model()
        let harness = AdaptiveHarness(Host(model: model), size: CGSize(width: 951, height: 669))
        for _ in 0..<30 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        harness.settle()
        #expect(board.onScreen.contains("pump-hosted"))
        #expect(board.lastScreen == "pump-hosted")
        model.show(false)
        for _ in 0..<40 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        harness.settle()
        #expect(board.onScreen.contains("pump-hosted") == false)
        #expect(board.screens["pump-hosted"] == nil)
        #expect(board.lastScreen == "base-hosted")
    }
}
#endif
