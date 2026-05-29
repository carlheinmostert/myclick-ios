import Foundation
import CoreGraphics

/// One detected face in a captured photo: the machine's identity call plus the effective
/// hide/show state (which the user can flip in review). `isHidden` starts as `!isMatch`.
struct ReviewFace: Identifiable {
    let id = UUID()
    let rect: CGRect      // full-res image pixel coords, top-left origin
    let isMatch: Bool     // machine: this face matched an enrolled person
    var isHidden: Bool    // effective: obscure this face when rendering / saving?
}

/// A pending photo awaiting human review. Holds the in-memory original (never written to disk)
/// plus per-face decisions; the obscured image is rendered on demand from these.
struct ReviewItem: Identifiable {
    let id: UUID
    let original: CGImage
    var faces: [ReviewFace]

    /// Faces currently obscured.
    var hiddenCount: Int { faces.filter { $0.isHidden }.count }
    /// Enrolled people kept sharp ("M of yours kept" in the trust chip).
    var keptYoursCount: Int { faces.filter { $0.isMatch && !$0.isHidden }.count }
    /// Rects to blur when rendering the obscured image.
    var blurRects: [CGRect] { faces.filter { $0.isHidden }.map { $0.rect } }
}

/// Render the obscured image for display and for saving. Fail-closed is the obscurer's contract
/// (it blurs exactly the rects passed); an empty set returns the original unchanged.
func obscuredImage(for item: ReviewItem, using obscurer: ImageObscuring) -> CGImage? {
    obscurer.obscure(item.original, blurring: item.blurRects)
}
