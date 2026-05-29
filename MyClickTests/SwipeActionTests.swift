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

    // MARK: save drag-driven fold mapping (CHANGE 1)
    func test_saveFold_rightDrag_isZero() {
        // rightward drag (undo direction) never folds the save card
        XCTAssertEqual(saveDragFold(dragWidth: 90, threshold: t), 0, accuracy: 0.0001)
    }
    func test_saveFold_zeroDrag_isZero() {
        XCTAssertEqual(saveDragFold(dragWidth: 0, threshold: t), 0, accuracy: 0.0001)
    }
    func test_saveFold_atThreshold_isPartial() {
        // at exactly the (left) threshold the card is partway folded (1 / 1.3)
        XCTAssertEqual(saveDragFold(dragWidth: -t, threshold: t), 1 / 1.3, accuracy: 0.0001)
    }
    func test_saveFold_at1Point3xThreshold_isOne() {
        XCTAssertEqual(saveDragFold(dragWidth: -t * 1.3, threshold: t), 1, accuracy: 0.0001)
    }
    func test_saveFold_aboveClamps_toOne() {
        XCTAssertEqual(saveDragFold(dragWidth: -t * 5, threshold: t), 1, accuracy: 0.0001)
    }
    func test_saveFold_zeroThreshold_isZero() {
        XCTAssertEqual(saveDragFold(dragWidth: -100, threshold: 0), 0, accuracy: 0.0001)
    }

    // MARK: discard drag-down block-size ramp (CHANGE 2)
    // stop == 2 mirrors the [w/48, w/34, w/24, w/13, w/7] set: the drag ramps across levels 0..2.
    func test_dragLevel_start_isFinest() {
        let r = discardDragLevel(progress: 0, stop: 2)
        XCTAssertEqual(r.lower, 0)
        XCTAssertEqual(r.blend, 0, accuracy: 0.0001)
    }
    func test_dragLevel_end_landsOnStandard() {
        // At progress 1 it sits exactly on the standard level (index stop): lower == stop-1, blend == 1.
        let r = discardDragLevel(progress: 1, stop: 2)
        XCTAssertEqual(r.lower, 1)
        XCTAssertEqual(r.blend, 1, accuracy: 0.0001)
    }
    func test_dragLevel_quarter_isFirstWindowPartial() {
        // 0.25 * 2 = 0.5 -> lower 0, half-blended toward level 1.
        let r = discardDragLevel(progress: 0.25, stop: 2)
        XCTAssertEqual(r.lower, 0)
        XCTAssertEqual(r.blend, 0.5, accuracy: 0.0001)
    }
    func test_dragLevel_midpoint_crossesIntoSecondWindow() {
        // 0.5 * 2 = 1.0 -> lower 1, blend 0 (exactly on level 1, the mid fine level).
        let r = discardDragLevel(progress: 0.5, stop: 2)
        XCTAssertEqual(r.lower, 1)
        XCTAssertEqual(r.blend, 0, accuracy: 0.0001)
    }
    func test_dragLevel_threeQuarters_isSecondWindowPartial() {
        // 0.75 * 2 = 1.5 -> lower 1, half-blended toward standard (level 2).
        let r = discardDragLevel(progress: 0.75, stop: 2)
        XCTAssertEqual(r.lower, 1)
        XCTAssertEqual(r.blend, 0.5, accuracy: 0.0001)
    }
    func test_dragLevel_clampsAboveOne() {
        let r = discardDragLevel(progress: 3, stop: 2)
        XCTAssertEqual(r.lower, 1)
        XCTAssertEqual(r.blend, 1, accuracy: 0.0001)
    }
    func test_dragLevel_clampsBelowZero() {
        let r = discardDragLevel(progress: -2, stop: 2)
        XCTAssertEqual(r.lower, 0)
        XCTAssertEqual(r.blend, 0, accuracy: 0.0001)
    }
    func test_dragLevel_zeroStop_isFinest() {
        // Degenerate: no ramp window -> always the finest level.
        let r = discardDragLevel(progress: 0.7, stop: 0)
        XCTAssertEqual(r.lower, 0)
        XCTAssertEqual(r.blend, 0, accuracy: 0.0001)
    }
}
