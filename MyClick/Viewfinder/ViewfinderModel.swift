import SwiftUI
import CoreGraphics
import RecognitionKit

/// Owns the live camera, the shared detect-blur trunk, and the shutter path.
/// Not @MainActor: the camera delivers frames on a background queue; we process there and
/// publish @Published changes on the main queue. The roster is snapshotted under a lock.
final class ViewfinderModel: NSObject, ObservableObject {
    @Published var displayImage: CGImage?
    @Published var lastError: String?
    @Published var processingCount: Int = 0

    let store: RosterStore
    let camera = CameraSession()
    private let processor: FrameProcessor
    private let captureService: CaptureService
    private let rosterLock = NSLock()
    private var rosterSnapshot: [EnrolledPerson] = []

    init(threshold: Double = RecognitionConfig.matchThreshold, store: RosterStore = RosterStore()) {
        self.store = store
        let pipeline = DefaultRecognitionPipeline(threshold: threshold)
        let obscurer = FaceObscurer()
        self.processor = FrameProcessor(pipeline: pipeline, obscurer: obscurer)
        self.captureService = CaptureService(
            processor: CaptureProcessor(detector: TiledFaceDetector(), pipeline: pipeline, obscurer: obscurer),
            saver: PhotoLibrarySaver())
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

    /// Capture, then process + save on a background task so the camera stays responsive.
    /// Multiple captures can be in flight; processingCount drives a "preparing" indicator.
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
                try await self.captureService.capture(original: original, roster: roster)
                await MainActor.run { self.processingCount -= 1 }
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
                else { cont.resume(throwing: CaptureService.ProcessingFailed()) }
            }
        }
    }
}

extension ViewfinderModel: CameraSessionDelegate {
    func cameraSession(_ s: CameraSession, didOutput frame: CGImage) {
        // On the camera background queue. Fail-closed: a nil result publishes nil (no clear frame).
        let out = processor.process(frame, roster: currentRoster())
        DispatchQueue.main.async { self.displayImage = out }
    }
}
