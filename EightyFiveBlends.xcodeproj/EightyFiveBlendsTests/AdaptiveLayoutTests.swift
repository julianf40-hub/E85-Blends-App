//
//  AdaptiveLayoutTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — the adaptive layout policy and its two containers, checked in a real UIKit window at fixed widths.
//  These are deterministic width harnesses, not device verification: they say nothing about how a physical foldable
//  reports its window, only what the app does with a given width.
//

import Testing
import SwiftUI
import UIKit
@testable import EightyFiveBlends

// MARK: - Harness

/// Hosts a SwiftUI view in a window of a given size and lets the test resize it, as a fold/unfold or a window resize
/// would. Frames are reported by the views themselves through `FrameProbe`.
@MainActor
final class AdaptiveHarness<Content: View> {
    let window: UIWindow
    let controller: UIHostingController<Content>

    init(_ content: Content, size: CGSize) {
        controller = UIHostingController(rootView: content)
        window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = controller
        window.isHidden = false
        settle()
    }

    func resize(to size: CGSize) {
        window.frame = CGRect(origin: .zero, size: size)
        controller.view.frame = window.bounds
        settle()
    }

    func settle() {
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        // Let onAppear / onGeometryChange callbacks, which SwiftUI delivers after the layout pass, run.
        for _ in 0..<5 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        controller.view.layoutIfNeeded()
    }

    deinit {
        MainActor.assumeIsolated { window.isHidden = true }
    }
}

@MainActor
final class FrameProbe {
    var frames: [String: CGRect] = [:]
    var appeared: Set<Int> = []
    var tokens: [String: UUID] = [:]
}

private struct Probed: ViewModifier {
    let id: String
    let probe: FrameProbe
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { probe.frames[id] = $0 }
    }
}

private extension View {
    func probed(_ id: String, _ probe: FrameProbe) -> some View { modifier(Probed(id: id, probe: probe)) }
}

/// A block standing in for a screen card: full-width or intrinsic-width, fixed height.
private struct Block: View {
    let id: String
    let height: CGFloat
    var fillsWidth = true
    let probe: FrameProbe
    var body: some View {
        Group {
            if fillsWidth {
                Color.gray.frame(maxWidth: .infinity).frame(height: height)
            } else {
                Text(id).frame(height: height)
            }
        }
        .probed(id, probe)
    }
}

/// Counts how many times its @StateObject is created: once per view identity.
@MainActor
final class IdentityCounter: ObservableObject {
    static var creations = 0
    init() { Self.creations += 1 }
}

private struct StatefulBlock: View {
    let probe: FrameProbe
    @StateObject private var counter = IdentityCounter()
    @State private var token = UUID()
    var body: some View {
        Color.green.frame(height: 80)
            .onAppear { probe.tokens["stateful"] = token }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { _ in probe.tokens["stateful"] = token }
    }
}

// MARK: - Policy

@Suite("Adaptive layout policy")
struct AdaptiveLayoutPolicyTests {
    @Test("Two columns start at 700 pt of content at standard text sizes")
    func standardThreshold() {
        for size in [DynamicTypeSize.xSmall, .small, .medium, .large] {
            #expect(AdaptiveLayoutPolicy.twoColumnThreshold(for: size) == 700)
            #expect(AdaptiveLayoutPolicy.layoutClass(forContentWidth: 699.5, dynamicTypeSize: size) == .compact)
            #expect(AdaptiveLayoutPolicy.layoutClass(forContentWidth: 700, dynamicTypeSize: size) == .expanded)
        }
    }

    @Test("Larger text needs wider columns")
    func largerTextThresholds() {
        #expect(AdaptiveLayoutPolicy.twoColumnThreshold(for: .xLarge) == 780)
        #expect(AdaptiveLayoutPolicy.twoColumnThreshold(for: .xxLarge) == 780)
        #expect(AdaptiveLayoutPolicy.twoColumnThreshold(for: .xxxLarge) == 860)
        #expect(AdaptiveLayoutPolicy.layoutClass(forContentWidth: 779, dynamicTypeSize: .xLarge) == .compact)
        #expect(AdaptiveLayoutPolicy.layoutClass(forContentWidth: 780, dynamicTypeSize: .xxLarge) == .expanded)
        #expect(AdaptiveLayoutPolicy.layoutClass(forContentWidth: 859, dynamicTypeSize: .xxxLarge) == .compact)
        #expect(AdaptiveLayoutPolicy.layoutClass(forContentWidth: 860, dynamicTypeSize: .xxxLarge) == .expanded)
    }

    @Test("Accessibility text sizes are always a single column")
    func accessibilitySizesNeverSplit() {
        for size in [DynamicTypeSize.accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5] {
            #expect(AdaptiveLayoutPolicy.twoColumnThreshold(for: size) == nil)
            #expect(AdaptiveLayoutPolicy.layoutClass(forContentWidth: 4_000, dynamicTypeSize: size) == .compact)
        }
    }

    @Test("Every current iPhone content width is compact at every text size")
    func iPhoneWidthsStayCompact() {
        // 320–440 pt screens minus the screens' 2 × 16 pt margins.
        for width in stride(from: CGFloat(288), through: 408, by: 1) {
            for size in DynamicTypeSize.allCases {
                #expect(AdaptiveLayoutPolicy.layoutClass(forContentWidth: width, dynamicTypeSize: size) == .compact)
            }
        }
    }

    @Test("Unknown, infinite or invalid widths are compact")
    func unknownWidthsAreCompact() {
        #expect(AdaptiveLayoutPolicy.layoutClass(forContentWidth: nil, dynamicTypeSize: .large) == .compact)
        #expect(AdaptiveLayoutPolicy.layoutClass(forContentWidth: .infinity, dynamicTypeSize: .large) == .compact)
        #expect(AdaptiveLayoutPolicy.layoutClass(forContentWidth: .nan, dynamicTypeSize: .large) == .compact)
        #expect(AdaptiveLayoutPolicy.layoutClass(forContentWidth: 0, dynamicTypeSize: .large) == .compact)
    }

    @Test("Columns are equal, centred and capped")
    func columnFrames() {
        let narrow = AdaptiveLayoutPolicy.columnFrames(forContentWidth: 800)
        #expect(narrow.columnWidth == 390)
        #expect(narrow.leadingInset == 0)
        let wide = AdaptiveLayoutPolicy.columnFrames(forContentWidth: 1_500)
        #expect(wide.columnWidth == 540)
        #expect(wide.leadingInset == 200)
        // Each column at the threshold is never narrower than the minimum column.
        #expect(AdaptiveLayoutPolicy.columnFrames(forContentWidth: 700).columnWidth == 340)
    }

    @Test("Readable width only limits wide space")
    func readableWidth() {
        #expect(AdaptiveLayoutPolicy.readableWidth(forAvailableWidth: 358) == 358)
        #expect(AdaptiveLayoutPolicy.readableWidth(forAvailableWidth: 720) == 720)
        #expect(AdaptiveLayoutPolicy.readableWidth(forAvailableWidth: 1_000) == 720)
    }
}

// MARK: - Containers in a window

@MainActor
@Suite("Adaptive layout containers", .serialized)
struct AdaptiveLayoutContainerTests {
    /// The four blocks as the screens used to lay them out: one leading VStack.
    private func reference(_ probe: FrameProbe) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Block(id: "a", height: 120, probe: probe)
                Block(id: "b", height: 60, fillsWidth: false, probe: probe)
                Block(id: "c", height: 200, probe: probe)
                Block(id: "d", height: 40, fillsWidth: false, probe: probe)
            }
            .padding(16)
        }
    }

    private func adaptive(_ probe: FrameProbe) -> some View {
        ScrollView {
            AdaptiveColumns(spacing: 16) {
                Block(id: "a", height: 120, probe: probe)
                Block(id: "b", height: 60, fillsWidth: false, probe: probe)
            } secondary: {
                Block(id: "c", height: 200, probe: probe)
                Block(id: "d", height: 40, fillsWidth: false, probe: probe)
            }
            .padding(16)
        }
    }

    @Test("Compact widths lay out exactly like the original single VStack", arguments: [320.0, 375.0, 402.0, 440.0, 731.0])
    func compactMatchesOriginal(width: Double) {
        let size = CGSize(width: width, height: 900)
        let expected = FrameProbe(), actual = FrameProbe()
        let r = AdaptiveHarness(reference(expected), size: size)
        let a = AdaptiveHarness(adaptive(actual), size: size)
        #expect(expected.frames.count == 4)
        for id in ["a", "b", "c", "d"] {
            #expect(actual.frames[id] == expected.frames[id], "\(id) at \(width)")
        }
        _ = (r, a)
    }

    @Test("Expanded width places the groups side by side, top-aligned")
    func expandedPlacesColumns() throws {
        let probe = FrameProbe()
        let harness = AdaptiveHarness(adaptive(probe), size: CGSize(width: 900, height: 900))
        let a = try #require(probe.frames["a"]), c = try #require(probe.frames["c"])
        #expect(c.minX >= a.maxX + AdaptiveLayoutPolicy.columnGutter - 0.5)
        #expect(abs(c.minY - a.minY) < 0.5)
        #expect(abs(a.width - c.width) < 0.5)
        _ = harness
    }

    @Test("Accessibility text keeps one column at any width")
    func accessibilityStaysSingleColumn() throws {
        let probe = FrameProbe()
        let harness = AdaptiveHarness(adaptive(probe).environment(\.dynamicTypeSize, .accessibility2),
                                      size: CGSize(width: 1_200, height: 900))
        let a = try #require(probe.frames["a"]), c = try #require(probe.frames["c"])
        #expect(c.minY > a.maxY)
        #expect(abs(c.minX - a.minX) < 0.5)
        _ = harness
    }

    @Test("Folding and unfolding keeps every child's state")
    func transitionsKeepIdentity() throws {
        IdentityCounter.creations = 0
        let probe = FrameProbe()
        let view = ScrollView {
            AdaptiveColumns(spacing: 16) {
                StatefulBlock(probe: probe)
            } secondary: {
                Block(id: "c", height: 200, probe: probe)
            }
            .padding(16)
        }
        let harness = AdaptiveHarness(view, size: CGSize(width: 390, height: 900))
        let initialToken = try #require(probe.tokens["stateful"])
        let compactC = try #require(probe.frames["c"])

        harness.resize(to: CGSize(width: 900, height: 900))   // unfold
        let expandedC = try #require(probe.frames["c"])
        #expect(expandedC.minX > compactC.minX)               // it really changed layout
        harness.resize(to: CGSize(width: 390, height: 900))   // fold
        harness.resize(to: CGSize(width: 900, height: 700))   // unfold again, other height

        #expect(IdentityCounter.creations == 1)
        #expect(probe.tokens["stateful"] == initialToken)
    }

    @Test("A LazyVStack inside the columns stays lazy, compact and expanded")
    func lazyRowsStayLazy() {
        func rows(_ probe: FrameProbe) -> some View {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(0..<300, id: \.self) { index in
                    Color.blue.frame(height: 50).onAppear { probe.appeared.insert(index) }
                }
            }
        }
        let plain = FrameProbe(), compact = FrameProbe(), expanded = FrameProbe()
        let plainView = ScrollView { VStack(alignment: .leading, spacing: 16) { Color.red.frame(height: 100); rows(plain) } }
        func adaptiveView(_ probe: FrameProbe) -> some View {
            ScrollView {
                AdaptiveColumns(spacing: 16) { Color.red.frame(height: 100) } secondary: { rows(probe) }
            }
        }
        let h1 = AdaptiveHarness(plainView, size: CGSize(width: 390, height: 800))
        let h2 = AdaptiveHarness(adaptiveView(compact), size: CGSize(width: 390, height: 800))
        let h3 = AdaptiveHarness(adaptiveView(expanded), size: CGSize(width: 900, height: 800))
        #expect(plain.appeared.count > 0 && plain.appeared.count < 40)
        #expect(compact.appeared.count == plain.appeared.count)
        #expect(expanded.appeared.count > 0 && expanded.appeared.count < 40)
        _ = (h1, h2, h3)
    }

    @Test("Readable width is a no-op on compact widths and centres wide content", arguments: [375.0, 440.0, 752.0])  // 752 pt window = 720 pt content, the limit itself
    func readableWidthCompactNoOp(width: Double) {
        let expected = FrameProbe(), actual = FrameProbe()
        func stack(_ probe: FrameProbe) -> some View {
            VStack(alignment: .leading, spacing: 16) {
                Block(id: "a", height: 100, probe: probe)
                Block(id: "b", height: 50, fillsWidth: false, probe: probe)
            }
        }
        // As at the call sites: the readable width applies to the content inside the screen's 16 pt margins.
        let size = CGSize(width: width, height: 900)
        let r = AdaptiveHarness(ScrollView { stack(expected).padding(16) }, size: size)
        let a = AdaptiveHarness(ScrollView { stack(actual).adaptiveReadableWidth().padding(16) }, size: size)
        for id in ["a", "b"] { #expect(actual.frames[id] == expected.frames[id], "\(id) at \(width)") }
        _ = (r, a)
    }

    @Test("Readable width limits and centres content on wide space")
    func readableWidthOnWideSpace() throws {
        let probe = FrameProbe()
        let view = ScrollView {
            VStack { Block(id: "a", height: 100, probe: probe) }.adaptiveReadableWidth()
        }
        let harness = AdaptiveHarness(view, size: CGSize(width: 1_000, height: 900))
        let a = try #require(probe.frames["a"])
        #expect(abs(a.width - AdaptiveLayoutPolicy.readableContentWidth) < 0.5)
        #expect(abs(a.midX - 500) < 0.5)
        _ = harness
    }
}
