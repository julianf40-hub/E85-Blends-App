//
//  ReleaseNotes.swift
//  EightyFiveBlends
//
//  Single source of truth for the CURRENT release's customer-facing changelog highlights.
//  AboutView's "What's New" section and WhatsNewView (the one-time update popup) both read
//  currentHighlights, so the two can never drift into independently maintained copies — update
//  this file when preparing a new release's changelog, and both surfaces pick it up.
//
//  The highlights are written for one specific release, `highlightsVersion`. When preparing a new
//  release's changelog, update `currentHighlights` and `highlightsVersion` together: the title
//  names that version, and the What's New popup only presents when it matches the running app
//  version, so a version bump that ships without new notes never shows the previous release's
//  notes under the new version number.
//

import Foundation

enum ReleaseNotes {
    /// The app version `currentHighlights` was written for. Not read from the bundle on purpose.
    static let highlightsVersion = "2.4.2"

    /// One headline entry: a short title and a one-sentence description.
    struct Highlight: Equatable {
        let title: String
        let detail: String
    }

    /// The What's New popup's headline.
    static let currentHeadline = "More room. More refinement."

    /// This release's customer-facing highlights, in display order. Keep these short, concrete,
    /// and free of internal engineering/branch/build/QA language — this is shown directly to
    /// users in both AboutView and the What's New popup.
    static let currentHighlightItems: [Highlight] = [
        Highlight(title: "Optimized for iPhone Duo",
                  detail: "Enjoy layouts designed to make better use of your expanded display."),
        Highlight(title: "Showcase your Garage",
                  detail: "Improved vehicle photo framing keeps more of your car in view."),
        Highlight(title: "Improved Stations experience",
                  detail: "Refined station search and reporting, with local price saving during supported reporting restrictions."),
        Highlight(title: "Easier on the eyes",
                  detail: "Improved text readability across Light, Dark and OLED modes."),
    ]

    /// Shown under the highlights in the popup.
    static let currentClosingNote = "Plus additional reliability improvements and bug fixes."
    static let currentThanks = "Thank you for supporting 85Blends!"

    /// The same content as one line per entry, for AboutView's changelog list.
    static var currentHighlights: [String] {
        currentHighlightItems.map { "\($0.title) — \($0.detail)" } + [currentClosingNote]
    }

    /// "What's New in X.Y.Z" — names the version the highlights were written for, never the
    /// running app version, so older notes are not labeled with a newer version number.
    static var currentHighlightsTitle: String {
        "What's New in \(highlightsVersion)"
    }

    /// CFBundleShortVersionString (MARKETING_VERSION at build time), with a safe fallback for
    /// contexts where the bundle's Info dictionary isn't populated (e.g. SwiftUI previews).
    static var currentAppVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }
}
