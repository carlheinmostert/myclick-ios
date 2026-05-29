// MyClick/Review/ReviewView.swift
import SwiftUI
import CoreGraphics

struct ReviewView: View {
    @ObservedObject var queue: ReviewQueue
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var drag: CGSize = .zero
    private let threshold: CGFloat = 90   // tune on device

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let item = queue.current {
                card(for: item)
            } else {
                emptyState
            }
            header
        }
    }

    // MARK: header (counter + exit)
    private var header: some View {
        VStack {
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
            .padding(.horizontal, 16).padding(.top, 8)
            Spacer()
        }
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
                trustChip(item).position(x: 90, y: 70)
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
        Text("\(item.hiddenCount) hidden · \(item.keptYoursCount) of yours kept")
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
        case .save:    Task { await queue.save(); resetDrag() }
        case .discard: queue.discard(); resetDrag()
        case .skip:    queue.skip(); resetDrag()
        case .undo:    Task { await queue.undo(); resetDrag() }
        case .none:    withAnimation(.spring()) { drag = .zero }
        }
    }
    private func resetDrag() { withAnimation(.spring(duration: 0.25)) { drag = .zero } }

    private func handleTap(_ location: CGPoint, imageSize: CGSize, display: CGSize) {
        if let idx = faceIndex(atDisplayPoint: location, imageSize: imageSize, displaySize: display,
                               faces: queue.current?.faces ?? []) {
            queue.toggleFace(idx)
        }
    }
}
