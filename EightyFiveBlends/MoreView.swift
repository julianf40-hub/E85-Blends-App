//
//  MoreView.swift
//  EightyFiveBlends
//
//  Created by Codex on 4/27/26.
//

import SwiftUI
import SwiftData

struct MoreView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(AppPreferenceKey.appExperienceMode) private var appExperienceModeRaw = AppExperienceMode.normal.rawValue

    @State private var sponsorLinkMessage: String?
    @State private var isShowingWidgetPreview = false
    // The same catalog Recommended Gear uses (GearCatalog.swift), so a partner removed or hidden
    // remotely disappears from both screens together.
    @ObservedObject private var gearStore = GearCatalogStore.shared
    @State private var supportContactMessage: String?
    @State private var rateAppStoreMessage: String?

    private var appExperienceMode: AppExperienceMode {
        .resolved(from: appExperienceModeRaw)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("SETTINGS & SUPPORT")
                            .font(.caption.weight(.bold))
                            .tracking(1.4)
                            .foregroundStyle(AppTheme.Colors.textMuted)

                        Text("More")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundStyle(AppTheme.Colors.textPrimary)

                        Text("Settings, support, and app information in one place.")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.Colors.textSecondary)
                    }

                    // RVP Supply sponsor — returned to premium top-of-page placement (Pass 5),
                    // directly below the header and before Pro / Referral. Same compact
                    // horizontal card introduced in Pass 4; only the position changed.
                    GearStagingCatalogBanner()

                    // Shown only while the catalog places the sponsor on More.
                    if let sponsor = gearStore.content.moreSponsor {
                        sponsorCard(sponsor)
                    }

                    // Featured-brand cards (eFlexFuel in the bundled catalog), directly under the
                    // sponsor card, in catalog order. Deliberately worded neutrally ("Featured
                    // Brand"): not a sponsorship, partnership, or paid placement.
                    ForEach(gearStore.content.moreFeaturedBrands) { brand in
                        MoreFeaturedBrandCard(brand: brand)
                    }

                    VStack(spacing: 16) {
                        // Pro / Referral — no separate section header: the page header above
                        // already sets context, so this preserves the clean transition from the
                        // sponsor card straight into this card.
                        MoreGroupedCard {
                            MoreNavigationRow(
                                title: "85Blends Pro",
                                subtitle: "Drive farther. Plan smarter. Fuel with confidence.",
                                systemImage: "crown.fill",
                                tint: AppTheme.Colors.stationYellow
                            ) {
                                ProUpgradeView()
                            }

                            MoreRowSeparator()

                            // 85Blends 2.4.0 Refer & Earn — available to every user, Free and Pro
                            // alike (cloud sync's own "core capability, not a Pro benefit" precedent
                            // applies the same way here: referring is not itself a premium feature).
                            // Deliberately NEVER wrapped in `if appExperienceMode == .normal` — Simple
                            // Mode's own promise (Calculator, Stations, streamlined Settings only)
                            // does not extend to hiding a user-facing core capability like this one,
                            // and it is never Pro-gated either. See ReferEarnView.swift's own header.
                            MoreNavigationRow(
                                title: "Refer & Earn",
                                subtitle: "Refer 5 paid Pro members and earn a free month.",
                                systemImage: "gift.fill",
                                tint: AppTheme.Colors.stationYellow
                            ) {
                                ReferEarnView()
                            }
                        }

                        // Your Tools
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(
                                title: "Your Tools",
                                subtitle: "Fuel tracking, cost tools, and app preferences."
                            )

                            MoreGroupedCard {
                                // Fuel Log is a Normal Mode feature — Simple Mode's core promise is
                                // Calculator, Stations, and streamlined Settings only. The separator
                                // lives inside this block too, so Simple Mode never renders an
                                // orphaned separator above Compare Fuel Cost.
                                if appExperienceMode == .normal {
                                    MoreNavigationRow(
                                        title: "Fuel Log",
                                        subtitle: "Review fill-up history, spend, and MPG trends.",
                                        systemImage: "list.bullet.clipboard",
                                        tint: AppTheme.Colors.accentGreen
                                    ) {
                                        FuelLogView()
                                    }

                                    MoreRowSeparator()
                                }

                                // Same underlying CostCalculatorView ("Compare Fuel Cost") Calculator's
                                // own entry card opens — kept here too so this existing, known route
                                // isn't removed.
                                MoreNavigationRow(
                                    title: "Compare Fuel Cost",
                                    subtitle: "See what different ethanol blends cost.",
                                    systemImage: "dollarsign.circle",
                                    tint: AppTheme.Colors.accentYellow
                                ) {
                                    CostCalculatorView()
                                }

                                MoreRowSeparator()

                                MoreNavigationRow(
                                    title: "Preferences",
                                    subtitle: "Choose maps, default blend, theme, and tab visibility.",
                                    systemImage: "slider.horizontal.3",
                                    tint: AppTheme.Colors.accentGreen
                                ) {
                                    PreferencesView()
                                }
                            }
                        }

                        // Guides & Resources
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(
                                title: "Guides & Resources",
                                subtitle: "Help, blending guidance, and recommended gear."
                            )

                            MoreGroupedCard {
                                MoreNavigationRow(
                                    title: "Help / FAQ",
                                    subtitle: "Quick answers to common ethanol and app questions.",
                                    systemImage: "questionmark.circle",
                                    tint: AppTheme.Colors.accentGreen
                                ) {
                                    HelpFAQView()
                                }

                                MoreRowSeparator()

                                MoreNavigationRow(
                                    title: "Advanced Guide",
                                    subtitle: "Blend strategy, pump order, and practical cautions.",
                                    systemImage: "graduationcap",
                                    tint: AppTheme.Colors.accentYellow
                                ) {
                                    AdvancedGuideView()
                                }

                                MoreRowSeparator()

                                MoreNavigationRow(
                                    title: "Recommended Gear",
                                    subtitle: "Hand-picked E85 tools, accessories, and featured gear.",
                                    systemImage: "wrench.and.screwdriver",
                                    tint: AppTheme.Colors.accentGreen
                                ) {
                                    RecommendedGearView()
                                }
                            }
                        }

                        // About 85Blends
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(
                                title: "About 85Blends",
                                subtitle: "App information, privacy, and important notices."
                            )

                            MoreGroupedCard {
                                MoreNavigationRow(
                                    title: "About",
                                    subtitle: "What 85Blends is, who it is for, and sponsor info.",
                                    systemImage: "info.circle",
                                    tint: AppTheme.Colors.accentYellow
                                ) {
                                    AboutView()
                                }

                                MoreRowSeparator()

                                MoreNavigationRow(
                                    title: "Privacy",
                                    subtitle: "How your local-first data is handled today.",
                                    systemImage: "lock.shield",
                                    tint: AppTheme.Colors.accentGreen
                                ) {
                                    PrivacyView()
                                }

                                MoreRowSeparator()

                                MoreNavigationRow(
                                    title: "Disclaimer",
                                    subtitle: "Important estimation, tuning, warranty, and legal notices.",
                                    systemImage: "exclamationmark.triangle",
                                    tint: AppTheme.Colors.accentYellow
                                ) {
                                    DisclaimerView()
                                }
                            }
                        }
                    }

                    // Always visible regardless of App Experience Mode — rating, contacting
                    // support, and sharing the app are never Normal-Mode-only concerns.
                    supportSection

                    // Trip Planner and Advanced Fuel Analytics are
                    // Normal Mode feature navigation — not offered through the Simple Mode
                    // More screen. Nothing here is deleted; a Pro subscriber who switches back
                    // to Normal Mode sees this section again unchanged.
                    if appExperienceMode == .normal {
                        proPreviewSection
                        comingSoonSection
                    }
                }
                // 85Blends 2.4.2 — adaptive layout: a readable width on wide windows; unchanged on every compact width.
                .adaptiveReadableWidth()
                .padding(16)
            }
            .background(AppTheme.Colors.charcoal)
            .navigationBarHidden(true)
            .task { await gearStore.refresh() }
        }
        .background(AppTheme.Colors.charcoal.ignoresSafeArea())
    }

    // 85Blends 2.4.0 — App Store review-request system's permanent, user-initiated Settings
    // entry points. Deliberately independent of ReviewRequestManager's automatic eligibility
    // system: Rate 85Blends always opens the App Store review page regardless of engagement
    // state, cooldown, or app version, and never records/consumes/resets any automatic-review
    // counter. Contact Support (previously a standalone row above) moves here so every "get in
    // touch / tell others" action lives in one place; nothing about it changes otherwise.
    private var supportSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: "Support 85Blends",
                subtitle: "Rate us, tell us what you think, or share 85Blends with someone else."
            )

            MoreGroupedCard {
                MoreActionRow(
                    title: "Rate 85Blends",
                    subtitle: "Enjoying the app? A quick App Store rating helps a lot.",
                    systemImage: "star.fill",
                    tint: AppTheme.Colors.stationYellow,
                    action: openRateAppStorePage
                )

                if let rateAppStoreMessage {
                    Text(rateAppStoreMessage)
                        .font(.caption)
                        .foregroundStyle(AppTheme.Colors.textMuted)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }

                MoreRowSeparator()

                // 85Blends' existing, official support address (support@85blends.app,
                // already the contact used on 85blends.app's own Support page) — verified
                // reachable during the 2.3.2 release-readiness correction pass; not a
                // guessed or invented address.
                MoreActionRow(
                    title: "Contact Support",
                    subtitle: "Email us with a question, issue, or feedback.",
                    systemImage: "envelope",
                    tint: AppTheme.Colors.accentGreen,
                    action: openSupportEmail
                )

                if let supportContactMessage {
                    Text(supportContactMessage)
                        .font(.caption)
                        .foregroundStyle(AppTheme.Colors.textMuted)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }

                MoreRowSeparator()

                ShareLink(item: AppStoreDestination.share) {
                    MoreRowLabel(
                        title: "Share 85Blends",
                        subtitle: "Tell a friend where to find nearby E85.",
                        systemImage: "square.and.arrow.up",
                        tint: AppTheme.Colors.accentYellow
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // support@85blends.app is 85Blends' existing, official support address — see this row's own
    // call-site comment above.
    private func openRateAppStorePage() {
        rateAppStoreMessage = nil
        openURL(AppStoreDestination.writeReview) { accepted in
            if accepted == false {
                rateAppStoreMessage = "Unable to open the App Store right now."
            }
        }
    }

    // 85Blends Pro feature entry points. Free users see locked preview cards (tapping opens
    // the paywall); Pro users get a live entry that opens the feature shell.
    private var proPreviewSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: "85Blends Pro Features",
                subtitle: "Included with 85Blends Pro."
            )

            ProFeatureGate(
                icon: "map.fill",
                title: "Trip Planner",
                description: "Intelligent E85 trip planning with route-based fuel stops."
            ) {
                TripPlannerView()
            }

            // 85Blends 2.4.2 — confirmed Free users only (hidden until the entitlement resolves,
            // and for Pro users, who already have the widget).
            if NearbyE85WidgetPromo.isShown(
                isEntitlementPending: SubscriptionManager.shared.isInitialEntitlementResolutionPending,
                isPro: SubscriptionManager.shared.isProUser,
                hasAuthoritativeProStatus: SubscriptionManager.shared.hasAuthoritativeProStatus,
                isDebugProOverrideActive: SubscriptionManager.shared.isDebugProOverrideActive
            ) {
                ProFeatureLockView(
                    icon: "fuelpump.fill",
                    title: "Nearby E85 Widget",
                    description: NearbyE85WidgetPreviewView.tagline + ".",
                    customAction: { isShowingWidgetPreview = true },
                    customActionTitle: "See the Widget"
                )
                .sheet(isPresented: $isShowingWidgetPreview) {
                    NearbyE85WidgetPreviewView()
                }
            }
        }
    }

    // 2.3.0 UI polish pass: split out of proPreviewSection above so "current Pro features" and
    // "not built yet" are never visually adjacent under the same "Included with 85Blends Pro"
    // header — device feedback found that juxtaposition read as if purchasing today unlocks
    // these too. Advanced Fuel Analytics is a placeholder shell (see AdvancedAnalyticsView) —
    // .comingSoon availability means it shows no "PRO" badge or "Unlock 85Blends Pro" CTA (see
    // ProFeatureGate.Availability).
    private var comingSoonSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: "Coming Soon",
                subtitle: "Features planned for a future update."
            )

            ProFeatureGate(
                icon: "chart.bar.fill",
                title: "Advanced Fuel Analytics",
                description: "Deeper insights into blend history, MPG, and spending trends. Arrives in an upcoming Pro update.",
                availability: .comingSoon
            ) {
                AdvancedAnalyticsView()
            }
        }
    }

    // 85Blends 2.4.0 Pass 4 — compact horizontal presentation (was a 150pt hero card directly
    // under the page header; the call site now lives after Guides & Resources). Same URL,
    // openSponsorLink() mechanism, and error handling as before — only the layout changed.
    // The logo is the transparent RVP Supply artwork on its own dark plate (see
    // FeaturedSponsorLogoPlate), sized from the width of the scroll view (108-132pt) so the
    // wordmark is readable.
    private func sponsorCard(_ sponsor: MoreSponsorBanner) -> some View {
        Button {
            openSponsorLink(sponsor)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                // From xxxLarge up (every accessibility size included) the logo moves above the text
                // instead of squeezing it: beside a plate over 100pt wide the text column is too narrow
                // for whole words at these sizes, most of all on a 320pt-wide screen.
                if dynamicTypeSize >= .xxxLarge {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .center, spacing: 14) {
                            sponsorLogo

                            Spacer(minLength: 8)

                            sponsorLinkIcon
                        }

                        sponsorText(sponsor)
                    }
                } else {
                    HStack(spacing: 14) {
                        sponsorLogo

                        sponsorText(sponsor)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        sponsorLinkIcon
                    }
                }

                if let sponsorLinkMessage {
                    Text(sponsorLinkMessage)
                        .font(.caption)
                        .foregroundStyle(AppTheme.Colors.stationYellow)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.Colors.surfaceElevated)
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(AppTheme.Colors.stationYellow.opacity(0.24), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(sponsor.accessibilityHint)
    }

    private var sponsorLogo: some View {
        FeaturedSponsorLogoPlate()
            .containerRelativeFrame(.horizontal) { length, _ in
                RVPSupplyLogoLayout.bannerPlateWidth(containerWidth: length)
            }
    }

    private func sponsorText(_ sponsor: MoreSponsorBanner) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(sponsor.title)
                .font(.headline)
                .foregroundStyle(AppTheme.Colors.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            Text(sponsor.subtitle)
                .font(.subheadline)
                .foregroundStyle(AppTheme.Colors.textSecondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sponsorLinkIcon: some View {
        Image(systemName: "arrow.up.forward.square")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppTheme.Colors.textMuted)
            .accessibilityHidden(true)
    }

    private func openSponsorLink(_ sponsor: MoreSponsorBanner) {
        sponsorLinkMessage = nil

        guard let url = FeaturedBrandLink.validatedURL(sponsor.homepageURL) else {
            showSponsorLinkMessage("Shop link is unavailable right now.")
            return
        }

        openURL(url) { accepted in
            if accepted == false {
                showSponsorLinkMessage("Unable to open the shop link right now.")
            }
        }
    }

    private func showSponsorLinkMessage(_ message: String) {
        sponsorLinkMessage = message
        AccessibilityNotification.Announcement(message).post()
    }

    // support@85blends.app is 85Blends' existing, official support address — see this row's own
    // call-site comment. The subject line is a courtesy default only; the user can change it
    // before sending, and nothing here attaches diagnostic or personal data automatically.
    private func openSupportEmail() {
        supportContactMessage = nil

        let subject = "85Blends Support"
        let encodedSubject = subject.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? subject
        guard let url = URL(string: "mailto:support@85blends.app?subject=\(encodedSubject)") else {
            supportContactMessage = "Support email link is unavailable right now."
            return
        }

        openURL(url) { accepted in
            if accepted == false {
                // Most commonly means no Mail account is configured on this device — Mail.app
                // itself still opens in that case, but openURL's completion reports `false` when
                // there's genuinely nothing that can handle a mailto: URL at all.
                supportContactMessage = "Couldn't open Mail. You can reach us at support@85blends.app."
            }
        }
    }
}

#Preview {
    MoreView()
        .modelContainer(for: [FuelLogEntry.self, VehicleProfile.self], inMemory: true)
}

// One outer rounded container for a logical group of More rows. Surgical Pass 2 replaces each
// row's own floating card (background/border/22pt corners) with a single shared card per
// section plus MoreRowSeparator hairlines between rows, cutting the vertical space Pass 1's
// per-row cards used without changing what's tappable or where anything navigates.
private struct MoreGroupedCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(AppTheme.Colors.surfaceElevated)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AppTheme.Colors.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

// Hairline separator between rows inside a MoreGroupedCard. The leading inset (16pt row padding
// + 42pt icon + 14pt icon-to-text spacing) lines it up with each row's title/subtitle column so
// it reads as a divider between rows rather than a cut through the icon. Not a VoiceOver element.
private struct MoreRowSeparator: View {
    var body: some View {
        Rectangle()
            .fill(AppTheme.Colors.border.opacity(0.6))
            .frame(height: 1)
            .padding(.leading, 72)
            .accessibilityHidden(true)
    }
}

// Shared row content for both MoreNavigationRow (chevron.right) and MoreRowLabel
// (arrow.up.forward.square) once a MoreGroupedCard supplies the outer card chrome. No
// background/border of its own. .contentShape keeps the full row — including the Spacer gap
// before the trailing indicator — tappable now that there's no opaque background to do that
// implicitly.
private struct MoreRowContent: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let trailingSystemImage: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 42, height: 42)
                .background(tint.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(AppTheme.Colors.textPrimary)
                    .multilineTextAlignment(.leading)

                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Colors.textSecondary)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer()

            Image(systemName: trailingSystemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.Colors.textMuted)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct MoreNavigationRow<Destination: View>: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    @ViewBuilder let destination: Destination

    var body: some View {
        NavigationLink {
            destination
        } label: {
            MoreRowContent(
                title: title,
                subtitle: subtitle,
                systemImage: systemImage,
                tint: tint,
                trailingSystemImage: "chevron.right"
            )
        }
    }
}

// Shared visual content for a "leaves the app" row — extracted so both MoreActionRow (a Button)
// and the Share 85Blends row (a ShareLink) render identically without duplicating this layout.
// Trailing "arrow.up.forward.square" (vs. MoreNavigationRow's "chevron.right") signals "this
// leaves the app" rather than "this navigates within it".
private struct MoreRowLabel: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color

    var body: some View {
        MoreRowContent(
            title: title,
            subtitle: subtitle,
            systemImage: systemImage,
            tint: tint,
            trailingSystemImage: "arrow.up.forward.square"
        )
    }
}

// Performs an action (opening Mail, a URL, etc.) instead of pushing a NavigationLink
// destination. See MoreRowLabel above for the shared visual content.
private struct MoreActionRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            MoreRowLabel(title: title, subtitle: subtitle, systemImage: systemImage, tint: tint)
        }
        .buttonStyle(.plain)
    }
}

// A compact "Featured Brand" card that pushes Recommended Gear opened on this brand's page. It leads
// with the brand's wordmark (eFlexFuel's official one in the bundled catalog, a remote logo, or the
// typographic name) and is visually distinct from the sponsor card above it: a green
// outline instead of the sponsor's logo plate and yellow outline, and a chevron (navigates inside
// the app) instead of the external-link arrow.
private struct MoreFeaturedBrandCard: View {
    // Copy comes from the same model the Recommended Gear carousel uses, so the wording guards in
    // FeaturedGearTests (and the catalog's neutral-wording validation) cover this card too.
    let brand: FeaturedBrand

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationLink {
            RecommendedGearView(initialPageID: brand.id)
        } label: {
            content
                .padding(.horizontal, 18)
                .padding(.vertical, 15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.Colors.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(AppTheme.Colors.accentGreen.opacity(0.3), lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(brand.compactCardAccessibilityLabel)
        .accessibilityHint(brand.compactCardAccessibilityHint)
        .accessibilityAddTraits(.isButton)
    }

    // The official wordmark replaces the old droplet icon and brand-name text: it already says
    // "eFlexFuel", so no name label sits beside it. At accessibility text sizes the chevron moves up
    // beside the "Featured Brand" label so the wordmark and subtitle get the full width.
    @ViewBuilder
    private var content: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    badgeLabel

                    Spacer(minLength: 8)

                    chevron
                }

                wordmark

                subtitle
            }
        } else {
            // 18pt (was 12pt) so the chevron keeps clear breathing room beside the now-narrower
            // wordmark (see FeaturedWordmarkLayout.moreWidthRange) instead of crowding it.
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    badgeLabel

                    wordmark

                    subtitle
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                chevron
            }
        }
    }

    private var badgeLabel: some View {
        Text(FeaturedGearPage.brandBadgeTitle.uppercased())
            .font(.caption.weight(.bold))
            .tracking(1.2)
            .foregroundStyle(AppTheme.Colors.textSecondary)
    }

    // 175-205pt wide where the screen allows (see FeaturedWordmarkLayout), aspect-fit and uncropped; the
    // asset is adaptive, so light mode gets the charcoal-and-orange logo and dark and OLED the white one.
    // A remote logo shows once loaded (height-capped, since its aspect ratio is unknown); until then,
    // or if it fails, the bundled wordmark or the typographic name.
    @ViewBuilder
    private var wordmark: some View {
        if let remote = brand.remoteLogoURL(isDark: colorScheme == .dark) {
            GearRemoteImage(url: remote) { bundledWordmark }
                .frame(maxHeight: FeaturedWordmarkLayout.remoteMaxHeight, alignment: .leading)
                .containerRelativeFrame(.horizontal) { length, _ in
                    FeaturedWordmarkLayout.moreWidth(containerWidth: length)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
        } else {
            bundledWordmark
        }
    }

    @ViewBuilder
    private var bundledWordmark: some View {
        if let assetName = brand.wordmarkAssetName {
            Image(assetName)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .containerRelativeFrame(.horizontal) { length, _ in
                    FeaturedWordmarkLayout.moreWidth(containerWidth: length)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
        } else {
            Text(brand.name)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .foregroundStyle(AppTheme.Colors.textPrimary)
        }
    }

    private var subtitle: some View {
        Text(brand.moreSubtitle ?? brand.tagline)
            .font(.subheadline)
            .foregroundStyle(AppTheme.Colors.textSecondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppTheme.Colors.textMuted)
            .accessibilityHidden(true)
    }
}
