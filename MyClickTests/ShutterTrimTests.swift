import XCTest
import SwiftUI
@testable import MyClick

/// Geometry contract for the coral shutter trim (FIX 1). The trim must be ONE continuous contour
/// that rides on the shutter's TOP: flat lines in from both screen edges meeting an arc that bulges
/// UP over the button, with no gap at the joins and NO part of the path crossing the button's
/// equator (`center.y`).
final class ShutterTrimTests: XCTestCase {
    private let center = CGPoint(x: 200, y: 600)
    private let radius: CGFloat = 36
    private let gap: CGFloat = 6
    private let capHalfAngle: CGFloat = 62
    private let rect = CGRect(x: 0, y: 0, width: 400, height: 800)

    private func makePath() -> Path {
        ShutterTrim(center: center, radius: radius, gap: gap, capHalfAngle: capHalfAngle).path(in: rect)
    }

    /// The whole contour stays ABOVE the button's equator: its lowest point (largest y) is the flat
    /// line height, which is strictly above `center.y`. Nothing reaches or crosses the button centre.
    func test_pathNeverCrossesButtonEquator() {
        let ringR = radius + gap
        let flatY = center.y - ringR * cos(capHalfAngle * .pi / 180)
        let bounds = makePath().boundingRect
        // Lowest point of the path is the flat line; it must be above the equator.
        XCTAssertLessThan(flatY, center.y, "flatY must sit above the button centre")
        XCTAssertLessThanOrEqual(bounds.maxY, flatY + 0.5, "no path point may descend below the flat line")
        XCTAssertLessThan(bounds.maxY, center.y, "the contour must never reach the button equator")
    }

    /// The arc bulges UP: the path's topmost point (smallest y) is at the ring's apex,
    /// center.y - ringR, well above the flat line — proving the sweep goes over the top, not under.
    func test_arcBulgesUp() {
        let ringR = radius + gap
        let apexY = center.y - ringR
        let flatY = center.y - ringR * cos(capHalfAngle * .pi / 180)
        let bounds = makePath().boundingRect
        XCTAssertEqual(bounds.minY, apexY, accuracy: 0.75, "arc top should reach the ring apex above the flats")
        XCTAssertLessThan(bounds.minY, flatY, "the arc must rise above the flat lines (bulge up)")
    }

    /// The contour spans the full screen width: it runs from the left edge to the right edge.
    func test_pathSpansScreenWidth() {
        let bounds = makePath().boundingRect
        XCTAssertEqual(bounds.minX, rect.minX, accuracy: 0.5)
        XCTAssertEqual(bounds.maxX, rect.maxX, accuracy: 0.5)
    }

    /// Single continuous contour: the flat-line endpoints coincide with the arc endpoints (no gap),
    /// so the path is one unbroken subpath. We verify by walking the elements and confirming the only
    /// `move` is the very first one (every subsequent element continues the same subpath).
    func test_singleContinuousSubpath() {
        var moveCount = 0
        makePath().forEach { element in
            if case .move = element { moveCount += 1 }
        }
        XCTAssertEqual(moveCount, 1, "the trim must be one continuous path with a single move(to:)")
    }
}
