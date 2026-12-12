//
//  AdaptiveLayout.swift
//  EightyFiveBlends
//
//  85Blends 2.4.2 — one adaptive layout policy for every screen, driven only by the space a screen is actually given
//  (and the Dynamic Type size), never by device model, idiom or orientation.
//
//  * Compact (every iPhone width today, a folded iPhone Duo, any narrow window): screens render exactly as before. The
//    containers below fall back to the same VStack geometry the screens already used, so compact layouts are unchanged.
//  * Expanded (a wide window, e.g. an unfolded foldable): selected screens place two columns side by side, and
//    single-column screens stop stretching past a readable width.
//
//  The decision is made inside SwiftUI's layout pass from the width the container is proposed, so there is no
//  measured @State, no GeometryReader, and no first frame drawn in the wrong layout. Switching between compact and
//  expanded keeps every child's view identity (the same two children are placed differently), so @State inside the
//  columns, focus, a Map's camera and in-flight tasks survive a fold, unfold or window resize.
//
//  Breakpoints (content width, i.e. inside the screen's existing 16 pt margins):
//  * Two columns need two columns of at least `minimumColumnWidth` plus the gutter. 340 pt is the narrowest content
//    width the compact screens are already laid out for on current iPhones (375-pt-class phones give 343 pt), so each
//    expanded column is never narrower than a compact screen the app already supports.
//    Standard text sizes: 340 + 20 + 340 = 700 pt. Larger text sizes need wider columns: xLarge/xxLarge 380
//    (780 pt), xxxLarge 420 (860 pt). Accessibility sizes always stay single-column: a two-column layout at those
//    sizes would only wrap every label.
//  * Every current iPhone (portrait content width at most ~408 pt) is below every threshold, so compact iPhones never
//    see the expanded layout.
//  * Readable width: single-column content is limited to 720 pt and centred when the space is wider.
//

import SwiftUI

enum AdaptiveLayoutClass: Equatable, Sendable {
    case compact
    case expanded
}

enum AdaptiveLayoutPolicy {
    /// Space between the two columns of an expanded layout.
    static let columnGutter: CGFloat = 20
    /// The widest single column of text-heavy content; wider space is left as margin.
    static let readableContentWidth: CGFloat = 720
    /// The widest both columns together may become; wider space is left as margin.
    static let maximumColumnsWidth: CGFloat = 1_100

    /// The narrowest column an expanded layout may use at this text size, or nil when the text size calls for a single
    /// column at any width.
    static func minimumColumnWidth(for dynamicTypeSize: DynamicTypeSize) -> CGFloat? {
        if dynamicTypeSize.isAccessibilitySize { return nil }
        switch dynamicTypeSize {
        case .xSmall, .small, .medium, .large: return 340
        case .xLarge, .xxLarge: return 380
        default: return 420
        }
    }

    /// The content width from which two columns are used, or nil when this text size never uses two columns.
    static func twoColumnThreshold(for dynamicTypeSize: DynamicTypeSize) -> CGFloat? {
        minimumColumnWidth(for: dynamicTypeSize).map { $0 * 2 + columnGutter }
    }

    /// The layout for the content width a screen was given (inside its own margins).
    static func layoutClass(forContentWidth width: CGFloat?, dynamicTypeSize: DynamicTypeSize) -> AdaptiveLayoutClass {
        guard let width, width.isFinite, let threshold = twoColumnThreshold(for: dynamicTypeSize) else { return .compact }
        return width >= threshold ? .expanded : .compact
    }

    /// The width readable single-column content is given inside `availableWidth`.
    static func readableWidth(forAvailableWidth width: CGFloat) -> CGFloat {
        min(width, readableContentWidth)
    }

    // MARK: Phase 3C screen refinements (all derived from the unchanged threshold above)

    /// Classic/Free Stations map height: 200 pt (unchanged) unless the screen is laid out expanded, where the map gets
    /// half the viewport height, between 200 and 380 pt.
    static func classicStationsMapHeight(contentWidth: CGFloat, viewportHeight: CGFloat,
                                         dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        guard layoutClass(forContentWidth: contentWidth, dynamicTypeSize: dynamicTypeSize) == .expanded,
              viewportHeight.isFinite else { return 200 }
        return min(max(200, (viewportHeight * 0.5).rounded()), 380)
    }

    /// The widest the Pro map's station detail card becomes on a wide window. Below this it keeps its existing
    /// full-width placement, so compact phones are unchanged.
    static let proStationDetailCardMaximumWidth: CGFloat = 440

    /// The Pro map detail card's width cap inside a container of `containerWidth`, or nil for the existing full-width
    /// card (every compact width, and accessibility text sizes, which need the room).
    static func proStationDetailCardWidth(containerWidth: CGFloat, dynamicTypeSize: DynamicTypeSize) -> CGFloat? {
        layoutClass(forContentWidth: containerWidth - 32, dynamicTypeSize: dynamicTypeSize) == .expanded
            ? proStationDetailCardMaximumWidth : nil
    }

    /// The shortest viewport in which Calculator's expanded layout scrolls its two columns independently. Below it the
    /// expanded layout keeps the single shared scroll view (no forced side panel in a short window).
    static let independentColumnsMinimumHeight: CGFloat = 420

    /// Whether Calculator should use two independently scrolling columns for a screen of this size. `size` is the
    /// screen's area ignoring the keyboard, so showing the keyboard never switches the arrangement.
    static func usesIndependentColumns(screenSize: CGSize, horizontalPadding: CGFloat = 16,
                                       dynamicTypeSize: DynamicTypeSize) -> Bool {
        guard screenSize.height.isFinite, screenSize.height >= independentColumnsMinimumHeight else { return false }
        return layoutClass(forContentWidth: screenSize.width - horizontalPadding * 2, dynamicTypeSize: dynamicTypeSize)
            == .expanded
    }

    /// The width to give the At the Pump sheet on a window of `windowWidth`, or nil to keep the system's own sizing.
    /// A wider sheet is requested only when it gives the Pump's columns at least the two-column threshold for this
    /// text size (inside its 16 pt padding), so the Pump never becomes a wide sheet that still shows one column, and
    /// a phone-width window always keeps the existing presentation. The sheet keeps `sheetSideMargin` from each window
    /// edge and is never wider than `maximumPumpSheetWidth`.
    static let maximumPumpSheetWidth: CGFloat = 960
    static let pumpSheetSideMargin: CGFloat = 24

    static func pumpSheetWidth(windowWidth: CGFloat, dynamicTypeSize: DynamicTypeSize) -> CGFloat? {
        guard windowWidth.isFinite, let threshold = twoColumnThreshold(for: dynamicTypeSize) else { return nil }
        let width = min(windowWidth - pumpSheetSideMargin * 2, maximumPumpSheetWidth)
        return width - 32 >= threshold ? width : nil
    }

    /// The width of each column, and the leading inset that centres both, for an expanded layout.
    static func columnFrames(forContentWidth width: CGFloat) -> (columnWidth: CGFloat, leadingInset: CGFloat) {
        let total = min(width, maximumColumnsWidth)
        return ((total - columnGutter) / 2, (width - total) / 2)
    }
}

// MARK: - Two columns

/// A primary and a secondary group. Compact: the secondary group follows the primary one in a single column exactly as
/// `VStack(alignment: .leading, spacing: spacing) { primary; secondary }` would. Expanded: side by side, top-aligned,
/// primary on the leading side.
struct AdaptiveColumns<Primary: View, Secondary: View>: View {
    var spacing: CGFloat
    @ViewBuilder var primary: Primary
    @ViewBuilder var secondary: Secondary

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if INTERNAL_BUILD
    @Environment(\.internalLayoutScreen) private var diagnosticsScreen
    #endif

    init(spacing: CGFloat, @ViewBuilder primary: () -> Primary, @ViewBuilder secondary: () -> Secondary) {
        self.spacing = spacing
        self.primary = primary()
        self.secondary = secondary()
    }

    var body: some View {
        #if INTERNAL_BUILD
        let layout = AdaptiveColumnsLayout(spacing: spacing, dynamicTypeSize: dynamicTypeSize, diagnosticsScreen: diagnosticsScreen)
        #else
        let layout = AdaptiveColumnsLayout(spacing: spacing, dynamicTypeSize: dynamicTypeSize)
        #endif
        return layout {
            VStack(alignment: .leading, spacing: spacing) { primary }
            VStack(alignment: .leading, spacing: spacing) { secondary }
        }
    }
}

/// The layout behind `AdaptiveColumns`. Chooses compact or expanded from the width it is proposed, so the choice is
/// always the one for the space actually available.
///
/// Compact reproduces `VStack(alignment: .leading, spacing:)` for its two groups: each is proposed the full width,
/// stacked with exactly `spacing` between them, leading-aligned, and the stack is as wide as its widest group. It is
/// meant for vertically scrolling content (every call site is inside a vertical ScrollView), so each group is given its
/// ideal height. AdaptiveLayoutTests compares its frames with a real VStack at every compact width.
struct AdaptiveColumnsLayout: Layout {
    var spacing: CGFloat
    var dynamicTypeSize: DynamicTypeSize
    #if INTERNAL_BUILD
    var diagnosticsScreen: String? = nil
    #endif

    func layoutClass(for proposal: ProposedViewSize) -> AdaptiveLayoutClass {
        AdaptiveLayoutPolicy.layoutClass(forContentWidth: proposal.width, dynamicTypeSize: dynamicTypeSize)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        if layoutClass(for: proposal) == .expanded, let width = proposal.width, subviews.count == 2 {
            let column = AdaptiveLayoutPolicy.columnFrames(forContentWidth: width).columnWidth
            let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }.max() ?? 0
            return CGSize(width: width, height: height)
        }
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        let height = sizes.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(sizes.count - 1, 0))
        return CGSize(width: sizes.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        #if INTERNAL_BUILD
        InternalLayoutRecorder.shared.recordColumns(screen: diagnosticsScreen, width: Double(bounds.width),
                                                    expanded: layoutClass(for: proposal) == .expanded)
        #endif
        if layoutClass(for: proposal) == .expanded, proposal.width != nil, subviews.count == 2 {
            let frames = AdaptiveLayoutPolicy.columnFrames(forContentWidth: bounds.width)
            let columnProposal = ProposedViewSize(width: frames.columnWidth, height: nil)
            var x = bounds.minX + frames.leadingInset
            for subview in subviews {
                subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: columnProposal)
                x += frames.columnWidth + AdaptiveLayoutPolicy.columnGutter
            }
            return
        }
        let childProposal = ProposedViewSize(width: proposal.width, height: nil)
        var y = bounds.minY
        for subview in subviews {
            subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: childProposal)
            y += subview.sizeThatFits(childProposal).height + spacing
        }
    }
}

// MARK: - Readable width

/// Limits single-column content to `AdaptiveLayoutPolicy.readableContentWidth`, centred. While the space is not wider
/// than that (every iPhone today), the content is proposed and placed exactly as without this container.
struct ReadableWidthLayout: Layout {
    var maximumWidth: CGFloat = AdaptiveLayoutPolicy.readableContentWidth
    #if INTERNAL_BUILD
    var diagnosticsScreen: String? = nil
    #endif

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        guard let width = proposal.width, width > maximumWidth else { return content.sizeThatFits(proposal) }
        let size = content.sizeThatFits(ProposedViewSize(width: maximumWidth, height: proposal.height))
        return CGSize(width: width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let content = subviews.first else { return }
        #if INTERNAL_BUILD
        if let given = proposal.width { InternalLayoutRecorder.shared.recordReadable(screen: diagnosticsScreen, width: Double(given)) }
        #endif
        guard let width = proposal.width, width > maximumWidth else {
            content.place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
            return
        }
        content.place(at: CGPoint(x: bounds.midX - maximumWidth / 2, y: bounds.minY), anchor: .topLeading,
                      proposal: ProposedViewSize(width: maximumWidth, height: proposal.height))
    }
}

extension View {
    /// Keeps this single-column content at a readable width on wide windows; unchanged on compact widths.
    func adaptiveReadableWidth() -> some View {
        #if INTERNAL_BUILD
        InternalReadableWidthHost { self }
        #else
        ReadableWidthLayout { self }
        #endif
    }
}

// MARK: - At the Pump sheet width (Phase 3C)

/// Sizes the At the Pump sheet. On a window wide enough for the Pump's two columns (see
/// `AdaptiveLayoutPolicy.pumpSheetWidth`) the sheet is given that width with the system's page height; otherwise it is
/// exactly the system's automatic sizing, so phone-width windows keep their existing presentation. Only the sheet's size
/// changes: it is the same `.sheet` presentation, so a fold or unfold while it is open resizes it in place and keeps
/// every entered value.
@available(iOS 18.0, *)
struct AdaptivePumpSheetSizing: PresentationSizing {
    var width: CGFloat?

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        guard let width else { return AutomaticPresentationSizing.automatic.proposedSize(for: root, context: context) }
        let page = PagePresentationSizing.page.proposedSize(for: root, context: context)
        return ProposedViewSize(width: width, height: page.height)
    }
}

extension View {
    /// Applies `AdaptivePumpSheetSizing` for a presenting window of `windowWidth` (iOS 18+; unchanged before).
    @ViewBuilder
    func adaptivePumpSheetSizing(windowWidth: CGFloat, dynamicTypeSize: DynamicTypeSize) -> some View {
        if #available(iOS 18.0, *) {
            presentationSizing(AdaptivePumpSheetSizing(
                width: AdaptiveLayoutPolicy.pumpSheetWidth(windowWidth: windowWidth, dynamicTypeSize: dynamicTypeSize)))
        } else {
            self
        }
    }
}

// MARK: - Wrapping row (Phase 3C)

/// Places its subviews left to right at their ideal size and starts a new row when the next one does not fit, so short
/// labels (the Calculator's blend chips at accessibility text sizes) wrap onto more rows instead of truncating. A
/// subview wider than the row is proposed the row's width, so its own text wraps rather than truncates.
struct WrappingRowLayout: Layout {
    var spacing: CGFloat = 10
    var rowSpacing: CGFloat = 10

    private func rows(for width: CGFloat, subviews: Subviews) -> [[(index: Int, size: CGSize)]] {
        var rows: [[(index: Int, size: CGSize)]] = [[]]
        var x: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width { size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width {
                rows.append([]); x = 0
            }
            rows[rows.count - 1].append((index, size))
            x += size.width + spacing
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = rows(for: width, subviews: subviews)
        let height = rows.map { $0.map(\.size.height).max() ?? 0 }.reduce(0, +) + rowSpacing * CGFloat(max(rows.count - 1, 0))
        let widest = rows.map { row in row.map(\.size.width).reduce(0, +) + spacing * CGFloat(max(row.count - 1, 0)) }.max() ?? 0
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: bounds.width, subviews: subviews) {
            var x = bounds.minX
            let rowHeight = row.map(\.size.height).max() ?? 0
            for item in row {
                subviews[item.index].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                           proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += rowHeight + rowSpacing
        }
    }
}

#if !INTERNAL_BUILD
extension View {
    /// Layout diagnostics screen label: an inlined no-op outside INTERNAL_BUILD (see InternalLayoutDiagnostics.swift).
    @inline(__always)
    func layoutDiagnosticsScreen(_ screen: String, sheet: Bool = false) -> Self { self }
}
#endif
