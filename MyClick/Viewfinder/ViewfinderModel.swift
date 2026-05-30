import SwiftUI
import CoreGraphics
import RecognitionKit

/// Owns the live camera, the shared detect-blur trunk, and the shutter path.
/// Not @MainActor: the camera delivers frames on a background queue; we process there and
/// publish @Published changes on the main queue. The roster is snapshotted under a lock.
final class ViewfinderModel: NSObject, ObservableObject {
    @Published var displayImage: CGImage?
    /// Recognised faces for the current displayed frame, for the live coral outline + name overlay.
    /// These are the TEMPORALLY SMOOTHED boxes (see `stabilizer`), not the raw per-frame detections,
    /// so a still face's outline doesn't buzz. LIVE PREVIEW ONLY — never baked into the saved photo.
    @Published var recognisedFaces: [RecognisedFace] = []
    @Published var lastError: String?
    @Published var processingCount: Int = 0
    @Published var lastCaptureMs: Int?

    let store: RosterStore
    let camera = CameraSession()
    let reviewQueue: ReviewQueue
    private let processor: FrameProcessor
    private let capturePipeline: CapturePipeline
    private let rosterLock = NSLock()
    private var rosterSnapshot: [EnrolledPerson] = []

    // MARK: Temporal stabilization of the live recognised-face boxes
    //
    // Vision hands back a slightly different rect every frame even for a still face, so the raw coral
    // outline buzzes. We smooth it with a pure EMA + flicker tolerance (FaceStabilizer). The overlay
    // draws these smoothed rects DIRECTLY — there is deliberately no SwiftUI `.animation` chasing the
    // values, since the EMA already eases them and a chasing animation would double-lag.
    private let stabilizer = FaceStabilizer()
    private var stabilized: [StabilizedFace] = []      // carried across frames (main thread only)
    /// EMA weight toward each frame's new detection (0 = frozen, 1 = snap to raw). ~0.3 is calm: the
    /// box eases without visible lag. Device-tunable.
    private let stabilizeAlpha: CGFloat = 0.3
    /// How many consecutive undetected frames a box survives before it's dropped — damps the
    /// detect/no-detect flicker. ~2 frames. Device-tunable.
    private let stabilizeMaxMisses: Int = 2

    @MainActor
    init(threshold: Double = RecognitionConfig.matchThreshold, store: RosterStore = RosterStore()) {
        self.store = store
        let pipeline = DefaultRecognitionPipeline(threshold: threshold)
        // Live viewfinder: fast feathered-ellipse mask (no per-frame ML).
        self.processor = FrameProcessor(pipeline: pipeline, obscurer: EllipseObscurer())
        self.capturePipeline = CapturePipeline(
            processor: CaptureProcessor(detector: TiledFaceDetector(), pipeline: pipeline))
        // Saved/review (the only artefact that leaves the device): person-segmentation head cutout,
        // with ellipse then rectangle fallbacks built in.
        self.reviewQueue = ReviewQueue(obscurer: SegmentationObscurer(), saver: PhotoLibrarySaver())
        super.init()
        camera.delegate = self
        refreshRoster()
    }

    func start() { camera.configure(); camera.start() }
    func stop() { camera.stop() }

    /// Flip between the rear (photograph others) and front (selfie) cameras.
    func flipCamera() { camera.switchCamera() }

    /// Re-snapshot the roster (call after enrolment changes it).
    func refreshRoster() {
        let r = store.all()
        rosterLock.lock(); rosterSnapshot = r; rosterLock.unlock()
    }

    private func currentRoster() -> [EnrolledPerson] {
        rosterLock.lock(); defer { rosterLock.unlock() }; return rosterSnapshot
    }

    /// Capture, then process + save through the serial pipeline so recognition is never run
    /// concurrently. processingCount drives the "preparing" indicator; lastCaptureMs records timing.
    func shutter() {
        Task { [weak self] in
            guard let self else { return }
            let original: CGImage
            do { original = try await self.captureFullRes() }
            catch {
                await MainActor.run { self.lastError = "Couldn't take the photo - nothing was saved." }
                return
            }
            let roster = self.currentRoster()
            await MainActor.run { self.processingCount += 1 }
            do {
                let (item, ms) = try await self.capturePipeline.run(original: original, roster: roster)
                await MainActor.run {
                    self.processingCount -= 1
                    self.lastCaptureMs = ms
                    self.reviewQueue.enqueue(item)
                }
            } catch {
                await MainActor.run {
                    self.processingCount -= 1
                    self.lastError = "Couldn't make a safe photo - nothing was saved."
                }
            }
        }
    }

    private func captureFullRes() async throws -> CGImage {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<CGImage, Error>) in
            camera.capturePhoto { image in
                if let image { cont.resume(returning: image) }
                else { cont.resume(throwing: CapturePipeline.ProcessingFailed()) }
            }
        }
    }
}

extension ViewfinderModel: CameraSessionDelegate {
    func cameraSession(_ s: CameraSession, didOutput frame: CGImage) {
        // On the camera background queue. Fail-closed: a nil result publishes nil (no clear frame).
        let result = processor.process(frame, roster: currentRoster())
        DispatchQueue.main.async {
            self.displayImage = result?.image
            // Temporally smooth the boxes (main thread, where `stabilized` lives). On a nil/failed
            // frame we step with EMPTY detections rather than clearing outright, so the markers AGE
            // OUT over `maxMisses` frames instead of blinking off on a single dropped frame — the
            // calmer behaviour, and it matches the flicker tolerance we already apply per-face.
            let detections = result?.recognised ?? []
            self.stabilized = self.stabilizer.step(previous: self.stabilized,
                                                   detections: detections,
                                                   alpha: self.stabilizeAlpha,
                                                   maxMisses: self.stabilizeMaxMisses)
            self.recognisedFaces = self.stabilized.map(\.recognised)
        }
    }
}
