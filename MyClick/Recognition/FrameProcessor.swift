import CoreGraphics
import RecognitionKit

/// The shared trunk for both the live viewfinder and the shutter:
/// detect -> embed -> match -> collect stranger boxes (fail-closed) -> obscure.
struct FrameProcessor {
    let pipeline: RecognitionPipeline
    let obscurer: ImageObscuring

    func process(_ image: CGImage, roster: [EnrolledPerson]) -> CGImage? {
        let faces: [FaceBox]
        do {
            faces = try pipeline.detectFaces(in: image)
        } catch {
            return nil   // detector failed: cannot guarantee obscuring -> fail closed (no frame)
        }
        var blurBoxes: [CGRect] = []
        for face in faces {
            guard let crop = image.cropping(to: face.rect),
                  let embedding = try? pipeline.embed(face: crop) else {
                blurBoxes.append(face.rect)   // fail-closed: cannot decide -> obscure
                continue
            }
            if !pipeline.match(embedding, against: roster).isMatch {
                blurBoxes.append(face.rect)
            }
        }
        return obscurer.obscure(image, blurring: blurBoxes)
    }
}
