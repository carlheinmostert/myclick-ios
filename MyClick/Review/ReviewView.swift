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
    @State private var savePulse = false          // brief green pulse on save
    private let threshold: CGFloat = 90   // tune on device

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
                card(for: item)
            } else {
                emptyState
            }
            header
            if let img = shatterImage {
                DiscardShatter(image: img) { shatterImage = nil }
                    .ignoresSafeArea()
            }
            if savePulse {
                Color.green.opacity(0.25).ignoresSafeArea()
                    .overlay(Image(systemName: "checkmark.circle.fill").font(.system(size: 80)).foregroundStyle(.green))
                    .transition(.opacity)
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
            .contentShape(Rectangle())
            .offset(drag)
            .rotationEffect(.degrees(Double(drag.width / 20)))
            .gesture(dragGesture(imageSize: CGSize(width: item.original.width, height: item.original.height),
                                 display: display))
            .onTapGesture { location in
                handleTap(location, imageSize: CGSize(width: item.original.width, height: item.original.height),
                          display: display)
            }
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
            Task {
                withAnimation(.easeOut(duration: 0.25)) { savePulse = true }
                await queue.save()
                withAnimation { savePulse = false }
                resetDrag()
            }
        case .discard:
            fireCommit(.warning)
            // FALLBACK: if the shatter underperforms on device, replace these two lines with a
            // restrained card .scaleEffect(to: 0) + red overlay over 0.25s.
            if let item = queue.current, let img = queue.obscured(item) {
                shatterImage = img
                queue.discard()   // remove from the model immediately; the overlay plays over the gap
            }
            resetDrag()
        case .skip:    fireCommit(.impact(weight: .light));  queue.skip(); resetDrag()
        case .undo:    fireCommit(.selection);               Task { await queue.undo(); resetDrag() }
        case .none:    withAnimation(.spring()) { drag = .zero }
        }
    }
    /// Set the flavour then bump the tick so the commit `.sensoryFeedback` fires once.
    private func fireCommit(_ feedback: SensoryFeedback) {
        committedFeedback = feedback
        commitTick += 1
    }
    private func resetDrag() { withAnimation(.spring(duration: 0.25)) { drag = .zero } }

    private func handleTap(_ location: CGPoint, imageSize: CGSize, display: CGSize) {
        if let idx = faceIndex(atDisplayPoint: location, imageSize: imageSize, displaySize: display,
                               faces: queue.current?.faces ?? []) {
            queue.toggleFace(idx)
        }
    }
}
