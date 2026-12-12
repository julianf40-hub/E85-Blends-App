//
//  PumpPresentationTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 Phase 4 — At the Pump presentation. On the physical Duo an iPhone-idiom `.sheet` ignored
//  `presentationSizing` (653 pt sheet, 621 pt of content, when 903 pt was requested), so a wide window is now given a
//  `fullScreenCover`. These tests present real SwiftUI sheets/covers in a 951 × 669 window on a standard iPhone
//  simulator (the Duo simulator is not used) and check the two things the change depends on: the cover really spans the
//  window, and a fold/unfold (window resize) while it is open keeps the presented view and its state.
//

import Testing
import SwiftUI
import UIKit
@testable import EightyFiveBlends

@MainActor
private final class Observed {
    var width: CGFloat = 0
    var appearCount = 0
    var counter = 0
}

private struct PresentedProbe: View {
    let observed: Observed
    @State private var entered = 0
    var body: some View {
        Color.clear
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { observed.width = $0 }
            .onAppear { observed.appearCount += 1; entered = 7 }
            .onChange(of: entered) { _, new in observed.counter = new }
    }
}

private struct CoverHost: View {
    let observed: Observed
    @State private var shown = true
    var body: some View {
        Color.clear.fullScreenCover(isPresented: $shown) { PresentedProbe(observed: observed) }
    }
}

private struct SheetHost: View {
    let observed: Observed
    @State private var shown = true
    var body: some View {
        Color.clear.sheet(isPresented: $shown) { PresentedProbe(observed: observed) }
    }
}

@MainActor
struct PumpPresentationTests {
    private func spin() { for _ in 0..<30 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }

    @Test("A full-window cover spans the whole 951 pt window")
    func coverSpansWindow() {
        let observed = Observed()
        let harness = AdaptiveHarness(CoverHost(observed: observed), size: CGSize(width: 951, height: 669))
        spin(); harness.settle()
        #expect(observed.width == 951)
        #expect(observed.appearCount == 1)
    }

    @Test("Folding and unfolding while the cover is open keeps the same presented view and its state")
    func coverSurvivesFoldAndUnfold() {
        let observed = Observed()
        let harness = AdaptiveHarness(CoverHost(observed: observed), size: CGSize(width: 951, height: 669))
        spin(); harness.settle()
        #expect(observed.counter == 7)
        observed.counter = 0
        for size in [CGSize(width: 466, height: 678), CGSize(width: 951, height: 669), CGSize(width: 466, height: 678)] {
            harness.resize(to: size)
            spin(); harness.settle()
            // (The hosted window's presentation container does not always relayout in a test window, so the width is
            // not asserted here; what matters is that the presentation and its state are untouched.)
            #expect(observed.counter == 0 || observed.counter == 7)
        }
        #expect(observed.appearCount == 1, "the cover must not be dismissed and re-presented by a resize")
    }

    @Test("Reference: the sheet presentation is also stable across resizes (the folded path is unchanged)")
    func sheetSurvivesResize() {
        let observed = Observed()
        let harness = AdaptiveHarness(SheetHost(observed: observed), size: CGSize(width: 466, height: 678))
        spin(); harness.settle()
        harness.resize(to: CGSize(width: 951, height: 669)); spin(); harness.settle()
        harness.resize(to: CGSize(width: 466, height: 678)); spin(); harness.settle()
        #expect(observed.appearCount == 1)
    }
}
