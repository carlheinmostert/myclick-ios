// MyClick/Review/ReviewView.swift
import SwiftUI
import CoreGraphics

/// The SINGLE SOURCE OF TRUTH for how long a review action's exit/entry animation takes (FIX 3).
/// Save, Discard, Skip, and Undo each complete their full animation in EXACTLY `total` seconds, so the
/// four actions feel like one family (Undo previously snapped in at ~0.3s and felt out of step). Each
/// action keeps its own FEEL (the save/skip eases, the discard pour, the undo spring) but is scaled to
/// fit this shared total. Device-tunable: change this one value to retune every action's pace at once.
enum ReviewActionTiming {
    /// Total duration of every review action's exit/entry animation. One number, tuned on device.
    static let total: Double = 0.42
}

/// Captures the on-screen centre of the folder ("Save") glyph so the save animation can fly the
/// card to the real control rather than a guessed offset. The folder control tags itself with an
/// .anchorPreference(bounds); the ZStack resolves it against its own coordinate space.
private struct FolderCenterKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Captures the on-screen centre of the trash ("Discard") glyph so the discard pour can terminate
/// exactly where the trash now sits at the bottom edge (CHANGE 2).
private struct TrashCenterKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Captures the on-screen centre of the Skip (clock) glyph so the skip animation can shrink the card
/// INTO the real Skip control rather than lifting it to the back (CHANGE 2). Mirrors the
/// folder/trash anchor pattern.
private struct SkipCenterKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Captures the on-screen centre of the Undo glyph so the restored card can grow OUT of the real
/// Undo control — the exact mirror of save folding INTO the folder (FIX 3). Mirrors the
/// folder/trash/skip anchor pattern.
private struct UndoCenterKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Identifies the inputs to the focus card's obscured render (FIX 4). The cache is rebuilt only when
/// this changes: the item's identity OR its blur set (the rects that feed the SegmentationObscurer).
/// `blurRects` already captures every face mutation that affects the render — toggle, manual add,
/// manual move/resize, remove — so a pan/zoom that touches NONE of these keeps the cached image.
private struct ObscuredCacheKey: Equatable {
    let id: UUID
    let blurRects: [CGRect]
}

struct ReviewView: View {
    @ObservedObject var queue: ReviewQueue
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var drag: CGSize = .zero
    // The currently SELECTED manual ellipse (build 35). Only the selected manual face shows the three
    // off-circle handles (move / resize / delete); every other manual face renders as a plain dashed
    // ellipse. A tap on a manual ellipse selects it (see handleTap); a tap on empty space deselects;
    // deleting clears it so no dangling id survives. Reset to nil whenever the focus card changes.
    @State private var selectedManualFaceId: UUID?
    // Zoom/pan (build 31): a single transform on the whole card group (image + face markers + manual
    // ellipses) so they stay perfectly aligned at any zoom. `zoom`/`pan` are the committed values;
    // the *InProgress accumulators hold the live magnify/pan deltas so the gesture tracks the finger
    // without re-reading the committed state mid-gesture. The effective transform is
    // `.scaleEffect(zoom * magnifyInProgress).offset(pan + panInProgress)` (see liveZoom/livePan).
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var magnifyInProgress: CGFloat = 1   // live magnify factor during a pinch (1 at rest)
    @State private var panInProgress: CGSize = .zero    // live pan delta during a zoomed drag (.zero at rest)
    // True once a pinch has been seen during the CURRENT card drag gesture (FIX 3). A pinch (or any
    // live zoom > 1) must never let the simultaneous one-finger drift fire a triage at the fit->zoom
    // transition. Reset at the start of a fresh drag (first onChanged after a release).
    @State private var pinchedThisGesture = false
    @State private var dragInFlight = false             // tracks "between first onChanged and onEnded" for pinch-reset timing
    @State private var commitTick = 0
    // Monotonic generation stamped at the START of every commit(_:) and in the undo branch (FIX 5).
    // Each deferred queue mutation (save/skip/discard completions, asyncAfter) captures the value at
    // staging time and bails if a newer action has since fired, so a stale completion can never
    // double-mutate the queue (e.g. Undo mid-skip would otherwise re-skip the restored card).
    @State private var commitGeneration = 0
    @State private var committedFeedback: SensoryFeedback = .success
    @State private var shatterImage: CGImage?     // non-nil while the discard animation plays
    @State private var pixLevels: [CGImage] = []   // pre-rendered fine->coarse pixelated copies of the current card (CHANGE 2)
    // Cached obscured render for the focus card (FIX 4). Computing the feathered SegmentationObscurer
    // blur is expensive; calling queue.obscured(item) in the card body re-ran it on EVERY pan/zoom
    // frame, which stuttered. We render it ONCE into `obscuredCache` and reuse it, recomputing only
    // when the cache key changes — i.e. on item.id change AND whenever the item's blur set changes
    // (toggle / manual add / manual move-resize / remove, all of which alter `blurRects`).
    @State private var obscuredCache: CGImage?
    @State private var obscuredCacheKey: ObscuredCacheKey?
    @State private var discardInitialOffset: CGSize = .zero  // the card's drag at the discard commit, handed to the pour (CHANGE 3)
    @State private var discardInitialScale: CGFloat = 1       // the card's live scale at the discard commit, handed to the pour so it continues the shrink (FIX 2)
    @State private var exitOffset: CGSize = .zero // the outgoing card flies here, then the queue mutates
    @State private var exitScale: CGFloat = 1
    @State private var exitOpacity: CGFloat = 1    // outgoing card fades slightly as it recedes (skip-to-back, CHANGE 4)
    @State private var entryOffset: CGSize = .zero // an INCOMING card flies in from here (undo grow-out, FIX 3)
    @State private var entryScale: CGFloat = 1      // an INCOMING card grows from here (undo: starts small at the Undo glyph, FIX 3)
    @State private var undoInFlight = false         // true between staging an undo entry and its spring settling; guards the id-reset from clobbering the entry transform (FIX 3)
    @State private var saveFold: CGFloat = 0       // 0 = open card, 1 = folded to a packet. Driven LIVE by a leftward drag and ANIMATED to 1 on commit (CHANGE 1)
    @State private var folderBump = false          // folder target gives a small acknowledging bump on landing
    @State private var trashBump = false           // trash target bumps as the discard pour lands
    @State private var skipBump = false            // Skip control bumps as the card tucks to the back (CHANGE 4)
    @State private var undoBump = false            // Undo control bumps as the restored card slides in (CHANGE 5)
    @State private var showSaveError = false        // drives the save-failure alert (FIX 6)
    @State private var cardSize: CGSize = UIScreen.main.bounds.size  // captured from the card's GeometryReader
    @State private var reviewedCount = 0          // controls fade once the user is fluent
    @State private var rootSize: CGSize = UIScreen.main.bounds.size  // ZStack size, for screen-centre math
    @State private var folderCenter: CGPoint = .zero   // live on-screen centre of the folder glyph (CHANGE 1 target)
    @State private var trashCenter: CGPoint = .zero    // live on-screen centre of the trash glyph (CHANGE 2 pour endpoint)
    @State private var skipCenter: CGPoint = .zero     // live on-screen centre of the Skip glyph (CHANGE 2 absorb target)
    @State private var undoCenter: CGPoint = .zero     // live on-screen centre of the Undo glyph (FIX 3 grow-out origin)
    private let threshold: CGFloat = 90   // tune on device
    private let fluentAfter = 6           // controls quieten once this many cards reviewed

    // Zoom feel constants (build 31). Sensible defaults; device-tuned in the morning.
    private let minZoom: CGFloat = 1      // fit
    private let maxZoom: CGFloat = 5      // deepest pinch-in (spec §2 / §7)
    private let doubleTapZoom: CGFloat = 2.5  // the zoomed level a double-tap toggles to
    /// Effective (live) zoom = committed zoom times the in-progress pinch factor, clamped.
    private var liveZoom: CGFloat { min(maxZoom, max(minZoom, zoom * magnifyInProgress)) }
    /// True whenever the card is zoomed past fit (build 39). Zooming in is an INSPECT/FIX mode: the
    /// four triage controls fade out + go non-interactive, the trust chip hides, and a reset-zoom
    /// button appears top-right. A tiny epsilon avoids flicker at the exact fit boundary.
    private var zoomed: Bool { liveZoom > minZoom + 0.001 }
    /// Effective (live) pan = committed pan plus the in-progress drag delta. Forced to .zero at fit
    /// so a fit-scale card is never offset.
    private var livePan: CGSize {
        guard liveZoom > 1 else { return .zero }
        return CGSize(width: pan.width + panInProgress.width, height: pan.height + panInProgress.height)
    }
    /// How far above the bottom safe-area inset the Discard (trash) glyph sits in DECK mode (no
    /// carousel), and where the discard pour terminates there. The control's `.padding(.bottom,)`
    /// reads this so the pour endpoint (resolved from the TrashCenterKey anchor) coincides. Device-
    /// tunable.
    static let discardTrashBottomInset: CGFloat = 12

    /// The Exposé carousel band (CHANGE 1): the `UpcomingStrip` is `carouselHeight` tall and sits
    /// `carouselBottomPad` above the safe-area bottom. The Discard control's bottom padding in Exposé
    /// is raised to clear this band plus a gap, so Discard sits ABOVE the carousel (not embedded in
    /// it). The pour follows automatically via the resolved trash anchor. Device-tunable.
    static let carouselHeight: CGFloat = 64
    static let carouselBottomPad: CGFloat = 24
    static let discardGapAboveCarousel: CGFloat = 14

    /// Bottom padding for the Discard control. In Exposé it clears the carousel band (so Discard
    /// floats above it); in Deck mode it sits at the bottom edge.
    private var discardBottomInset: CGFloat {
        settings.cardAdvanceStyle == .expose
            ? ReviewView.carouselBottomPad + ReviewView.carouselHeight + ReviewView.discardGapAboveCarousel
            : ReviewView.discardTrashBottomInset
    }

    /// Index into `pixLevels` of the "standard" block size (w/24) — the drag-end / pour-start hinge
    /// (CHANGE 2). The drag ramps the block size UP across levels 0...this (w/48 -> w/24); the pour
    /// starts here and coarsens through the tail (w/24 -> w/13 -> w/7). One source of truth shared by
    /// the drag preview, the level-selection mapping, and the pour.
    static let discardStandardLevel = 2

    /// The action the current drag would commit to right now (drives the armed pulse).
    private var activeCue: SwipeAction { swipeAction(translation: drag, threshold: threshold) }

    /// The cards that sit BEHIND the focus card in Deck mode (CHANGE 2: index-based). Everything in
    /// the tray except the current item, in tray order starting just after it, so the deck shows the
    /// items the user will reach next rather than always the head of the queue.
    private var deckBehind: [ReviewItem] {
        guard queue.items.indices.contains(queue.currentIndex) else { return Array(queue.items.dropFirst()) }
        let after = queue.items[(queue.currentIndex + 1)...]
        let before = queue.items[..<queue.currentIndex]
        return Array(after) + Array(before)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if queue.count > 0 {
                CardStackBackground(
                    style: settings.cardAdvanceStyle,
                    upcoming: deckBehind,
                    render: { item in queue.obscured(item).map { Image(decorative: $0, scale: 1, orientation: .up) } }
                )
            }
            if let item = queue.current {
                // Hide the live card while the shatter plays, so we don't see it sitting under the burst.
                if shatterImage == nil { card(for: item) }
                // Exposé carousel (CHANGE 2): the bottom SCRUBBER. Pinned at the very bottom, it shows
                // every item still in the tray with the current one ringed; dragging along it jumps the
                // big review card to whichever photo you land on (no reorder). Deck mode adds nothing
                // here.
                if settings.cardAdvanceStyle == .expose, queue.count > 1 {
                    VStack {
                        Spacer()
                        // GeometryReader hands the strip its usable width so the fit-to-width thumb
                        // sizing (ScrubberLayout) lays the WHOLE tray within the screen — never wider,
                        // so the side controls stay on screen at any count (CHANGE 1).
                        GeometryReader { proxy in
                            UpcomingStrip(
                                items: queue.items,
                                currentIndex: queue.currentIndex,
                                availableWidth: proxy.size.width,
                                // Supply the full-res obscured CGImage; the strip caches a downscaled
                                // thumbnail per item so a scrub does no per-frame blur (FIX 1).
                                obscured: { item in queue.obscured(item) },
                                onScrub: { queue.jumpTo($0) }
                            )
                        }
                        .frame(height: ReviewView.carouselHeight)
                        .padding(.bottom, ReviewView.carouselBottomPad)
                    }
                }
                // Zoom is an inspect/fix mode (build 39): the four triage controls fade out and stop
                // taking taps while zoomed, so the only things live are pan / pinch / tap-to-add-face /
                // the ellipse handles / the scrubber / the reset-zoom + close buttons.
                directionalControls
                    .opacity(zoomed ? 0 : 1)
                    .allowsHitTesting(!zoomed)
                    .animation(.easeInOut(duration: 0.2), value: zoomed)
            } else {
                emptyState
            }
            header
            if let img = shatterImage {
                DiscardShatter(image: img, displaySize: cardSize, trashCenter: trashCenter,
                               initialOffset: discardInitialOffset, pixLevels: pixLevels,
                               standardLevel: ReviewView.discardStandardLevel,
                               initialScale: discardInitialScale) {
                    // The shatter IS the discard exit: mutate the queue only when the pour lands.
                    queue.discard()
                    shatterImage = nil
                    drag = .zero
                    entryOffset = .zero; entryScale = 1   // ensure the next card is un-offset/un-scaled after a discard (FIX 3)
                    discardInitialOffset = .zero
                    discardInitialScale = 1               // reset so the next card starts the pour from full size (FIX 2)
                    reviewedCount += 1
                    // Trash target bumps as the blocks land in it.
                    trashBump = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { trashBump = false }
                }
                .ignoresSafeArea()
            }
        }
        // Resolve the folder + trash glyph anchors into this ZStack's coordinate space, and track
        // the ZStack size, so the save animation targets the real folder centre (CHANGE 1) and the
        // discard pour terminates at the real trash centre (CHANGE 2). DiscardShatter ignores the
        // safe area, so the resolved centre (which already includes any safe-area inset) is the
        // authoritative endpoint shared by both.
        .backgroundPreferenceValue(FolderCenterKey.self) { folderAnchor in
            GeometryReader { proxy in
                let size = proxy.size
                let folder = folderAnchor.map { proxy[$0].center } ?? .zero
                Color.clear
                    .backgroundPreferenceValue(TrashCenterKey.self) { trashAnchor in
                        let trash = trashAnchor.map { proxy[$0].center } ?? .zero
                        Color.clear
                            .backgroundPreferenceValue(SkipCenterKey.self) { skipAnchor in
                                let skip = skipAnchor.map { proxy[$0].center } ?? .zero
                                Color.clear
                                    .backgroundPreferenceValue(UndoCenterKey.self) { undoAnchor in
                                        let undo = undoAnchor.map { proxy[$0].center } ?? .zero
                                        Color.clear
                                            .onAppear { undoCenter = undo }
                                            .onChange(of: undo) { _, newValue in undoCenter = newValue }
                                    }
                                    .onAppear { skipCenter = skip }
                                    .onChange(of: skip) { _, newValue in skipCenter = newValue }
                            }
                            .onAppear { trashCenter = trash }
                            .onChange(of: trash) { _, newValue in trashCenter = newValue }
                    }
                    .onAppear { rootSize = size; folderCenter = folder }
                    .onChange(of: size) { _, newValue in rootSize = newValue }
                    .onChange(of: folder) { _, newValue in folderCenter = newValue }
            }
        }
        // Armed pulse: a soft tap the instant a drag crosses into an actionable zone, so you
        // know you can let go. Fires on any change into a non-.none cue.
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: activeCue) { _, newValue in
            newValue != .none
        }
        // Commit pulse: a distinct feedback flavour per accepted action.
        .sensoryFeedback(trigger: commitTick) { _, _ in committedFeedback }
        // Surface save failures with no silent fallback (FIX 6). Mirrors the viewfinder's lastError
        // alert: the failed item is still in the tray (sharp), so the user can simply retry.
        .onChange(of: queue.lastError) { _, newValue in showSaveError = (newValue != nil) }
        .alert("Couldn't save", isPresented: $showSaveError) {
            Button("OK") { queue.lastError = nil }
        } message: {
            Text(queue.lastError ?? "")
        }
    }

    // MARK: header (counter + exit + trust chip + reset-zoom)
    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                // Close X — ALWAYS visible (build 39).
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.title3.bold()).foregroundStyle(.white)
                        .padding(10).background(.black.opacity(0.4), in: Circle())
                }
                Spacer()
                if queue.count > 0 {
                    Text("\(queue.count) to review").font(.subheadline).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.4), in: Capsule())
                }
                // Reset-zoom — TOP-RIGHT, opposite the close X (build 39). Visible ONLY while zoomed;
                // tapping animates back to fit. Double-tap-to-toggle-fit stays the shortcut.
                if zoomed {
                    Button { resetZoom() } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.title3.bold()).foregroundStyle(.white)
                            .padding(10).background(.black.opacity(0.4), in: Circle())
                    }
                    .transition(.opacity)
                }
            }
            // Trust chip — hidden while zoomed (clutter in inspect mode, build 39).
            if let item = queue.current, !zoomed { trustChip(item) }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 8)
        .animation(.easeInOut(duration: 0.2), value: zoomed)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill").font(.largeTitle).foregroundStyle(.green)
            Text("All reviewed").foregroundStyle(.white)
            Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
        }
    }

    // MARK: the card
    private func card(for item: ReviewItem) -> some View {
        GeometryReader { geo in
            let display = geo.size
            // FIX 4: read the CACHED obscured render, NOT queue.obscured(item). The cache is rebuilt
            // by refreshObscuredCache() only on item.id / blurRects change, so pan/zoom (which
            // re-evaluate this body every frame) reuse the same image instead of re-running the
            // feathered blur — the pan is smooth. The cached image looks identical to the live render.
            let obscured = obscuredCache
            // The card GROUP (obscured image + pixelation preview + every face/manual marker) is built
            // here and gets ONE zoom/pan transform applied below, so the image and all markers stay
            // perfectly aligned at any zoom. The triage offset/fold and the card-level tap/drag
            // gestures wrap the transformed group; the marker gestures live INSIDE the transform so a
            // drag on a marker adjusts it in fit-space (unscaled local space), unaffected by zoom.
            ZStack {
                // The RASTERISED image layers (FIX 4): the cached obscured image plus the discard
                // pre-pixelation preview, flattened by `.drawingGroup()` into ONE GPU texture so the
                // zoom/pan transform below just transforms that texture (smooth pan), instead of
                // re-laying-out the image every frame. The interactive face markers are kept OUT of
                // this group (separate overlay below) so their drag/tap gestures stay live — a
                // `.drawingGroup()` flattens its subtree and would freeze marker interactivity.
                ZStack {
                    if let obscured {
                        Image(decorative: obscured, scale: 1, orientation: .up)
                            .resizable().scaledToFit()
                            .frame(width: display.width, height: display.height)
                    }
                    // Discard pre-pixelation (CHANGE 2): as the card is dragged DOWN the BLOCK SIZE ramps
                    // up FROM finer-than-standard. We pick a level across the fine -> standard window
                    // (indices 0...discardStandardLevel = w/48 ... w/24) from the normalised drag-down
                    // progress and cross-fade the bracketing levels, so the photo reads sharp -> fine
                    // blocks (w/48) -> ... -> standard (w/24) by the time it reaches the discard
                    // threshold. The whole overlay fades in over the first part of the drag (so it still
                    // emerges from the sharp image). On release with .discard, the pour starts from the
                    // SAME standard level at this same offset, so the hand-off is seamless. Only shows
                    // when dragging down (drag.height > 0).
                    if drag.height > 0, !pixLevels.isEmpty {
                        let amount = discardPixelateAmount(dragHeight: drag.height, threshold: threshold)
                        let sel = discardDragLevel(progress: amount, stop: ReviewView.discardStandardLevel)
                        // Lower (current) block size, fading OUT as we blend toward the next coarser one.
                        if pixLevels.indices.contains(sel.lower) {
                            Image(decorative: pixLevels[sel.lower], scale: 1, orientation: .up)
                                .resizable().scaledToFit()
                                .frame(width: display.width, height: display.height)
                                .opacity(amount * (1 - sel.blend))
                        }
                        // Upper (next coarser) block size, fading IN.
                        if pixLevels.indices.contains(sel.lower + 1) {
                            Image(decorative: pixLevels[sel.lower + 1], scale: 1, orientation: .up)
                                .resizable().scaledToFit()
                                .frame(width: display.width, height: display.height)
                                .opacity(amount * sel.blend)
                        }
                    }
                }
                .frame(width: display.width, height: display.height)
                .drawingGroup()
                // face markers. Detected faces show a plain outline (toggle by tapping). MANUAL faces
                // (the human backstop, step F) get an interactive marker: TAP the dashed ellipse to
                // SELECT it (selection routes through the card-level handleTap), which reveals three
                // OFF-circle handles — move (drag), resize (drag), delete (tap). Only the SELECTED
                // marker shows handles; the rest are plain dashed ellipses. The handles consume their
                // own drag/tap so a gesture ON a handle adjusts the ellipse rather than triaging the
                // card. Kept as a SEPARATE (non-rasterised) overlay so the markers stay live and
                // interactive while the image layers are GPU-composited for smooth pan (FIX 4).
                let imageSize = CGSize(width: item.original.width, height: item.original.height)
                ForEach(item.faces) { face in
                    if face.source == .manual {
                        ManualFaceMarker(
                            face: face,
                            imageSize: imageSize,
                            display: display,
                            zoom: liveZoom,
                            isSelected: selectedManualFaceId == face.id,
                            onSelect: {
                                // Instant first-tap select (build 39): the marker consumes its own tap
                                // and selects this frame, with no animation so the handle row appears at
                                // once.
                                var t = Transaction(); t.disablesAnimations = true
                                withTransaction(t) { selectedManualFaceId = face.id }
                            },
                            onMove: { rect in queue.updateManualFace(id: face.id, rect: rect) },
                            onRemove: {
                                queue.removeFace(id: face.id)
                                if selectedManualFaceId == face.id { selectedManualFaceId = nil }
                            }
                        )
                    } else {
                        let r = faceOverlayRect(faceRect: face.rect, imageSize: imageSize, in: display)
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(face.isHidden ? Color.white.opacity(0.7) : Color.green, lineWidth: 2)
                            .frame(width: r.width, height: r.height)
                            .position(x: r.midX, y: r.midY)
                    }
                }
            }
            // ONE zoom/pan transform on the whole card group (build 31). Scale about centre first,
            // then offset — `fitPoint(fromCardPoint:)` inverts exactly this order. The marker gestures
            // are INSIDE this, so they report fit-space (unscaled-local) translations and need no
            // per-zoom division. The card-level tap/drag attached below are OUTSIDE it, so they report
            // outer-card-space points that `handleTap`/the pan gesture invert through `fitPoint`.
            .scaleEffect(liveZoom, anchor: .center)
            .offset(livePan)
            .contentShape(Rectangle())
            // Save fold (CHANGE 1): a colourless SINGLE-VALUE fold (NO 3D rotation, NO swivel, NO
            // colour), DRIVEN LIVE by a leftward drag and ANIMATED to 1 on commit. As the card is
            // pulled left, `saveFold` ramps 0 -> 1 (see saveDragFold) and the card creases on both
            // axes — height leading slightly ahead of width so it reads as a fold/crease, not a
            // uniform shrink. On release with .save the same value animates from its live state to 1
            // while travelling into the folder (no snap, no restart). A leftward drag that does not
            // commit springs `saveFold` back to 0. No effect at fold == 0 (rest / every other
            // action). The .rotationEffect below applies only for RIGHTWARD drag, so the save
            // direction never swivels.
            .scaleEffect(x: 1 - saveFold * 0.9,
                         y: 1 - min(1, saveFold * 1.35) * 0.9,   // height creases a touch ahead of width
                         anchor: .center)
            // Discard drag-shrink (FIX 2): the discard mirror of the save fold above. As the card is
            // dragged DOWN it shrinks PROGRESSIVELY (tied to the same down-drag amount the pixelation
            // uses), so by the time the user releases past the discard threshold the card is already
            // partly shrunk. DiscardShatter is then handed this exact scale and CONTINUES the shrink
            // from it into the trash — so the deep shrink reads the same whether the user TAPPED (full
            // shrink from centre) or DRAGGED (pre-shrunk here, then continued). Identity (1) at rest or
            // on any non-downward drag.
            .scaleEffect(discardDragShrink(dragHeight: drag.height, threshold: threshold), anchor: .center)
            .offset(x: drag.width + exitOffset.width + entryOffset.width,
                    y: drag.height + exitOffset.height + entryOffset.height)
            .scaleEffect(exitScale)
            // Undo entry (FIX 3): a restored card STARTS small (entryScale ~0.1) and offset at the Undo
            // glyph, then springs to full scale + centre (entryScale -> 1, entryOffset -> .zero) — the
            // mirror of save folding INTO the folder. Identity (1) for every non-undo card.
            .scaleEffect(entryScale, anchor: .center)
            .opacity(exitOpacity)
            .rotationEffect(.degrees(drag.width < 0 ? 0 : Double(drag.width / 20)))
            // Double-tap toggles fit <-> zoom centred on the tap (declared with higher count so it
            // wins over the single tap). Single tap routes to handleTap (toggle marker / reverse
            // detect). Both report points in the card's OUTER space; double-tap centring inverts
            // through `fitPoint`.
            .onTapGesture(count: 2) { location in
                toggleDoubleTapZoom(at: location, display: display)
            }
            .onTapGesture { location in
                handleTap(location, imageSize: CGSize(width: item.original.width, height: item.original.height),
                          display: display)
            }
            // Gesture arbitration (build 31). Magnify ALWAYS zooms; a card drag triages at fit but
            // PANS when zoomed (triage suspended) — composed as a SimultaneousGesture so a pinch and a
            // two-finger pan don't fight. Manual-ellipse markers attach their OWN drag inside the zoom
            // transform, so a drag that lands on a marker is consumed there (the marker wins on a hit)
            // and never reaches this card-level gesture. The drag below only fires when the touch
            // misses every marker.
            .gesture(
                SimultaneousGesture(
                    magnifyGesture(),
                    cardDragGesture(imageSize: CGSize(width: item.original.width, height: item.original.height),
                                    display: display)
                )
            )
            .onAppear { cardSize = display; renderPixPreview(for: item); refreshObscuredCache(for: item) }
            .onChange(of: display) { _, newValue in cardSize = newValue }
            // Rebuild the cached obscured render whenever the item's blur set changes (FIX 4): a toggle,
            // a manual add, a manual move/resize, or a remove all change `blurRects`, which is exactly
            // what feeds the SegmentationObscurer. Pan/zoom touch none of these, so the cache survives.
            .onChange(of: item.blurRects) { _, _ in refreshObscuredCache(for: item) }
            // Re-render the pixelated discard preview whenever the front item changes, so the
            // drag-down preview and the seamless pour always use the current card's pixels (CHANGE 3).
            // Also reset zoom/pan so each new card starts at fit (a leftover zoom would hide the next
            // photo's framing and re-suspend triage) (build 31).
            .onChange(of: item.id) { _, _ in
                renderPixPreview(for: item)
                refreshObscuredCache(for: item)   // rebuild the cache for the new card (FIX 4)
                // Reset the FULL transform set, with animation disabled, so a card reached by ANY
                // path starts clean (FIX 1). The scrubber (UpcomingStrip.onScrub -> queue.jumpTo)
                // changes the current card WITHOUT going through commit's completion resets, so a
                // mid-animation drag / fold / exit could otherwise bleed onto the scrubbed-to card
                // (folded / tilted / pre-pixelated). Resetting zoom/pan here too keeps a leftover
                // zoom from hiding the next photo's framing and re-suspending triage (build 31).
                //
                // CRITICAL (FIX 3): `queue.undo()` ALSO changes `item.id`, which fires this handler.
                // It MUST NOT clobber the undo's entry transform (entryOffset/entryScale), or the
                // restored card snaps to centre and the grow-out never plays. So while an undo entry
                // is in flight (`undoInFlight`) we reset everything EXCEPT the entry transform; the
                // undo branch owns entryOffset/entryScale and animates them to identity itself. Every
                // other path resets the entry transform too, so a normal card is never left scaled or
                // offset.
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) {
                    zoom = 1; pan = .zero; magnifyInProgress = 1; panInProgress = .zero
                    drag = .zero; saveFold = 0
                    exitOffset = .zero; exitScale = 1; exitOpacity = 1
                    if !undoInFlight { entryOffset = .zero; entryScale = 1 }
                    selectedManualFaceId = nil   // a new card starts with nothing selected (build 35)
                }
            }
        }
    }

    /// Pre-render an ordered fine->coarse set of pixelated copies of the current obscured card ONCE
    /// per item, OFF the hot path (not at release), using DiscardShatter.pixelated. FIVE levels at
    /// increasing block scales: w/48 (finest), w/34, w/24 (the "standard" = `discardStandardLevel`,
    /// the drag-end / pour-start hinge), w/13, w/7 (coarsest, the in-bin look). The drag-down preview
    /// ramps the block size UP across levels 0...standard (sharp -> w/48 -> ... -> w/24); on release
    /// the pour starts at the standard level (seamless, no density pop) and cross-fades through the
    /// coarser tail (w/24 -> w/13 -> w/7) as it nears the trash, so blockiness keeps increasing into
    /// the bin. No Core Image work at release (CHANGE 2).
    /// Rebuild the cached obscured render for the focus card (FIX 4), but ONLY when its inputs have
    /// actually changed — the item identity or its blur set. The card body reads `obscuredCache`
    /// every frame (including every pan/zoom frame); without this cache that body re-ran the expensive
    /// feathered SegmentationObscurer blur per frame and the pan stuttered. Guarding on the key keeps
    /// the heavy render off the hot path: a redundant call (same id + same blurRects) is a no-op.
    private func refreshObscuredCache(for item: ReviewItem) {
        let key = ObscuredCacheKey(id: item.id, blurRects: item.blurRects)
        guard key != obscuredCacheKey else { return }   // inputs unchanged: keep the cached image
        obscuredCache = queue.obscured(item)
        obscuredCacheKey = key
    }

    private func renderPixPreview(for item: ReviewItem) {
        guard let obscured = queue.obscured(item) else { pixLevels = []; return }
        let w = CGFloat(obscured.width)
        let scales: [CGFloat] = [w / 48, w / 34, w / 24, w / 13, w / 7]   // fine -> coarse; index 2 = standard
        pixLevels = scales.compactMap { DiscardShatter.pixelated(obscured, scale: $0) }
    }

    private func trustChip(_ item: ReviewItem) -> some View {
        Text("\(item.keptYoursCount) members kept · \(item.hiddenCount) blurred")
            .font(.caption.bold()).foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.black.opacity(0.5), in: Capsule())
    }

    // MARK: directional gesture controls (discoverability + tap targets)
    // Laid out around the card in their swipe directions so the layout teaches the gesture map.
    // The glyphs are the literal targets the card animates INTO (folder at left, trash at bottom):
    //              [ up: Skip ]
    // [ left: Save (folder) ]   photo   [ right: Undo ]
    //           [ down: Discard (trash) ]
    // All one accent colour; direction reads from position + label. They start prominent and
    // quieten once the user is fluent. Tapping routes through commit(_:) so taps fire the same
    // exit animation + haptics as a swipe.
    private var controlsOpacity: Double { reviewedCount >= fluentAfter ? 0.25 : 0.7 }

    // All four controls share one accent colour (provisional coral placeholder for the
    // not-yet-chosen key colour). Direction stays readable from position + label, not hue.
    private let controlAccent: Color = .brandAccent

    private var directionalControls: some View {
        ZStack {
            // up: Skip (clear of the header). Bumps as the card is absorbed into it (CHANGE 2).
            VStack {
                directionControl("clock.arrow.circlepath", "Skip", controlAccent, .skip)
                    .scaleEffect(skipBump ? 1.18 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.5), value: skipBump)
                    // Publish this glyph's bounds so the skip animation can absorb the card into it (CHANGE 2).
                    .anchorPreference(key: SkipCenterKey.self, value: .bounds) { $0 }
                    .padding(.top, 96)
                Spacer()
            }
            // down: Discard -> the trash can the discard pour falls into. In Deck mode it sits at the
            // very bottom edge; in Exposé it floats ABOVE the carousel (CHANGE 1 revert of the trash
            // island). The pour in DiscardShatter terminates at the resolved TrashCenterKey anchor,
            // so it follows wherever this control lands (see discardBottomInset).
            VStack {
                Spacer()
                trashControl
                    .scaleEffect(trashBump ? 1.18 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.5), value: trashBump)
                    // Publish this glyph's bounds so the pour terminates exactly here.
                    .anchorPreference(key: TrashCenterKey.self, value: .bounds) { $0 }
                    .padding(.bottom, discardBottomInset)
            }
            // left: Save -> the folder the card folds into / right: Undo
            HStack {
                directionControl("folder.fill", "Save", controlAccent, .save)
                    .scaleEffect(folderBump ? 1.18 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.5), value: folderBump)
                    // Publish this glyph's bounds so the save animation can target it (CHANGE 1).
                    .anchorPreference(key: FolderCenterKey.self, value: .bounds) { $0 }
                    .padding(.leading, 12)
                Spacer()
                directionControl("arrow.uturn.backward", "Undo", controlAccent, .undo)
                    .scaleEffect(undoBump ? 1.18 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.5), value: undoBump)
                    // Disabled state (CHANGE 2): when there's nothing to undo, the control DIMS and
                    // stops taking taps, so it's clear an Undo would do nothing (the right-swipe is
                    // separately guarded in `commit`). Re-brightens the instant a discard/skip makes a
                    // card restorable.
                    .opacity(queue.canUndo ? 1 : 0.3)
                    .allowsHitTesting(queue.canUndo)
                    .animation(.easeInOut(duration: 0.2), value: queue.canUndo)
                    // Publish this glyph's bounds so the restored card grows OUT of it (FIX 3 mirror of save).
                    .anchorPreference(key: UndoCenterKey.self, value: .bounds) { $0 }
                    .padding(.trailing, 12)
            }
        }
        .opacity(controlsOpacity)
        .animation(.easeInOut(duration: 0.4), value: controlsOpacity)
        .allowsHitTesting(true)
    }

    private func directionControl(_ symbol: String, _ label: String, _ color: Color, _ action: SwipeAction) -> some View {
        Button { commit(action) } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3.bold())
                Text(label).font(.caption2.bold())
            }
            .foregroundStyle(color)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.black.opacity(0.35), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// The Discard target. The same plain translucent control in BOTH modes (CHANGE 1: the Exposé
    /// "trash island" special-case is reverted). In Exposé it sits ABOVE the carousel (its bottom
    /// padding clears the strip); in Deck mode it sits at the bottom edge. The discard pour reads the
    /// resolved TrashCenterKey anchor, so it follows wherever this control lands.
    private var trashControl: some View {
        directionControl("trash.fill", "Discard", controlAccent, .discard)
    }

    // MARK: gestures

    /// Pinch -> zoom. The live factor multiplies the committed `zoom` (via `liveZoom`) so the card
    /// scales under the finger; on release the product is clamped into `minZoom...maxZoom` and
    /// committed. When the result lands back at fit (~1) the pan snaps to .zero so a fit card is never
    /// offset.
    private func magnifyGesture() -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                magnifyInProgress = value
                // Mark this drag gesture as pinch-contaminated so its simultaneous one-finger drift
                // can't fire a triage at the fit->zoom transition (FIX 3).
                pinchedThisGesture = true
            }
            .onEnded { _ in
                zoom = min(maxZoom, max(minZoom, zoom * magnifyInProgress))
                magnifyInProgress = 1
                if zoom <= minZoom + 0.001 {
                    zoom = minZoom
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { pan = .zero }
                } else {
                    // Re-clamp the committed pan to the NEW zoom's half-range (FIX 2): pinching OUT
                    // shrinks the pannable overhang, so a pan that was valid at the deeper zoom could
                    // now sit past the photo's edge. Tether it back with a gentle spring.
                    let clamped = clampPan(pan, zoom: zoom, contentSize: cardSize, viewportSize: cardSize)
                    if clamped != pan {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { pan = clamped }
                    }
                }
            }
    }

    /// The card-level drag. At fit (zoom == 1) it TRIAGES exactly as before (save/discard/skip/undo
    /// via `swipeAction`, driving the live save fold). When zoomed in it PANS the card instead and
    /// triage is suspended — the user pinches back to fit to triage. Pan accumulates live in
    /// `panInProgress` (raw screen-space translation, which is correct for an offset on the
    /// already-scaled group) and is folded into `pan` on release.
    private func cardDragGesture(imageSize: CGSize, display: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { value in
                // Start of a fresh drag (first onChanged after a release): clear the pinch flag so a
                // genuine fit-scale swipe still triages (FIX 3).
                if !dragInFlight {
                    dragInFlight = true
                    pinchedThisGesture = false
                }
                if liveZoom > 1 {
                    // Zoomed: pan, do not triage. Keep drag/saveFold at rest so no triage cue arms.
                    // CLAMP the live pan so the photo stays tethered (FIX 2): compute the would-be
                    // combined offset, clamp it to the photo's pannable half-range, then back out the
                    // live delta. The card fills its GeometryReader, so contentSize == viewportSize ==
                    // display; the clamp pins each axis whose scaled content is no larger than the view.
                    let wanted = CGSize(width: pan.width + value.translation.width,
                                        height: pan.height + value.translation.height)
                    let clamped = clampPan(wanted, zoom: liveZoom, contentSize: display, viewportSize: display)
                    panInProgress = CGSize(width: clamped.width - pan.width,
                                           height: clamped.height - pan.height)
                } else {
                    drag = value.translation
                    // Drive the save fold LIVE off a leftward drag (CHANGE 1). Rightward/zero -> 0.
                    saveFold = saveDragFold(dragWidth: value.translation.width, threshold: threshold)
                }
            }
            .onEnded { value in
                dragInFlight = false
                // A pinch must never fire a triage (FIX 3): treat the gesture as pan / no-triage if we
                // are zoomed in OR a pinch contaminated this gesture (a one-finger drift at the
                // fit->zoom transition could otherwise hit onEnded with liveZoom still ~1 and commit an
                // accidental discard/save). A genuine fit-scale swipe (no pinch) still triages.
                if liveZoom > 1 || pinchedThisGesture {
                    // Only fold the drag into committed pan while actually zoomed; at fit, livePan
                    // masks pan to .zero anyway, so leave pan untouched and just clear the live delta.
                    if liveZoom > 1 {
                        // Commit the panned offset, CLAMPED so the zoomed photo stays tethered to its
                        // own edges (FIX 2) — same half-range clamp as the live onChanged above.
                        let committed = CGSize(width: pan.width + value.translation.width,
                                               height: pan.height + value.translation.height)
                        pan = clampPan(committed, zoom: liveZoom, contentSize: display, viewportSize: display)
                    }
                    panInProgress = .zero
                    pinchedThisGesture = false
                    // Spring any partial drag/fold back to rest so the contaminated gesture leaves no
                    // residual triage cue.
                    withAnimation(.spring()) { drag = .zero; saveFold = 0 }
                } else {
                    let action = swipeAction(translation: value.translation, threshold: threshold)
                    commit(action)
                }
            }
    }

    /// Double-tap toggles fit <-> a zoomed level (`doubleTapZoom`) centred on the tap point. When
    /// zooming IN, choose `pan` so the tapped fit-space point ends up at the card centre (so the user
    /// sees what they aimed at); when zooming OUT, reset to fit. The tap arrives in outer-card space,
    /// so invert through `fitPoint` at the CURRENT transform to find what was tapped.
    private func toggleDoubleTapZoom(at location: CGPoint, display: CGSize) {
        if zoom > minZoom + 0.001 {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { zoom = minZoom; pan = .zero }
            return
        }
        // Fit-space point under the finger (current transform is identity here, but invert for safety).
        let fit = fitPoint(fromCardPoint: location, zoom: liveZoom, pan: livePan, displaySize: display)
        let centre = CGPoint(x: display.width / 2, y: display.height / 2)
        // For `.scaleEffect(z, anchor: .center).offset(pan)`, the fit point `fit` lands at
        // centre + z*(fit - centre) + pan. To put it at `centre`, pan = -z*(fit - centre).
        let target = CGSize(width: -doubleTapZoom * (fit.x - centre.x),
                            height: -doubleTapZoom * (fit.y - centre.y))
        // Tether the centring pan to the photo's bounds (FIX 2) so a double-tap near an edge can't
        // strand the photo off its own edge into black.
        let clamped = clampPan(target, zoom: doubleTapZoom, contentSize: display, viewportSize: display)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            zoom = doubleTapZoom
            pan = clamped
        }
    }

    /// Reset-zoom (build 39): animate the card back to fit-centre and clear any in-progress
    /// pinch/pan accumulators, so the four triage controls fade back in and the trust chip returns.
    /// Same fit target a double-tap-out uses; driven by the top-right reset button.
    private func resetZoom() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            zoom = 1; pan = .zero; magnifyInProgress = 1; panInProgress = .zero
        }
    }

    private func commit(_ action: SwipeAction) {
        // Empty-undo guard (CHANGE 2): if there is nothing to restore (e.g. right after a save, which
        // is not undoable), an Undo does NOTHING — no entry animation, no bump, no haptic. Both the
        // Undo button tap and the right-swipe route through here, so this one guard covers both.
        if action == .undo, !queue.canUndo { return }
        // Stamp a new generation at the START of every commit (FIX 5). Deferred queue mutations
        // capture this and bail if a newer action has since fired, so a stale completion can't
        // double-mutate the queue.
        commitGeneration += 1
        let generation = commitGeneration

        // Exits must start from fit (FIX 4): the directional control buttons are tappable while
        // zoomed/panned, so an exit could otherwise play from a zoomed origin (wrong travel vector /
        // snap-back). Snap to fit-centre WITHOUT animation before staging any exit.
        switch action {
        case .save, .discard, .skip:
            if zoom > minZoom {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { zoom = 1; pan = .zero; magnifyInProgress = 1; panInProgress = .zero }
            }
        case .undo, .none:
            break
        }

        switch action {
        case .save:
            fireCommit(.impact(flexibility: .rigid))   // crisp single tap
            // Drag-driven FOLD (CHANGE 1): no swivel, no positional jump, no restart. `saveFold`
            // already holds the live fold value reached during the leftward drag. Hand the current
            // visual offset to exitOffset and zero drag (rotation source -> 0) WITHOUT animation, so
            // the card does not move and the tilt stays at 0. Then continue the SAME fold value
            // seamlessly to 1 while travelling into the folder; because saveFold starts from its live
            // state there is no jump. The queue mutates only in the completion (deferred-mutation).
            var snap = Transaction(); snap.disablesAnimations = true
            withTransaction(snap) { exitOffset = drag; drag = .zero }   // preserve position; drag->0 so rotation source is 0
            let target = folderTravel()
            // Runs for the shared action total so Save paces with the other three (FIX 3).
            withAnimation(.easeIn(duration: ReviewActionTiming.total)) { saveFold = 1; exitOffset = target } completion: {
                guard generation == commitGeneration else { return }   // a newer action superseded this (FIX 5)
                Task { @MainActor in
                    // Surface save failures, no silent fallback (FIX 6): only advance the counter +
                    // file into the folder on a real success. On failure the (still-current) item
                    // must re-render sharp, so reset the card transforms and DON'T increment.
                    let ok = await queue.save()
                    guard generation == commitGeneration else { return }
                    var reset = Transaction(); reset.disablesAnimations = true
                    withTransaction(reset) { saveFold = 0; exitOffset = .zero; entryOffset = .zero; entryScale = 1; drag = .zero }
                    if ok {
                        reviewedCount += 1
                        folderBump = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { folderBump = false }
                    }
                    // On failure the .alert (bound to queue.lastError) presents; the card is back at
                    // rest and sharp, ready to retry.
                }
            }
        case .discard:
            fireCommit(.warning)
            // Seamless pour (CHANGE 3): the live card has already pixelated as it was dragged down,
            // and is sitting at `drag`. Hand that exact offset to DiscardShatter so it starts at the
            // same position with the same pixels (no reset to full-size centre, no pixelation
            // restart), then pours into the trash. Its completion (in the body) mutates the queue.
            // The live card is hidden while it plays.
            if let item = queue.current, let img = queue.obscured(item) {
                discardInitialOffset = drag
                // Hand the live card's CURRENT scale to the pour so it continues the shrink from there
                // with no jump (FIX 2). On a TAP drag.height == 0, so this is 1 (full-from-centre, deep
                // shrink over the long pour); on a DRAG it is the pre-shrunk drag-end scale, and the
                // pour continues from it — so both paths read the same deep shrink.
                discardInitialScale = discardDragShrink(dragHeight: drag.height, threshold: threshold)
                shatterImage = img
            } else {
                // Fail-safe if rendering failed. Reset drag/discardInitialOffset/scale (FIX 2) so the
                // next card doesn't inherit a downward offset (pre-pixelated) or a shrunk scale.
                queue.discard(); reviewedCount += 1
                var reset = Transaction(); reset.disablesAnimations = true
                withTransaction(reset) { drag = .zero; discardInitialOffset = .zero; discardInitialScale = 1 }
            }
            // Spring any partial leftward fold back to 0 (a drag that resolved to discard) (CHANGE 1).
            withAnimation(.spring()) { saveFold = 0 }
        case .skip:
            fireCommit(.impact(weight: .light))
            // Absorb INTO the Skip (clock) icon (CHANGE 2): the card travels to the real Skip control
            // while shrinking to nearly nothing and fading, the same primitive as save filing into
            // the folder and discard pouring into the trash — not "lift to the back". queue.skip()
            // sends it to the back of the queue, and the Skip control bumps on arrival. Deferred
            // mutation: the queue changes only at completion.
            let target = skipTravel()
            // Runs for the shared action total so Skip paces with the other three (FIX 3).
            withAnimation(.easeIn(duration: ReviewActionTiming.total)) {
                exitOffset = target
                exitScale = 0.06           // shrink into the icon
                exitOpacity = 0
            } completion: {
                guard generation == commitGeneration else { return }   // undo/another action raced in (FIX 5)
                queue.skip()
                reviewedCount += 1
                var reset = Transaction(); reset.disablesAnimations = true
                withTransaction(reset) { exitOffset = .zero; exitScale = 1; exitOpacity = 1; entryOffset = .zero; entryScale = 1; drag = .zero; saveFold = 0 }
                skipBump = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { skipBump = false }
            }
        case .undo:
            fireCommit(.selection)
            // Rewind (FIX 3): the previously-acted card grows OUT of the Undo glyph and settles as the
            // current card — the exact MIRROR of save folding INTO the folder (save shrinks toward the
            // folder; undo grows out of the Undo glyph). The Undo control bumps.
            //
            // ROOT CAUSE of the old "card just appears, no animation": `queue.undo()` changes
            // `current`, so `item.id` changes, which fires `card`'s `.onChange(of: item.id)` reset.
            // That reset (animations disabled) set `entryOffset = .zero`, clobbering the entry start
            // state before the spring could play. FIX: (1) flag `undoInFlight` so the id-reset leaves
            // the entry transform alone, and (2) stage the start state then animate to identity on the
            // NEXT runloop tick (DispatchQueue.main.async), so the spring runs AFTER the id-change
            // reset has settled rather than racing it. queue.undo() is async on a @MainActor type, so
            // keep all state mutations on the main actor.
            undoInFlight = true
            Task { @MainActor in
                await queue.undo()                       // restores the previous item as current (changes item.id)
                // Start the restored card SMALL and offset AT the Undo glyph (mirror of the save fold
                // origin), no animation. The id-change reset that this undo just triggered skips the
                // entry transform because undoInFlight is set.
                let origin = undoTravel()
                var snap = Transaction(); snap.disablesAnimations = true
                withTransaction(snap) {
                    entryOffset = origin
                    entryScale = 0.1                     // grows from a small packet at the glyph
                    drag = .zero
                    exitOffset = .zero; exitScale = 1; exitOpacity = 1
                }
                // Animate to identity on the NEXT tick, after the id-reset has settled (FIX 3).
                // The grow-in keeps its spring FEEL but its response is the shared action total so Undo
                // paces with Save/Discard/Skip — it previously snapped in at ~0.3s and felt out of step
                // (FIX 3, this change). `response` sets the spring's settling period, so it is the
                // spring's analogue of the eases' `duration`.
                DispatchQueue.main.async {
                    withAnimation(.spring(response: ReviewActionTiming.total, dampingFraction: 0.8)) {
                        entryOffset = .zero; entryScale = 1; saveFold = 0   // grow to full scale + centre; clear any partial fold
                    } completion: {
                        undoInFlight = false
                    }
                }
                undoBump = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { undoBump = false }
            }
        case .none:
            withAnimation(.spring()) { drag = .zero; saveFold = 0 }
        }
    }

    /// The offset that carries the card's centre from screen-centre onto the real folder glyph.
    /// The card fills the root ZStack, so its resting centre is the ZStack centre; the travel
    /// vector is therefore folderCenter - rootCentre. Falls back to a left-ward slide if the
    /// anchor hasn't resolved yet (e.g. first frame), so the save never animates to (0,0).
    private func folderTravel() -> CGSize {
        guard folderCenter != .zero else {
            return CGSize(width: -rootSize.width * 0.42, height: 0)
        }
        let rootCenter = CGPoint(x: rootSize.width / 2, y: rootSize.height / 2)
        return CGSize(width: folderCenter.x - rootCenter.x,
                      height: folderCenter.y - rootCenter.y)
    }

    /// The offset that carries the card's centre from screen-centre onto the real Skip (clock) glyph
    /// (CHANGE 2), so the shrinking card is absorbed into the icon. Mirrors `folderTravel()`. Falls
    /// back to an upward slide if the anchor hasn't resolved yet, so the skip never absorbs to (0,0).
    private func skipTravel() -> CGSize {
        guard skipCenter != .zero else {
            return CGSize(width: 0, height: -rootSize.height * 0.42)
        }
        let rootCenter = CGPoint(x: rootSize.width / 2, y: rootSize.height / 2)
        return CGSize(width: skipCenter.x - rootCenter.x,
                      height: skipCenter.y - rootCenter.y)
    }

    /// The offset that places a RESTORED card's centre at the real Undo glyph, so it grows OUT of the
    /// control — the mirror of `folderTravel()` (FIX 3). Falls back to a rightward slide if the anchor
    /// hasn't resolved yet, so the undo never grows from (0,0).
    private func undoTravel() -> CGSize {
        guard undoCenter != .zero else {
            return CGSize(width: rootSize.width * 0.42, height: 0)
        }
        let rootCenter = CGPoint(x: rootSize.width / 2, y: rootSize.height / 2)
        return CGSize(width: undoCenter.x - rootCenter.x,
                      height: undoCenter.y - rootCenter.y)
    }

    /// Set the flavour then bump the tick so the commit `.sensoryFeedback` fires once.
    private func fireCommit(_ feedback: SensoryFeedback) {
        committedFeedback = feedback
        commitTick += 1
    }

    private func handleTap(_ location: CGPoint, imageSize: CGSize, display: CGSize) {
        // The tap arrives in the card's OUTER space; invert the zoom/pan transform first so marker
        // hit-testing and the image mapping run in fit-space exactly as at zoom 1 (build 31). At fit
        // this is the identity, so behaviour is unchanged when not zoomed.
        let fit = fitPoint(fromCardPoint: location, zoom: liveZoom, pan: livePan, displaySize: display)
        // Tap routing (build 35, refined build 39). Cases in priority order:
        //  - tap a DETECTED marker -> toggle its hide/show (unchanged).
        //  - tap a MANUAL ellipse -> SELECT it. For an UNSELECTED ellipse this now happens at the
        //    MARKER (it consumes its own tap for instant first-tap select), so this branch is a safety
        //    net: a tap that still reaches here inside a manual face SELECTS it and never adds a new
        //    face. (A tap inside the ALREADY-selected ellipse — whose hit area is removed — also lands
        //    here and harmlessly re-selects, rather than reverse-detecting a new face underneath it.)
        //  - tap EMPTY space -> if a manual ellipse is currently selected, DESELECT it (clear the id,
        //    do NOT add a new ellipse); otherwise reverse-detect a missed face and add a manual ellipse
        //    (step F). So "tap away" always deselects first; a second tap then adds.
        let faces = queue.current?.faces ?? []
        if let idx = faceIndex(atDisplayPoint: fit, imageSize: imageSize, displaySize: display,
                               faces: faces) {
            if faces[idx].source == .manual {
                selectedManualFaceId = faces[idx].id       // select / re-select, reveal handles
            } else {
                queue.toggleFace(idx)                       // detected -> toggle (unchanged)
            }
            return
        }
        // Empty-space tap: deselect first if something is selected, swallowing this tap.
        if selectedManualFaceId != nil {
            selectedManualFaceId = nil
            return
        }
        // Nothing selected: only treat taps inside the drawn photo as add-a-face; ignore letterbox margins.
        let p = imagePoint(fromDisplayPoint: fit, imageSize: imageSize, displaySize: display)
        guard p.x >= 0, p.y >= 0, p.x <= imageSize.width, p.y <= imageSize.height else { return }
        queue.addManualFace(atImagePoint: p)
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

/// Overlay for a MANUAL face (step F): a dashed ellipse the human added for a face the machine missed.
/// Detected faces never use this — their outline is precise, so only `.manual` faces are adjustable.
///
/// Interaction model (build 39, device feedback): a tap inside the dashed ellipse SELECTS it
/// INSTANTLY. The ellipse body now carries its OWN tap gesture (a transparent hit area over the
/// ellipse's bounding rect that calls `onSelect`) so the tap is consumed AT the marker and selects on
/// the FIRST tap — it no longer falls through the whole card stack and races the card-level
/// single/double-tap recognisers (which deferred the select by a tap-disambiguation beat and made it
/// feel like it needed a second tap). A tap inside a manual face therefore never reverse-detects a NEW
/// face. Only when `isSelected` does it reveal three SMALL coral handles laid out as a ROW (a little
/// toolbar) directly BELOW the ellipse — MOVE / RESIZE / DELETE, left to right — rendered with NO
/// entrance animation so they appear the same frame the ellipse is selected:
///  - MOVE:   drag to reposition the ellipse centre.
///  - RESIZE: drag to resize.
///  - DELETE: tap to remove the ellipse.
/// `manualHandleRow` (pure, unit-tested) places the three below the rect and clamps the row on screen.
///
/// Geometry: the marker renders in FIT-space (from `faceOverlayRect`, inside the card's zoom/pan
/// transform). Drag translations arrive in SCREEN-space points (a `scaleEffect` on the parent does NOT
/// rescale a child gesture's `translation`), so they are divided by `zoom` to convert to fit-space
/// before being applied — a finger drag of N points then moves/resizes by N screen-points at any zoom
/// (build 31/35). On commit the resulting fit-space rect is converted back to IMAGE coords via
/// `imageRect` and pushed up through `onMove` so the obscured render and the saved blur stay in sync.
private struct ManualFaceMarker: View {
    let face: ReviewFace
    let imageSize: CGSize
    let display: CGSize
    let zoom: CGFloat
    let isSelected: Bool
    let onSelect: () -> Void
    let onMove: (CGRect) -> Void
    let onRemove: () -> Void

    /// Live drag translations (SCREEN-space points) applied on TOP of the face's current rect, so the
    /// marker tracks the finger smoothly without re-reading the model mid-gesture. Divided by `zoom`
    /// in `displayRect` to convert to fit-space.
    @State private var moveBy: CGSize = .zero
    @State private var resizeBy: CGSize = .zero

    // Handle sizing / placement — all device-tunable (build 39: row layout below the ellipse).
    private static let handleSize: CGFloat = 32     // tap target for each handle button
    private static let handleRowGap: CGFloat = 10   // gap BETWEEN adjacent handles in the row
    private static let handleBottomGap: CGFloat = 10 // gap from the ellipse's bottom edge to the row's NEAR edge
    private static let minSide: CGFloat = 24        // floor so the ellipse can't be dragged to nothing

    /// The marker's current fit-space rect = the model rect mapped to fit-space, plus the live drag
    /// deltas converted from screen-space to fit-space (divided by `zoom`).
    private var displayRect: CGRect {
        let base = faceOverlayRect(faceRect: face.rect, imageSize: imageSize, in: display)
        let z = max(zoom, 0.001)
        let mv = CGSize(width: moveBy.width / z, height: moveBy.height / z)
        let rs = CGSize(width: resizeBy.width / z, height: resizeBy.height / z)
        let w = max(Self.minSide, base.width + rs.width)
        let h = max(Self.minSide, base.height + rs.height)
        return CGRect(x: base.minX + mv.width, y: base.minY + mv.height, width: w, height: h)
    }

    var body: some View {
        let r = displayRect
        // The dashed ellipse body: a visual stroke PLUS its own transparent tap target over the
        // ellipse's bounding rect. The tap target carries `.onTapGesture { onSelect() }`, so a tap
        // inside the ellipse is consumed HERE and selects on the FIRST tap (build 39) — it no longer
        // falls through to the card-level recognisers, which deferred the select by a tap
        // disambiguation beat. A selected ellipse reads slightly brighter.
        let ellipse = ZStack {
            // Transparent hit area: fills the bounding rect so a tap anywhere on the ellipse selects.
            // Skipped while selected — the card-level handleTap then owns deselect / tap-away, and the
            // handles (on top) own their own gestures.
            if !isSelected {
                Rectangle()
                    .fill(Color.white.opacity(0.001))
                    .frame(width: r.width, height: r.height)
                    .position(x: r.midX, y: r.midY)
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect() }
            }
            Ellipse()
                .stroke(Color.white.opacity(isSelected ? 1.0 : 0.85),
                        style: StrokeStyle(lineWidth: isSelected ? 2.5 : 2, dash: [6, 4]))
                .frame(width: r.width, height: r.height)
                .position(x: r.midX, y: r.midY)
                .allowsHitTesting(false)
        }

        ZStack {
            ellipse
            if isSelected {
                // Three handles in a ROW directly BELOW the ellipse (build 39). No entrance
                // animation/transition: the row renders the same frame selection flips, so the handles
                // appear instantly with the selection.
                let centres = manualHandleRow(rect: r,
                                              handleSize: Self.handleSize,
                                              gap: Self.handleRowGap,
                                              bottomGap: Self.handleBottomGap,
                                              viewport: display)
                // MOVE (left): drag the ellipse centre. Translation /zoom -> fit-space (build 35).
                handle("arrow.up.and.down.and.arrow.left.and.right", at: centres.move)
                    .gesture(
                        DragGesture()
                            .onChanged { moveBy = $0.translation }
                            .onEnded { _ in commit() }
                    )
                // RESIZE (centre): drag to resize.
                handle("arrow.up.left.and.arrow.down.right", at: centres.resize)
                    .gesture(
                        DragGesture()
                            .onChanged { resizeBy = $0.translation }
                            .onEnded { _ in commit() }
                    )
                // DELETE (right): tap to remove.
                handle("trash", at: centres.delete)
                    .onTapGesture { onRemove() }
            }
        }
        // No implicit animation on the selection toggle, so the handle row has NO entrance delay
        // (build 39): the handles appear the same frame the ellipse becomes selected.
        .animation(nil, value: isSelected)
    }

    /// One small coral circular handle button with an SF Symbol, positioned at `centre` (fit-space).
    private func handle(_ symbol: String, at centre: CGPoint) -> some View {
        Circle()
            .fill(Color.brandAccent)
            .overlay(Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold)).foregroundStyle(.white))
            .frame(width: Self.handleSize, height: Self.handleSize)
            .contentShape(Circle())
            .position(x: centre.x, y: centre.y)
    }

    /// Convert the live display rect back to image coords, push it up, and zero the live deltas.
    private func commit() {
        let imgRect = imageRect(fromDisplayRect: displayRect, imageSize: imageSize, displaySize: display)
        onMove(imgRect)
        moveBy = .zero
        resizeBy = .zero
    }
}
