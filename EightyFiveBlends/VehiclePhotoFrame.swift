//
//  VehiclePhotoFrame.swift
//  85Blends 2.4.2 — the Garage vehicle photo's frame (Active Vehicle card and the Add/Edit preview).
//
//  Display only: the stored photograph and the small thumbnails are never modified.
//  * Narrow frames (folded / phone width, up to `compactWidthLimit`) keep the original 2.4.1 presentation exactly:
//    a 180 pt tall, full-width, centre-filled photo.
//  * Wider frames (unfolded) follow the photo's own shape: the frame height is the width divided by the photo's aspect
//    ratio (clamped between 1:1 and 16:9), at least 180 pt and at most 300 pt, and never more than ~30% of the visible
//    scroll height, so a short (landscape) window does not have to scroll further to reach the vehicle's details.
//  * If filling that frame would hide more than ~20% of the photo (a portrait photo, or the height cap), the whole photo
//    is shown instead, over a soft blurred copy of itself. No distortion in any case.
//

import SwiftUI
import UIKit

enum VehiclePhotoFramePolicy {
    /// Frames this wide or narrower keep the original presentation.
    static let compactWidthLimit: CGFloat = 340
    static let compactHeight: CGFloat = 180
    static let absoluteMaximumHeight: CGFloat = 300
    static let viewportHeightFraction: CGFloat = 0.30
    /// Fill the frame only while at least this much of the photo stays visible.
    static let minimumVisibleFraction: CGFloat = 0.8

    static func isAdaptive(frameWidth: CGFloat) -> Bool {
        frameWidth.isFinite && frameWidth > compactWidthLimit
    }

    /// 300 pt, reduced to ~30% of the visible scroll height in short windows (never below the original 180 pt).
    static func maximumHeight(forViewportHeight viewport: CGFloat) -> CGFloat {
        guard viewport.isFinite, viewport > 0 else { return absoluteMaximumHeight }
        return min(absoluteMaximumHeight, max(compactHeight, viewport * viewportHeightFraction))
    }

    static func height(forWidth width: CGFloat, photoAspect: CGFloat, maximumHeight: CGFloat = absoluteMaximumHeight) -> CGFloat {
        guard isAdaptive(frameWidth: width) else { return compactHeight }
        let ratio = min(max(photoAspect, 1.0), 16.0 / 9.0)
        return min(max(width / ratio, compactHeight), maximumHeight)
    }

    /// True when the whole photo should be shown (over a blurred copy) instead of filling the frame.
    static func showsWholePhoto(frameWidth: CGFloat, photoAspect: CGFloat, maximumHeight: CGFloat) -> Bool {
        guard isAdaptive(frameWidth: frameWidth), photoAspect > 0 else { return false }
        let frameHeight = height(forWidth: frameWidth, photoAspect: photoAspect, maximumHeight: maximumHeight)
        let frameAspect = frameWidth / frameHeight
        return min(photoAspect, frameAspect) / max(photoAspect, frameAspect) < minimumVisibleFraction
    }
}

struct VehiclePhotoFrame: View {
    let image: UIImage
    let cornerRadius: CGFloat

    @State private var frameWidth: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0

    private var aspect: CGFloat { image.size.height > 0 ? image.size.width / image.size.height : 1 }
    private var maximumHeight: CGFloat { VehiclePhotoFramePolicy.maximumHeight(forViewportHeight: viewportHeight) }

    var body: some View {
        Group {
            if VehiclePhotoFramePolicy.isAdaptive(frameWidth: frameWidth) {
                let whole = VehiclePhotoFramePolicy.showsWholePhoto(frameWidth: frameWidth, photoAspect: aspect,
                                                                    maximumHeight: maximumHeight)
                VehiclePhotoLayout(photoAspect: aspect, maximumHeight: maximumHeight) {
                    // Color.clear takes exactly the size the layout proposes; the images are overlays, so a scaledToFill
                    // photo can never enlarge the frame.
                    Color.clear
                        .overlay {
                            if whole {
                                Image(uiImage: image).resizable().scaledToFill().blur(radius: 24).opacity(0.55)
                            } else {
                                Image(uiImage: image).resizable().scaledToFill()
                            }
                        }
                        .overlay {
                            if whole { Image(uiImage: image).resizable().scaledToFit() }
                        }
                        .clipped()
                }
            } else {
                // The original (2.4.1) presentation, unchanged: used for every narrow (folded / phone) frame.
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: VehiclePhotoFramePolicy.compactHeight)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { frameWidth = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.bounds(of: .scrollView)?.height ?? 0 } action: { viewportHeight = $0 }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// Sizes the photo frame from the width it is offered.
private struct VehiclePhotoLayout: Layout {
    let photoAspect: CGFloat
    let maximumHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        return CGSize(width: width, height: VehiclePhotoFramePolicy.height(forWidth: width, photoAspect: photoAspect,
                                                                         maximumHeight: maximumHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
        }
    }
}
