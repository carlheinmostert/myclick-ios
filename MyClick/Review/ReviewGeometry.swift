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

/// The y of the BOTTOM edge of an image shown `scaledToFit` inside `displaySize`, in display coords
/// (top-left origin). The image is centred, so it is letterboxed by `(displayH - drawnH)/2` on top and
/// bottom; the bottom edge sits at `offY + drawnH`. Used by the coral shutter trim (FIX 1) so its flat
/// line rides exactly on the live viewport's bottom seam rather than on a shutter-derived y. Returns
/// `displaySize.height` (the container bottom) if the image size is degenerate, so callers degrade to
/// the container edge rather than a NaN.
func fittedImageBottomY(imageSize: CGSize, in displaySize: CGSize) -> CGFloat {
    guard imageSize.width > 0, imageSize.height > 0 else { return displaySize.height }
    let scale = min(displaySize.width / imageSize.width, displaySize.height / imageSize.height)
    let drawnH = imageSize.height * scale
    let offY = (displaySize.height - drawnH) / 2
    return offY + drawnH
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

/// Inverse of the card's zoom/pan group transform `.scaleEffect(zoom, anchor: .center).offset(pan)`.
///
/// The whole card group (obscured image + face markers + manual ellipses) is scaled about its centre
/// then offset by `pan`, so a fit-space display point `f` maps to the outer card point
/// `card = centre + zoom * (f - centre) + pan` (scale first, then offset — matching the modifier
/// order). A gesture attached to the OUTER, transformed card reports points in that outer space; this
/// undoes the transform to recover the fit-scale display point, which the image mappings
/// (`imagePoint`/`imageRect`/`faceOverlayRect`) then interpret as before. At zoom == 1, pan == .zero
/// it is the identity. Pure + tested so the reverse-detect tap and manual-ellipse move/resize land on
/// the correct image point at any zoom/pan.
func fitPoint(fromCardPoint p: CGPoint, zoom: CGFloat, pan: CGSize, displaySize: CGSize) -> CGPoint {
    guard zoom > 0 else { return p }
    let cx = displaySize.width / 2, cy = displaySize.height / 2
    return CGPoint(x: cx + (p.x - pan.width - cx) / zoom,
                   y: cy + (p.y - pan.height - cy) / zoom)
}

/// Clamp a zoom-pan offset so the scaled content can only ever move to reveal parts of ITSELF —
/// never past its own edges into the surrounding black (build 38). At scale `zoom` the content
/// measures `zoom * contentSize`; the pannable half-range per axis is the overhang beyond the
/// viewport, halved: `max(0, (zoom*contentSize - viewportSize) / 2)`. `pan.x` / `pan.y` are clamped
/// to `[-halfRange, +halfRange]`. When the scaled content is SMALLER than the viewport on an axis
/// (e.g. a letterboxed photo, or zoom == 1), that axis's half-range is 0, so the pan is pinned to 0
/// (centred) on it. Pure + unit-tested so the tether holds at any zoom without a running view.
func clampPan(_ pan: CGSize, zoom: CGFloat, contentSize: CGSize, viewportSize: CGSize) -> CGSize {
    let halfX = max(0, (zoom * contentSize.width - viewportSize.width) / 2)
    let halfY = max(0, (zoom * contentSize.height - viewportSize.height) / 2)
    return CGSize(width: min(halfX, max(-halfX, pan.width)),
                  height: min(halfY, max(-halfY, pan.height)))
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

/// On-screen centres of a selected manual ellipse's three handles, placed OFF the dashed circle so a
/// finger on a handle never covers the ellipse it controls (build 35). All inputs/outputs are in the
/// SAME (fit / display) space as `rect` — the marker applies these directly with `.position(...)`.
///
/// Layout, with `outset` pushing each handle clear of the perimeter:
///  - move:   top-CENTRE, lifted `outset` above the top edge (drag to reposition the ellipse).
///  - delete: top-TRAILING corner, pushed out by `outset` on both axes (tap to remove).
///  - resize: bottom-TRAILING corner, pushed out by `outset` on both axes (drag to resize).
/// Move sits on the opposite side (top vs bottom-right) from resize so the two drag targets never
/// coincide. Pure + unit-tested so the placement is verifiable without a running view. `outset` is the
/// gap from the ellipse edge to each handle CENTRE; the marker passes `handleSize/2 + gap` so the
/// handle's near edge clears the circle. Device-tunable via that value.
func manualHandleCenters(rect: CGRect, outset: CGFloat)
    -> (move: CGPoint, resize: CGPoint, delete: CGPoint) {
    let move = CGPoint(x: rect.midX, y: rect.minY - outset)
    let delete = CGPoint(x: rect.maxX + outset, y: rect.minY - outset)
    let resize = CGPoint(x: rect.maxX + outset, y: rect.maxY + outset)
    return (move, resize, delete)
}
