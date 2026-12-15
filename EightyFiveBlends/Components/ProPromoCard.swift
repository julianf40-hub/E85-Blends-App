//
//  ProPromoCard.swift
//  EightyFiveBlends
//
//  85Blends 2.4.2 (branch feature/2.4.2-ios-att-promo — LOCAL, not released): the one locally
//  rendered first-party Pro promotional card. It appears only in the EXISTING ad placements, only
//  for confirmed Free users, when no Google ad may or can be shown (see AdPlacementPolicy). It
//  makes no network request, uses no SDK, records no analytics, and never mentions tracking or
//  privacy. Tapping it presents the single existing Pro paywall (same pattern as ProLimitBannerView).
//
//  Every benefit named here is verified against the production entitlements in
//  SubscriptionManager: unlimited vehicles (canAccessUnlimitedVehicles; Free is limited to
//  `freeVehicleLimit`), advanced tools (Trip Planner, Advanced Analytics, Nearby E85 widget — the same items the Pro paywall lists;
//  Station Price Alerts is a paused placeholder and is deliberately NOT advertised), and the
//  removal of Google ads (AdManager.isAdsEnabled == !isProUser). The unpaid Featured Partner card is
//  NOT removed by Pro, which is why the copy says "Google ads".
//

import SwiftUI

struct ProPromoCard: View {
    static let headline = "Unlock more with 85Blends Pro"
    static let message = "Manage unlimited vehicles, access advanced tools and remove Google ads."
    static let callToAction = "Explore Pro →"

    @State private var isShowingUpgrade = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Accessible gold for this card only (no global theme change). Dark surfaces keep the existing
    /// bright stationYellow (10.8:1 on the dark card, 13:1 on OLED). On the white light-mode card the
    /// existing yellow is only 1.58:1, so light mode uses a dark amber: 4.94:1 normally and 6.28:1
    /// with Increased Contrast.
    static let lightAccentRGB: (r: Double, g: Double, b: Double) = (0.60, 0.40, 0.0)
    static let lightAccentIncreasedContrastRGB: (r: Double, g: Double, b: Double) = (0.52, 0.34, 0.0)

    private var accent: Color {
        guard colorScheme == .light else { return AppTheme.Colors.stationYellow }
        let c = contrast == .increased ? Self.lightAccentIncreasedContrastRGB : Self.lightAccentRGB
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    var body: some View {
        Button {
            AppHaptics.selection()
            isShowingUpgrade = true
        } label: {
            AppCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "crown.fill")
                            .font(.subheadline)
                            .foregroundStyle(accent)
                            .accessibilityHidden(true)
                        Text(Self.headline)
                            .font(.headline)
                            .foregroundStyle(AppTheme.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(Self.message)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Self.callToAction)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                }
            }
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
}
