// MyClick/Review/ReviewGeometry.swift
import CoreGraphics

/// Map a face rect (image pixel coords, top-left origin) to the on-screen rect when the image is
/// shown `scaledToFit` inside `displaySize`. Returns display coords (top-left origin).
func faceOverlayRect(faceRect: CGRect, imageSize: CGSize, in displaySize: CGSize) -> CGRect {
    guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
    let scale = min(displaySize.width / imageSize.width, displaySize.height / imageSize.height)
    let drawnW = imageSize.width * scale, drawnH = imageSize.height * scale
    let offX = (displaySize.width - drawnW) / 2, offY = (displaySize.height - drawnH) / 2
    return CGRect(x: offX + faceRect.minX * scale, y: offY + faceRect.minY * scale,
                  width: faceRect.width * scale, height: faceRect.height * scale)
}

/// Inverse of `faceOverlayRect`'s mapping: a display point (top-left origin) back to a point in image
/// pixel coordinates (top-left origin), for an image shown `scaledToFit` inside `displaySize`. Used to
/// turn a tap on empty photo area into the full-res image coordinate that reverse-detection runs at.
/// Not clamped — a tap in the letterbox margin yields an out-of-bounds image point, which the caller
/// (crop region) clamps.
func imagePoint(fromDisplayPoint p: CGPoint, imageSize: CGSize, displaySize: CGSize) -> CGPoint {
    guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
    let scale = min(displaySize.width / imageSize.width, displaySize.height / imageSize.height)
    guard scale > 0 else { return .zero }
    let drawnW = imageSize.width * scale, drawnH = imageSize.height * scale
    let offX = (displaySize.width - drawnW) / 2, offY = (displaySize.height - drawnH) / 2
    return CGPoint(x: (p.x - offX) / scale, y: (p.y - offY) / scale)
}

/// Inverse of `faceOverlayRect`: a rect in display coords back to image pixel coords (top-left
/// origin), for an image shown `scaledToFit`. Used when a manual marker is dragged/resized in display
/// space and its new image-space rect must be written back. Not clamped to image bounds.
func imageRect(fromDisplayRect r: CGRect, imageSize: CGSize, displaySize: CGSize) -> CGRect {
    guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
    let scale = min(displaySize.width / imageSize.width, displaySize.height / imageSize.height)
    guard scale > 0 else { return .zero }
    let origin = imagePoint(fromDisplayPoint: CGPoint(x: r.minX, y: r.minY),
                            imageSize: imageSize, displaySize: displaySize)
    return CGRect(x: origin.x, y: origin.y, width: r.width / scale, height: r.height / scale)
}

/// Index of the face whose drawn rect contains the tapped display point, or nil. Topmost (last) wins
/// on overlap by iterating in reverse.
func faceIndex(atDisplayPoint p: CGPoint, imageSize: CGSize, displaySize: CGSize, faces: [ReviewFace]) -> Int? {
    for i in faces.indices.reversed() {
        if faceOverlayRect(faceRect: faces[i].rect, imageSize: imageSize, in: displaySize).contains(p) {
            return i
        }
    }
    return nil
}
