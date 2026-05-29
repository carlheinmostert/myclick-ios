import XCTest
import CoreGraphics
import RecognitionKit
@testable import MyClick

private final class FakeSaver: PhotoSaving {
    var saved: [CGImage] = []
    func save(_ image: CGImage) async throws { saved.append(image) }
}

private struct NoFacePipeline: RecognitionPipeline {
    func detectFaces(in image: CGImage) -> [FaceBox] { [] }
    func embed(face: CGImage) throws -> Embedding { Embedding(values: Array(repeating: 0, count: 512)) }
    func match(_ e: Embedding, against roster: [EnrolledPerson]) -> MatchResult {
        MatchResult(person: nil, similarity: 0, isMatch: false)
    }
}

private struct NilObscurer: ImageObscuring {
    func obscure(_ image: CGImage, blurring boxes: [CGRect]) -> CGImage? { nil }
}

final class CaptureServiceTests: XCTestCase {
    private func solid() -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: 50, height: 50, bitsPerComponent: 8,
                            bytesPerRow: 200, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
        return ctx.makeImage()!
    }

    func test_savesExactlyOneObscuredAsset() async throws {
        let saver = FakeSaver()
        let proc = CaptureProcessor(detector: TiledFaceDetector(), pipeline: NoFacePipeline(), obscurer: FaceObscurer())
        let service = CaptureService(processor: proc, saver: saver)
        try await service.capture(original: solid(), roster: [])
        XCTAssertEqual(saver.saved.count, 1)
    }

    func test_throwsAndSavesNothing_whenProcessingFails() async {
        let saver = FakeSaver()
        let proc = CaptureProcessor(detector: TiledFaceDetector(), pipeline: NoFacePipeline(), obscurer: NilObscurer())
        let service = CaptureService(processor: proc, saver: saver)
        do {
            try await service.capture(original: solid(), roster: [])
            XCTFail("expected fail-closed throw")
        } catch {
            XCTAssertEqual(saver.saved.count, 0)
        }
    }
}
