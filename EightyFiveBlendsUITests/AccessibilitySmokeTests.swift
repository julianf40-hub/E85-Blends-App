//
//  AccessibilitySmokeTests.swift
//  EightyFiveBlendsUITests
//
//  85Blends 2.4.2: a focused accessibility smoke test of the main screens, using Apple's automated accessibility audit
//  (performAccessibilityAudit). It is NOT part of the regular regression scheme: run it with the
//  "EightyFiveBlends Accessibility" scheme. It never touches user data: the app is launched fresh in the simulator with
//  onboarding already acknowledged, and nothing is created or submitted.
//
//  Audit types: Dynamic Type, text clipping, element description, contrast, hit regions, traits. Issues that come from
//  third-party views (ads, maps) or are knowingly accepted are listed in `isAccepted` with the reason.
//

import XCTest

final class AccessibilitySmokeTests: XCTestCase {
    private let audits: XCUIAccessibilityAuditType = [.dynamicType, .textClipped, .sufficientElementDescription, .contrast, .hitRegion, .trait]

    /// The 2.4.2 baseline: findings the audit raises on screens that shipped before 2.4.2 (fixed-size screen titles,
    /// the Apple Maps "Legal" link, a few secondary-text contrast notes). They were recorded, not fixed, because the 2.4.2
    /// scope is frozen; see docs/KNOWN_ISSUES.md. Format "<auditType raw value>|<element label>". A finding that is not
    /// listed here is NEW and fails the test.
    private let knownFindings: Set<String> = {
        let dynamicTitles = ["More", "Garage", "E85 Stations", "Reminders", "Add Reminder", "SERVICE TRACKING",
                             "Stay on top of service intervals and recurring vehicle tasks.",
                             "Enable location or search nearby E85 to center the map near you."]
        var set = Set(dynamicTitles.map { "65536|\($0)" })           // Dynamic Type unsupported / partially unsupported
        for label in ["SETTINGS & SUPPORT", "Enable location or search nearby E85 to center the map near you."] { set.insert("131072|\(label)") }   // text clipped
        set.insert("4|Legal")                                           // Apple Maps legal link hit area (system view)
        for label in ["", "Search", "Trip Planner", "Preferences", "Find Nearby E85", "Current Fuel Ethanol %", "Add Vehicle",
                      "Add Reminder", "Choose maps, default blend, theme, and tab visibility.",
                      "Tap any template to add it instantly.", "Enable location or search nearby E85 to center the map near you."] {
            set.insert("1|\(label)")                                   // contrast
        }
        return set
    }()

    override func setUp() {
        continueAfterFailure = true
    }

    private func launch(contentSize: String? = nil, theme: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-hasCompletedOnboarding", "YES",
                                "-hasAcknowledgedDisclaimer", "YES",
                                "-lastPresentedWhatsNewVersion", "2.4.2",
                                "-AppleLanguages", "(en)"]
        if let contentSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize] }
        if let theme { app.launchArguments += ["-themePreference", theme] }
        app.launch()
        return app
    }

    /// Audits that Apple's engine raises for views we do not own, or that are accepted for 2.4.2.
    private func isAccepted(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        let description = (issue.element?.debugDescription ?? "") + " " + issue.compactDescription
        // Google Mobile Ads native ad, Apple Maps tiles and the system keyboard are not our views.
        if description.contains("GADNativeAdView") || description.contains("MKMapView") || description.contains("Keyboard") { return true }
        return false
    }

    private func audit(_ name: String, in app: XCUIApplication) throws {
        try app.performAccessibilityAudit(for: audits) { issue in
            if self.isAccepted(issue) { return true }
            let element = issue.element
            if self.knownFindings.contains("\(issue.auditType.rawValue)|\(element?.label ?? "")") { return true }
            print("A11YISSUE|\(name)|\(issue.auditType.rawValue)|\(issue.compactDescription)|\(element?.elementType.rawValue ?? 0)|\(element?.label ?? "")|\(element?.identifier ?? "")")
            return false
        }
    }

    private func visitTabs(_ app: XCUIApplication, label: String) throws {
        for tab in ["Calculator", "Stations", "Garage", "Reminders", "More"] {
            let button = app.tabBars.buttons[tab]
            guard button.waitForExistence(timeout: 8) else {
                XCTFail("\(label): tab \(tab) is missing")
                continue
            }
            button.tap()
            XCTAssertTrue(app.tabBars.buttons[tab].isSelected, "\(label): \(tab) did not become selected")
            try audit("\(label) \(tab)", in: app)
        }
    }

    func testMainNavigationAndScreensAudit_defaultSize() throws {
        let app = launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15), "The tab bar did not appear")
        try visitTabs(app, label: "default")
    }

    func testMainScreensAudit_largestAccessibilityTextSize() throws {
        let app = launch(contentSize: "UICTContentSizeCategoryAccessibilityXXXL")
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15), "The tab bar did not appear")
        try visitTabs(app, label: "AX5")
    }

    func testMainScreensAudit_lightDarkAndOLED() throws {
        for theme in ["Light", "Dark", "OLED Dark"] {
            let app = launch(theme: theme)
            XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15), "The tab bar did not appear")
            try visitTabs(app, label: theme)
            app.terminate()
        }
    }
}
