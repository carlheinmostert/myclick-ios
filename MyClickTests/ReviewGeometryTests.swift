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
}
