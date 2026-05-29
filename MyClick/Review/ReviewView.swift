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
    @State private var saveGlow = false           // green edge glow riding the card as it docks to Photos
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
                    // The shatter IS the discard exit: mutate the queue only when the float finishes.
                    queue.discard()
                    shatterImage = nil
                    drag = .zero
                    reviewedCount += 1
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
                dragCue
            }
            // Green "docking to Photos" glow rides the card as it flies left on save.
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(Color.green, lineWidth: 6)
                    .opacity(saveGlow ? 0.9 : 0)
            }
            .contentShape(Rectangle())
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

    // MARK: live destination cue while dragging
    private var dragCue: some View {
        let action = swipeAction(translation: drag, threshold: threshold)
        return Group {
            switch action {
            case .save:    cueLabel("SAVE", .green, .leading)
            case .discard: cueLabel("DISCARD", .red, .top)
            case .skip:    cueLabel("SKIP", .gray, .bottom)
            case .undo:    cueLabel("UNDO", .blue, .trailing)
            case .none:    EmptyView()
            }
        }
    }
    private func cueLabel(_ text: String, _ color: Color, _ edge: Alignment) -> some View {
        Text(text).font(.title.bold()).foregroundStyle(color)
            .padding(12).background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge)
            .padding(24)
    }

    // MARK: directional gesture controls (discoverability + tap targets)
    // Laid out around the card in their swipe directions so the layout teaches the gesture map:
    //              [ up: Discard ]
    // [ left: Save ]   photo   [ right: Undo ]
    //              [ down: Skip ]
    // All one accent colour; direction reads from position + label. They start prominent and
    // quieten once the user is fluent. Tapping routes through commit(_:) so taps fire the same
    // exit animation + haptics as a swipe.
    private var controlsOpacity: Double { reviewedCount >= fluentAfter ? 0.25 : 0.7 }

    // All four controls share one accent colour (orange placeholder for the not-yet-chosen
    // key colour). Direction stays readable from position + label, not hue.
    private let controlAccent: Color = .orange

    private var directionalControls: some View {
        ZStack {
            // up: Discard (clear of the header)
            VStack {
                directionControl("arrow.up", "Discard", controlAccent, .discard)
                    .padding(.top, 96)
                Spacer()
            }
            // down: Skip (above the Exposé strip area)
            VStack {
                Spacer()
                directionControl("arrow.down", "Skip", controlAccent, .skip)
                    .padding(.bottom, 120)
            }
            // left: Save / right: Undo
            HStack {
                directionControl("arrow.left", "Save", controlAccent, .save)
                    .padding(.leading, 12)
                Spacer()
                directionControl("arrow.right", "Undo", controlAccent, .undo)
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
            // Fly the card off-screen left with a slight shrink and a green glow, THEN save.
            withAnimation(.easeOut(duration: 0.18)) { saveGlow = true }
            animateExit(to: CGSize(width: -cardSize.width * 1.3, height: 0), scale: 0.85) {
                saveGlow = false
                Task { await queue.save() }
                reviewedCount += 1
            }
        case .discard:
            fireCommit(.warning)
            // The dematerialise IS the exit. Hand the obscured image to DiscardShatter; its
            // completion (in the body) mutates the queue. The live card is hidden while it plays.
            // FALLBACK: if the float underperforms on device, replace this with an animateExit
            // upward over ~0.25s and a plain queue.discard().
            if let item = queue.current, let img = queue.obscured(item) {
                shatterImage = img
            } else {
                queue.discard(); reviewedCount += 1   // fail-safe if rendering failed
            }
        case .skip:
            fireCommit(.impact(weight: .light))
            // Tuck the card down and shrink it (it's going to the back of the queue), THEN skip.
            animateExit(to: CGSize(width: 0, height: cardSize.height * 0.95), scale: 0.6) {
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
