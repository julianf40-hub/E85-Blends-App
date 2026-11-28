import SwiftUI

/// 85Blends 2.4.2 — what the Stations map shows when the search area has no station, shared by the
/// Free embedded map and the Pro full-screen map so both say the same thing:
/// - a successful search that found nothing: the search's own "No E85 stations found…" message and,
///   below the largest radius the map offers, a button for the next radius;
/// - a failed (or unconfirmed) search: its error and Retry, which repeats it at the same center,
///   radius and result limit.
/// Draws nothing for any other outcome, so each map keeps its own idle/loading content.
struct StationsSearchEmptyState: View {
    let outcome: StationsLiveSearchOutcome
    /// The search's own message (liveSearchError), when it has one.
    let message: String?
    @Binding var selectedRadius: String
    /// The radius options of the map showing this view.
    let radiusOptions: [String]
    let onRetry: () -> Void
    /// The Free map's 200pt map is small: no icon, smaller text.
    var isCompact = false

    /// Whether this view has something to show for `outcome`.
    static func applies(to outcome: StationsLiveSearchOutcome) -> Bool {
        outcome == .empty || outcome == .failed
    }

    /// Whether a map should show this view instead of its pins: no station in the search area,
    /// no search running, and the last search found nothing or failed. One rule for both maps.
    static func isShown(outcome: StationsLiveSearchOutcome, isSearching: Bool, stationsInSearchArea: Int) -> Bool {
        isSearching == false && stationsInSearchArea == 0 && applies(to: outcome)
    }

    var body: some View {
        if Self.applies(to: outcome) {
            VStack(spacing: isCompact ? 8 : 10) {
                if isCompact == false {
                    Image(systemName: outcome == .failed ? "exclamationmark.triangle" : "fuelpump")
                        .font(.system(size: 32))
                        .foregroundStyle(AppTheme.Colors.textMuted)
                }
                Text(message ?? fallbackMessage)
                    .font(isCompact ? .caption.weight(.medium) : .subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.Colors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if outcome == .failed {
                    Button("Retry", action: onRetry)
                        .buttonStyle(.borderedProminent)
                        .controlSize(isCompact ? .small : .regular)
                        .tint(AppTheme.Colors.primaryGreen)
                } else if let nextRadius = StationsMapFit.nextRadius(after: selectedRadius, in: radiusOptions) {
                    Button("Search \(nextRadius)") {
                        AppHaptics.selection()
                        selectedRadius = nextRadius
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(isCompact ? .small : .regular)
                    .tint(AppTheme.Colors.primaryGreen)
                }
            }
            .padding(isCompact ? 12 : 20)
            .background(AppTheme.Colors.elevatedCardBackground, in: RoundedRectangle(cornerRadius: isCompact ? 14 : 20, style: .continuous))
        }
    }

    private var fallbackMessage: String {
        outcome == .failed
            ? "Live station search failed. Saved stations still work offline."
            : "No E85 stations found within \(selectedRadius)."
    }
}
