import XCTest
import CoreGraphics
@testable import RecognitionKit

final class BoxMergingTests: XCTestCase {
    func test_iou_ofIdenticalRects_isOne() {
        let r = CGRect(x: 0, y: 0, width: 10, height: 10)
        XCTAssertEqual(BoxMerging.iou(r, r), 1.0, accuracy: 1e-9)
    }
    func test_iou_ofDisjointRects_isZero() {
        XCTAssertEqual(BoxMerging.iou(CGRect(x: 0, y: 0, width: 10, height: 10),
                                      CGRect(x: 100, y: 100, width: 10, height: 10)), 0)
    }
    func test_nms_collapsesOverlappingToTheLarger() {
        let big = FaceBox(rect: CGRect(x: 0, y: 0, width: 20, height: 20))
        let small = FaceBox(rect: CGRect(x: 1, y: 1, width: 18, height: 18))   // heavily overlaps big
        let result = BoxMerging.nonMaxSuppress([small, big], iouThreshold: 0.4)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.rect, big.rect)
    }
    func test_nms_keepsDisjointBoxes() {
        let a = FaceBox(rect: CGRect(x: 0, y: 0, width: 10, height: 10))
        let b = FaceBox(rect: CGRect(x: 100, y: 100, width: 10, height: 10))
        XCTAssertEqual(BoxMerging.nonMaxSuppress([a, b]).count, 2)
    }
}
