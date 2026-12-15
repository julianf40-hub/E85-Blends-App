//
//  ProLimitBannerView.swift
//  EightyFiveBlends
//
//  Informational soft-limit nudge shown in Garage, Fuel Log, and Stations. It never blocks
//  any free functionality — tapping it simply presents the single 85Blends Pro paywall.
//

import SwiftUI

struct ProLimitBannerView: View {
    let message: String

    @State private var isShowingUpgrade = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Light mode only: `stationYellow` on the pale page is ~1.6:1, far under WCAG AA for the small "View Pro" text.
    /// Uses the same amber (and Increased Contrast variant) as the Explore Pro promo card so both Pro nudges match.
    /// Dark and OLED keep `stationYellow` unchanged (>10:1 there), and so do the tinted background and stroke.
    private var accent: Color {
        guard colorScheme == .light else { return AppTheme.Colors.stationYellow }
        let c = contrast == .increased ? ProPromoCard.lightAccentIncreasedContrastRGB : ProPromoCard.lightAccentRGB
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    var body: some View {
        Button {
            AppHaptics.selection()
            isShowingUpgrade = true
        } label: {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    // Accessibility sizes: stack the pieces so nothing competes for one row; text keeps its full size
                    // and wraps, the card grows with it, and "View Pro" stays visible under the message.
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            crown
                            headline
                        }
                        messageText
                        viewProLabel
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 12) {
                        crown
                        VStack(alignment: .leading, spacing: 2) {
                            headline
                            messageText
                        }
                        Spacer()
                        viewProLabel
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(AppTheme.Colors.stationYellow.opacity(0.08))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(AppTheme.Colors.stationYellow.opacity(0.30), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens 85Blends Pro.")
        .accessibilityAddTraits(.isButton)
        .sheet(isPresented: $isShowingUpgrade) {
            NavigationStack {
                ProUpgradeView(presentationMode: .modal)
            }
        }
    }

    private var crown: some View {
        Image(systemName: "crown.fill")
            .font(.subheadline)
            .foregroundStyle(accent)
    }

    private var headline: some View {
        Text("You're getting more out of 85Blends")
            .font(.caption.weight(.bold))
            .foregroundStyle(AppTheme.Colors.textPrimary)
            .fixedSize(horizontal: false, vertical: true)   // wrap instead of truncating ("85Ble…")
    }

    private var messageText: some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(AppTheme.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var viewProLabel: some View {
        Text("View Pro")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(accent)
    }
}
