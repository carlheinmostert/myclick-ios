// MyClickTests/ReviewQueueTests.swift
import XCTest
import CoreGraphics
@testable import MyClick

private final class FakeSaver: PhotoSaving {
    var saved: [CGImage] = []
    func save(_ image: CGImage) async throws { saved.append(image) }
}
private struct PassThroughObscurer: ImageObscuring {
    func obscure(_ image: CGImage, blurring boxes: [CGRect]) -> CGImage? { image }
}

@MainActor
final class ReviewQueueTests: XCTestCase {
    private func solid() -> CGImage {
        let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return ctx.makeImage()!
    }
    private func item() -> ReviewItem {
        ReviewItem(id: UUID(), original: solid(),
                   faces: [ReviewFace(rect: CGRect(x: 0, y: 0, width: 2, height: 2), isMatch: false, isHidden: true)])
    }

    func test_enqueue_increasesCount() {
        let q = ReviewQueue(obscurer: PassThroughObscurer(), saver: FakeSaver())
        q.enqueue(item()); q.enqueue(item())
        XCTAssertEqual(q.count, 2)
        XCTAssertNotNil(q.current)
    }

    func test_save_writesObscuredAndRemovesFront() async {
        let saver = FakeSaver()
        let q = ReviewQueue(obscurer: PassThroughObscurer(), saver: saver)
        q.enqueue(item())
        await q.save()
        XCTAssertEqual(saver.saved.count, 1)
        XCTAssertEqual(q.count, 0)
    }

    func test_discard_removesWithoutSaving_andUndoRestores() async {
        let saver = FakeSaver()
        let q = ReviewQueue(obscurer: PassThroughObscurer(), saver: saver)
        let it = item(); q.enqueue(it)
        q.discard()
        XCTAssertEqual(q.count, 0)
        XCTAssertEqual(saver.saved.count, 0)
        await q.undo()
        XCTAssertEqual(q.count, 1)
        XCTAssertEqual(q.current?.id, it.id)
    }

    func test_skip_movesToBack() {
        let q = ReviewQueue(obscurer: PassThroughObscurer(), saver: FakeSaver())
        let a = item(); let b = item(); q.enqueue(a); q.enqueue(b)
        q.skip()
        XCTAssertEqual(q.current?.id, b.id)   // a went to the back
        XCTAssertEqual(q.count, 2)
    }

    func test_toggleFace_flipsHiddenOnFront() {
        let q = ReviewQueue(obscurer: PassThroughObscurer(), saver: FakeSaver())
        q.enqueue(item())
        XCTAssertEqual(q.current?.hiddenCount, 1)
        q.toggleFace(0)
        XCTAssertEqual(q.current?.hiddenCount, 0)
    }

    func test_undoAfterSave_isNoop() async {
        let q = ReviewQueue(obscurer: PassThroughObscurer(), saver: FakeSaver())
        q.enqueue(item())
        await q.save()
        await q.undo()
        XCTAssertEqual(q.count, 0)   // save is not undoable in v1
    }
}
