import CoreGraphics
import RecognitionKit

/// One detected face in a captured photo and whether it matched an enrolled person.
/// The review screen (a later step) consumes these; for now only the obscured image is used.
struct CaptureFace {
    let rect: CGRect
    let isMatch: Bool
}

struct CaptureResult {
    let image: CGImage
    let faces: [CaptureFace]
}

/// The rigorous, NON-real-time shutter pipeline: thorough tiled detection -> embed -> match
/// -> obscure every non-matched face. Heavier than the live FrameProcessor; run off the main
/// thread. Fail-closed: if detection throws or the obscured image can't be produced, returns nil
/// (the caller saves nothing).
struct CaptureProcessor {
    let detector: TiledFaceDetector
    let pipeline: RecognitionPipeline
    let obscurer: ImageObscuring

    func process(_ image: CGImage, roster: [EnrolledPerson]) -> CaptureResult? {
        let faces: [FaceBox]
        do { faces = try detector.detectFaces(in: image) }
        catch { return nil }   // detection failed -> fail closed

        var blurBoxes: [CGRect] = []
        var decisions: [CaptureFace] = []
        for f in faces {
            guard let crop = image.cropping(to: f.rect),
                  let embedding = try? pipeline.embed(face: crop) else {
                blurBoxes.append(f.rect)                               // fail-closed
                decisions.append(CaptureFace(rect: f.rect, isMatch: false))
                continue
            }
            let matched = pipeline.match(embedding, against: roster).isMatch
            if !matched { blurBoxes.append(f.rect) }
            decisions.append(CaptureFace(rect: f.rect, isMatch: matched))
        }
        guard let out = obscurer.obscure(image, blurring: blurBoxes) else { return nil }
        return CaptureResult(image: out, faces: decisions)
    }
}
