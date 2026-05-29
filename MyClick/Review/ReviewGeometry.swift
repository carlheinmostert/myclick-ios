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
