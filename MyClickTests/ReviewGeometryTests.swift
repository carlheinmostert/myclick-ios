// MyClickTests/ReviewGeometryTests.swift
import XCTest
import CoreGraphics
@testable import MyClick

final class ReviewGeometryTests: XCTestCase {
    // 100x200 image shown scaledToFit in a 100x100 box -> scale 0.5, drawn 50x100, x-offset 25.
    func test_faceOverlayRect_centersAndScales() {
        let r = faceOverlayRect(faceRect: CGRect(x: 0, y: 0, width: 20, height: 20),
                                imageSize: CGSize(width: 100, height: 200),
                                in: CGSize(width: 100, height: 100))
        XCTAssertEqual(r.minX, 25, accuracy: 0.001)   // letterbox offset
        XCTAssertEqual(r.minY, 0, accuracy: 0.001)
        XCTAssertEqual(r.width, 10, accuracy: 0.001)  // 20 * 0.5
    }

    func test_faceIndex_hitInsideSecondFace() {
        let faces = [ReviewFace(rect: CGRect(x: 0, y: 0, width: 20, height: 20), isMatch: true, isHidden: false),
                     ReviewFace(rect: CGRect(x: 60, y: 0, width: 20, height: 20), isMatch: false, isHidden: true)]
        // point inside the second face's drawn rect (x ~ 25 + 70*0.5 = 60)
        let idx = faceIndex(atDisplayPoint: CGPoint(x: 60, y: 5),
                            imageSize: CGSize(width: 100, height: 200),
                            displaySize: CGSize(width: 100, height: 100), faces: faces)
        XCTAssertEqual(idx, 1)
    }

    func test_faceIndex_missReturnsNil() {
        let faces = [ReviewFace(rect: CGRect(x: 0, y: 0, width: 5, height: 5), isMatch: true, isHidden: false)]
        XCTAssertNil(faceIndex(atDisplayPoint: CGPoint(x: 90, y: 90),
                               imageSize: CGSize(width: 100, height: 200),
                               displaySize: CGSize(width: 100, height: 100), faces: faces))
    }

    // MARK: - imagePoint(fromDisplayPoint:) — inverse of faceOverlayRect's mapping

    func test_imagePoint_invertsLetterboxedFit() {
        // 100x200 image shown scaledToFit in 100x100 -> scale 0.5, drawn 50x100, x-offset 25, y-offset 0.
        // Display point (25, 0) is the image's top-left corner -> image (0, 0).
        let p = imagePoint(fromDisplayPoint: CGPoint(x: 25, y: 0),
                           imageSize: CGSize(width: 100, height: 200),
                           displaySize: CGSize(width: 100, height: 100))
        XCTAssertEqual(p.x, 0, accuracy: 0.001)
        XCTAssertEqual(p.y, 0, accuracy: 0.001)
    }

    func test_imagePoint_centreMapsToImageCentre() {
        let p = imagePoint(fromDisplayPoint: CGPoint(x: 50, y: 50),
                           imageSize: CGSize(width: 100, height: 200),
                           displaySize: CGSize(width: 100, height: 100))
        XCTAssertEqual(p.x, 50, accuracy: 0.001)   // (50-25)/0.5
        XCTAssertEqual(p.y, 100, accuracy: 0.001)  // (50-0)/0.5
    }

    func test_imagePoint_isInverseOfOverlayRectOrigin() {
        // Round-trip: a face rect's display origin maps back to the face rect's image origin.
        let faceRect = CGRect(x: 12, y: 34, width: 10, height: 10)
        let imageSize = CGSize(width: 100, height: 200)
        let displaySize = CGSize(width: 100, height: 100)
        let drawn = faceOverlayRect(faceRect: faceRect, imageSize: imageSize, in: displaySize)
        let back = imagePoint(fromDisplayPoint: CGPoint(x: drawn.minX, y: drawn.minY),
                              imageSize: imageSize, displaySize: displaySize)
        XCTAssertEqual(back.x, faceRect.minX, accuracy: 0.001)
        XCTAssertEqual(back.y, faceRect.minY, accuracy: 0.001)
    }

    func test_imageRect_roundTripsThroughOverlayRect() {
        // faceOverlayRect (image->display) then imageRect (display->image) returns the original rect.
        let faceRect = CGRect(x: 12, y: 34, width: 18, height: 22)
        let imageSize = CGSize(width: 100, height: 200)
        let displaySize = CGSize(width: 100, height: 100)
        let drawn = faceOverlayRect(faceRect: faceRect, imageSize: imageSize, in: displaySize)
        let back = imageRect(fromDisplayRect: drawn, imageSize: imageSize, displaySize: displaySize)
        XCTAssertEqual(back.minX, faceRect.minX, accuracy: 0.001)
        XCTAssertEqual(back.minY, faceRect.minY, accuracy: 0.001)
        XCTAssertEqual(back.width, faceRect.width, accuracy: 0.001)
        XCTAssertEqual(back.height, faceRect.height, accuracy: 0.001)
    }
}
