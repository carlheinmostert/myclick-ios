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

    // MARK: - fittedImageBottomY(imageSize:in:) — the live viewport's bottom seam (FIX 1)

    func test_fittedImageBottomY_letterboxedPortraitInSquare() {
        // 100x200 image scaledToFit in 100x100 -> scale 0.5, drawnH 100, fills the box vertically,
        // so the bottom edge is at y = 100 (no vertical letterbox).
        let y = fittedImageBottomY(imageSize: CGSize(width: 100, height: 200),
                                   in: CGSize(width: 100, height: 100))
        XCTAssertEqual(y, 100, accuracy: 0.001)
    }

    func test_fittedImageBottomY_pillarboxedWideImageHasVerticalLetterbox() {
        // 200x100 image scaledToFit in 100x100 -> scale 0.5, drawnH 50, centred -> offY 25,
        // bottom edge at 25 + 50 = 75 (the seam sits ABOVE the container bottom).
        let y = fittedImageBottomY(imageSize: CGSize(width: 200, height: 100),
                                   in: CGSize(width: 100, height: 100))
        XCTAssertEqual(y, 75, accuracy: 0.001)
    }

    func test_fittedImageBottomY_degenerateImageFallsBackToContainerBottom() {
        let y = fittedImageBottomY(imageSize: .zero, in: CGSize(width: 100, height: 240))
        XCTAssertEqual(y, 240, accuracy: 0.001)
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

    // MARK: - fitPoint(fromCardPoint:) — inverse of the zoom/pan card transform
    //
    // The card content has `.scaleEffect(zoom, anchor: .center).offset(pan)` applied as a group.
    // A gesture on the OUTER (transformed) card reports points in the card's outer space; this
    // function inverts that transform back to the fit-scale display space the image mappings expect.

    func test_fitPoint_identityWhenNotZoomed() {
        let display = CGSize(width: 100, height: 100)
        let p = CGPoint(x: 30, y: 70)
        let fit = fitPoint(fromCardPoint: p, zoom: 1, pan: .zero, displaySize: display)
        XCTAssertEqual(fit.x, 30, accuracy: 0.001)
        XCTAssertEqual(fit.y, 70, accuracy: 0.001)
    }

    func test_fitPoint_centreIsFixedPointOfPureZoom() {
        // With zoom only (no pan, anchor .center), the centre maps to itself.
        let display = CGSize(width: 100, height: 200)
        let fit = fitPoint(fromCardPoint: CGPoint(x: 50, y: 100), zoom: 2.5, pan: .zero, displaySize: display)
        XCTAssertEqual(fit.x, 50, accuracy: 0.001)
        XCTAssertEqual(fit.y, 100, accuracy: 0.001)
    }

    func test_fitPoint_invertsKnownZoomAndPan() {
        // display 100x100, centre (50,50). zoom 2, pan (10, -6).
        // Forward: card = centre + zoom*(fit - centre) + pan.
        // Take fit = (40, 60): card = 50 + 2*(40-50) + 10 = 40 ; 50 + 2*(60-50) - 6 = 64.
        let display = CGSize(width: 100, height: 100)
        let fit = fitPoint(fromCardPoint: CGPoint(x: 40, y: 64), zoom: 2, pan: CGSize(width: 10, height: -6), displaySize: display)
        XCTAssertEqual(fit.x, 40, accuracy: 0.001)
        XCTAssertEqual(fit.y, 60, accuracy: 0.001)
    }

    func test_fitPoint_roundTripsThroughForwardTransform() {
        // fit -> card (forward) -> fit (inverse) returns the original.
        let display = CGSize(width: 120, height: 240)
        let zoom: CGFloat = 3.1
        let pan = CGSize(width: -18, height: 27)
        let fitIn = CGPoint(x: 33, y: 190)
        let centre = CGPoint(x: display.width / 2, y: display.height / 2)
        let card = CGPoint(x: centre.x + zoom * (fitIn.x - centre.x) + pan.width,
                           y: centre.y + zoom * (fitIn.y - centre.y) + pan.height)
        let back = fitPoint(fromCardPoint: card, zoom: zoom, pan: pan, displaySize: display)
        XCTAssertEqual(back.x, fitIn.x, accuracy: 0.001)
        XCTAssertEqual(back.y, fitIn.y, accuracy: 0.001)
    }

    // MARK: - manualHandleCenters(rect:outset:) — off-circle handle placement (build 35)

    func test_manualHandleCenters_placedOffTheRectPerimeter() {
        // 100x60 rect at origin (40,40); outset 22 (e.g. 32/2 + 8 -> handle near edge clears the edge).
        let rect = CGRect(x: 40, y: 40, width: 100, height: 60)
        let outset: CGFloat = 22
        let c = manualHandleCenters(rect: rect, outset: outset)
        // Move: top-centre, lifted `outset` above the top edge.
        XCTAssertEqual(c.move.x, rect.midX, accuracy: 0.001)
        XCTAssertEqual(c.move.y, rect.minY - outset, accuracy: 0.001)
        // Delete: top-trailing corner, pushed out by `outset` on both axes.
        XCTAssertEqual(c.delete.x, rect.maxX + outset, accuracy: 0.001)
        XCTAssertEqual(c.delete.y, rect.minY - outset, accuracy: 0.001)
        // Resize: bottom-trailing corner, pushed out by `outset` on both axes.
        XCTAssertEqual(c.resize.x, rect.maxX + outset, accuracy: 0.001)
        XCTAssertEqual(c.resize.y, rect.maxY + outset, accuracy: 0.001)
    }

    func test_manualHandleCenters_noneOverlapTheEllipse() {
        // With a positive outset, every handle centre sits OUTSIDE the rect (so the handle never covers
        // the dashed circle). Move is above the top edge; delete/resize are past the trailing edge.
        let rect = CGRect(x: 0, y: 0, width: 80, height: 80)
        let c = manualHandleCenters(rect: rect, outset: 16)
        XCTAssertFalse(rect.contains(c.move), "move handle must sit off the ellipse")
        XCTAssertFalse(rect.contains(c.resize), "resize handle must sit off the ellipse")
        XCTAssertFalse(rect.contains(c.delete), "delete handle must sit off the ellipse")
        // Move (top) and resize (bottom) are on opposite vertical sides so the two drag targets never
        // coincide.
        XCTAssertLessThan(c.move.y, c.resize.y, "move sits above, resize below — drag targets distinct")
    }

    func test_fitPoint_thenImagePoint_composesToImageCoords() {
        // The real pipeline: card-space tap -> fit-space -> image coords, while zoomed.
        // 100x200 image scaledToFit in 100x100 -> scale 0.5, x-offset 25.
        // Choose a fit point at the image centre (50,50) which maps to image (50,100).
        let imageSize = CGSize(width: 100, height: 200)
        let display = CGSize(width: 100, height: 100)
        let zoom: CGFloat = 2
        let pan = CGSize(width: 8, height: -4)
        let centre = CGPoint(x: display.width / 2, y: display.height / 2)
        let fitTarget = CGPoint(x: 50, y: 50)
        let card = CGPoint(x: centre.x + zoom * (fitTarget.x - centre.x) + pan.width,
                           y: centre.y + zoom * (fitTarget.y - centre.y) + pan.height)
        let fit = fitPoint(fromCardPoint: card, zoom: zoom, pan: pan, displaySize: display)
        let img = imagePoint(fromDisplayPoint: fit, imageSize: imageSize, displaySize: display)
        XCTAssertEqual(img.x, 50, accuracy: 0.001)
        XCTAssertEqual(img.y, 100, accuracy: 0.001)
    }

    // MARK: - clampPan(_:zoom:contentSize:viewportSize:) — tether the zoomed photo (FIX 2, build 38)

    func test_clampPan_atFit_clampsToZero() {
        // zoom == 1: scaled content == viewport on each axis, half-range 0 -> any pan pins to .zero.
        let size = CGSize(width: 300, height: 400)
        let clamped = clampPan(CGSize(width: 50, height: -70), zoom: 1,
                               contentSize: size, viewportSize: size)
        XCTAssertEqual(clamped.width, 0, accuracy: 0.0001)
        XCTAssertEqual(clamped.height, 0, accuracy: 0.0001)
    }

    func test_clampPan_beyondHalfRange_clampsToIt() {
        // zoom 2 on a 300x400 card: content 600x800, half-range (600-300)/2 = 150 and (800-400)/2 = 200.
        let size = CGSize(width: 300, height: 400)
        let clamped = clampPan(CGSize(width: 9999, height: -9999), zoom: 2,
                               contentSize: size, viewportSize: size)
        XCTAssertEqual(clamped.width, 150, accuracy: 0.0001)    // clamped to +halfX
        XCTAssertEqual(clamped.height, -200, accuracy: 0.0001)  // clamped to -halfY
    }

    func test_clampPan_withinRange_passesThrough() {
        // A pan inside the half-range on both axes is returned unchanged.
        let size = CGSize(width: 300, height: 400)
        let pan = CGSize(width: 80, height: -120)   // |80| < 150, |120| < 200
        let clamped = clampPan(pan, zoom: 2, contentSize: size, viewportSize: size)
        XCTAssertEqual(clamped.width, 80, accuracy: 0.0001)
        XCTAssertEqual(clamped.height, -120, accuracy: 0.0001)
    }

    func test_clampPan_contentSmallerThanViewport_pinsAxis() {
        // A letterboxed photo whose scaled content is narrower than the viewport on x -> x pins to 0,
        // while y (taller than the viewport) still allows panning within its half-range.
        let content = CGSize(width: 100, height: 400)
        let viewport = CGSize(width: 300, height: 300)
        // x: 1.5*100 = 150 < 300 -> halfX 0; y: 1.5*400 = 600 > 300 -> halfY (600-300)/2 = 150.
        let clamped = clampPan(CGSize(width: 40, height: 9999), zoom: 1.5,
                               contentSize: content, viewportSize: viewport)
        XCTAssertEqual(clamped.width, 0, accuracy: 0.0001)
        XCTAssertEqual(clamped.height, 150, accuracy: 0.0001)
    }
}
