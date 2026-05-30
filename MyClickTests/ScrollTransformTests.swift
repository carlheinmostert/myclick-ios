// MyClickTests/ScrollTransformTests.swift
import XCTest
import CoreGraphics
@testable import MyClick

/// The pure image<->card coordinate mapping the UIScrollView-backed review surface publishes (build
/// 42). The scroll view hands SwiftUI an `imageFrameInCard` (the drawn image's rect in card space) and
/// the image's pixel size; the overlay maps image-px markers into card space through `cardRect`, and a
/// tap on the overlay back to image-px through `imagePoint` / `imageRect`. These mirror the gesture
/// pipeline (place a marker, reverse-detect a tap, write back a dragged ellipse) without a running view.
final class ScrollTransformTests: XCTestCase {

    // MARK: aspectFitRect — the fit (zoom == 1) drawn-image rect the scroll reproduces

    func test_aspectFitRect_portraitInSquare_letterboxesHorizontally() {
        // 100x200 image in a 100x100 card -> scale 0.5, drawn 50x100, centred -> x-offset 25, y 0.
        let r = aspectFitRect(imageSize: CGSize(width: 100, height: 200), in: CGSize(width: 100, height: 100))
        XCTAssertEqual(r.minX, 25, accuracy: 0.001)
        XCTAssertEqual(r.minY, 0, accuracy: 0.001)
        XCTAssertEqual(r.width, 50, accuracy: 0.001)
        XCTAssertEqual(r.height, 100, accuracy: 0.001)
    }

    func test_aspectFitRect_wideInSquare_pillarboxesVertically() {
        // 200x100 image in 100x100 -> scale 0.5, drawn 100x50, centred -> y-offset 25.
        let r = aspectFitRect(imageSize: CGSize(width: 200, height: 100), in: CGSize(width: 100, height: 100))
        XCTAssertEqual(r.minX, 0, accuracy: 0.001)
        XCTAssertEqual(r.minY, 25, accuracy: 0.001)
        XCTAssertEqual(r.width, 100, accuracy: 0.001)
        XCTAssertEqual(r.height, 50, accuracy: 0.001)
    }

    func test_aspectFitRect_degenerateImage_returnsZero() {
        XCTAssertEqual(aspectFitRect(imageSize: .zero, in: CGSize(width: 100, height: 100)), .zero)
    }

    // MARK: cardRect — image-px rect -> card-space rect, at fit and zoomed

    func test_cardRect_atFit_mapsThroughLetterbox() {
        // Fit transform for a 100x200 image in a 100x100 card.
        let t = ScrollTransform.fitted(imageSize: CGSize(width: 100, height: 200),
                                       in: CGSize(width: 100, height: 100))
        // A face rect at image (0,0,20,20) -> drawn scale 0.5 -> card (25 + 0, 0 + 0, 10, 10).
        let r = cardRect(fromImageRect: CGRect(x: 0, y: 0, width: 20, height: 20), transform: t)
        XCTAssertEqual(r.minX, 25, accuracy: 0.001)
        XCTAssertEqual(r.minY, 0, accuracy: 0.001)
        XCTAssertEqual(r.width, 10, accuracy: 0.001)
        XCTAssertEqual(r.height, 10, accuracy: 0.001)
    }

    func test_cardRect_whenZoomed_scalesAndOffsets() {
        // Simulate a 2x zoom: the drawn image frame the scroll publishes is the fit rect scaled by 2
        // and shifted (pan). Fit for 100x200 in 100x100 is (25,0,50,100); at 2x with a pan it could be
        // e.g. (-10, -40, 100, 200). A marker at image (50,100) (the image centre) must land at the
        // centre of that published frame.
        let frame = CGRect(x: -10, y: -40, width: 100, height: 200)
        let t = ScrollTransform(imageFrameInCard: frame, imageSize: CGSize(width: 100, height: 200), zoomScale: 2)
        let r = cardRect(fromImageRect: CGRect(x: 50, y: 100, width: 0, height: 0), transform: t)
        XCTAssertEqual(r.minX, frame.midX, accuracy: 0.001)
        XCTAssertEqual(r.minY, frame.midY, accuracy: 0.001)
    }

    // MARK: imagePoint — card tap -> image-px (inverse of cardRect)

    func test_imagePoint_atFit_invertsLetterbox() {
        let t = ScrollTransform.fitted(imageSize: CGSize(width: 100, height: 200),
                                       in: CGSize(width: 100, height: 100))
        // Card point (25,0) is the drawn image's top-left -> image (0,0).
        let p = imagePoint(fromCardPoint: CGPoint(x: 25, y: 0), transform: t)
        XCTAssertEqual(p.x, 0, accuracy: 0.001)
        XCTAssertEqual(p.y, 0, accuracy: 0.001)
    }

    func test_imagePoint_cardCentreMapsToImageCentre() {
        let t = ScrollTransform.fitted(imageSize: CGSize(width: 100, height: 200),
                                       in: CGSize(width: 100, height: 100))
        let p = imagePoint(fromCardPoint: CGPoint(x: 50, y: 50), transform: t)
        XCTAssertEqual(p.x, 50, accuracy: 0.001)   // (50-25)/0.5
        XCTAssertEqual(p.y, 100, accuracy: 0.001)  // (50-0)/0.5
    }

    func test_imagePoint_whenZoomed_invertsPublishedFrame() {
        // The published frame's centre maps back to the image centre at any zoom/pan.
        let frame = CGRect(x: -10, y: -40, width: 100, height: 200)
        let t = ScrollTransform(imageFrameInCard: frame, imageSize: CGSize(width: 100, height: 200), zoomScale: 2)
        let p = imagePoint(fromCardPoint: CGPoint(x: frame.midX, y: frame.midY), transform: t)
        XCTAssertEqual(p.x, 50, accuracy: 0.001)
        XCTAssertEqual(p.y, 100, accuracy: 0.001)
    }

    // MARK: round-trips — the real gesture pipeline (place marker, write back dragged ellipse)

    func test_cardRect_imageRect_roundTrip_atFit() {
        let t = ScrollTransform.fitted(imageSize: CGSize(width: 100, height: 200),
                                       in: CGSize(width: 100, height: 100))
        let imgRect = CGRect(x: 12, y: 34, width: 18, height: 22)
        let card = cardRect(fromImageRect: imgRect, transform: t)
        let back = imageRect(fromCardRect: card, transform: t)
        XCTAssertEqual(back.minX, imgRect.minX, accuracy: 0.001)
        XCTAssertEqual(back.minY, imgRect.minY, accuracy: 0.001)
        XCTAssertEqual(back.width, imgRect.width, accuracy: 0.001)
        XCTAssertEqual(back.height, imgRect.height, accuracy: 0.001)
    }

    func test_cardRect_imageRect_roundTrip_whenZoomed() {
        let frame = CGRect(x: -33, y: -71, width: 310, height: 620)   // arbitrary zoomed/panned frame
        let t = ScrollTransform(imageFrameInCard: frame, imageSize: CGSize(width: 100, height: 200), zoomScale: 3.1)
        let imgRect = CGRect(x: 12, y: 34, width: 18, height: 22)
        let card = cardRect(fromImageRect: imgRect, transform: t)
        let back = imageRect(fromCardRect: card, transform: t)
        XCTAssertEqual(back.minX, imgRect.minX, accuracy: 0.001)
        XCTAssertEqual(back.minY, imgRect.minY, accuracy: 0.001)
        XCTAssertEqual(back.width, imgRect.width, accuracy: 0.001)
        XCTAssertEqual(back.height, imgRect.height, accuracy: 0.001)
    }

    func test_imagePoint_cardRect_roundTrip_pointInsideMarker() {
        // tap-to-add then re-project: an image point -> card -> image returns the original.
        let frame = CGRect(x: -33, y: -71, width: 310, height: 620)
        let t = ScrollTransform(imageFrameInCard: frame, imageSize: CGSize(width: 100, height: 200), zoomScale: 3.1)
        let imgPoint = CGPoint(x: 73, y: 155)
        let card = cardRect(fromImageRect: CGRect(origin: imgPoint, size: .zero), transform: t)
        let back = imagePoint(fromCardPoint: CGPoint(x: card.minX, y: card.minY), transform: t)
        XCTAssertEqual(back.x, imgPoint.x, accuracy: 0.001)
        XCTAssertEqual(back.y, imgPoint.y, accuracy: 0.001)
    }

    func test_degenerateTransform_returnsZeroNotNaN() {
        let t = ScrollTransform(imageFrameInCard: .zero, imageSize: .zero, zoomScale: 1)
        XCTAssertEqual(cardRect(fromImageRect: CGRect(x: 1, y: 2, width: 3, height: 4), transform: t), .zero)
        XCTAssertEqual(imagePoint(fromCardPoint: CGPoint(x: 5, y: 6), transform: t), .zero)
        XCTAssertEqual(imageRect(fromCardRect: CGRect(x: 1, y: 2, width: 3, height: 4), transform: t), .zero)
    }
}
