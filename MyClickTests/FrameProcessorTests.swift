import XCTest
import CoreGraphics
import RecognitionKit
@testable import MyClick

/// Fake pipeline: embeds each face crop as a ONE-HOT unit vector keyed by the crop's pixel
/// width. One-hot vectors are already L2-normalised, so they survive Embedding's internal
/// normalisation (unlike encoding an id in a single magnitude, which normalisation erases).
/// The "enrolled" person is the face whose width == knownWidth.
private struct WidthKeyedPipeline: RecognitionPipeline {
    let faces: [FaceBox]
    let knownWidth: Int
    func detectFaces(in image: CGImage) -> [FaceBox] { faces }
    func embed(face: CGImage) throws -> Embedding {
        var v = [Float](repeating: 0, count: 512)
        v[face.width % 512] = 1
        return Embedding(values: v)
    }
    func match(_ e: Embedding, against roster: [EnrolledPerson]) -> MatchResult {
        let matched = e.values[knownWidth % 512] == 1
        return MatchResult(person: nil, similarity: matched ? 1 : 0, isMatch: matched)
    }
}

private struct ThrowingEmbedPipeline: RecognitionPipeline {
    let faces: [FaceBox]
    struct E: Error {}
    func detectFaces(in image: CGImage) -> [FaceBox] { faces }
    func embed(face: CGImage) throws -> Embedding { throw E() }
    func match(_ e: Embedding, against roster: [EnrolledPerson]) -> MatchResult {
        MatchResult(person: nil, similarity: 0, isMatch: false)
    }
}

/// Test double recording which boxes it was asked to blur.
struct SpyObscurer: ImageObscuring {
    let onBlur: ([CGRect]) -> Void
    func obscure(_ image: CGImage, blurring boxes: [CGRect]) -> CGImage? {
        onBlur(boxes); return image
    }
}

final class FrameProcessorTests: XCTestCase {
    private func solid(_ w: Int, _ h: Int) -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: w * 4, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    func test_blursStrangersKeepsMatched() {
        let img = solid(200, 200)
        // One face crop of width 40 (stranger), one of width 60 (the enrolled person).
        let faces = [FaceBox(rect: CGRect(x: 0, y: 0, width: 40, height: 40)),
                     FaceBox(rect: CGRect(x: 100, y: 100, width: 60, height: 60))]
        let pipeline = WidthKeyedPipeline(faces: faces, knownWidth: 60)
        var blurred: [CGRect] = []
        let proc = FrameProcessor(pipeline: pipeline, obscurer: SpyObscurer { blurred = $0 })
        _ = proc.process(img, roster: [])
        XCTAssertEqual(blurred, [CGRect(x: 0, y: 0, width: 40, height: 40)]) // only the stranger
    }

    func test_failClosed_blursFaceWhenEmbedThrows() {
        let img = solid(200, 200)
        let faces = [FaceBox(rect: CGRect(x: 10, y: 10, width: 30, height: 30))]
        var blurred: [CGRect] = []
        let proc = FrameProcessor(pipeline: ThrowingEmbedPipeline(faces: faces),
                                  obscurer: SpyObscurer { blurred = $0 })
        _ = proc.process(img, roster: [])
        XCTAssertEqual(blurred, [CGRect(x: 10, y: 10, width: 30, height: 30)])
    }
}
