import CoreGraphics

/// A recognised face that has been temporally smoothed across frames. `rect`/`name` mirror
/// `RecognisedFace` (image-pixel coords, top-left origin) so it maps to the overlay the same way,
/// plus the bookkeeping the stabilizer needs: `misses` counts consecutive frames this face went
/// undetected (used for flicker tolerance). LIVE PREVIEW ONLY — never baked into a saved photo.
struct StabilizedFace: Equatable {
    var rect: CGRect
    var name: String
    /// Consecutive frames with no matching detection. 0 means matched this frame. A face is dropped
    /// once `misses` exceeds `maxMisses`, so a one- or two-frame detector flicker doesn't blink the box.
    var misses: Int

    /// The smoothed face surfaced to the overlay (drops the bookkeeping).
    var recognised: RecognisedFace { RecognisedFace(rect: rect, name: name) }
}

/// Pure, deterministic temporal smoothing for the live recognised-face boxes. Vision returns a
/// slightly different rect every frame even for a still face, so the raw coral outline buzzes.
/// `step` eases each box toward its new detection with an exponential moving average and tolerates
/// brief detect/no-detect flicker by aging boxes out over a few frames instead of clearing instantly.
///
/// No time/Date — the caller supplies the previous state and this frame's detections, so the same
/// inputs always produce the same output (unit-testable). This adds NO detection or embedding to the
/// frame loop; it is light array work (O(faces^2), and there are only ever a few faces) on the
/// already-computed per-frame detections.
struct FaceStabilizer {
    /// One smoothing step.
    /// - previous: the stabilized faces carried over from the last frame.
    /// - detections: this frame's RAW recognised faces from the FrameProcessor.
    /// - alpha: EMA weight toward the new detection per frame (0 = frozen, 1 = no smoothing /
    ///   snap to raw). A calm default ~0.3 eases the box without visible lag.
    /// - maxMisses: how many consecutive undetected frames a face survives before it is dropped
    ///   (flicker tolerance). ~2-3 damps the detect/no-detect blink.
    func step(previous: [StabilizedFace],
              detections: [RecognisedFace],
              alpha: CGFloat,
              maxMisses: Int) -> [StabilizedFace] {
        var prevRemaining = previous
        var result: [StabilizedFace] = []

        // Match each detection to a previous face: same `name` first, tie-broken by nearest rect
        // centre, so a person keeps the same smoothed box frame to frame and two faces never swap
        // identities. A matched previous face is consumed so it can't match two detections.
        for detection in detections {
            if let idx = bestMatchIndex(for: detection, in: prevRemaining) {
                let prev = prevRemaining.remove(at: idx)
                // EMA toward the new detection: the box eases, it doesn't snap.
                result.append(StabilizedFace(rect: lerp(prev.rect, detection.rect, alpha),
                                             name: detection.name,
                                             misses: 0))
            } else {
                // New / unmatched detection: start AT the detection rect — snap in, no first-frame lag.
                result.append(StabilizedFace(rect: detection.rect, name: detection.name, misses: 0))
            }
        }

        // Previous faces with no detection this frame: keep them (frozen at their last smoothed rect)
        // but age them. Drop only once misses exceeds maxMisses, so a brief flicker is tolerated. A
        // re-match above already reset misses to 0 (the face moved into `result`, not here).
        for var stale in prevRemaining {
            stale.misses += 1
            if stale.misses <= maxMisses {
                result.append(stale)
            }
        }

        return result
    }

    /// Index of the best previous face for a detection: prefer a same-name candidate, choosing the
    /// nearest rect centre among those; if no name matches, fall back to the nearest centre overall.
    /// Returns nil only when there are no previous faces. Name-first keeps identities stable even when
    /// two people cross; the centre tie-break disambiguates two same-named faces (rare) and anchors the
    /// no-name fallback.
    private func bestMatchIndex(for detection: RecognisedFace, in candidates: [StabilizedFace]) -> Int? {
        guard !candidates.isEmpty else { return nil }
        let target = center(detection.rect)
        var bestNamed: (index: Int, dist: CGFloat)?
        var bestAny: (index: Int, dist: CGFloat)?
        for (i, c) in candidates.enumerated() {
            let d = squaredDistance(center(c.rect), target)
            if bestAny == nil || d < bestAny!.dist { bestAny = (i, d) }
            if c.name == detection.name, bestNamed == nil || d < bestNamed!.dist { bestNamed = (i, d) }
        }
        return (bestNamed ?? bestAny)?.index
    }

    private func center(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }

    private func squaredDistance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = a.x - b.x, dy = a.y - b.y
        return dx * dx + dy * dy
    }

    /// Per-component EMA on origin + size: each of x/y/w/h eases from `a` toward `b` by `alpha`.
    private func lerp(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: a.origin.x + (b.origin.x - a.origin.x) * t,
               y: a.origin.y + (b.origin.y - a.origin.y) * t,
               width: a.size.width + (b.size.width - a.size.width) * t,
               height: a.size.height + (b.size.height - a.size.height) * t)
    }
}
