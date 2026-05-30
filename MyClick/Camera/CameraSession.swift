import AVFoundation
import CoreImage
import CoreGraphics
import ImageIO
import QuartzCore

protocol CameraSessionDelegate: AnyObject {
    /// Throttled live frames for the viewfinder loop (delivered on a background queue).
    func cameraSession(_ s: CameraSession, didOutput frame: CGImage)
}

final class CameraSession: NSObject {
    weak var delegate: CameraSessionDelegate?
    let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "camera.myclick.session")
    private let ciContext = CIContext()
    private var photoCompletions: [Int64: (CGImage?) -> Void] = [:]

    private(set) var position: AVCaptureDevice.Position
    private var videoInput: AVCaptureDeviceInput?

    /// iOS 17 horizon-level rotation source. Reflects the live PHYSICAL device orientation; we read
    /// `videoRotationAngleForHorizonLevelCapture` off it at frame/capture time to choose the upright
    /// `CGImagePropertyOrientation`. Rebuilt whenever the device input changes (configure / switch).
    /// Available unconditionally — deployment target is iOS 17.
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?

    // Throttle detection to ~18fps regardless of camera frame rate.
    private var lastFrameTime: CFTimeInterval = 0
    private let minFrameInterval: CFTimeInterval = 1.0 / 18.0

    init(position: AVCaptureDevice.Position = .back) {
        self.position = position
        super.init()
    }

    func configure() {
        session.beginConfiguration()
        session.sessionPreset = .photo
        addInput(for: position)
        videoOutput.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
        session.commitConfiguration()
    }

    /// Flip between the rear (photograph others) and front (selfie) cameras.
    func switchCamera() {
        queue.async {
            self.session.beginConfiguration()
            if let current = self.videoInput { self.session.removeInput(current) }
            self.position = (self.position == .back) ? .front : .back
            self.addInput(for: self.position)
            self.session.commitConfiguration()
        }
    }

    private func addInput(for position: AVCaptureDevice.Position) {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)
        videoInput = input
        // (Re)build the rotation coordinator for the now-active device. Covers both the initial
        // configure() and switchCamera(); previewLayer is nil because we rotate the image ourselves.
        rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
    }

    func start() { queue.async { if !self.session.isRunning { self.session.startRunning() } } }
    func stop()  { queue.async { if self.session.isRunning { self.session.stopRunning() } } }

    /// Full-resolution capture; hands the in-memory frame to the completion. Never writes to disk.
    /// Each capture gets a fresh settings object; its uniqueID keys its completion so rapid-fire
    /// bursts never overwrite or drop each other.
    func capturePhoto(_ completion: @escaping (CGImage?) -> Void) {
        queue.async {
            let settings = AVCapturePhotoSettings()
            self.photoCompletions[settings.uniqueID] = completion
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    /// Orientation that makes the captured frame upright for the CURRENT physical device
    /// orientation. Setting rotation on the connection proved unreliable for the video-data output,
    /// so we rotate the IMAGE deterministically via `.oriented(...)` and only let the CHOSEN
    /// orientation depend on the live device orientation.
    ///
    /// We read the angle from the iOS 17 RotationCoordinator's
    /// `videoRotationAngleForHorizonLevelCapture` (one of 0/90/180/270). This reflects the live
    /// physical orientation and is documented as cheap + safe to read from any thread, so reading it
    /// on the camera queue (the sample-buffer delegate / photo callback both run there) is queue-safe.
    private func uprightOrientation() -> CGImagePropertyOrientation {
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
        return Self.orientation(forCaptureAngle: angle, position: position)
    }

    /// Maps the RotationCoordinator capture angle (0/90/180/270) + camera position to the
    /// `CGImagePropertyOrientation` passed to `.oriented(...)`.
    ///
    /// PORTRAIT IS THE ANCHOR (correct-by-construction): for the back camera, portrait corresponds to
    /// a capture angle of 90deg and MUST yield `.right`; the front camera yields the mirrored
    /// `.leftMirrored`. These are byte-for-byte today's values — no portrait regression. The two
    /// landscape rows are the corresponding 90deg steps (front = mirrored variant).
    ///
    /// DEVICE-TUNABLE: only PORTRAIT (90deg) is guaranteed. The 0deg / 270deg (landscape) rows are
    /// derived geometrically but unverifiable in the simulator (no camera). Carl holds the phone in
    /// each landscape and confirms; if a landscape comes out rotated, flip that single row. The 180deg
    /// (upside-down) row is unreachable from the UI (portrait + both landscapes only) — kept as a sane
    /// upright fallback so a stray report never crashes or rotates wildly.
    static func orientation(forCaptureAngle angle: CGFloat,
                            position: AVCaptureDevice.Position) -> CGImagePropertyOrientation {
        // Normalise to the nearest of {0, 90, 180, 270}.
        let step = (Int((angle / 90).rounded()) % 4 + 4) % 4   // 0,1,2,3
        switch (step, position == .front) {
        // ANCHOR — portrait (90deg). Today's values; do not change.
        case (1, false): return .right          // back,  portrait
        case (1, true):  return .leftMirrored   // front, portrait
        // DEVICE-TUNABLE — landscape (0deg). Home button / Lightning port on the RIGHT.
        case (0, false): return .up
        case (0, true):  return .upMirrored
        // DEVICE-TUNABLE — landscape (270deg). Home button / Lightning port on the LEFT.
        case (3, false): return .down
        case (3, true):  return .downMirrored
        // FALLBACK — upside-down (180deg) is not an allowed UI orientation; treat as portrait.
        default:         return position == .front ? .leftMirrored : .right
        }
    }

    private func cgImage(from buffer: CMSampleBuffer) -> CGImage? {
        guard let pb = CMSampleBufferGetImageBuffer(buffer) else { return nil }
        let ci = CIImage(cvPixelBuffer: pb).oriented(uprightOrientation())
        return ciContext.createCGImage(ci, from: ci.extent)
    }
}

extension CameraSession: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ o: AVCaptureOutput, didOutput buffer: CMSampleBuffer,
                       from c: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastFrameTime >= minFrameInterval else { return }
        lastFrameTime = now
        if let img = cgImage(from: buffer) { delegate?.cameraSession(self, didOutput: img) }
    }
}

extension CameraSession: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ o: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        queue.async {
            let image = self.cgImage(from: photo, error: error)
            let completion = self.photoCompletions.removeValue(forKey: photo.resolvedSettings.uniqueID)
            completion?(image)
        }
    }

    /// cgImageRepresentation() can be nil for some capture formats (e.g. HEIC); fall back to
    /// decoding the file representation. Apply the same upright orientation as the live preview.
    private func cgImage(from photo: AVCapturePhoto, error: Error?) -> CGImage? {
        guard error == nil else { return nil }
        let base: CGImage?
        if let cg = photo.cgImageRepresentation() {
            base = cg
        } else if let data = photo.fileDataRepresentation(),
                  let src = CGImageSourceCreateWithData(data as CFData, nil) {
            base = CGImageSourceCreateImageAtIndex(src, 0, nil)
        } else {
            base = nil
        }
        guard let cg = base else { return nil }
        let ci = CIImage(cgImage: cg).oriented(uprightOrientation())
        return ciContext.createCGImage(ci, from: ci.extent)
    }
}
