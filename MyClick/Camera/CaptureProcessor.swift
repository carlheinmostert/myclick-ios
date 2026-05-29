// MyClick/Camera/CaptureProcessor.swift
import Foundation
import CoreGraphics
import RecognitionKit

/// The rigorous, NON-real-time shutter pipeline: thorough tiled detection -> embed -> match.
/// Produces a ReviewItem (original + per-face keep/hide decisions); obscuring is deferred to the
/// review tray's render step. Fail-closed: detection failure returns nil (nothing enters the tray);
/// a face that can't be embedded is marked hidden.
struct CaptureProcessor {
    let detector: TiledFaceDetector
    let pipeline: RecognitionPipeline

    func process(_ image: CGImage, roster: [EnrolledPerson]) -> ReviewItem? {
        let faces: [FaceBox]
        do { faces = try detector.detectFaces(in: image) }
        catch { return nil }   // detection failed -> fail closed, nothing to review

        var reviewFaces: [ReviewFace] = []
        for f in faces {
            let matched: Bool
            if let crop = image.cropping(to: f.rect), let embedding = try? pipeline.embed(face: crop) {
                matched = pipeline.match(embedding, against: roster).isMatch
            } else {
                matched = false   // fail-closed: couldn't decide -> hide
            }
            reviewFaces.append(ReviewFace(rect: f.rect, isMatch: matched, isHidden: !matched))
        }
        return ReviewItem(id: UUID(), original: image, faces: reviewFaces)
    }
}
