// MyClick/Review/ReviewView.swift
import SwiftUI
import CoreGraphics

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

struct ReviewView: View {
    @ObservedObject var queue: ReviewQueue
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var drag: CGSize = .zero
    @State private var commitTick = 0
    @State private var committedFeedback: SensoryFeedback = .success
    @State private var shatterImage: CGImage?     // non-nil while the discard animation plays
    @State private var pixLevels: [CGImage] = []   // pre-rendered fine->coarse pixelated copies of the current card (CHANGE 2)
    @State private var discardInitialOffset: CGSize = .zero  // the card's drag at the discard commit, handed to the pour (CHANGE 3)
    @State private var exitOffset: CGSize = .zero // the outgoing card flies here, then the queue mutates
    @State private var exitScale: CGFloat = 1
    @State private var saveProgress: CGFloat = 0   // 0 = open card, 1 = folded into the folder (drives the save "fold + file" on BOTH axes)
    @State private var folderBump = false          // folder target gives a small acknowledging bump on landing
    @State private var trashBump = false           // trash target bumps as the discard pour lands
    @State private var cardSize: CGSize = UIScreen.main.bounds.size  // captured from the card's GeometryReader
    @State private var reviewedCount = 0          // controls fade once the user is fluent
    @State private var rootSize: CGSize = UIScreen.main.bounds.size  // ZStack size, for screen-centre math
    @State private var folderCenter: CGPoint = .zero   // live on-screen centre of the folder glyph (CHANGE 1 target)
    @State private var trashCenter: CGPoint = .zero    // live on-screen centre of the trash glyph (CHANGE 2 pour endpoint)
    private let threshold: CGFloat = 90   // tune on device
    private let fluentAfter = 6           // controls quieten once this many cards reviewed
    /// How far above the bottom safe-area inset the Discard (trash) glyph sits, and where the
    /// discard pour terminates. Both the control's `.padding(.bottom,)` and DiscardShatter's
    /// pour endpoint read this single value so they coincide (CHANGE 2). Device-tunable.
    static let discardTrashBottomInset: CGFloat = 12

    /// The action the current drag would commit to right now (drives the armed pulse).
    private var activeCue: SwipeAction { swipeAction(translation: drag, threshold: threshold) }

    /// How far the discard well is "armed" by a downward drag, 0...1 (CHANGE 4). Reuses the
    /// discard-pixelation mapping so the well opens in lock-step with the card pixelating. Drives
    /// the Exposé trash island's widening so the well visibly opens as you pull a card down.
    private var discardArming: CGFloat { discardPixelateAmount(dragHeight: drag.height, threshold: threshold) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if queue.count > 0 {
                CardStackBackground(
                    style: settings.cardAdvanceStyle,
                    upcoming: Array(queue.items.dropFirst()),
                    render: { item in queue.obscured(item).map { Image(decorative: $0, scale: 1, orientation: .up) } }
                )
            }
            if let item = queue.current {
                // Hide the live card while the shatter plays, so we don't see it sitting under the burst.
                if shatterImage == nil { card(for: item) }
                // Exposé carousel (CHANGE 4): one continuous full-width strip across the bottom band,
                // rendered BEFORE directionalControls so it scrolls BEHIND the solid trash island.
                // Thumbnails pass behind the island pill and are cleanly occluded (Dynamic-Island
                // style). Deck mode adds nothing here.
                if settings.cardAdvanceStyle == .expose, queue.count > 1 {
                    VStack {
                        Spacer()
                        UpcomingStrip(
                            upcoming: Array(queue.items.dropFirst()),
                            render: { item in queue.obscured(item).map { Image(decorative: $0, scale: 1, orientation: .up) } }
                        )
                        .padding(.bottom, 24)
                    }
                }
                directionalControls
            } else {
                emptyState
            }
            header
            if let img = shatterImage {
                DiscardShatter(image: img, displaySize: cardSize, trashCenter: trashCenter,
                               initialOffset: discardInitialOffset, pixLevels: pixLevels) {
                    // The shatter IS the discard exit: mutate the queue only when the pour lands.
                    queue.discard()
                    shatterImage = nil
                    drag = .zero
                    discardInitialOffset = .zero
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
    }

    // MARK: header (counter + exit + trust chip)
    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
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
            }
            if let item = queue.current { trustChip(item) }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 8)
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
            let obscured = queue.obscured(item)
            ZStack {
                if let obscured {
                    Image(decorative: obscured, scale: 1, orientation: .up)
                        .resizable().scaledToFit()
                        .frame(width: display.width, height: display.height)
                }
                // Discard pre-pixelation (CHANGE 2): the FINEST pre-rendered copy (level 0)
                // cross-fades in OVER the sharp image as the card is dragged DOWN, so the photo
                // visibly pixelates while you pull toward the trash. Opacity is driven by drag-down
                // distance; it is fully blocky a bit past the discard threshold. On release with
                // .discard, the pour starts from this SAME finest level at this same offset (then
                // coarsens toward the bin), so the hand-off is seamless. The drag feel is unchanged.
                // Only shows when dragging down (drag.height > 0).
                if let pix = pixLevels.first, drag.height > 0 {
                    Image(decorative: pix, scale: 1, orientation: .up)
                        .resizable().scaledToFit()
                        .frame(width: display.width, height: display.height)
                        .opacity(discardPixelateAmount(dragHeight: drag.height, threshold: threshold))
                }
                // face markers
                ForEach(Array(item.faces.enumerated()), id: \.element.id) { _, face in
                    let r = faceOverlayRect(faceRect: face.rect,
                                            imageSize: CGSize(width: item.original.width, height: item.original.height),
                                            in: display)
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(face.isHidden ? Color.white.opacity(0.7) : Color.green, lineWidth: 2)
                        .frame(width: r.width, height: r.height)
                        .position(x: r.midX, y: r.midY)
                }
            }
            .contentShape(Rectangle())
            // Save fold (CHANGE 1): a colourless BOTH-AXIS collapse. The card folds inward equally
            // on its vertical AND horizontal axes (uniform scale) down to ~1/3 — a folded card, not
            // a speck and not a height-only squash. NO 3D rotation, NO swivel (the .rotationEffect
            // below reads 0 once drag is cleared), NO colour. Its centre is carried to the real
            // folder glyph by exitOffset (computed from folderCenter), so the photo tucks INTO the
            // folder as it folds. No effect at saveProgress == 0 (every other action / rest).
            .scaleEffect(1 - saveProgress * 0.68, anchor: .center)   // both axes -> ~0.32
            .offset(x: drag.width + exitOffset.width, y: drag.height + exitOffset.height)
            .scaleEffect(exitScale)
            .rotationEffect(.degrees(Double(drag.width / 20)))
            .gesture(dragGesture(imageSize: CGSize(width: item.original.width, height: item.original.height),
                                 display: display))
            .onTapGesture { location in
                handleTap(location, imageSize: CGSize(width: item.original.width, height: item.original.height),
                          display: display)
            }
            .onAppear { cardSize = display; renderPixPreview(for: item) }
            .onChange(of: display) { _, newValue in cardSize = newValue }
            // Re-render the pixelated discard preview whenever the front item changes, so the
            // drag-down preview and the seamless pour always use the current card's pixels (CHANGE 3).
            .onChange(of: item.id) { _, _ in renderPixPreview(for: item) }
        }
    }

    /// Pre-render an ordered fine->coarse set of pixelated copies of the current obscured card ONCE
    /// per item, OFF the hot path (not at release), using DiscardShatter.pixelated. Three levels at
    /// increasing block scales: width/24 (finest, matches the drag-down preview), width/13, width/7
    /// (coarsest, the in-bin look). The drag-down preview overlays level 0; on release the pour
    /// starts at level 0 (seamless, no density pop) and cross-fades through to level 2 as it nears
    /// the trash, so blockiness visibly increases into the bin. No Core Image work at release
    /// (CHANGE 2).
    private func renderPixPreview(for item: ReviewItem) {
        guard let obscured = queue.obscured(item) else { pixLevels = []; return }
        let w = CGFloat(obscured.width)
        let scales: [CGFloat] = [w / 24, w / 13, w / 7]   // fine -> coarse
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
            // up: Skip (clear of the header)
            VStack {
                directionControl("clock.arrow.circlepath", "Skip", controlAccent, .skip)
                    .padding(.top, 96)
                Spacer()
            }
            // down: Discard -> the trash can the discard pour falls into. Sits at the very bottom
            // edge, just above the safe-area inset (CHANGE 2). The pour in DiscardShatter is
            // coordinated to terminate exactly here (see discardTrashBottomInset).
            VStack {
                Spacer()
                trashControl
                    .scaleEffect(trashBump ? 1.18 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.5), value: trashBump)
                    // Publish this glyph's bounds so the pour terminates exactly here (CHANGE 2).
                    .anchorPreference(key: TrashCenterKey.self, value: .bounds) { $0 }
                    .padding(.bottom, ReviewView.discardTrashBottomInset)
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

    /// The Discard target. In Deck mode it is the plain translucent control. In Exposé it becomes
    /// the fixed "trash island" (CHANGE 4): a SOLID, opaque pill that fully occludes the carousel
    /// thumbnails scrolling behind it, with a reserved well that WIDENS as the user drags a card
    /// down (driven by `discardArming`) so the well visibly opens as you pull down, then settles.
    @ViewBuilder
    private var trashControl: some View {
        if settings.cardAdvanceStyle == .expose {
            // Extra horizontal padding opens the well as the drag deepens: a modest gap at rest
            // (8pt) widening up to ~26pt at full arm, so thumbnails are pushed further behind the
            // island the more you pull down. SOLID dark fill (not translucent) so thumbnails passing
            // behind are cleanly occluded, Dynamic-Island style.
            let wellPad = 8 + discardArming * 18
            Button { commit(.discard) } label: {
                VStack(spacing: 4) {
                    Image(systemName: "trash.fill").font(.title3.bold())
                    Text("Discard").font(.caption2.bold())
                }
                .foregroundStyle(controlAccent)
                .padding(.horizontal, 12 + wellPad).padding(.vertical, 10)
                .background(
                    Capsule().fill(Color(white: 0.08))   // solid, fully occluding island fill
                )
            }
            .buttonStyle(.plain)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: discardArming)
        } else {
            directionControl("trash.fill", "Discard", controlAccent, .discard)
        }
    }

    // MARK: gestures
    private func dragGesture(imageSize: CGSize, display: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { drag = $0.translation }
            .onEnded { value in
                let action = swipeAction(translation: value.translation, threshold: threshold)
                commit(action)
            }
    }

    private func commit(_ action: SwipeAction) {
        switch action {
        case .save:
            fireCommit(.impact(flexibility: .rigid))   // crisp single tap, not the slow .success pattern
            // Fold + file (CHANGE 1): ONE continuous motion, no swivel, no positional jump. Hand the
            // current visual position from `drag` to `exitOffset` WITHOUT animation, and zero `drag`.
            // The card does not move (exitOffset takes over the exact offset) and the swipe tilt snaps
            // to 0 instantly (rotation source is now 0) -> no swivel, no jump. Then a single spring
            // folds the card inward on BOTH axes to ~1/3 while filing into the folder. The queue
            // mutates only in the completion (deferred-mutation). No 3D rotation, no colour.
            var snap = Transaction(); snap.disablesAnimations = true
            withTransaction(snap) { exitOffset = drag; drag = .zero }
            let target = folderTravel()
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                saveProgress = 1
                exitOffset = target
            } completion: {
                Task { await queue.save() }
                reviewedCount += 1
                var reset = Transaction(); reset.disablesAnimations = true
                withTransaction(reset) { saveProgress = 0; exitOffset = .zero; drag = .zero }
                folderBump = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { folderBump = false }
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
                shatterImage = img
            } else {
                queue.discard(); reviewedCount += 1   // fail-safe if rendering failed
            }
        case .skip:
            fireCommit(.impact(weight: .light))
            // Tuck the card UP and shrink it (it's going to the back of the queue), THEN skip.
            // Direction now matches the up gesture; motion + target polished next step.
            animateExit(to: CGSize(width: 0, height: -cardSize.height * 0.95), scale: 0.6) {
                queue.skip()
                reviewedCount += 1
            }
        case .undo:
            fireCommit(.selection)
            // Keep it simple: spring the drag back and restore; the restored card just appears.
            withAnimation(.spring(duration: 0.25)) { drag = .zero }
            Task { await queue.undo() }
        case .none:
            withAnimation(.spring()) { drag = .zero }
        }
    }

    /// Animate the OUTGOING card off-screen, then run `mutate` (the queue change) and reset to a
    /// neutral position for the next card without animating. iOS 17 `withAnimation(_:completion:)`.
    private func animateExit(to offset: CGSize, scale: CGFloat, then mutate: @escaping () -> Void) {
        withAnimation(.easeIn(duration: 0.28)) {
            exitOffset = offset
            exitScale = scale
        } completion: {
            mutate()
            exitOffset = .zero
            exitScale = 1
            drag = .zero   // neutral for the next card (no animation)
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

    /// Set the flavour then bump the tick so the commit `.sensoryFeedback` fires once.
    private func fireCommit(_ feedback: SensoryFeedback) {
        committedFeedback = feedback
        commitTick += 1
    }

    private func handleTap(_ location: CGPoint, imageSize: CGSize, display: CGSize) {
        if let idx = faceIndex(atDisplayPoint: location, imageSize: imageSize, displaySize: display,
                               faces: queue.current?.faces ?? []) {
            queue.toggleFace(idx)
        }
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
