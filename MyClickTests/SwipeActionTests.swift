// MyClickTests/SwipeActionTests.swift
import XCTest
import CoreGraphics
@testable import MyClick

final class SwipeActionTests: XCTestCase {
    let t: CGFloat = 80
    func test_left_isSave()     { XCTAssertEqual(swipeAction(translation: CGSize(width: -90, height: 5), threshold: t), .save) }
    func test_right_isUndo()    { XCTAssertEqual(swipeAction(translation: CGSize(width: 90, height: -5), threshold: t), .undo) }
    func test_up_isSkip()       { XCTAssertEqual(swipeAction(translation: CGSize(width: 5, height: -90), threshold: t), .skip) }
    func test_down_isDiscard()  { XCTAssertEqual(swipeAction(translation: CGSize(width: -5, height: 90), threshold: t), .discard) }
    func test_belowThreshold_isNone() { XCTAssertEqual(swipeAction(translation: CGSize(width: -40, height: 10), threshold: t), .none) }
    func test_diagonalDominantAxisWins() {
        // horizontal magnitude wins the tie-break toward save/undo
        XCTAssertEqual(swipeAction(translation: CGSize(width: -100, height: 90), threshold: t), .save)
    }

    // MARK: discard pixelation mapping (CHANGE 3)
    func test_pixelate_zeroDrag_isZero() {
        XCTAssertEqual(discardPixelateAmount(dragHeight: 0, threshold: t), 0, accuracy: 0.0001)
    }
    func test_pixelate_negativeDrag_isZero() {
        // upward drag (skip direction) never pixelates the discard preview
        XCTAssertEqual(discardPixelateAmount(dragHeight: -50, threshold: t), 0, accuracy: 0.0001)
    }
    func test_pixelate_atThreshold_isPartial() {
        // at exactly the threshold the card is partway pixelated (1 / 1.3)
        XCTAssertEqual(discardPixelateAmount(dragHeight: t, threshold: t), 1 / 1.3, accuracy: 0.0001)
    }
    func test_pixelate_at1Point3xThreshold_isOne() {
        XCTAssertEqual(discardPixelateAmount(dragHeight: t * 1.3, threshold: t), 1, accuracy: 0.0001)
    }
    func test_pixelate_aboveClamps_toOne() {
        XCTAssertEqual(discardPixelateAmount(dragHeight: t * 5, threshold: t), 1, accuracy: 0.0001)
    }
    func test_pixelate_zeroThreshold_isZero() {
        XCTAssertEqual(discardPixelateAmount(dragHeight: 100, threshold: 0), 0, accuracy: 0.0001)
    }
}
