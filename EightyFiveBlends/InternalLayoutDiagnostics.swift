//
//  InternalLayoutDiagnostics.swift
//  EightyFiveBlends
//
//  85Blends 2.4.2 — INTERNAL_BUILD-only layout diagnostics for the physical iPhone Duo. The whole file is compiled out
//  of Debug and Release. It changes no layout, orientation, device family or breakpoint: it only observes.
//
//  What it records (on every distinct change, so a fold / unfold / rotation each produce a line):
//    * the window's actual size (full window, ignoring safe areas) and the safe-area insets
//    * horizontal / vertical size class, Dynamic Type size, interface orientation, idiom, scale
//    * the scene's screen bounds vs the window bounds (a mismatch means letterboxing / compatibility scaling)
//    * the two-column threshold for the current text size, and the width the adaptive containers were ACTUALLY given
//      (reported by AdaptiveColumnsLayout / ReadableWidthLayout) with the layout they actually chose
//
//  Output: a small badge (tap = details, tap again = hide to a dot, tap the dot = show), `os.Logger`
//  (subsystem = bundle id, category "layout-diagnostics") and Documents/layout-diagnostics.jsonl (one JSON object per
//  line, capped), which can be copied off the device with `xcrun devicectl device copy from`.
//

#if INTERNAL_BUILD
import SwiftUI
import UIKit
import os

/// Receives what the adaptive containers were actually given. Lock-protected; touched from layout passes.
nonisolated final class InternalLayoutRecorder: @unchecked Sendable {
    static let shared = InternalLayoutRecorder()
    private let lock = NSLock()
    private var columnsWidth: Double?
    private var columnsExpanded: Bool?
    private var readableGiven: Double?

    func recordColumns(width: Double, expanded: Bool) {
        lock.lock(); columnsWidth = width; columnsExpanded = expanded; lock.unlock()
    }

    func recordReadable(width: Double) {
        lock.lock(); readableGiven = width; lock.unlock()
    }

    func latest() -> (columnsWidth: Double?, columnsExpanded: Bool?, readableWidth: Double?) {
        lock.lock(); defer { lock.unlock() }
        return (columnsWidth, columnsExpanded, readableGiven)
    }
}

struct InternalLayoutSample: Codable, Equatable {
    var windowWidth: Double
    var windowHeight: Double
    var safeTop: Double, safeLeading: Double, safeBottom: Double, safeTrailing: Double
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
    var sceneWidth: Double
    var sceneHeight: Double
    var letterboxed: Bool
    var assumedContentWidth: Double          // window width minus the screens' 16 pt margins (derived)
    var twoColumnThreshold: Double?          // content width needed for two columns at this text size
    var derivedLayout: String                // policy applied to assumedContentWidth
    var actualColumnsWidth: Double?          // width AdaptiveColumnsLayout was really given (last screen laid out)
    var actualColumnsLayout: String?         // compact / expanded as really chosen
    var actualReadableWidth: Double?         // width ReadableWidthLayout was really given
    var supportedOrientations: [String]
    var deviceFamilyKeys: [Int]
}

@MainActor
private enum InternalLayoutLog {
    static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "internal", category: "layout-diagnostics")
    static let maxBytes = 512 * 1024

    static func write(_ sample: InternalLayoutSample) {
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

private struct InternalLayoutDiagnosticsModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.dynamicTypeSize) private var dynamicType

    @State private var sample: InternalLayoutSample?
    @State private var mode = 0   // 0 summary, 1 details, 2 hidden dot

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { proxy in
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .onChange(of: key(proxy), initial: true) { _, _ in refresh(proxy) }
                            .task {
                                while Task.isCancelled == false {
                                    try? await Task.sleep(for: .milliseconds(750))
                                    refresh(proxy)
                                }
                            }
                        badge
                            .padding(.leading, proxy.safeAreaInsets.leading + 6)
                            .padding(.top, proxy.safeAreaInsets.top + 2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .ignoresSafeArea()
            }
    }

    private func key(_ proxy: GeometryProxy) -> [Double] {
        [proxy.size.width, proxy.size.height, proxy.safeAreaInsets.top, proxy.safeAreaInsets.leading,
         proxy.safeAreaInsets.bottom, proxy.safeAreaInsets.trailing, Double(dynamicType.hashValue),
         horizontal == .regular ? 1 : 0, vertical == .regular ? 1 : 0]
    }

    @ViewBuilder private var badge: some View {
        if let s = sample {
            switch mode {
            case 2:
                Circle().fill(.black.opacity(0.55)).frame(width: 14, height: 14)
                    .onTapGesture { mode = 0 }
            case 1:
                VStack(alignment: .leading, spacing: 1) {
                    Text("window \(f(s.windowWidth))×\(f(s.windowHeight)) pt  \(s.orientation)")
                    Text("screen \(f(s.screenWidth))×\(f(s.screenHeight)) pt @\(f(s.scale))x  px \(f(s.nativeWidthPx))×\(f(s.nativeHeightPx))")
                    Text("scene \(f(s.sceneWidth))×\(f(s.sceneHeight))  letterboxed=\(s.letterboxed ? "YES" : "no")")
                    Text("safe T\(f(s.safeTop)) L\(f(s.safeLeading)) B\(f(s.safeBottom)) R\(f(s.safeTrailing))")
                    Text("size H=\(s.horizontalSizeClass) V=\(s.verticalSizeClass)  \(s.dynamicType)")
                    Text("content≈\(f(s.assumedContentWidth)) thr=\(s.twoColumnThreshold.map(f) ?? "n/a") → \(s.derivedLayout)")
                    Text("actual cols=\(s.actualColumnsWidth.map(f) ?? "–") \(s.actualColumnsLayout ?? "–")  readable=\(s.actualReadableWidth.map(f) ?? "–")")
                    Text("tap: hide").foregroundStyle(.secondary)
                }
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.white)
                .padding(6)
                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 8))
                .onTapGesture { mode = 2 }
            default:
                Text("\(f(s.windowWidth))×\(f(s.windowHeight)) \(s.actualColumnsLayout ?? s.derivedLayout)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.7), in: Capsule())
                    .onTapGesture { mode = 1 }
            }
        }
    }

    private func f(_ v: Double) -> String {
        v.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(v)) : String(format: "%.1f", v)
    }

    private func refresh(_ proxy: GeometryProxy) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ??
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let screen = scene?.screen
        let windowBounds = scene?.windows.first?.bounds ?? .zero
        let screenBounds = screen?.bounds ?? .zero
        let geometry = scene?.effectiveGeometry
        let sceneSize = geometry?.coordinateSpace.bounds.size ?? windowBounds.size
        let window = proxy.size
        let contentWidth = max(window.width - 32, 0)
        let policy = AdaptiveLayoutPolicy.layoutClass(forContentWidth: contentWidth, dynamicTypeSize: dynamicType)
        let actual = InternalLayoutRecorder.shared.latest()
        let orientations = (Bundle.main.object(forInfoDictionaryKey: "UISupportedInterfaceOrientations") as? [String]) ?? []
        let families = (Bundle.main.object(forInfoDictionaryKey: "UIDeviceFamily") as? [Int]) ?? []
        let next = InternalLayoutSample(
            windowWidth: window.width.rounded(toPlaces: 1), windowHeight: window.height.rounded(toPlaces: 1),
            safeTop: proxy.safeAreaInsets.top, safeLeading: proxy.safeAreaInsets.leading,
            safeBottom: proxy.safeAreaInsets.bottom, safeTrailing: proxy.safeAreaInsets.trailing,
            horizontalSizeClass: horizontal == .regular ? "regular" : (horizontal == .compact ? "compact" : "nil"),
            verticalSizeClass: vertical == .regular ? "regular" : (vertical == .compact ? "compact" : "nil"),
            dynamicType: String(describing: dynamicType),
            orientation: Self.name(of: geometry?.interfaceOrientation ?? scene?.interfaceOrientation ?? .unknown),
            idiom: Self.name(of: UIDevice.current.userInterfaceIdiom),
            scale: Double(screen?.scale ?? 0),
            screenWidth: Double(screenBounds.width), screenHeight: Double(screenBounds.height),
            nativeWidthPx: Double(screen?.nativeBounds.width ?? 0), nativeHeightPx: Double(screen?.nativeBounds.height ?? 0),
            sceneWidth: Double(sceneSize.width), sceneHeight: Double(sceneSize.height),
            letterboxed: abs(windowBounds.width - screenBounds.width) > 0.5 || abs(windowBounds.height - screenBounds.height) > 0.5,
            assumedContentWidth: contentWidth.rounded(toPlaces: 1),
            twoColumnThreshold: AdaptiveLayoutPolicy.twoColumnThreshold(for: dynamicType).map(Double.init),
            derivedLayout: policy == .expanded ? "expanded" : "compact",
            actualColumnsWidth: actual.columnsWidth?.rounded(toPlaces: 1),
            actualColumnsLayout: actual.columnsExpanded.map { $0 ? "expanded" : "compact" },
            actualReadableWidth: actual.readableWidth?.rounded(toPlaces: 1),
            supportedOrientations: orientations, deviceFamilyKeys: families)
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

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let m = pow(10.0, Double(places)); return (self * m).rounded() / m
    }
}

private extension CGFloat {
    func rounded(toPlaces places: Int) -> Double { Double(self).rounded(toPlaces: places) }
}

extension View {
    /// INTERNAL_BUILD only (this declaration does not exist in Debug/Release).
    func internalLayoutDiagnostics() -> some View { modifier(InternalLayoutDiagnosticsModifier()) }
}
#endif
