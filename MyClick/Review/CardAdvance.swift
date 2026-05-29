// MyClick/Review/CardAdvance.swift
import SwiftUI

/// Renders the card stack for a given advance style. The front card is provided by the caller as
/// `content`; this owns how upcoming cards are presented behind/around it and the advance motion.
struct CardStackBackground: View {
    let style: CardAdvanceStyle
    let upcoming: [ReviewItem]          // items behind the front (queue.items.dropFirst())
    let render: (ReviewItem) -> Image?  // obscured thumbnail renderer

    var body: some View {
        switch style {
        case .deck:   deck
        case .expose: expose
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

    // Exposé: a horizontal strip of upcoming thumbnails above the focus card.
    private var expose: some View {
        VStack {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(upcoming.prefix(8)) { item in
                        render(item)?.resizable().scaledToFill()
                            .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
                            .opacity(0.7)
                    }
                }.padding(.horizontal, 16)
            }
            .frame(height: 64)
            Spacer()
        }
        .padding(.top, 120)   // clear the header (counter + trust chip rows); tune later
    }
}
