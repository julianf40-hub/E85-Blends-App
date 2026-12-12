//
//  LayoutInsetAttributionTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 Phase 3C — attributes the width the app's tab screens lose between the window and the adaptive
//  containers. The physical Duo reported window − AdaptiveColumns width = 116 pt (466 → 350 folded, 951 → 835
//  unfolded), of which the screens' own .padding(16) explains 32. These tests rebuild the exact container chain the tab
//  screens use (TabView → NavigationStack → ScrollView → VStack.padding(16)) in a hosted window and measure every
//  level, with and without regular size classes and with simulated safe-area insets, so the remaining 84 pt can be
//  attributed rather than guessed. SIMULATED: a test window, not the device.
//

import Testing
import SwiftUI
import UIKit
@testable import EightyFiveBlends

@MainActor
private final class WidthProbe {
    var widths: [String: CGFloat] = [:]
}

private struct ProbeWidth: ViewModifier {
    let id: String
    let probe: WidthProbe
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { probe.widths[id] = $0 }
    }
}

private extension View {
    func probeWidth(_ id: String, _ probe: WidthProbe) -> some View { modifier(ProbeWidth(id: id, probe: probe)) }
}

/// The tab-screen chain (GarageView / CalculatorView / StationsView shape), with a probe at each level.
private struct TabChain: View {
    let probe: WidthProbe
    var body: some View {
        TabView {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Color.clear.frame(height: 10).frame(maxWidth: .infinity).probeWidth("content", probe)
                    }
                    .padding(16)
                }
                .probeWidth("scroll", probe)
                .toolbar(.hidden, for: .navigationBar)
            }
            .probeWidth("stack", probe)
            .tabItem { Label("One", systemImage: "circle") }
            Color.clear.tabItem { Label("Two", systemImage: "square") }
        }
        .probeWidth("tabview", probe)
    }
}

@MainActor
@Suite("Layout inset attribution (simulated window)", .serialized)
struct LayoutInsetAttributionTests {
    private func measure(size: CGSize, regular: Bool, safeArea: UIEdgeInsets = .zero) -> [String: CGFloat] {
        let probe = WidthProbe()
        let harness = AdaptiveHarness(TabChain(probe: probe), size: size)
        if regular {
            harness.controller.traitOverrides.horizontalSizeClass = .regular
            harness.controller.traitOverrides.verticalSizeClass = .regular
        }
        harness.controller.additionalSafeAreaInsets = safeArea
        harness.settle(); harness.settle()
        _ = harness
        return probe.widths
    }

    @Test("Report: chain widths at the measured Duo windows (attachments for the 84 pt investigation)")
    func reportChainWidths() {
        var lines: [String] = []
        for (label, size) in [("folded", CGSize(width: 466, height: 678)), ("unfolded", CGSize(width: 951, height: 669))] {
            for regular in [false, true] {
                for inset in [CGFloat(0), 42] {
                    let w = measure(size: size, regular: regular,
                                    safeArea: UIEdgeInsets(top: 0, left: inset, bottom: 0, right: inset))
                    lines.append("\(label) \(Int(size.width)) regular=\(regular) safeLR=\(Int(inset)) → "
                                 + ["tabview", "stack", "scroll", "content"].map { "\($0)=\(w[$0].map { String(Double($0)) } ?? "nil")" }
                                    .joined(separator: " "))
                }
            }
        }
        print("[inset-attribution]\n" + lines.joined(separator: "\n"))
    }

    @Test("Without safe-area insets, the tab chain costs exactly the screens' 32 pt of padding")
    func chainCostsOnlyPadding() {
        for regular in [false, true] {
            for width in [CGFloat(466), 951] {
                let w = measure(size: CGSize(width: width, height: 669), regular: regular)
                #expect(w["content"] == width - 32, "regular=\(regular) width=\(width) got \(String(describing: w["content"]))")
            }
        }
    }
}
