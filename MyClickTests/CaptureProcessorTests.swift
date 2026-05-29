// MyClickTests/CaptureProcessorTests.swift
import XCTest
import CoreGraphics
import RecognitionKit
@testable import MyClick

private struct NoFacePipeline: RecognitionPipeline {
    func detectFaces(in image: CGImage) -> [FaceBox] { [] }
    func embed(face: CGImage) throws -> Embedding { Embedding(values: Array(repeating: 0, count: 512)) }
    func match(_ e: Embedding, against roster: [EnrolledPerson]) -> MatchResult {
        MatchResult(person: nil, similarity: 0, isMatch: false)
    }
}

final class CaptureProcessorTests: XCTestCase {
    private func solid() -> CGImage {
        let ctx = CGContext(data: nil, width: 50, height: 50, bitsPerComponent: 8, bytesPerRow: 200,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
        return ctx.makeImage()!
    }

    func test_returnsReviewItem_holdingOriginal() {
        let proc = CaptureProcessor(detector: TiledFaceDetector(), pipeline: NoFacePipeline())
        let img = solid()
        let item = proc.process(img, roster: [])
        XCTAssertNotNil(item)
        XCTAssertEqual(item?.original.width, 50)   // original retained, not pre-obscured
        XCTAssertEqual(item?.faces.count, 0)        // no faces in a solid image
    }

    func test_temporalUnion_offByDefault_ignoresLiveBoxes() {
        // A solid image has no detectable faces. With temporal union OFF (default), a recent live
        // box must NOT inject a face into the review item.
        let proc = CaptureProcessor(detector: TiledFaceDetector(), pipeline: NoFacePipeline())
        let liveBox = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)   // normalised
        let item = proc.process(solid(), roster: [], recentLiveBoxes: [liveBox])
        XCTAssertEqual(item?.faces.count, 0, "temporal union must stay off by default")
    }

    func test_temporalUnion_whenEnabled_unionsLiveBoxIntoReview() {
        // With the flag flipped on, a normalised live box is scaled into still coords and surfaces
        // as a (fail-closed, hidden) review face — proving the scaffold plumbs through correctly.
        let proc = CaptureProcessor(detector: TiledFaceDetector(), pipeline: NoFacePipeline(),
                                    temporalUnionEnabled: true)
        let liveBox = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)   // -> (20,20,10,10) in 50x50
        let item = proc.process(solid(), roster: [], recentLiveBoxes: [liveBox])
        XCTAssertEqual(item?.faces.count, 1, "enabled temporal union should add the live box")
        XCTAssertEqual(item?.faces.first?.isHidden, true, "unmatched -> fail-closed hidden")
    }
}
