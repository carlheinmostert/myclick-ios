// MyClick/Review/ReviewView.swift
import SwiftUI
import CoreGraphics

struct ReviewView: View {
    @ObservedObject var queue: ReviewQueue
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var drag: CGSize = .zero
    @State private var commitTick = 0
    @State private var committedFeedback: SensoryFeedback = .success
    @State private var shatterImage: CGImage?     // non-nil while the discard animation plays
    @State private var exitOffset: CGSize = .zero // the outgoing card flies here, then the queue mutates
    @State private var exitScale: CGFloat = 1
    @State private var saveFold: CGFloat = 0       // 0 = open card, 1 = folded sliver (drives the save "fold + file")
    @State private var saveTint = false            // green "kept" tint riding the card as it folds into the folder
    @State private var folderBump = false          // folder target gives a small acknowledging bump on landing
    @State private var trashBump = false           // trash target bumps as the discard pour lands
    @State private var cardSize: CGSize = UIScreen.main.bounds.size  // captured from the card's GeometryReader
    @State private var reviewedCount = 0          // controls fade once the user is fluent
    private let threshold: CGFloat = 90   // tune on device
    private let fluentAfter = 6           // controls quieten once this many cards reviewed

    /// The action the current drag would commit to right now (drives the armed pulse).
    private var activeCue: SwipeAction { swipeAction(translation: drag, threshold: threshold) }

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
                directionalControls
            } else {
                emptyState
            }
            header
            if let img = shatterImage {
                DiscardShatter(image: img, displaySize: cardSize) {
                    // The shatter IS the discard exit: mutate the queue only when the pour lands.
                    queue.discard()
                    shatterImage = nil
                    drag = .zero
                    reviewedCount += 1
                    // Trash target bumps as the blocks land in it.
                    trashBump = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { trashBump = false }
                }
                .ignoresSafeArea()
            }
        }
        // Armed pulse: a soft tap the instant a drag crosses into an actionable zone, so you
        // know you can let go. Fires on any change into a non-.none cue.
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: activeCue) { _, newValue in
            newValue != .none
        }
        // Commit pulse: a distinct feedback flavour per accepted action.
        .sensoryFeedback(trigger: commitTick) { _, _ in committedFeedback }
        .overlay(alignment: .bottom) {
            if settings.cardAdvanceStyle == .expose, queue.count > 1 {
                UpcomingStrip(
                    upcoming: Array(queue.items.dropFirst()),
                    render: { item in queue.obscured(item).map { Image(decorative: $0, scale: 1, orientation: .up) } }
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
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
            // Green "kept" tint washes over the card as it folds and files into the folder.
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color.green)
                    .opacity(saveTint ? 0.28 : 0)
            }
            .contentShape(Rectangle())
            // Save fold: collapse the card width toward a thin sliver (scaleEffect x) plus a quick
            // 3D Y-rotation, anchored to the leading edge so it appears to fold shut INTO the folder
            // on the left. No effect at saveFold == 0 (every other action / resting state).
            .scaleEffect(x: 1 - saveFold * 0.92, y: 1 - saveFold * 0.08, anchor: .leading)
            .rotation3DEffect(.degrees(Double(saveFold * 72)), axis: (x: 0, y: 1, z: 0), anchor: .leading)
            .offset(x: drag.width + exitOffset.width, y: drag.height + exitOffset.height)
            .scaleEffect(exitScale)
            .rotationEffect(.degrees(Double(drag.width / 20)))
            .gesture(dragGesture(imageSize: CGSize(width: item.original.width, height: item.original.height),
                                 display: display))
            .onTapGesture { location in
                handleTap(location, imageSize: CGSize(width: item.original.width, height: item.original.height),
                          display: display)
            }
            .onAppear { cardSize = display }
            .onChange(of: display) { _, newValue in cardSize = newValue }
        }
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

    // All four controls share one accent colour (orange placeholder for the not-yet-chosen
    // key colour). Direction stays readable from position + label, not hue.
    private let controlAccent: Color = .orange

    private var directionalControls: some View {
        ZStack {
            // up: Skip (clear of the header)
            VStack {
                directionControl("clock.arrow.circlepath", "Skip", controlAccent, .skip)
                    .padding(.top, 96)
                Spacer()
            }
            // down: Discard -> the trash can the discard pour falls into (above the Exposé strip area)
            VStack {
                Spacer()
                directionControl("trash.fill", "Discard", controlAccent, .discard)
                    .scaleEffect(trashBump ? 1.18 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.5), value: trashBump)
                    .padding(.bottom, 120)
            }
            // left: Save -> the folder the card folds into / right: Undo
            HStack {
                directionControl("folder.fill", "Save", controlAccent, .save)
                    .scaleEffect(folderBump ? 1.18 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.5), value: folderBump)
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
            fireCommit(.success)
            // Fold + file: the card collapses to a sliver with a green "kept" tint and slides left
            // into the folder target, which gives a small acknowledging bump as it lands. The queue
            // mutates only in the animation completion (deferred-mutation pattern). ~0.45s.
            saveTint = true
            withAnimation(.easeIn(duration: 0.45)) {
                saveFold = 1
                exitOffset = CGSize(width: -cardSize.width * 0.42, height: 0)  // slip left toward the folder glyph
                exitScale = 0.8
            } completion: {
                Task { await queue.save() }
                reviewedCount += 1
                // Reset card transforms (no animation) so the next card starts clean.
                saveFold = 0
                saveTint = false
                exitOffset = .zero
                exitScale = 1
                drag = .zero
                // Folder bump acknowledges the landing.
                folderBump = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { folderBump = false }
            }
        case .discard:
            fireCommit(.warning)
            // The dematerialise IS the exit. Hand the obscured image to DiscardShatter; its
            // completion (in the body) mutates the queue. The live card is hidden while it plays.
            // FALLBACK: if the pour underperforms on device, replace this with an animateExit
            // downward over ~0.25s and a plain queue.discard().
            if let item = queue.current, let img = queue.obscured(item) {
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
