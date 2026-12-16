//
//  CalculatorCardWidthTests.swift
//  EightyFiveBlendsTests
//
//  2.4.2: a Calculator card must never report a width larger than the width it is offered. A third of a point of
//  header overflow used to widen the whole Calculator scroll content, which put the Calculator native ad at a
//  fractional position inside a scroll view wider than the window (AdMob Native Ad Validator warning).
//

import SwiftUI
import Testing
import UIKit
@testable import EightyFiveBlends

@MainActor
struct CalculatorCardWidthTests {
    private func fittedWidth<V: View>(_ view: V, proposedWidth: CGFloat) -> CGFloat {
        let controller = UIHostingController(rootView: view)
        return controller.sizeThatFits(in: CGSize(width: proposedWidth, height: .greatestFiniteMagnitude)).width
    }

    @Test("A card whose content is wider than offered still takes exactly the offered width", arguments: [370.0, 370.0 + 1.0 / 3.0, 334.0])
    func overflowingContentDoesNotWidenTheCard(proposed: CGFloat) {
        let card = CalculatorCard { Color.clear.frame(width: proposed + 1.0 / 3.0, height: 20) }
        #expect(abs(fittedWidth(card, proposedWidth: proposed) - proposed) < 0.001)
    }

    @Test("A card with narrow content still fills the offered width")
    func narrowContentFillsTheWidth() {
        let card = CalculatorCard { Text("E85") }
        #expect(abs(fittedWidth(card, proposedWidth: 370) - 370) < 0.001)
    }

    @Test("The Fuel Assumptions header summary does not widen its card at the default phone column", arguments: [370.0, 343.0, 398.0])
    func fuelAssumptionsHeaderStaysInColumn(proposed: CGFloat) {
        let card = CalculatorCard {
            HStack(spacing: 12) {
                Text("Fuel Assumptions — E85 85% • Gas E10 • 87 octane").font(.subheadline.weight(.medium))
                Spacer()
                Image(systemName: "chevron.down")
            }
        }
        #expect(fittedWidth(card, proposedWidth: proposed) <= proposed + 0.001)
    }
}
