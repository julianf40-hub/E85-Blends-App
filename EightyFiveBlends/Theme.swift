//
//  Theme.swift
//  EightyFiveBlends
//
//  Created by Codex on 4/27/26.
//

import SwiftUI

#if os(iOS)
import UIKit
#endif

enum AppTheme {
    static func applyTabBarAppearance() {
        #if os(iOS)
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(Colors.tabBarBackground)
        appearance.shadowColor = UIColor(Colors.borderColor)

        let selected = UIColor(Colors.primaryGreen)
        let unselected = UIColor(Colors.textMuted)

        appearance.stackedLayoutAppearance.selected.iconColor = selected
        appearance.stackedLayoutAppearance.selected.titleTextAttributes = [.foregroundColor: selected]
        appearance.stackedLayoutAppearance.normal.iconColor = unselected
        appearance.stackedLayoutAppearance.normal.titleTextAttributes = [.foregroundColor: unselected]

        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        UITabBar.appearance().unselectedItemTintColor = unselected
        #endif
    }

    enum Colors {
        // Cached theme preference — updated via NotificationCenter when UserDefaults changes
        // so we never hit UserDefaults on every color access.
        private static var _cachedThemePreference: ThemePreferenceOption = {
            let raw = UserDefaults.standard.string(forKey: AppPreferenceKey.themePreference)
                ?? ThemePreferenceOption.system.rawValue
            return ThemePreferenceOption(rawValue: raw) ?? .system
        }()

        // Observe UserDefaults changes once, lazily, via a stored token we keep alive.
        private static let _observer: NSObjectProtocol = {
            NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil,
                queue: .main
            ) { _ in
                let raw = UserDefaults.standard.string(forKey: AppPreferenceKey.themePreference)
                    ?? ThemePreferenceOption.system.rawValue
                _cachedThemePreference = ThemePreferenceOption(rawValue: raw) ?? .system
            }
        }()

        private static var themePreference: ThemePreferenceOption {
            // Referencing _observer here ensures the lazy initialiser has run at least once.
            _ = _observer
            return _cachedThemePreference
        }

        static var isOLEDThemeActive: Bool {
            themePreference == .oledDark
        }

        static var oledBackground: Color {
            // Light: #F5F7FA — subtle gray page so white cards visibly elevate.
            dynamic(
                light: Color(red: 0.961, green: 0.969, blue: 0.980),
                dark: Color(red: 0.04, green: 0.04, blue: 0.045),
                oled: .black
            )
        }

        static var cardBackground: Color {
            // Light: #FFFFFF — used for inputs, chips, and small surfaces.
            dynamic(
                light: .white,
                dark: Color(red: 0.08, green: 0.08, blue: 0.085),
                oled: Color(red: 0.004, green: 0.004, blue: 0.005)
            )
        }

        static var elevatedCardBackground: Color {
            // Light: #FFFFFF — outer cards float on the gray page; borders provide hierarchy.
            dynamic(
                light: .white,
                dark: Color(red: 0.11, green: 0.11, blue: 0.115),
                oled: Color(red: 0.015, green: 0.015, blue: 0.018)
            )
        }

        static var borderColor: Color {
            // Light: #E3E8EF — soft but clearly visible.
            dynamic(
                light: Color(red: 0.890, green: 0.910, blue: 0.937),
                dark: Color.white.opacity(0.08),
                oled: Color.white.opacity(0.12)
            )
        }

        // Studio-gray backdrop for the eFlexFuel hero photo (FeaturedBrandArtwork in
        // RecommendedGearView.swift). The kit itself is mostly black (wiring, controller, hoses), so
        // a near-black plate let it blend into its own background; this pair is light and
        // mid-contrast enough in both appearances that the kit always stands out clearly, while the
        // gradient between the two stays subtle (never adds unauthorized color, only tonal depth).
        static var featuredHeroStudio: Color {
            // Light: #D8DDE2 — soft silver-gray. Dark and OLED alike: #C6CED5 — a lighter premium
            // studio-gray than the original slate (#858C92), which read too dark/muted for the kit's
            // mostly-black wiring, controller, and connectors to stand out as clearly as in light mode.
            dynamic(
                light: Color(red: 0.847, green: 0.867, blue: 0.886),
                dark: Color(red: 0.776, green: 0.808, blue: 0.835),
                oled: Color(red: 0.776, green: 0.808, blue: 0.835)
            )
        }

        static var featuredHeroStudioHighlight: Color {
            // A touch lighter than featuredHeroStudio in both appearances, for a soft top-to-bottom
            // falloff rather than a flat fill.
            dynamic(
                light: Color(red: 0.894, green: 0.910, blue: 0.925),
                dark: Color(red: 0.867, green: 0.886, blue: 0.906),
                oled: Color(red: 0.867, green: 0.886, blue: 0.906)
            )
        }

        static var tabBarBackground: Color {
            // Light: pure white tab bar for a cleaner separation from the gray page.
            dynamic(
                light: .white,
                dark: Color(red: 0.04, green: 0.04, blue: 0.045),
                oled: .black
            )
        }

        static var primaryGreen: Color { AccentThemeStore.shared.current.primaryColor }
        /// 85Blends 2.4.2 Phase 3C — the accent used as TEXT on light surfaces (result values, the Pump headline). The
        /// Original Green accent is ~1.6:1 on white, below even the 3:1 large-text minimum, so light mode uses a deeper
        /// shade of the same green (~5.1:1 on white). Performance Blue already reaches ~5.2:1 and is unchanged, as are dark
        /// and OLED appearances and every fill, stroke and chip that uses `primaryGreen`.
        static var primaryGreenText: Color {
            let theme = AccentThemeStore.shared.current
            let light = theme == .originalGreen ? Color(red: 0.05, green: 0.50, blue: 0.24) : theme.primaryColor
            return dynamic(light: light, dark: theme.primaryColor, oled: theme.primaryColor)
        }

        /// `primaryGreenText` when `accent` is the primary accent, otherwise `accent` unchanged.
        static func readableText(for accent: Color) -> Color {
            accent == primaryGreen ? primaryGreenText : accent
        }
        // Light mode: soft tint of the active accent so selected chips, icon halos, and active states
        // read as the accent without the muddy dark-sage/dark-navy used on dark surfaces.
        // Dark/OLED: keeps the existing dark muted fill from AppAccentTheme.softFillColor for contrast.
        static var softGreenBackground: Color {
            let primary = AccentThemeStore.shared.current.primaryColor
            let darkFill = AccentThemeStore.shared.current.softFillColor
            return dynamic(
                light: primary.opacity(0.16),
                dark: darkFill,
                oled: darkFill
            )
        }
        static let warningRed = Color(red: 0.91, green: 0.33, blue: 0.36)
        static let gasOrange = Color(red: 0.98, green: 0.58, blue: 0.16)
        static let stationYellow = Color(red: 0.98, green: 0.78, blue: 0.20)
        static let powerRed = Color(red: 1.0, green: 0.35, blue: 0.30)
        static let rangeBlue = Color(red: 0.32, green: 0.69, blue: 1.0)
        // In Performance Blue the range badge is stationYellow so it doesn't
        // compete visually with the primary royal-blue accent.
        static var rangeColor: Color {
            AccentThemeStore.shared.current == .performanceBlue ? stationYellow : rangeBlue
        }

        static var textPrimary: Color {
            // Light: #111827 — near-black for high contrast titles.
            dynamic(light: Color(red: 0.067, green: 0.094, blue: 0.153), dark: .white, oled: .white)
        }

        static var textSecondary: Color {
            // Light: #4F5A70 — calm slate for body copy (2.4.2: darkened for contrast; was #667085).
            dynamic(light: LightTextPalette.secondary, dark: Color(red: 0.61, green: 0.69, blue: 0.79), oled: Color(red: 0.60, green: 0.69, blue: 0.80))
        }

        static var textMuted: Color {
            // Light: #667085 — muted slate for hints/captions (2.4.2: was #8A95A5, 3.0:1 on white; now 4.9:1). Dark: +0.02 per channel in 2.4.2 so it reaches 4.7:1 on elevated cards (was 4.42:1).
            dynamic(light: LightTextPalette.muted, dark: Color(red: 0.44, green: 0.54, blue: 0.64), oled: Color(red: 0.40, green: 0.50, blue: 0.60))
        }

        static var darkBlue: Color { textMuted }
        static var charcoal: Color { oledBackground }
        static var accentYellow: Color { stationYellow }
        static var accentGreen: Color { primaryGreen }
        static var surface: Color { cardBackground }
        static var surfaceElevated: Color { elevatedCardBackground }
        static var border: Color { borderColor }
        static var groupedBackground: Color { oledBackground }

        private static func dynamic(light: Color, dark: Color, oled: Color) -> Color {
            let darkValue = isOLEDThemeActive ? oled : dark
            #if os(iOS)
            return Color(
                UIColor { traits in
                    if traits.userInterfaceStyle == .light, themePreference != .oledDark, themePreference != .dark {
                        return UIColor(light)
                    }
                    return UIColor(darkValue)
                }
            )
            #else
            return darkValue
            #endif
        }
    }
}

struct AppCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.Colors.elevatedCardBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(AppTheme.Colors.textMuted)

            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.textSecondary)
            }
        }
    }
}

struct EmptyStateView: View {
    let title: String
    let message: String
    var systemImage: String = "tray"

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(AppTheme.Colors.stationYellow)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(AppTheme.Colors.textPrimary)

                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.textSecondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.elevatedCardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct WarningCard: View {
    let title: String
    let message: String
    var systemImage: String = "exclamationmark.triangle.fill"

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(AppTheme.Colors.stationYellow)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(AppTheme.Colors.textPrimary)

                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.textSecondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.surfaceElevated)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AppTheme.Colors.gasOrange.opacity(0.5), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct InfoCard: View {
    let title: String
    let message: String
    var systemImage: String = "checkmark.circle.fill"

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(AppTheme.Colors.primaryGreen)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(AppTheme.Colors.textPrimary)

                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.textSecondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.surfaceElevated)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AppTheme.Colors.primaryGreen.opacity(0.5), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct PrimaryButton: View {
    let title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(AppTheme.Colors.primaryGreen)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct SecondaryButton: View {
    let title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(AppTheme.Colors.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(AppTheme.Colors.borderColor, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Accent Theme Store
// Single source of truth for the active accent theme. Using @Observable means any SwiftUI
// view body that accesses AppTheme.Colors.primaryGreen (which reads shared.current) is
// automatically tracked and re-rendered when the theme changes — no @EnvironmentObject needed.
@Observable
final class AccentThemeStore {
    static let shared = AccentThemeStore()

    private(set) var current: AppAccentTheme

    private init() {
        let raw = UserDefaults.standard.string(forKey: AppPreferenceKey.accentTheme) ?? ""
        current = AppAccentTheme(rawValue: raw) ?? .originalGreen
    }

    func select(_ theme: AppAccentTheme) {
        current = theme
        UserDefaults.standard.set(theme.rawValue, forKey: AppPreferenceKey.accentTheme)
    }
}


/// 85Blends 2.4.2 — light-mode secondary and muted text. Muted text was #8A95A5 (3.0:1 on white, 2.8:1 on the page
/// background), below the 4.5:1 minimum for small text; secondary text moves one step darker to keep the hierarchy.
/// Exposed as plain RGB so the contrast can be pinned by tests.
enum LightTextPalette {
    static let secondaryRGB: (r: Double, g: Double, b: Double) = (0.310, 0.353, 0.439)
    static let mutedRGB: (r: Double, g: Double, b: Double) = (0.400, 0.439, 0.522)
    static var secondary: Color { Color(red: secondaryRGB.r, green: secondaryRGB.g, blue: secondaryRGB.b) }
    static var muted: Color { Color(red: mutedRGB.r, green: mutedRGB.g, blue: mutedRGB.b) }
}
