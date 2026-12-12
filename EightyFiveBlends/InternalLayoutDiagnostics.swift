//
//  InternalLayoutDiagnostics.swift
//  EightyFiveBlends
//
//  85Blends 2.4.2 — INTERNAL_BUILD-only layout diagnostics for the physical iPhone Duo. The whole file is compiled out
//  of Debug and Release (there, `.layoutDiagnosticsScreen(_:sheet:)` is an inlined no-op, see AdaptiveLayout.swift).
//  It changes no layout, orientation, device family or breakpoint: it only observes.
//
//  Phase 3C revision. Every value is MEASURED; nothing is estimated:
//    * kind "window": the window's size, its REAL safe-area insets (read from UIWindow — the Phase 3B version read them
//      inside an .ignoresSafeArea() GeometryReader, which always reports 0), size classes, Dynamic Type, orientation,
//      screen vs window bounds (letterboxing), scale.
//    * kind "screen": one record per labelled screen (`.layoutDiagnosticsScreen("calculator")`, sheet or tab): the
//      screen's own size and safe-area insets as laid out, size classes and Dynamic Type in that screen's environment,
//      the window it is in, and — attributed to THAT screen through the environment — the width AdaptiveColumnsLayout /
//      ReadableWidthLayout were really proposed and the layout they chose. The Phase 3B "content ≈ window − 32" estimate
//      and its derived layout are removed: they overstated the width by the horizontal safe area.
//
//  Output: a small badge (tap = details, tap again = hide to a dot, tap the dot = show), `os.Logger`
//  (subsystem = bundle id, category "layout-diagnostics") and Documents/layout-diagnostics.jsonl (one JSON object per
//  line, capped), which can be copied off the device with `xcrun devicectl device copy from`.
//

#if INTERNAL_BUILD
import SwiftUI
import UIKit
import os

// MARK: - Screen attribution

private struct InternalLayoutScreenKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// The diagnostics label of the screen a view belongs to (nil = unlabelled).
    var internalLayoutScreen: String? {
        get { self[InternalLayoutScreenKey.self] }
        set { self[InternalLayoutScreenKey.self] = newValue }
    }
}

/// `ReadableWidthLayout` with the current screen's label, so its proposal is attributed to that screen.
struct InternalReadableWidthHost<Content: View>: View {
    @Environment(\.internalLayoutScreen) private var screen
    @ViewBuilder var content: Content

    var body: some View {
        ReadableWidthLayout(diagnosticsScreen: screen) { content }
    }
}

// MARK: - Recorder

/// What the adaptive containers were actually given, per screen. Lock-protected; touched from layout passes.
nonisolated final class InternalLayoutRecorder: @unchecked Sendable {
    struct ContainerValues: Equatable, Sendable {
        var columnsWidth: Double?
        var columnsExpanded: Bool?
        var readableWidth: Double?
    }

    static let shared = InternalLayoutRecorder()
    private let lock = NSLock()
    private var values: [String: ContainerValues] = [:]

    private static func key(_ screen: String?) -> String { screen ?? "unlabelled" }

    func recordColumns(screen: String?, width: Double, expanded: Bool) {
        lock.lock(); defer { lock.unlock() }
        values[Self.key(screen), default: ContainerValues()].columnsWidth = width
        values[Self.key(screen), default: ContainerValues()].columnsExpanded = expanded
    }

    func recordReadable(screen: String?, width: Double) {
        lock.lock(); defer { lock.unlock() }
        values[Self.key(screen), default: ContainerValues()].readableWidth = width
    }

    func values(for screen: String?) -> ContainerValues {
        lock.lock(); defer { lock.unlock() }
        return values[Self.key(screen)] ?? ContainerValues()
    }

    func reset() {
        lock.lock(); values = [:]; lock.unlock()
    }
}

// MARK: - Samples

private func fmt(_ v: Double) -> String {
    v.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(v)) : String(format: "%.1f", v)
}

struct InternalLayoutInsets: Codable, Equatable {
    var top: Double, leading: Double, bottom: Double, trailing: Double

    init(_ insets: EdgeInsets) {
        top = Double(insets.top); leading = Double(insets.leading); bottom = Double(insets.bottom); trailing = Double(insets.trailing)
    }

    init(_ insets: UIEdgeInsets) {
        top = Double(insets.top); leading = Double(insets.left); bottom = Double(insets.bottom); trailing = Double(insets.right)
    }

    var compact: String { "T\(fmt(top)) L\(fmt(leading)) B\(fmt(bottom)) R\(fmt(trailing))" }
}

struct InternalWindowSample: Codable, Equatable {
    var kind = "window"
    var windowWidth: Double
    var windowHeight: Double
    var windowSafeArea: InternalLayoutInsets
    var horizontalSizeClass: String
    var verticalSizeClass: String
    var dynamicType: String
    var orientation: String
    var idiom: String
    var scale: Double
    var screenWidth: Double
    var screenHeight: Double
    var nativeWidthPx: Double
    var nativeHeightPx: Double
    var letterboxed: Bool
    var supportedOrientations: [String]
    var deviceFamilyKeys: [Int]
}

struct InternalScreenSample: Codable, Equatable {
    var kind = "screen"
    var screen: String
    var presentation: String                 // "primary-window" (a tab screen), "sheet" or "full-window"
    var windowWidth: Double
    var windowHeight: Double
    var screenWidth: Double                  // this screen's own laid-out size (inside its safe area)
    var screenHeight: Double
    var screenSafeArea: InternalLayoutInsets // safe-area insets this screen sees
    var horizontalSizeClass: String
    var verticalSizeClass: String
    var dynamicType: String
    var twoColumnThreshold: Double?          // content width needed for two columns at this text size
    var columnsProposedWidth: Double?        // width AdaptiveColumnsLayout was really proposed on this screen
    var columnsLayout: String?               // compact / expanded as really chosen on this screen
    var readableProposedWidth: Double?       // width ReadableWidthLayout was really proposed on this screen
}

/// One record per At the Pump open: the values the presentation decision actually used (INTERNAL_BUILD only).
struct InternalPresentationDecision: Codable, Equatable {
    var kind = "presentation-decision"
    var entryPoint: String
    var availableWidth: Double
    var dynamicType: String
    var twoColumnThreshold: Double?
    var chosen: String
}

@MainActor
private enum InternalLayoutLog {
    static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "internal", category: "layout-diagnostics")
    static let maxBytes = 512 * 1024

    static func write(_ sample: some Encodable) {
        guard let data = try? JSONEncoder().encode(sample), let line = String(data: data, encoding: .utf8) else { return }
        logger.notice("\(line, privacy: .public)")
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = documents.appendingPathComponent("layout-diagnostics.jsonl")
        let stamped = "{\"t\":\"\(ISO8601DateFormatter().string(from: .now))\",\"sample\":\(line)}\n"
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes {
            try? FileManager.default.removeItem(at: url)
        }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(stamped.utf8))
        } else {
            try? Data(stamped.utf8).write(to: url)
        }
    }
}

/// The latest record of each screen, for the badge. Main-actor only.
@MainActor @Observable
final class InternalLayoutBoard {
    static let shared = InternalLayoutBoard()
    var screens: [String: InternalScreenSample] = [:]
    /// Labelled screens that are currently on screen, oldest first. The newest is the one the badge attributes the
    /// summary to, so dismissing a sheet or cover hands attribution back to the screen underneath it.
    private(set) var onScreen: [String] = []
    var lastScreen: String? { onScreen.last }

    func appeared(_ screen: String) {
        onScreen.removeAll { $0 == screen }
        onScreen.append(screen)
    }

    func disappeared(_ screen: String) {
        onScreen.removeAll { $0 == screen }
        // A presented screen (sheet / full-window cover) is gone: drop its record so the expanded list never shows a
        // screen that is no longer there. Tab screens keep their last measurement.
        if let presentation = screens[screen]?.presentation, presentation != "primary-window" {
            screens[screen] = nil
        }
    }
}

@MainActor
private enum InternalWindowReader {
    static var activeScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    static var window: UIWindow? {
        guard let scene = activeScene else { return nil }
        return scene.windows.first { $0.isKeyWindow } ?? scene.windows.first
    }
}

private func sizeClassName(_ value: UserInterfaceSizeClass?) -> String {
    switch value {
    case .regular: "regular"
    case .compact: "compact"
    default: "nil"
    }
}

private extension Double {
    func rounded1() -> Double { (self * 10).rounded() / 10 }
}

// MARK: - Screen label

nonisolated struct InternalScreenGeometry: Equatable, Sendable {
    var size: CGSize
    var safeArea: EdgeInsets
}

private struct InternalLayoutScreenModifier: ViewModifier {
    let screen: String
    let sheet: Bool
    let fullWindow: Bool

    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var geometry: InternalScreenGeometry?

    func body(content: Content) -> some View {
        content
            .environment(\.internalLayoutScreen, screen)
            .onGeometryChange(for: InternalScreenGeometry.self) {
                InternalScreenGeometry(size: $0.size, safeArea: $0.safeAreaInsets)
            } action: {
                geometry = $0
                refresh()
            }
            .onAppear { InternalLayoutBoard.shared.appeared(screen); refresh() }
            .onDisappear { InternalLayoutBoard.shared.disappeared(screen) }
            .task(id: screen) {
                // Container widths are reported from layout passes; poll lightly so they reach the log.
                while Task.isCancelled == false {
                    try? await Task.sleep(for: .milliseconds(750))
                    refresh()
                }
            }
    }

    private func refresh() {
        // Only a screen that is on screen reports; a view being torn down must not re-register itself.
        guard let geometry, InternalLayoutBoard.shared.onScreen.contains(screen) else { return }
        let window = InternalWindowReader.window?.bounds.size ?? .zero
        let containers = InternalLayoutRecorder.shared.values(for: screen)
        let sample = InternalScreenSample(
            screen: screen, presentation: fullWindow ? "full-window" : (sheet ? "sheet" : "primary-window"),
            windowWidth: Double(window.width), windowHeight: Double(window.height),
            screenWidth: Double(geometry.size.width).rounded1(), screenHeight: Double(geometry.size.height).rounded1(),
            screenSafeArea: InternalLayoutInsets(geometry.safeArea),
            horizontalSizeClass: sizeClassName(horizontal), verticalSizeClass: sizeClassName(vertical),
            dynamicType: String(describing: dynamicType),
            twoColumnThreshold: AdaptiveLayoutPolicy.twoColumnThreshold(for: dynamicType).map(Double.init),
            columnsProposedWidth: containers.columnsWidth?.rounded1(),
            columnsLayout: containers.columnsExpanded.map { $0 ? "expanded" : "compact" },
            readableProposedWidth: containers.readableWidth?.rounded1())
        let board = InternalLayoutBoard.shared
        guard board.screens[screen] != sample else { return }
        board.screens[screen] = sample
        InternalLayoutLog.write(sample)
    }
}

/// INTERNAL_BUILD only: logs the At the Pump presentation decision (an inlined no-op in Debug and Release).
@MainActor
func recordPumpPresentationDecision(entryPoint: String, availableWidth: CGFloat, dynamicTypeSize: DynamicTypeSize,
                                    chosen: AdaptiveLayoutPolicy.PumpPresentationStyle) {
    InternalLayoutLog.write(InternalPresentationDecision(
        entryPoint: entryPoint, availableWidth: Double(availableWidth), dynamicType: String(describing: dynamicTypeSize),
        twoColumnThreshold: AdaptiveLayoutPolicy.twoColumnThreshold(for: dynamicTypeSize).map(Double.init),
        chosen: chosen == .fullWindow ? "full-window" : "sheet"))
}

extension View {
    /// INTERNAL_BUILD only: labels this screen for the layout diagnostics (an inlined no-op in Debug and Release).
    func layoutDiagnosticsScreen(_ screen: String, sheet: Bool = false, fullWindow: Bool = false) -> some View {
        modifier(InternalLayoutScreenModifier(screen: screen, sheet: sheet, fullWindow: fullWindow))
    }
}

// MARK: - Window sample and badge

private struct InternalLayoutDiagnosticsModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.dynamicTypeSize) private var dynamicType

    @State private var sample: InternalWindowSample?
    @State private var mode = 0   // 0 summary, 1 details, 2 hidden dot
    private var board: InternalLayoutBoard { .shared }

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { proxy in
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .onChange(of: proxy.size, initial: true) { _, _ in refresh() }
                            .task {
                                while Task.isCancelled == false {
                                    try? await Task.sleep(for: .milliseconds(750))
                                    refresh()
                                }
                            }
                        badge
                            .padding(.leading, (sample?.windowSafeArea.leading ?? 0) + 6)
                            .padding(.top, (sample?.windowSafeArea.top ?? 0) + 2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .ignoresSafeArea()
            }
    }

    @ViewBuilder private var badge: some View {
        if let s = sample {
            let current = board.lastScreen.flatMap { board.screens[$0] }
            switch mode {
            case 2:
                Circle().fill(.black.opacity(0.55)).frame(width: 14, height: 14)
                    .onTapGesture { mode = 0 }
            case 1:
                VStack(alignment: .leading, spacing: 1) {
                    Text("window \(fmt(s.windowWidth))×\(fmt(s.windowHeight)) \(s.orientation) letterboxed=\(s.letterboxed ? "YES" : "no")")
                    Text("window safe \(s.windowSafeArea.compact)")
                    Text("screen \(fmt(s.screenWidth))×\(fmt(s.screenHeight)) @\(fmt(s.scale))x H=\(s.horizontalSizeClass) V=\(s.verticalSizeClass) \(s.dynamicType)")
                    ForEach(board.screens.keys.sorted(), id: \.self) { key in
                        if let r = board.screens[key] {
                            Text("\(r.screen)[\(r.presentation == "sheet" ? "sheet" : (r.presentation == "full-window" ? "full" : "win"))] \(fmt(r.screenWidth))×\(fmt(r.screenHeight)) safe \(r.screenSafeArea.compact) cols=\(r.columnsProposedWidth.map(fmt) ?? "–") \(r.columnsLayout ?? "–") rd=\(r.readableProposedWidth.map(fmt) ?? "–")")
                        }
                    }
                    Text("tap: hide").foregroundStyle(.secondary)
                }
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.white)
                .padding(6)
                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 8))
                .onTapGesture { mode = 2 }
            default:
                Text(summary(s, current))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.7), in: Capsule())
                    .onTapGesture { mode = 1 }
            }
        }
    }

    private func summary(_ s: InternalWindowSample, _ current: InternalScreenSample?) -> String {
        var text = "\(fmt(s.windowWidth))×\(fmt(s.windowHeight))"
        if let current {
            text += " \(current.screen) \(current.columnsProposedWidth.map(fmt) ?? fmt(current.screenWidth)) \(current.columnsLayout ?? "")"
        }
        return text
    }

    private func refresh() {
        let scene = InternalWindowReader.activeScene
        let window = InternalWindowReader.window
        let screen = scene?.screen
        let windowBounds = window?.bounds ?? .zero
        let screenBounds = screen?.bounds ?? .zero
        let next = InternalWindowSample(
            windowWidth: Double(windowBounds.width), windowHeight: Double(windowBounds.height),
            windowSafeArea: InternalLayoutInsets(window?.safeAreaInsets ?? .zero),
            horizontalSizeClass: sizeClassName(horizontal), verticalSizeClass: sizeClassName(vertical),
            dynamicType: String(describing: dynamicType),
            orientation: Self.name(of: scene?.effectiveGeometry.interfaceOrientation ?? .unknown),
            idiom: Self.name(of: UIDevice.current.userInterfaceIdiom),
            scale: Double(screen?.scale ?? 0),
            screenWidth: Double(screenBounds.width), screenHeight: Double(screenBounds.height),
            nativeWidthPx: Double(screen?.nativeBounds.width ?? 0), nativeHeightPx: Double(screen?.nativeBounds.height ?? 0),
            letterboxed: abs(windowBounds.width - screenBounds.width) > 0.5 || abs(windowBounds.height - screenBounds.height) > 0.5,
            supportedOrientations: (Bundle.main.object(forInfoDictionaryKey: "UISupportedInterfaceOrientations") as? [String]) ?? [],
            deviceFamilyKeys: (Bundle.main.object(forInfoDictionaryKey: "UIDeviceFamily") as? [Int]) ?? [])
        guard next != sample else { return }
        sample = next
        InternalLayoutLog.write(next)
    }

    private static func name(of orientation: UIInterfaceOrientation) -> String {
        switch orientation {
        case .portrait: "portrait"
        case .portraitUpsideDown: "portraitUpsideDown"
        case .landscapeLeft: "landscapeLeft"
        case .landscapeRight: "landscapeRight"
        default: "unknown"
        }
    }

    private static func name(of idiom: UIUserInterfaceIdiom) -> String {
        switch idiom {
        case .phone: "phone"
        case .pad: "pad"
        case .mac: "mac"
        case .vision: "vision"
        case .tv: "tv"
        case .carPlay: "carPlay"
        default: "unspecified"
        }
    }
}

extension View {
    /// INTERNAL_BUILD only (this declaration does not exist in Debug/Release).
    func internalLayoutDiagnostics() -> some View { modifier(InternalLayoutDiagnosticsModifier()) }
}
#endif
