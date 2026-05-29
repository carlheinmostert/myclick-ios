// MyClick/Review/CardAdvance.swift
import SwiftUI

/// The behind-the-card treatment. Deck shows receding dimmed cards behind the focus card; Exposé
/// puts nothing here (its filmstrip lives in the header via `UpcomingStrip`, so the photo can never
/// cover it and the style toggle can never overlap it).
struct CardStackBackground: View {
    let style: CardAdvanceStyle
    let upcoming: [ReviewItem]          // items behind the front (queue.items.dropFirst())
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

/// Exposé: one continuous horizontal filmstrip of upcoming thumbnails spanning the full width of
/// the bottom band (CHANGE 4). It is rendered BEHIND the trash island in ReviewView, so the strip
/// scrolls behind the solid island pill and is cleanly occluded by it (Dynamic-Island style). Edge
/// insets let the first/last thumbnails scroll right up to the screen edges.
struct UpcomingStrip: View {
    let upcoming: [ReviewItem]
    let render: (ReviewItem) -> Image?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(upcoming.prefix(16)) { item in
                    render(item)?.resizable().scaledToFill()
                        .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
                        .opacity(0.7)
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 64)
    }
}
