// MyClickTests/SwipeActionTests.swift
import XCTest
import CoreGraphics
@testable import MyClick

final class SwipeActionTests: XCTestCase {
    let t: CGFloat = 80
    func test_left_isSave()     { XCTAssertEqual(swipeAction(translation: CGSize(width: -90, height: 5), threshold: t), .save) }
    func test_right_isUndo()    { XCTAssertEqual(swipeAction(translation: CGSize(width: 90, height: -5), threshold: t), .undo) }
    func test_up_isDiscard()    { XCTAssertEqual(swipeAction(translation: CGSize(width: 5, height: -90), threshold: t), .discard) }
    func test_down_isSkip()     { XCTAssertEqual(swipeAction(translation: CGSize(width: -5, height: 90), threshold: t), .skip) }
    func test_belowThreshold_isNone() { XCTAssertEqual(swipeAction(translation: CGSize(width: -40, height: 10), threshold: t), .none) }
    func test_diagonalDominantAxisWins() {
        // horizontal magnitude wins the tie-break toward save/undo
        XCTAssertEqual(swipeAction(translation: CGSize(width: -100, height: 90), threshold: t), .save)
    }
}
