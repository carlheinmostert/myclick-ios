// MyClick/Review/ZoomableImageView.swift
import SwiftUI
import UIKit

/// A native `UIScrollView` + `UIImageView` that renders the current obscured review card and gives it
/// the Apple-Photos zoom/pan feel (build 42): pinch-zoom with rubber-band, momentum pan, double-tap to
/// toggle fit <-> ~2.5x centred on the tap. It replaces the old hand-rolled SwiftUI
/// `scaleEffect(zoom)/offset(pan)/clampPan` card, which slipped past the top edge and felt jarring.
///
/// At `minimumZoomScale == 1` the image aspect-fits the card; `maximumZoomScale == 5` (spec §2/§7).
/// The scroll view centres the image via the standard `scrollViewDidZoom` content-inset trick, so a
/// letterboxed or partly-zoomed photo always sits centred rather than pinned to a corner.
///
/// It PUBLISHES the live geometry back to SwiftUI through `@Binding var transform`: the image view's
/// frame in the card's coordinate space plus the current zoom scale, updated on every zoom/scroll. The
/// SwiftUI marker overlay reads that to stay glued to the photo; the rest of the review UI reads
/// `zoomScale` for zoom-mode (fade the triage controls, show the reset button). `resetToken` lets
/// SwiftUI command a fit reset (the top-right reset-zoom button / a jump to another card).
///
/// GESTURE OWNERSHIP (build 43). The single hard rule: NOTHING full-area and hit-testing may sit above
/// the scroll view, or it swallows the pinch and zoom dies (build 42's regression). So pinch / pan /
/// double-tap stay the scroll view's own NATIVE recognisers, always enabled. The single-tap (face
/// toggle / reverse-detect / deselect) and the single-finger triage SWIPE (save / discard / skip / undo)
/// are added here as COEXISTING UIKit recognisers ON the scroll view, coordinated by this view's
/// `Coordinator` acting as `UIGestureRecognizerDelegate`:
///  - the TAP fires only on a non-double tap and never blocks pinch/pan;
///  - the TRIAGE PAN is single-finger (`maximumNumberOfTouches = 1`), declares
///    `shouldRecognizeSimultaneouslyWith == true` so the 2-finger pinch is never blocked, and only ACTS
///    while `zoomScale == 1` (it is disabled the moment the card is zoomed, so the scroll view's own pan
///    takes over). It reports live translation to SwiftUI so the drag preview tracks the finger, and on
///    end hands the release offset to the existing commit path so the exit animation continues from it.
struct ZoomableImageView: UIViewRepresentable {
    /// The obscured card render (the cached image ReviewView already computes). At fit it is pixel-
    /// identical to what every other path shows.
    let image: CGImage
    /// The image's intrinsic pixel size (top-left origin), published in the transform for the overlay.
    let imageSize: CGSize
    /// The deepest pinch-in. Spec §2/§7: 5x.
    let maxZoom: CGFloat
    /// The zoom level a double-tap toggles to (centred on the tap), and fit otherwise.
    let doubleTapZoom: CGFloat
    /// Live geometry published back to SwiftUI for the overlay + zoom-mode UI.
    @Binding var transform: ScrollTransform
    /// Bump to command a fit reset (reset-zoom button, jump-to-card). The coordinator animates to fit
    /// when this changes.
    let resetToken: Int
    /// A single tap on the photo, in the scroll view's BOUNDS (card) coordinate space. ReviewView maps
    /// it to image-px through the published transform and routes face toggle / reverse-detect / deselect.
    /// Fires only when the tap is NOT part of a double-tap (the double-tap is required to fail first).
    var onTap: (CGPoint) -> Void = { _ in }
    /// Live single-finger triage translation (card space), reported on every change while at fit. Drives
    /// the SwiftUI drag preview (save fold / discard pixelation / drag offset).
    var onTriageChanged: (CGSize) -> Void = { _ in }
    /// The triage gesture ended at fit; the value is the RELEASE translation. ReviewView commits the
    /// resolved action seeded with this offset so the exit animation continues from where the finger let
    /// go (the swipe path matches the button path otherwise).
    var onTriageEnded: (CGSize) -> Void = { _ in }
    /// The triage gesture was cancelled (e.g. a pinch began mid-drag). ReviewView springs the drag back.
    var onTriageCancelled: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = maxZoom
        scroll.bouncesZoom = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.backgroundColor = .clear
        scroll.decelerationRate = .normal

        // The image view's FRAME is sized to the aspect-fit rect (not the whole card) and the bitmap
        // fills it (scaleToFill), so `imageView.frame` IS the drawn image at zoom 1. The scroll then
        // scales/offsets that frame; the overlay maps straight through it. This is the canonical
        // Apple-Photos pattern and keeps `drawnImageFrameInScroll` a trivial coordinate conversion.
        let imageView = UIImageView(image: UIImage(cgImage: image))
        imageView.contentMode = .scaleToFill
        imageView.isUserInteractionEnabled = true
        scroll.addSubview(imageView)
        context.coordinator.imageView = imageView
        context.coordinator.scrollView = scroll

        // Double-tap toggles fit <-> doubleTapZoom centred on the tap, native + animated.
        let doubleTap = UITapGestureRecognizer(target: context.coordinator,
                                               action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        context.coordinator.doubleTap = doubleTap

        // Single tap (build 43): face toggle / reverse-detect / deselect. Required to wait for the
        // double-tap to FAIL so a double-tap-zoom doesn't also fire a single tap. Its delegate lets it
        // coexist with the scroll view's own recognisers; it does not block pinch/pan.
        let singleTap = UITapGestureRecognizer(target: context.coordinator,
                                               action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        singleTap.delegate = context.coordinator
        scroll.addGestureRecognizer(singleTap)
        context.coordinator.singleTap = singleTap

        // Triage swipe (build 43): a single-finger pan ADDED to the scroll view (NOT a SwiftUI overlay,
        // which would have to sit full-area above the scroll view and would swallow the pinch — the
        // build-42 regression). `maximumNumberOfTouches = 1` keeps it 1-finger so it never collides with
        // the 2-finger pinch; its delegate returns `shouldRecognizeSimultaneouslyWith == true` so the
        // pinch is never blocked, and the recogniser only ACTS while `zoomScale == 1` (see the handler,
        // which bails when zoomed and lets the scroll view's own pan run). It reports live translation to
        // SwiftUI and, on end, hands the release offset to ReviewView's commit path.
        let triagePan = UIPanGestureRecognizer(target: context.coordinator,
                                               action: #selector(Coordinator.handleTriagePan(_:)))
        triagePan.maximumNumberOfTouches = 1
        triagePan.delegate = context.coordinator
        scroll.addGestureRecognizer(triagePan)
        context.coordinator.triagePan = triagePan

        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        scroll.maximumZoomScale = maxZoom
        // Swap the bitmap if the obscured render changed (toggle / manual edit / new card). Replacing
        // the image keeps the current zoom unless the IMAGE IDENTITY changed (new card), which the
        // coordinator detects to reset to fit.
        context.coordinator.update(parent: self, image: image, imageSize: imageSize,
                                   doubleTapZoom: doubleTapZoom, resetToken: resetToken)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        private var parent: ZoomableImageView
        weak var scrollView: UIScrollView?
        var imageView: UIImageView?
        var doubleTap: UITapGestureRecognizer?
        var singleTap: UITapGestureRecognizer?
        var triagePan: UIPanGestureRecognizer?
        /// True between a triage pan's first reported translation and its end/cancel, so a pinch that
        /// begins mid-drag can cancel the in-flight triage exactly once (without re-cancelling).
        private var triageActive = false
        /// True only while `update(...)` (reached from `updateUIView`) runs. `layoutForFit`'s
        /// `setZoomScale(_, animated: false)` can SYNCHRONOUSLY fire `scrollViewDidZoom` -> `publishLive`;
        /// during a SwiftUI view-update pass a synchronous binding write would be "modifying state during
        /// view update", so while this flag is set `publishLive` defers like `publish` does. Off the hot
        /// gesture path the live/deferred distinction is invisible.
        private var isInViewUpdate = false

        private var lastResetToken: Int
        private var lastImageSize: CGSize = .zero
        private var lastBoundsSize: CGSize = .zero
        /// The double-tap target scale, refreshed from the representable on every `updateUIView` so the
        /// gesture handler always sees the latest value.
        private var doubleTapZoom: CGFloat

        init(_ parent: ZoomableImageView) {
            self.parent = parent
            self.lastResetToken = parent.resetToken
            self.doubleTapZoom = parent.doubleTapZoom
        }

        /// Called from `updateUIView`. Swaps the bitmap, relays out on a size/image change, and honours
        /// a reset-token bump by animating back to fit. Also refreshes the published binding target so
        /// the async `publish` writes to the current binding.
        func update(parent: ZoomableImageView, image: CGImage, imageSize: CGSize, doubleTapZoom: CGFloat, resetToken: Int) {
            self.parent = parent
            self.doubleTapZoom = doubleTapZoom
            guard let scroll = scrollView, let imageView = imageView else { return }
            // Guard any SYNCHRONOUS scrollViewDidZoom (from layoutForFit's animated:false setZoomScale)
            // so its publishLive defers rather than writing the binding during this view-update pass.
            isInViewUpdate = true
            defer { isInViewUpdate = false }

            let imageChanged = imageView.image?.cgImage !== image
            if imageChanged { imageView.image = UIImage(cgImage: image) }

            // A new CARD (image size change) or the first layout resets to fit. A pure obscured-render
            // swap at the SAME size (toggle / manual edit) keeps the current zoom.
            let sizeChanged = imageSize != lastImageSize
            let boundsChanged = scroll.bounds.size != lastBoundsSize

            if sizeChanged || boundsChanged {
                lastImageSize = imageSize
                lastBoundsSize = scroll.bounds.size
                layoutForFit(scroll: scroll, imageView: imageView)
            }

            if resetToken != lastResetToken {
                lastResetToken = resetToken
                scroll.setZoomScale(1, animated: true)
                // Re-centre after the reset settles; scrollViewDidZoom also fires during the animation.
            }

            publish()
        }

        /// Size the image view's frame to the aspect-fit rect of the bitmap inside the card and pin the
        /// zoom to 1. Because the image view fills its frame (scaleToFill) and the frame IS the
        /// aspect-fit rect, `imageView.frame` is the drawn image. The content size is the same rect; the
        /// centring inset then floats it centred in the viewport.
        private func layoutForFit(scroll: UIScrollView, imageView: UIImageView) {
            scroll.setZoomScale(1, animated: false)
            scroll.contentInset = .zero
            let bounds = scroll.bounds.size
            guard bounds.width > 0, bounds.height > 0 else { return }
            let fit = aspectFitRect(imageSize: lastImageSize, in: bounds)
            imageView.frame = CGRect(origin: .zero, size: fit.size)
            scroll.contentSize = fit.size
            centreContent(scroll)
            syncScrollEnabled(scroll)
        }

        /// FIT/ZOOM ownership of the single-finger drag (issue C). At fit the scroll view's OWN pan must
        /// NOT swallow the single-finger drag, or the triage swipe never fires (it does even when the
        /// content fits the viewport). So we DISABLE the scroll view's pan at fit, leaving the triage
        /// `UIPanGestureRecognizer` to own the 1-finger drag; the moment the card is zoomed past fit we
        /// re-enable scrolling so the scroll view pans and the triage pan bails (it already gates on
        /// `zoomScale <= min`). PINCH is the `pinchGestureRecognizer` + min/max zoom scales — independent
        /// of `isScrollEnabled` — so zoom still works while scrolling is disabled. Called whenever the
        /// zoom scale may have crossed the fit threshold (layout, didZoom, didEndZooming).
        private func syncScrollEnabled(_ scroll: UIScrollView) {
            scroll.isScrollEnabled = scroll.zoomScale > scroll.minimumZoomScale + 0.001
        }

        // MARK: UIScrollViewDelegate

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centreContent(scrollView)
            syncScrollEnabled(scrollView)   // re-enable scroll-pan the instant the zoom crosses past fit (issue C)
            publishLive()                   // markers track the LIVE pinch, not a frame behind (issue B)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            publishLive()                   // markers track the LIVE pan, not a frame behind (issue B)
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            syncScrollEnabled(scrollView)   // settle the fit/zoom scroll ownership at the end of a pinch (issue C)
            publishLive()
        }

        /// Standard content-inset centring: when the (zoomed) content is smaller than the viewport on
        /// an axis, inset it so it sits centred rather than pinned to a corner.
        private func centreContent(_ scroll: UIScrollView) {
            let viewport = scroll.bounds.size
            let content = scroll.contentSize
            let insetX = max(0, (viewport.width - content.width) / 2)
            let insetY = max(0, (viewport.height - content.height) / 2)
            scroll.contentInset = UIEdgeInsets(top: insetY, left: insetX, bottom: insetY, right: insetX)
        }

        /// The DRAWN image's frame in the SCROLL's bounds (card) coordinate space. Because the image
        /// view fills its frame and that frame is the aspect-fit rect, `imageView.frame` (reported in
        /// content coordinates, already scaled by the live zoom) IS the drawn image; converting to the
        /// scroll's bounds is just `-contentOffset + contentInset`. This folds in zoom, pan, and the
        /// centring insets — exactly what the overlay needs.
        private func drawnImageFrameInScroll(_ scroll: UIScrollView, _ imageView: UIImageView) -> CGRect {
            let ivFrame = imageView.frame   // content-space, scaled by zoomScale
            return CGRect(x: ivFrame.minX - scroll.contentOffset.x + scroll.contentInset.left,
                          y: ivFrame.minY - scroll.contentOffset.y + scroll.contentInset.top,
                          width: ivFrame.width, height: ivFrame.height)
        }

        /// The live transform RIGHT NOW (drawn image frame in card space + zoom scale), or nil if the
        /// view isn't laid out yet.
        private func currentTransform() -> ScrollTransform? {
            guard let scroll = scrollView, let imageView = imageView, lastImageSize.width > 0 else { return nil }
            let frame = drawnImageFrameInScroll(scroll, imageView)
            return ScrollTransform(imageFrameInCard: frame, imageSize: lastImageSize, zoomScale: scroll.zoomScale)
        }

        /// Publish the transform from a GESTURE-DRIVEN delegate callback (scrollViewDidZoom/Scroll/
        /// EndZooming), SYNCHRONOUSLY (issue B). These callbacks fire on the main thread DURING the
        /// user's pinch/pan — NOT inside a SwiftUI view-update pass — so writing the binding straight
        /// away is safe and, crucially, keeps the marker overlay GLUED to the photo frame-for-frame. The
        /// old code routed EVERY publish through `DispatchQueue.main.async`, which deferred the write by a
        /// runloop tick: the overlay then rendered the PREVIOUS frame's transform and the markers visibly
        /// lagged/floated behind the photo during a pinch. The equality guard still makes a no-op cheap.
        func publishLive() {
            guard let t = currentTransform(), t != parent.transform else { return }
            if isInViewUpdate {
                // Reached synchronously from a view-update pass (layoutForFit): defer to avoid mutating
                // SwiftUI state mid-update.
                DispatchQueue.main.async { [weak self] in self?.parent.transform = t }
            } else {
                parent.transform = t
            }
        }

        /// Publish the transform from a NON-gesture path (the initial `update(...)` reached during
        /// `updateUIView`). Here a synchronous write WOULD be "modifying state during view update", so it
        /// is deferred one runloop tick. Used only off the hot gesture path, so the one-tick lag is
        /// invisible.
        func publish() {
            guard let t = currentTransform(), t != parent.transform else { return }
            DispatchQueue.main.async { [weak self] in self?.parent.transform = t }
        }

        @objc func handleDoubleTap(_ gr: UITapGestureRecognizer) {
            guard let scroll = scrollView else { return }
            if scroll.zoomScale > scroll.minimumZoomScale + 0.001 {
                scroll.setZoomScale(scroll.minimumZoomScale, animated: true)
            } else {
                let target = min(scroll.maximumZoomScale, doubleTapZoom)
                let point = gr.location(in: imageView)
                scroll.zoom(to: zoomRect(scroll: scroll, scale: target, center: point), animated: true)
            }
        }

        /// The content rect to zoom to so `center` (in image-view coords) ends up centred at `scale`.
        private func zoomRect(scroll: UIScrollView, scale: CGFloat, center: CGPoint) -> CGRect {
            let size = CGSize(width: scroll.bounds.width / scale, height: scroll.bounds.height / scale)
            return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                          width: size.width, height: size.height)
        }

        // MARK: single tap + triage swipe (build 43)

        /// A single tap on the photo. Forwards the tap point in the scroll view's BOUNDS (card) space;
        /// ReviewView maps it to image-px and routes the face toggle / reverse-detect / deselect. The
        /// SwiftUI marker overlay sits above and consumes taps that land on a manual ellipse / handle
        /// FIRST (its hit area is the marker shape only, never full-area), so only empty-area and
        /// detected-marker taps reach here.
        @objc func handleSingleTap(_ gr: UITapGestureRecognizer) {
            guard let scroll = scrollView else { return }
            parent.onTap(gr.location(in: scroll))
        }

        /// The single-finger triage swipe. Acts only at FIT (`zoomScale == 1`); when zoomed it does
        /// nothing here and the scroll view's own pan moves the photo. Reports live translation so the
        /// SwiftUI drag preview tracks the finger, and hands the release offset to ReviewView on end so
        /// the exit animation continues from where the finger let go.
        @objc func handleTriagePan(_ gr: UIPanGestureRecognizer) {
            guard let scroll = scrollView else { return }
            // Only triage at fit. When zoomed, the scroll view pans; we report nothing.
            guard scroll.zoomScale <= scroll.minimumZoomScale + 0.001 else { return }
            let t = gr.translation(in: scroll)
            let offset = CGSize(width: t.x, height: t.y)
            switch gr.state {
            case .began, .changed:
                triageActive = true
                parent.onTriageChanged(offset)
            case .ended:
                if triageActive { parent.onTriageEnded(offset) }
                triageActive = false
            case .cancelled, .failed:
                if triageActive { parent.onTriageCancelled() }
                triageActive = false
            default:
                break
            }
        }

        // MARK: UIGestureRecognizerDelegate

        /// Let the tap and the triage pan coexist with the scroll view's OWN recognisers (pinch, the
        /// scroll's pan, double-tap) — critically with the PINCH, so a 2-finger pinch is never blocked by
        /// the 1-finger triage pan. Returning true here is what keeps native zoom alive.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
