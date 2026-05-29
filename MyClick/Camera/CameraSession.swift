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

    /// Orientation to make a portrait-held capture upright. Setting it on the connection proved
    /// unreliable for the video-data output, so we rotate the image deterministically instead.
    /// Rear: rotate 90deg (.right). Front: rotate + mirror so it reads like a selfie (.leftMirrored).
    private func uprightOrientation() -> CGImagePropertyOrientation {
        position == .front ? .leftMirrored : .right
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
