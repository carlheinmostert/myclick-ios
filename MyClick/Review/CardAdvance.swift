// MyClick/Review/CardAdvance.swift
import SwiftUI

/// The behind-the-card treatment. Deck shows receding dimmed cards behind the focus card; Exposé
/// puts nothing here (its scrubber lives in ReviewView via `UpcomingStrip`, so the photo can never
/// cover it and the style toggle can never overlap it).
struct CardStackBackground: View {
    let style: CardAdvanceStyle
    let upcoming: [ReviewItem]          // the items OTHER than the current one (CHANGE 2: index-based)
    let render: (ReviewItem) -> Image?  // obscured thumbnail renderer

    var body: some View {
        switch style {
        case .deck:   deck
        case .expose: EmptyView()
        }
    }

    // Deck: a couple of receding, dimmed cards behind the focus card.
    private var deck: some View {
        ZStack {
            ForEach(Array(upcoming.prefix(2).enumerated().reversed()), id: \.element.id) { i, item in
                let depth = CGFloat(i + 1)
                RoundedRectangle(cornerRadius: 16)
                    .fill(.white.opacity(0.06))
                    .overlay { render(item)?.resizable().scaledToFit().opacity(0.25) }
                    .scaleEffect(1 - depth * 0.04)
                    .offset(y: depth * 14)
            }
        }
    }
}

/// Exposé: the bottom carousel, now a SCRUBBER (CHANGE 2). It shows EVERY item still in the tray
/// (not just the upcoming ones) as 56x56 thumbnails, with the item at `currentIndex` ringed in the
/// accent colour. Dragging along the strip maps the touch x-position to a thumbnail index and jumps
/// the big review card to it LIVE (rapid scrub via `onScrub`); a tap jumps too. It does NOT reorder
/// the tray. Pinned at the very bottom of the screen; Discard floats above it.
struct UpcomingStrip: View {
    let items: [ReviewItem]
    let currentIndex: Int
    let render: (ReviewItem) -> Image?
    let onScrub: (Int) -> Void

    // Thumb geometry — shared by the layout and the x -> index mapping. Device-tunable.
    private static let thumb: CGFloat = 56
    private static let spacing: CGFloat = 8
    private static let edgeInset: CGFloat = 16
    private var stride: CGFloat { Self.thumb + Self.spacing }

    /// Map a horizontal touch position (in the strip's coordinate space) to a clamped item index.
    /// The first thumb starts at `edgeInset`; each subsequent one is `stride` further along.
    private func index(forX x: CGFloat) -> Int {
        guard !items.isEmpty else { return 0 }
        let local = x - Self.edgeInset
        let i = Int((local / stride).rounded(.down))
        return min(max(0, i), items.count - 1)
    }

    var body: some View {
        // No ScrollView: the scrubber maps absolute touch x to an index, so the strip is a fixed
        // row. (Long trays clip at the edges; thumb sizing is device-tuned in the morning.)
        HStack(spacing: Self.spacing) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                render(item)?.resizable().scaledToFill()
                    .frame(width: Self.thumb, height: Self.thumb)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .opacity(i == currentIndex ? 1 : 0.7)
                    .overlay {
                        // The current item is ringed in the accent colour.
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.brandAccent, lineWidth: i == currentIndex ? 3 : 0)
                    }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Self.edgeInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 64)
        .contentShape(Rectangle())
        // Scrub: live jump-to-review as the finger moves; minimumDistance 0 so a tap also jumps.
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in onScrub(index(forX: value.location.x)) }
        )
    }
}
