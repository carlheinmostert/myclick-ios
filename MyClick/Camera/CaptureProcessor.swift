// MyClick/Camera/CaptureProcessor.swift
import Foundation
import CoreGraphics
import RecognitionKit

/// The rigorous, NON-real-time shutter pipeline (spec sections 4-5). Unions detections from several
/// recall passes, then per merged face: embed -> match -> keep/hide. Produces a ReviewItem (original
/// + per-face decisions); obscuring is deferred to the review tray's render step.
///
/// Recall passes wired here:
///  - Tiled detection (full + overlapping tiles) via `TiledFaceDetector` (step A).
///  - Rotation passes: the base `FaceDetector` on a few in-plane rotations of the FULL frame, boxes
///    mapped back to original coords (step C, this slice). Catches tilted / sideways heads.
///  - Temporal/burst union scaffold: recent live-preview boxes can be unioned in — gated OFF behind
///    `temporalUnionEnabled`; see `process(_:roster:recentLiveBoxes:)` for the coordinate caveat.
///  - Person-segmentation head fallback (step D, this slice): one extra full-frame Vision human-body
///    pass; any body whose head region has no confirmed face gets that head blurred (fail-closed).
///  - Second detector / dual engine (step E, this slice): each injected `FaceDetecting` runs on the
///    upright full-res frame and its boxes are unioned in before the final NMS. Defaults to none, so
///    behaviour is Vision-only until a model is dropped in. A failed secondary pass contributes
///    nothing (fail-soft) — it can only ever ADD blur, never remove it.
///
/// All candidate boxes are de-duplicated with one non-max-suppression pass before the embed/match
/// decision. Fail-closed: detection failure returns nil (nothing enters the tray); a face that can't
/// be embedded is marked hidden. Extra candidate boxes only ever cause MORE blur (safe), never less.
struct CaptureProcessor {
    let detector: TiledFaceDetector
    /// Base (single-pass, full-frame) detector used for the rotation passes. Distinct from the tiled
    /// detector: rotations run on the full frame only, NOT cross-multiplied with tiling (spec 7).
    let baseDetector: FaceDetector
    let pipeline: RecognitionPipeline
    /// Human-body detector for the head fallback (step D). One extra full-frame Vision pass; injected
    /// so tests use a fake. Fail-soft: a failed body pass returns [] and the capture proceeds on
    /// faces alone (the body lever is additive recall, not load-bearing for a single detected face).
    let bodyDetector: HumanBodyDetecting

    /// In-plane rotations (degrees, CCW on-screen) for the rotation passes, in addition to the
    /// upright (0deg) tiled pass. Tunable. Default is the spec's escalation `[30, -30, 90, -90]`: the
    /// +/-30 pair recovers moderately tilted heads, and the +/-90 pair makes a near-sideways / reclined
    /// head appear upright in a rotated pass so the detector locks it (a ~90deg-tilted head is otherwise
    /// missed). Each angle is a FULL-frame Vision pass — NOT cross-multiplied with tiling (spec 7) — so
    /// the +/-90 pair adds exactly two more full-frame detections per shutter. `RotatedBoxMapping.unmap`
    /// is angle-agnostic and handles +/-90 directly.
    let rotationAngles: [Double]

    /// IoU threshold for the final merge across all passes. Matches the tiled detector's default.
    let mergeIoUThreshold: Double

    /// Temporal/burst union (spec 4.4) is OFF by default. The live preview and the full-res still
    /// are NOT proven to share an aspect/crop at runtime, so a naive scale could mis-place blur
    /// boxes. See `process(_:roster:recentLiveBoxes:)` for the full reasoning. Flip ON only once the
    /// live<->still mapping is verified on device.
    let temporalUnionEnabled: Bool

    /// Second-detector / dual-engine seam (spec 4.6). Each `FaceDetecting` runs on the upright
    /// full-res frame and its boxes are unioned into the candidate set before the final NMS, so a
    /// face must evade BOTH engines to slip through. Defaults to `[]` — byte-for-byte Vision-only
    /// behaviour — because the actual model is a PENDING HUMAN DECISION (YuNet is the lead candidate:
    /// small, Apache-2.0, CoreML-convertible). The seam is ready: a CoreML `FaceDetecting` can be
    /// dropped in here with no other change. Fail-soft: a secondary failure contributes nothing.
    let secondaryDetectors: [FaceDetecting]

    init(detector: TiledFaceDetector,
         pipeline: RecognitionPipeline,
         baseDetector: FaceDetector = FaceDetector(),
         bodyDetector: HumanBodyDetecting = HumanBodyDetector(),
         rotationAngles: [Double] = [30, -30, 90, -90],
         mergeIoUThreshold: Double = 0.4,
         temporalUnionEnabled: Bool = false,
         secondaryDetectors: [FaceDetecting] = []) {
        self.detector = detector
        self.baseDetector = baseDetector
        self.pipeline = pipeline
        self.bodyDetector = bodyDetector
        self.rotationAngles = rotationAngles
        self.mergeIoUThreshold = mergeIoUThreshold
        self.temporalUnionEnabled = temporalUnionEnabled
        self.secondaryDetectors = secondaryDetectors
    }

    func process(_ image: CGImage, roster: [EnrolledPerson]) -> ReviewItem? {
        process(image, roster: roster, recentLiveBoxes: [])
    }

    /// - Parameter recentLiveBoxes: face boxes carried forward from recent live-preview frames,
    ///   normalised to the live frame's [0,1] space (origin top-left). Unioned into the candidate
    ///   set ONLY when `temporalUnionEnabled` is true. The normalisation makes the scale to the
    ///   still resolution-independent, but it assumes the live preview and the still share aspect
    ///   ratio and orientation. They share orientation (identical `.oriented(...)` handling in
    ///   CameraSession) but their aspect/crop is NOT guaranteed equal across devices/formats, which
    ///   is why the union is gated off until verified on device. Over-detection here is otherwise
    ///   safe (fail-closed + reviewable); a mis-placed box is the one failure we will not risk.
    func process(_ image: CGImage,
                 roster: [EnrolledPerson],
                 recentLiveBoxes: [CGRect]) -> ReviewItem? {
        // 1. Tiled pass on the upright full-res frame (step A).
        var candidates: [FaceBox]
        do { candidates = try detector.detectFaces(in: image) }
        catch { return nil }   // detection failed -> fail closed, nothing to review

        // 2. Rotation passes: detect on each in-plane rotation of the FULL frame, map back.
        let originalSize = CGSize(width: image.width, height: image.height)
        for angle in rotationAngles {
            guard let rotated = ImageRotation.rotate(image, degrees: angle),
                  let boxes = try? baseDetector.detectFaces(in: rotated.image) else { continue }
            for b in boxes {
                let mapped = RotatedBoxMapping.unmap(b.rect, degrees: angle,
                                                     originalSize: originalSize,
                                                     rotatedSize: rotated.size)
                    .integral.intersection(CGRect(origin: .zero, size: originalSize))
                guard !mapped.isEmpty else { continue }
                candidates.append(FaceBox(rect: mapped, yaw: b.yaw, pitch: b.pitch, roll: b.roll))
            }
        }

        // 3. Temporal/burst union (gated). Scale normalised live boxes into still pixel coords.
        if temporalUnionEnabled {
            for n in recentLiveBoxes {
                let r = CGRect(x: n.minX * originalSize.width, y: n.minY * originalSize.height,
                               width: n.width * originalSize.width, height: n.height * originalSize.height)
                    .integral.intersection(CGRect(origin: .zero, size: originalSize))
                guard !r.isEmpty else { continue }
                candidates.append(FaceBox(rect: r))
            }
        }

        // 3b. Second detector / dual engine (step E). Each injected detector runs on the upright
        // full-res frame; its boxes are unioned in BEFORE the single NMS, exactly like the rotation
        // passes. Default is none (Vision-only). Fail-soft: a secondary failure contributes nothing
        // (try?) so a bad model can never crash the capture; it can only ever ADD candidate boxes,
        // which only ever causes MORE blur (safe). A face must now evade BOTH engines to slip through.
        for secondary in secondaryDetectors {
            guard let boxes = try? secondary.detectFaces(in: image) else { continue }
            for b in boxes {
                let r = b.rect.integral.intersection(CGRect(origin: .zero, size: originalSize))
                guard !r.isEmpty else { continue }
                candidates.append(FaceBox(rect: r, yaw: b.yaw, pitch: b.pitch, roll: b.roll))
            }
        }

        // 4. Merge all passes into one box per face (NMS), then decide per merged face.
        let merged = BoxMerging.nonMaxSuppress(candidates, iouThreshold: mergeIoUThreshold)
        var reviewFaces: [ReviewFace] = []
        for f in merged {
            let matched: Bool
            if let crop = image.cropping(to: f.rect), let embedding = try? pipeline.embed(face: crop) {
                matched = pipeline.match(embedding, against: roster).isMatch
            } else {
                matched = false   // fail-closed: couldn't decide -> hide
            }
            reviewFaces.append(ReviewFace(rect: f.rect, isMatch: matched, isHidden: !matched))
        }

        // 5. Person-segmentation head fallback (step D). One extra full-frame Vision body pass; for
        // each body whose head region has no confirmed face, blur the head ("we see a person, we
        // couldn't lock the face, so we hide where the face must be"). Blur-only: NO embed/match.
        // Fail-soft: detectBodies returns [] on failure, so this degrades to "faces only".
        let bodyRects = bodyDetector.detectBodies(in: image)
        let faceRects = reviewFaces.map(\.rect)
        for head in HeadFallback.headFallbackBoxes(bodyRects: bodyRects, faceRects: faceRects) {
            // Clamp to the image like every other candidate pass, so an out-of-bounds body (e.g. a
            // future detector) can never push a head box past the image edge (FIX 8).
            let clamped = head.integral.intersection(CGRect(origin: .zero, size: originalSize))
            guard !clamped.isEmpty else { continue }
            reviewFaces.append(ReviewFace(rect: clamped, isMatch: false, isHidden: true))
        }

        return ReviewItem(id: UUID(), original: image, faces: reviewFaces)
    }
}
