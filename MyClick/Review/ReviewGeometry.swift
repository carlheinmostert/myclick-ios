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

/// On-screen centres of a selected manual ellipse's three handles, laid out as a ROW (a small toolbar)
/// directly BELOW the dashed ellipse (build 39, device feedback). All inputs/outputs are in the SAME
/// (fit / display) space as `rect` — the marker applies these directly with `.position(...)`.
///
/// Order, left -> right under the ellipse's bottom edge: MOVE, RESIZE, DELETE. The three are spaced
/// `handleSize + gap` apart on x and centred on `rect.midX`, sitting `bottomGap` (plus half a handle)
/// below `rect.maxY` so the whole row clears the dashed circle.
///
/// Two clamps keep the row on screen (`viewport` is the marker's container — the fit-space display
/// size):
///  - x: the row is shifted so its left/right extent stays within `[handleSize/2, viewport.width -
///    handleSize/2]`. A row wider than the viewport simply centres (best effort).
///  - y (edge case): if the ellipse sits so low that the row's bottom would clip off the screen bottom,
///    the row flips to sit ABOVE the ellipse instead (mirrored `bottomGap` above `rect.minY`). Default
///    placement is BELOW; this only triggers near the bottom edge.
///
/// Pure + unit-tested so the placement is verifiable without a running view. `handleSize`, `gap`, and
/// `bottomGap` are device-tunable from the marker.
func manualHandleRow(rect: CGRect, handleSize: CGFloat, gap: CGFloat, bottomGap: CGFloat, viewport: CGSize)
    -> (move: CGPoint, resize: CGPoint, delete: CGPoint) {
    let step = handleSize + gap                 // centre-to-centre spacing between adjacent handles
    let half = handleSize / 2
    // Vertical placement: default BELOW the ellipse; flip ABOVE only if the below-row would clip the
    // screen bottom (edge case — ellipse very low in frame).
    let belowY = rect.maxY + bottomGap + half
    let aboveY = rect.minY - bottomGap - half
    let rowY = (belowY + half <= viewport.height) ? belowY : aboveY
    // Horizontal placement: centre the three-handle row on the ellipse, then shift so it stays on
    // screen. The row spans from (centreX - step) - half to (centreX + step) + half.
    var centreX = rect.midX
    let leftExtent = centreX - step - half
    if leftExtent < 0 { centreX -= leftExtent }                       // push right onto the screen
    let rightOverflow = (centreX + step + half) - viewport.width
    if rightOverflow > 0 { centreX -= rightOverflow }                 // push left back onto the screen
    // (If the row is wider than the whole viewport, the two shifts fight; we accept a best-effort
    // centre — the row only ever has three small handles, far narrower than any real screen.)
    let move = CGPoint(x: centreX - step, y: rowY)
    let resize = CGPoint(x: centreX, y: rowY)
    let delete = CGPoint(x: centreX + step, y: rowY)
    return (move, resize, delete)
}
