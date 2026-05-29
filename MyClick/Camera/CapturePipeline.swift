import CoreGraphics
import RecognitionKit
import os

/// Serialises rigorous capture processing so the recognition pipeline is never run concurrently
/// with itself. Rapid-fire bursts queue here and process one at a time (each is ~a few hundred ms).
/// Also the single place we log per-capture timing.
actor CapturePipeline {
    private let service: CaptureService
    private let log = Logger(subsystem: "camera.myclick", category: "capture")

    init(service: CaptureService) { self.service = service }

    /// Runs one capture to completion (process + save). Returns the processing duration in ms.
    func run(original: CGImage, roster: [EnrolledPerson]) async throws -> Int {
        let start = DispatchTime.now()
        let faceCount = try await service.capture(original: original, roster: roster)
        let ms = Int(Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
        log.log("capture processed: \(faceCount) faces in \(ms) ms")
        return ms
    }
}
