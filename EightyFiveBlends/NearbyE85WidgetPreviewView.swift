import SwiftUI

/// 85Blends 2.4.2 — shown to confirmed Free users from More → 85Blends Pro Features: a real
/// screenshot of the unlocked Nearby E85 widget, one line about it, and View Pro Plans, which opens
/// the existing ProUpgradeView. Dismissing the paywall returns here; Close returns to More.
struct NearbyE85WidgetPreviewView: View {
    static let tagline = "See nearby E85 stations from your Home Screen"

    private func widgetShot(_ asset: String, size: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(size.uppercased())
                .font(.caption.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(AppTheme.Colors.textMuted)
            Image(asset)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                .accessibilityLabel(label)
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var isShowingPaywall = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(Self.tagline)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AppTheme.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        AppHaptics.selection()
                        isShowingPaywall = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "crown.fill")
                                .font(.caption.weight(.bold))
                            Text("View Pro Plans")
                                .font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(AppTheme.Colors.stationYellow)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    // Real screenshots of the unlocked widget in each Home Screen size.
                    widgetShot("NearbyE85WidgetPreviewSmall", size: "Small",
                               label: "Small Nearby E85 widget showing the nearest station and its price")
                        .frame(maxWidth: 170)
                    widgetShot("NearbyE85WidgetPreview", size: "Medium",
                               label: "Medium Nearby E85 widget showing nearby stations on a map")
                    widgetShot("NearbyE85WidgetPreviewLarge", size: "Large",
                               label: "Large Nearby E85 widget showing a map and a list of nearby stations")
                }
                .padding(20)
            }
            .background(AppTheme.Colors.charcoal.ignoresSafeArea())
            .navigationTitle("Nearby E85 Widget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(isPresented: $isShowingPaywall) {
                NavigationStack { ProUpgradeView(presentationMode: .modal) }
            }
        }
    }
}

/// Who sees the More card: only a confirmed Free user — never while the entitlement is still
/// unknown (so a Pro user never sees it flash), never a Pro user, and (2.4.2) never when the
/// first entitlement lookup failed, e.g. an offline launch with nothing cached: "pending" ends
/// on a failed lookup too, so `isPro == false` alone cannot tell Free from "we don't know". The
/// Developer Pro Override counts as an answer, as it does for the widget's own access status.
enum NearbyE85WidgetPromo {
    static func isShown(isEntitlementPending: Bool, isPro: Bool,
                        hasAuthoritativeProStatus: Bool, isDebugProOverrideActive: Bool = false) -> Bool {
        isEntitlementPending == false && isPro == false && (hasAuthoritativeProStatus || isDebugProOverrideActive)
    }

    /// `isShown(...)` fed from the live `SubscriptionManager`. The Developer Pro Override does not exist in App Store
    /// builds (`#if DEBUG || INTERNAL_BUILD`), so this is the one place that conditional is resolved for the promo —
    /// the same shape as `NearbyE85WidgetAccessPublisher.mirroredStatus(for:)`. Outside those configurations the
    /// override input is the constant `false`, so no development-only entitlement path can reach a production build.
    static func isShown(for manager: SubscriptionManager) -> Bool {
        #if DEBUG || INTERNAL_BUILD
        let isDebugProOverrideActive = manager.isDebugProOverrideActive
        #else
        let isDebugProOverrideActive = false
        #endif
        return isShown(isEntitlementPending: manager.isInitialEntitlementResolutionPending,
                       isPro: manager.isProUser,
                       hasAuthoritativeProStatus: manager.hasAuthoritativeProStatus,
                       isDebugProOverrideActive: isDebugProOverrideActive)
    }
}
