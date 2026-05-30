import XCTest
import CoreGraphics
@testable import MyClick

/// Pure-filter tests for the live recognised-face temporal stabilizer. No time/Date — each test
/// drives `step` frame by frame and asserts on the returned state.
final class FaceStabilizerTests: XCTestCase {
    private let s = FaceStabilizer()
    private let alpha: CGFloat = 0.3
    private let maxMisses = 2

    private func face(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 40, _ h: CGFloat = 40,
                      name: String = "Ada") -> RecognisedFace {
        RecognisedFace(rect: CGRect(x: x, y: y, width: w, height: h), name: name)
    }

    private func run(_ frames: [[RecognisedFace]], from start: [StabilizedFace] = []) -> [StabilizedFace] {
        var state = start
        for f in frames { state = s.step(previous: state, detections: f, alpha: alpha, maxMisses: maxMisses) }
        return state
    }

    // MARK: new appearance

    func test_newDetection_snapsInAtDetectionRect() {
        let out = s.step(previous: [], detections: [face(100, 100)], alpha: alpha, maxMisses: maxMisses)
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].rect, CGRect(x: 100, y: 100, width: 40, height: 40)) // no first-frame lag
        XCTAssertEqual(out[0].name, "Ada")
        XCTAssertEqual(out[0].misses, 0)
    }

    func test_newName_appearsImmediately() {
        var state = run([[face(0, 0, name: "Ada")]])
        state = s.step(previous: state,
                       detections: [face(0, 0, name: "Ada"), face(200, 200, name: "Grace")],
                       alpha: alpha, maxMisses: maxMisses)
        let grace = state.first { $0.name == "Grace" }
        XCTAssertNotNil(grace)
        XCTAssertEqual(grace?.rect, CGRect(x: 200, y: 200, width: 40, height: 40)) // snapped in, no lag
    }

    // MARK: steady convergence

    func test_steadyDetection_convergesAndStaysPut() {
        // The same rect every frame. First frame snaps; subsequent frames are already there, so the
        // box stays exactly put (no buzz).
        let out = run(Array(repeating: [face(100, 100)], count: 10))
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].rect, CGRect(x: 100, y: 100, width: 40, height: 40))
        XCTAssertEqual(out[0].misses, 0)
    }

    // MARK: easing (doesn't snap)

    func test_movingDetection_easesTowardItDoesNotSnap() {
        // Snap in at x=0, then a single jump to x=100. After one EMA step the box should be PARTWAY
        // there (alpha*100 = 30), not snapped to 100 and not still at 0.
        var state = s.step(previous: [], detections: [face(0, 0)], alpha: alpha, maxMisses: maxMisses)
        state = s.step(previous: state, detections: [face(100, 0)], alpha: alpha, maxMisses: maxMisses)
        XCTAssertEqual(state[0].rect.origin.x, 30, accuracy: 0.0001) // 0 + 0.3*(100-0)
        XCTAssertGreaterThan(state[0].rect.origin.x, 0)
        XCTAssertLessThan(state[0].rect.origin.x, 100)
    }

    func test_repeatedMovement_convergesMonotonically() {
        // Detection held at x=100 over many frames: the box marches toward it from 0, never overshoots.
        var state = s.step(previous: [], detections: [face(0, 0)], alpha: alpha, maxMisses: maxMisses)
        var last = state[0].rect.origin.x
        for _ in 0..<20 {
            state = s.step(previous: state, detections: [face(100, 0)], alpha: alpha, maxMisses: maxMisses)
            let x = state[0].rect.origin.x
            XCTAssertGreaterThanOrEqual(x, last) // monotonic toward target
            XCTAssertLessThanOrEqual(x, 100)     // never overshoots
            last = x
        }
        XCTAssertEqual(last, 100, accuracy: 0.5) // effectively arrived
    }

    // MARK: flicker tolerance

    func test_vanishedDetection_persistsForMaxMissesThenDrops() {
        var state = run([[face(50, 50)]])               // present (misses 0)
        XCTAssertEqual(state.count, 1)
        state = s.step(previous: state, detections: [], alpha: alpha, maxMisses: maxMisses)
        XCTAssertEqual(state.count, 1); XCTAssertEqual(state[0].misses, 1) // kept, aging
        state = s.step(previous: state, detections: [], alpha: alpha, maxMisses: maxMisses)
        XCTAssertEqual(state.count, 1); XCTAssertEqual(state[0].misses, 2) // still kept (== maxMisses)
        state = s.step(previous: state, detections: [], alpha: alpha, maxMisses: maxMisses)
        XCTAssertEqual(state.count, 0)                  // misses > maxMisses -> dropped
    }

    func test_reMatch_resetsMisses() {
        var state = run([[face(50, 50)]])
        state = s.step(previous: state, detections: [], alpha: alpha, maxMisses: maxMisses)
        XCTAssertEqual(state[0].misses, 1)
        state = s.step(previous: state, detections: [face(50, 50)], alpha: alpha, maxMisses: maxMisses)
        XCTAssertEqual(state.count, 1)
        XCTAssertEqual(state[0].misses, 0) // re-detection clears the miss count
    }

    func test_keptFace_holdsItsRectWhileMissing() {
        // While a face is missing it stays frozen at its last smoothed rect (no drift).
        var state = run([[face(70, 80)]])
        let held = state[0].rect
        state = s.step(previous: state, detections: [], alpha: alpha, maxMisses: maxMisses)
        XCTAssertEqual(state[0].rect, held)
    }

    // MARK: identity stability

    func test_twoFaces_doNotSwapIdentities() {
        // Two named faces; next frame each moves slightly TOWARD the other but names are stable.
        // Each detection must follow its OWN name, not the nearer box.
        var state = s.step(previous: [],
                           detections: [face(0, 0, name: "Ada"), face(300, 0, name: "Grace")],
                           alpha: alpha, maxMisses: maxMisses)
        state = s.step(previous: state,
                       detections: [face(40, 0, name: "Ada"), face(260, 0, name: "Grace")],
                       alpha: alpha, maxMisses: maxMisses)
        let ada = state.first { $0.name == "Ada" }
        let grace = state.first { $0.name == "Grace" }
        XCTAssertNotNil(ada); XCTAssertNotNil(grace)
        // Ada eased from x=0 toward 40 -> 12; Grace eased from 300 toward 260 -> 288. They stayed on
        // their own tracks (Ada near the left, Grace near the right) — no swap.
        XCTAssertEqual(ada!.rect.origin.x, 12, accuracy: 0.0001)
        XCTAssertEqual(grace!.rect.origin.x, 288, accuracy: 0.0001)
        XCTAssertLessThan(ada!.rect.origin.x, grace!.rect.origin.x)
    }

    func test_sameName_tieBrokenByNearestCentre() {
        // Two unnamed (same empty name) faces; matching falls to nearest centre so each detection
        // tracks the box it's closest to, not an arbitrary one.
        var state = s.step(previous: [],
                           detections: [face(0, 0, name: ""), face(300, 0, name: "")],
                           alpha: alpha, maxMisses: maxMisses)
        // Next frame: the left box moved to x=20, the right to x=280. Nearest-centre keeps them apart.
        state = s.step(previous: state,
                       detections: [face(20, 0, name: ""), face(280, 0, name: "")],
                       alpha: alpha, maxMisses: maxMisses)
        let xs = state.map(\.rect.origin.x).sorted()
        XCTAssertEqual(xs.count, 2)
        XCTAssertEqual(xs[0], 6, accuracy: 0.0001)    // 0 + 0.3*(20-0)
        XCTAssertEqual(xs[1], 294, accuracy: 0.0001)  // 300 + 0.3*(280-300)
    }

    // MARK: rect components

    func test_allFourComponentsEase() {
        var state = s.step(previous: [], detections: [face(0, 0, 40, 40)], alpha: alpha, maxMisses: maxMisses)
        state = s.step(previous: state, detections: [face(100, 200, 80, 120)], alpha: alpha, maxMisses: maxMisses)
        let r = state[0].rect
        XCTAssertEqual(r.origin.x, 30, accuracy: 0.0001)   // 0 + .3*100
        XCTAssertEqual(r.origin.y, 60, accuracy: 0.0001)   // 0 + .3*200
        XCTAssertEqual(r.size.width, 52, accuracy: 0.0001) // 40 + .3*(80-40)
        XCTAssertEqual(r.size.height, 64, accuracy: 0.0001)// 40 + .3*(120-40)
    }
}
