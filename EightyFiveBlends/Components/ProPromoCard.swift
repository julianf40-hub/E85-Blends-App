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
//  `freeVehicleLimit`), advanced tools (Trip Planner, Advanced Analytics, Station Alerts), and the
//  removal of Google ads (AdManager.isAdsEnabled == !isProUser). The unpaid Featured Partner card is
//  NOT removed by Pro, which is why the copy says "Google ads".
//

import SwiftUI

struct ProPromoCard: View {
    static let headline = "Unlock more with 85Blends Pro"
    static let message = "Manage unlimited vehicles, access advanced tools and remove Google ads."
    static let callToAction = "Explore Pro →"

    @State private var isShowingUpgrade = false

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
                            .foregroundStyle(AppTheme.Colors.stationYellow)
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
                        .foregroundStyle(AppTheme.Colors.stationYellow)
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
