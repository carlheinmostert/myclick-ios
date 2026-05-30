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

/// Exposé: the bottom carousel, a FIT-TO-WIDTH MAGNIFYING SCRUBBER (CHANGE 1). It shows EVERY item
/// still in the tray on screen at once — the thumb size shrinks as the count grows (see
/// `ScrubberLayout.thumbWidth`), so the strip is ALWAYS bounded to the screen width and can never
/// push the Save/Undo side controls off-screen, even at 20+ items (the bug this fixes). No ScrollView.
///
/// While scrubbing, the thumbnail under the finger POPS to a larger, clear preview that lifts above
/// the strip (a Dock-style fisheye gently scales its 1-2 neighbours too). At rest, the current item
/// is ringed in `Color.brandAccent`. Dragging maps the touch x to an index via `ScrubberLayout.index`
/// and jumps the big review card LIVE (`onScrub`); a tap jumps too. It never reorders the tray.
/// Pinned at the very bottom of the screen; Discard floats above it.
struct UpcomingStrip: View {
    let items: [ReviewItem]
    let currentIndex: Int
    let availableWidth: CGFloat          // the strip's usable width (from a GeometryReader in ReviewView)
    let render: (ReviewItem) -> Image?
    let onScrub: (Int) -> Void

    /// The index the finger is currently over while scrubbing; nil at rest. Drives the magnified pop.
    @State private var scrubIndex: Int? = nil

    // The strip's resting height; the popped preview lifts ABOVE this band so it isn't clipped.
    private static let bandHeight: CGFloat = 64
    private static let popLift: CGFloat = 56   // how far above the band the focused preview floats

    private var thumb: CGFloat { ScrubberLayout.thumbWidth(forCount: items.count, availableWidth: availableWidth) }

    /// Dock-style scale for the thumb at `i`: the focused one pops biggest; its 1-2 neighbours scale
    /// with a falloff; everything else rests at 1. Only applies while scrubbing.
    private func popScale(_ i: Int) -> CGFloat {
        guard let f = scrubIndex else { return 1 }
        let d = abs(i - f)
        switch d {
        case 0:  return 2.1   // the one under the finger pops to a clear preview
        case 1:  return 1.45
        case 2:  return 1.15
        default: return 1
        }
    }

    var body: some View {
        // CENTRE-positioned layout (no HStack, no ScrollView): each thumb sits at its computed centre
        // (ScrubberLayout.centreX) so the row is ALWAYS bounded to availableWidth and can never grow
        // past the screen and shove the Save/Undo side controls off (CHANGE 1 fix). At saturation the
        // centre pitch falls below the thumb width, so thumbs overlap slightly instead of overflowing.
        ZStack {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                let scale = popScale(i)
                let isFocused = (scrubIndex ?? currentIndex) == i
                let cx = ScrubberLayout.centreX(i, count: items.count, availableWidth: availableWidth)
                render(item)?.resizable().scaledToFill()
                    .frame(width: thumb, height: thumb)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        // At rest the current item is ringed; while scrubbing the focused (popped)
                        // one is ringed instead so the eye follows the finger.
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.brandAccent, lineWidth: isFocused ? 3 : 0)
                    }
                    .opacity(scrubIndex == nil ? (i == currentIndex ? 1 : 0.7) : (scale > 1 ? 1 : 0.6))
                    // Magnified focus: the popped thumb scales up from its bottom edge and lifts above
                    // the band so it reads as a clear floating preview, not a row item that grew.
                    .scaleEffect(scale, anchor: .bottom)
                    .zIndex(scale)
                    // Position the (resting) centre, then lift the popped one above the band.
                    .position(x: cx, y: Self.bandHeight / 2)
                    .offset(y: scale > 1 ? -Self.popLift * (scale - 1) / 1.1 : 0)
                    .animation(.spring(response: 0.22, dampingFraction: 0.75), value: scrubIndex)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.bandHeight)
        .contentShape(Rectangle())
        // Scrub: live jump-to-review as the finger moves; minimumDistance 0 so a tap also jumps.
        // `scrubIndex` is set on every change (driving the pop) and cleared on release (back to rest).
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let idx = ScrubberLayout.index(forX: value.location.x, count: items.count, availableWidth: availableWidth)
                    scrubIndex = idx
                    onScrub(idx)
                }
                .onEnded { _ in scrubIndex = nil }
        )
    }
}
