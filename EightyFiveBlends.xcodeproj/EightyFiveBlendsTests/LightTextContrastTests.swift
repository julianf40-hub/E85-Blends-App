//
//  LightTextContrastTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2: light-mode secondary and muted text meet 4.5:1 on white and on the light page background, and keep
//  their order (secondary darker than muted).
//

import Foundation
import Testing
@testable import EightyFiveBlends

struct LightTextContrastTests {
    private func luminance(_ c: (r: Double, g: Double, b: Double)) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }
    private func ratio(_ a: (r: Double, g: Double, b: Double), _ b: (r: Double, g: Double, b: Double)) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    private let white: (r: Double, g: Double, b: Double) = (1, 1, 1)
    private let page: (r: Double, g: Double, b: Double) = (0.961, 0.969, 0.980)   // AppTheme oledBackground, light

    @Test("Light secondary and muted text are at least 4.5:1 on white and on the page background")
    func meetsMinimum() {
        for text in [LightTextPalette.secondaryRGB, LightTextPalette.mutedRGB] {
            #expect(ratio(text, white) >= 4.5)
            #expect(ratio(text, page) >= 4.5)
        }
    }

    @Test("Secondary stays visibly darker than muted")
    func keepsHierarchy() {
        #expect(luminance(LightTextPalette.secondaryRGB) < luminance(LightTextPalette.mutedRGB))
        #expect(ratio(LightTextPalette.secondaryRGB, white) - ratio(LightTextPalette.mutedRGB, white) >= 1.0)
    }
}
