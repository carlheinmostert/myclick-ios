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
}
