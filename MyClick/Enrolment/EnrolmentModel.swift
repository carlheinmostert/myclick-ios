import SwiftUI
import CoreGraphics
import RecognitionKit

/// Drives enrolment: shows a live preview, captures ~N multi-angle templates of a SINGLE face,
/// and produces an EnrolledPerson. Not @MainActor; @Published mutations are dispatched to main.
/// We keep the embedding, never the image.
final class EnrolmentModel: NSObject, ObservableObject {
    static let targetTemplates = 6

    @Published var name: String = ""
    @Published var previewImage: CGImage?
    @Published private(set) var capturedCount: Int = 0

    // Enrolment defaults to the selfie camera so you can enrol your own face.
    let camera = CameraSession(position: .front)
    private let pipeline: RecognitionPipeline
    private var templates: [Embedding] = []
    private let lock = NSLock()   // guards `templates` across the camera background queue

    init(pipeline: RecognitionPipeline) {
        self.pipeline = pipeline
        super.init()
        camera.delegate = self
    }

    nonisolated static func acceptsFrame(faceCount: Int) -> Bool { faceCount == 1 }
    nonisolated static func isComplete(templateCount: Int, target: Int = targetTemplates) -> Bool {
        templateCount >= target
    }

    func start() { camera.configure(); camera.start() }
    func stop() { camera.stop() }

    /// Called per live frame on a background queue. Accepts only exactly-one-face frames,
    /// embeds the single face crop, and keeps the template. The frame itself is not retained.
    func offer(frame: CGImage) {
        DispatchQueue.main.async { self.previewImage = frame }

        lock.lock(); let alreadyDone = Self.isComplete(templateCount: templates.count); lock.unlock()
        guard !alreadyDone else { return }

        guard let faces = try? pipeline.detectFaces(in: frame),
              Self.acceptsFrame(faceCount: faces.count),
              let crop = frame.cropping(to: faces[0].rect),
              let embedding = try? pipeline.embed(face: crop) else { return }

        lock.lock(); templates.append(embedding); let count = templates.count; lock.unlock()
        DispatchQueue.main.async { self.capturedCount = count }
    }

    /// The enrolled person, once enough templates are captured and a name is set.
    func finishedPerson() -> EnrolledPerson? {
        lock.lock(); let captured = templates; lock.unlock()
        guard Self.isComplete(templateCount: captured.count), !name.isEmpty else { return nil }
        return EnrolledPerson(name: name, templates: captured)
    }
}

extension EnrolmentModel: CameraSessionDelegate {
    func cameraSession(_ s: CameraSession, didOutput frame: CGImage) {
        offer(frame: frame)
    }
}
