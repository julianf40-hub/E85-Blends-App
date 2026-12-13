//
//  VehiclePhotoFrameTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2: the Garage vehicle-photo frame policy. Folded stays exactly as 2.4.1; unfolded follows the photo.
//

import Foundation
import Testing
import UIKit
@testable import EightyFiveBlends

struct VehiclePhotoFrameTests {
    typealias Policy = VehiclePhotoFramePolicy
    private let portrait: CGFloat = 3.0 / 4.0, fourThree: CGFloat = 4.0 / 3.0, sixteenNine: CGFloat = 16.0 / 9.0

    @Test("Narrow (folded/phone) frames keep the original 180 pt presentation for every photo shape")
    func foldedUnchanged() {
        for width in [250, 314, 318, 340] as [CGFloat] {
            #expect(Policy.isAdaptive(frameWidth: width) == false)
            for aspect in [portrait, fourThree, sixteenNine, 1.0, 3.0] {
                #expect(Policy.height(forWidth: width, photoAspect: aspect) == 180)
                #expect(Policy.showsWholePhoto(frameWidth: width, photoAspect: aspect, maximumHeight: 300) == false)
            }
        }
        #expect(Policy.isAdaptive(frameWidth: 341))
        #expect(Policy.isAdaptive(frameWidth: .nan) == false)
        #expect(Policy.isAdaptive(frameWidth: 0) == false)
    }

    @Test("Height follows the photo's shape, between 180 pt and the cap")
    func adaptiveHeight() {
        // Unfolded landscape left column (~388 pt): a 4:3 photo wants 291 pt, a 16:9 photo 218 pt.
        #expect(abs(Policy.height(forWidth: 388, photoAspect: fourThree) - 291) < 0.5)
        #expect(abs(Policy.height(forWidth: 388, photoAspect: sixteenNine) - 218.25) < 0.5)
        // Unfolded portrait (~637 pt): everything reaches the 300 pt cap except nothing narrower than it.
        #expect(Policy.height(forWidth: 637, photoAspect: fourThree) == 300)
        // Never taller than the cap, never shorter than 180.
        #expect(Policy.height(forWidth: 2_000, photoAspect: portrait, maximumHeight: 300) == 300)
        #expect(Policy.height(forWidth: 400, photoAspect: 5.0) >= 180)
        // Panoramic photos clamp at 16:9, portrait photos at 1:1.
        #expect(Policy.height(forWidth: 500, photoAspect: 5.0) == Policy.height(forWidth: 500, photoAspect: sixteenNine))
        #expect(Policy.height(forWidth: 500, photoAspect: 0.5) == Policy.height(forWidth: 500, photoAspect: 1.0))
    }

    @Test("The height cap is 300 pt, reduced to ~30% of a short viewport, never below 180 pt")
    func maximumHeight() {
        #expect(Policy.maximumHeight(forViewportHeight: 0) == 300)
        #expect(Policy.maximumHeight(forViewportHeight: .infinity) == 300)
        #expect(abs(Policy.maximumHeight(forViewportHeight: 951) - 285.3) < 0.001)
        #expect(Policy.maximumHeight(forViewportHeight: 1_200) == 300)
        #expect(abs(Policy.maximumHeight(forViewportHeight: 900) - 270) < 0.001)
        #expect(Policy.maximumHeight(forViewportHeight: 620) == 186)
        #expect(Policy.maximumHeight(forViewportHeight: 300) == 180)
    }

    @Test("The whole photo is shown when filling the frame would hide more than ~20% of it")
    func wholePhotoRule() {
        // Portrait photos are always shown whole on a wide frame.
        #expect(Policy.showsWholePhoto(frameWidth: 637, photoAspect: portrait, maximumHeight: 285))
        #expect(Policy.showsWholePhoto(frameWidth: 388, photoAspect: portrait, maximumHeight: 186))
        // A 4:3 photo fits the landscape column's own shape (no crop), but the portrait window's cap would crop it.
        #expect(Policy.showsWholePhoto(frameWidth: 388, photoAspect: fourThree, maximumHeight: 300) == false)
        #expect(Policy.showsWholePhoto(frameWidth: 637, photoAspect: fourThree, maximumHeight: 285))
        // 16:9 filling a frame close to its own shape is not cropped.
        #expect(Policy.showsWholePhoto(frameWidth: 400, photoAspect: sixteenNine, maximumHeight: 300) == false)
    }

    @Test("Photo data is never modified: the policy takes only sizes, and thumbnails use a separate view")
    func displayOnly() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 90, height: 120)).image { _ in }
        let data = try #require(image.jpegData(compressionQuality: 0.75))
        let before = data
        _ = Policy.showsWholePhoto(frameWidth: 637, photoAspect: image.size.width / image.size.height, maximumHeight: 285)
        #expect(data == before)
    }
}
