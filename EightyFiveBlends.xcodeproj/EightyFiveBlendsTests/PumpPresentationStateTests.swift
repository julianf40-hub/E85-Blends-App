//
//  PumpPresentationStateTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 Phase 4B — the presentation decision path itself. CalculatorView can only show At the Pump through
//  `PumpPresentationState.open` (its `isShowingPumpMode` is read-only), so every entry point — the Pump button, the
//  automatic-detection prompt and a detected station — goes through exactly the logic exercised here. Phase 4 shipped
//  with the manual button setting the shown flag directly, so the width policy was right but never consulted; making the
//  flag unwritable is what stops that class of bug, and these tests pin the behaviour of the one remaining path.
//

import Testing
import SwiftUI
@testable import EightyFiveBlends

struct PumpPresentationStateTests {
    @Test("Duo unfolded landscape: opening at the measured 867 pt screen shows the full-window cover, not the sheet")
    func opensCoverOnUnfoldedLandscape() {
        var state = PumpPresentationState()
        let style = state.open(availableWidth: 867, dynamicTypeSize: .large)
        #expect(style == .fullWindow)
        #expect(state.isShowing && state.showsCover && !state.showsSheet)
    }

    @Test("Folded, unfolded portrait and accessibility sizes show the existing sheet",
          arguments: [(CGFloat(382), DynamicTypeSize.large), (385, .large), (466, .large), (637, .large), (669, .large),
                      (867, .accessibility1), (1_400, .accessibility3), (0, .large)])
    func opensSheet(width: CGFloat, type: DynamicTypeSize) {
        var state = PumpPresentationState()
        #expect(state.open(availableWidth: width, dynamicTypeSize: type) == .sheet)
        #expect(state.showsSheet && !state.showsCover)
    }

    @Test("Never shown before open, and sheet and cover are mutually exclusive")
    func exclusive() {
        var state = PumpPresentationState()
        #expect(!state.isShowing && !state.showsSheet && !state.showsCover)
        state.open(availableWidth: 867, dynamicTypeSize: .large)
        #expect(state.showsCover != state.showsSheet)
        state.close()
        #expect(!state.isShowing && !state.showsSheet && !state.showsCover)
    }

    @Test("The style is latched while showing: a second open request after a width change does not switch presentation")
    func latchedWhileShowing() {
        var state = PumpPresentationState()
        state.open(availableWidth: 382, dynamicTypeSize: .large)          // opened folded → sheet
        #expect(state.open(availableWidth: 867, dynamicTypeSize: .large) == .sheet)   // unfolded, e.g. auto-prompt
        #expect(state.showsSheet)
        state.close()
        state.open(availableWidth: 867, dynamicTypeSize: .large)          // opened unfolded → cover
        #expect(state.open(availableWidth: 382, dynamicTypeSize: .large) == .fullWindow)
        #expect(state.showsCover)
    }

    @Test("Each open re-decides from the current width once it has been closed")
    func redecidesAfterClose() {
        var state = PumpPresentationState()
        state.open(availableWidth: 382, dynamicTypeSize: .large); state.close()
        #expect(state.open(availableWidth: 867, dynamicTypeSize: .large) == .fullWindow)
        state.close()
        #expect(state.open(availableWidth: 637, dynamicTypeSize: .large) == .sheet)
    }

    @Test("The 700 pt breakpoint decides: 732 pt of screen is exactly 700 pt of content")
    func breakpoint() {
        var a = PumpPresentationState(), b = PumpPresentationState()
        #expect(a.open(availableWidth: 732, dynamicTypeSize: .large) == .fullWindow)
        #expect(b.open(availableWidth: 731, dynamicTypeSize: .large) == .sheet)
    }
}
