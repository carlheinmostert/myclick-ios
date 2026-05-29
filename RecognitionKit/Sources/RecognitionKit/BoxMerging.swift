import CoreGraphics

/// Merges overlapping detections from multiple passes/tiles into one box each.
public enum BoxMerging {
    /// Intersection-over-union of two rects (0 if they don't overlap).
    public static func iou(_ a: CGRect, _ b: CGRect) -> Double {
        let inter = a.intersection(b)
        guard !inter.isNull, !inter.isEmpty else { return 0 }
        let interArea = Double(inter.width * inter.height)
        let union = Double(a.width * a.height + b.width * b.height) - interArea
        return union > 0 ? interArea / union : 0
    }

    /// Non-max suppression: keep larger boxes, drop any that overlap a kept box beyond the
    /// IoU threshold. So the same face seen in several tiles collapses to one box.
    public static func nonMaxSuppress(_ boxes: [FaceBox], iouThreshold: Double = 0.4) -> [FaceBox] {
        let sorted = boxes.sorted { ($0.rect.width * $0.rect.height) > ($1.rect.width * $1.rect.height) }
        var kept: [FaceBox] = []
        for box in sorted where !kept.contains(where: { iou($0.rect, box.rect) > iouThreshold }) {
            kept.append(box)
        }
        return kept
    }
}
