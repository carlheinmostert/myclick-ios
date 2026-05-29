import SwiftUI
import CoreGraphics
import RecognitionKit

/// Owns the live camera, the shared detect-blur trunk, and the shutter path.
/// Not @MainActor: the camera delivers frames on a background queue; we process there and
/// publish @Published changes on the main queue. The roster is snapshotted under a lock.
final class ViewfinderModel: NSObject, ObservableObject {
    @Published var displayImage: CGImage?
    @Published var lastError: String?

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
            processor: FrameProcessor(pipeline: pipeline, obscurer: obscurer),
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

    func shutter() async {
        do {
            let original = try await captureFullRes()
            try await captureService.capture(original: original, roster: currentRoster())
        } catch {
            await MainActor.run { self.lastError = "Couldn't take a safe photo - nothing was saved." }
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
