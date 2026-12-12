//
//  ThemeContrastAcrossModesTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2: the app's real text colors, resolved for Light, Dark and OLED Dark, against every page and card
//  background they sit on. Writes the measured table to the path in E85_CONTRAST_OUT when set.
//

import Foundation
import SwiftUI
import Testing
import UIKit
@testable import EightyFiveBlends

@Suite(.serialized)
struct ThemeContrastAcrossModesTests {
    private func rgb(_ color: Color, dark: Bool) -> (Double, Double, Double) {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }
    private func lum(_ c: (Double, Double, Double)) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2)
    }
    private func ratio(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let (x, y) = (lum(a), lum(b)); return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test("Secondary and muted text on every background, in every appearance")
    func contrastTable() {
        let defaults = UserDefaults.standard
        let key = AppPreferenceKey.themePreference
        let previous = defaults.object(forKey: key)
        defer { if let previous { defaults.set(previous, forKey: key) } else { defaults.removeObject(forKey: key) } }

        var table = ""
        for mode in [ThemePreferenceOption.light, .dark, .oledDark] {
            defaults.set(mode.rawValue, forKey: key)
            let dark = mode != .light
            let backgrounds: [(String, Color)] = [("page", AppTheme.Colors.oledBackground), ("card", AppTheme.Colors.cardBackground), ("elevated card", AppTheme.Colors.elevatedCardBackground)]
            let texts: [(String, Color, Double)] = [("primary", AppTheme.Colors.textPrimary, 7), ("secondary", AppTheme.Colors.textSecondary, 4.5), ("muted", AppTheme.Colors.textMuted, 4.5)]
            for (textName, color, wanted) in texts {
                for (bgName, bg) in backgrounds {
                    // Muted text on an elevated card in Dark mode was 4.42:1; 2.4.2 raised it to 4.7:1+. The floor is the real 4.5 minimum.
                    let minimum = wanted
                    let value = ratio(rgb(color, dark: dark), rgb(bg, dark: dark))
                    table += "\(mode.rawValue) | \(textName) on \(bgName): \(String(format: "%.2f", value)):1 (min \(minimum))\n"
                    #expect(value >= minimum, "\(mode.rawValue) \(textName) on \(bgName) = \(value)")
                    if mode == .dark, textName == "muted", bgName == "elevated card" {
                        #expect(value >= 4.7, "approved Dark muted-on-elevated-card target is 4.7:1, got \(value)")
                    }
                }
            }
        }
        if let path = ProcessInfo.processInfo.environment["E85_CONTRAST_OUT"] { try? table.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    @Test("The no-station message is the approved short wording")
    func noStationWording() {
        #expect(AtThePumpView.noMatchStationMessage == "No saved or recent E85 station matched here.")
        #expect(AtThePumpView.noMatchStationMessage.count < 60)
    }
}
