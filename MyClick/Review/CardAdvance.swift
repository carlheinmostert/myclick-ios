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

/// Exposé: the bottom carousel, a FIT-TO-WIDTH SCRUBBER (CHANGE 1). It shows EVERY item still in the
/// tray on screen at once — the thumb size shrinks as the count grows (see `ScrubberLayout.thumbWidth`),
/// so the strip is ALWAYS bounded to the screen width and can never push the Save/Undo side controls
/// off-screen, even at 20+ items (the bug this fixes). No ScrollView.
///
/// SCRUB FOCUS (build 38): the per-thumb Dock fisheye is GONE — it was slow/jarring and the popped
/// thumb was too small to read. Instead, while scrubbing, ONE large floating preview (~`previewSize`pt)
/// of the photo under the finger floats ABOVE the strip, tracking the finger's x 1:1 (clamped to stay
/// on-screen). It is bound DIRECTLY to the live scrub (no spring/animation), so it tracks the finger
/// instantly instead of lagging behind a per-frame spring. The strip thumbnails themselves stay at
/// their resting FIT size (no scale-up, no fisheye); at rest the current item is ringed in
/// `Color.brandAccent`. The preview disappears on drag end.
///
/// Dragging maps the touch x to an index via `ScrubberLayout.index` and jumps the big review card LIVE
/// (`onScrub`); a tap jumps too. It never reorders the tray. Pinned at the very bottom of the screen;
/// Discard floats above it.
struct UpcomingStrip: View {
    let items: [ReviewItem]
    let currentIndex: Int
    let availableWidth: CGFloat          // the strip's usable width (from a GeometryReader in ReviewView)
    let render: (ReviewItem) -> Image?
    let onScrub: (Int) -> Void

    /// The index the finger is currently over while scrubbing; nil at rest. Drives the floating preview.
    @State private var scrubIndex: Int? = nil
    /// The finger's live x (strip coordinate space) while scrubbing; positions the floating preview.
    @State private var scrubX: CGFloat = 0

    // The strip's resting height. The floating preview lifts ABOVE this band (negative y), so the band
    // must NOT clip its children — see `.clipped(false)`-equivalent (no clipShape applied to the band).
    private static let bandHeight: CGFloat = 64
    /// Side length of the single large floating scrub preview. Device-tunable.
    private static let previewSize: CGFloat = 120
    /// Gap between the top of the strip band and the bottom of the floating preview.
    private static let previewLift: CGFloat = 18

    private var thumb: CGFloat { ScrubberLayout.thumbWidth(forCount: items.count, availableWidth: availableWidth) }

    var body: some View {
        // CENTRE-positioned layout (no HStack, no ScrollView): each thumb sits at its computed centre
        // (ScrubberLayout.centreX) so the row is ALWAYS bounded to availableWidth and can never grow
        // past the screen and shove the Save/Undo side controls off (CHANGE 1 fix). At saturation the
        // centre pitch falls below the thumb width, so thumbs overlap slightly instead of overflowing.
        ZStack {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                let isCurrent = i == currentIndex
                let cx = ScrubberLayout.centreX(i, count: items.count, availableWidth: availableWidth)
                // Thumbnails stay at their RESTING fit size — no scale-up, no fisheye (build 38). The
                // current item is ringed in the accent; everything else rests dimmer.
                render(item)?.resizable().scaledToFill()
                    .frame(width: thumb, height: thumb)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.brandAccent, lineWidth: isCurrent ? 3 : 0)
                    }
                    .opacity(isCurrent ? 1 : 0.7)
                    .position(x: cx, y: Self.bandHeight / 2)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.bandHeight)
        .contentShape(Rectangle())
        // ONE large floating preview of the focused photo, ABOVE the strip near the finger's x (build
        // 38). Bound DIRECTLY to scrubIndex/scrubX with NO animation, so it tracks the finger 1:1
        // (snappy + legible) instead of bouncing tiny thumbs. Clamped to stay on-screen; gone at rest.
        .overlay(alignment: .topLeading) { floatingPreview }
        // Scrub: live jump-to-review as the finger moves; minimumDistance 0 so a tap also jumps.
        // `scrubIndex`/`scrubX` are set on every change (driving the preview) and cleared on release.
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let idx = ScrubberLayout.index(forX: value.location.x, count: items.count, availableWidth: availableWidth)
                    scrubIndex = idx
                    scrubX = value.location.x
                    onScrub(idx)
                }
                .onEnded { _ in scrubIndex = nil }
        )
    }

    /// The single large floating preview shown only while scrubbing. Positioned above the band with its
    /// horizontal centre at the finger's x, clamped so it never runs off either edge of the strip.
    @ViewBuilder private var floatingPreview: some View {
        if let idx = scrubIndex, items.indices.contains(idx), let img = render(items[idx]) {
            let half = Self.previewSize / 2
            // Clamp the preview's CENTRE x so the box stays fully on-screen within [half, width-half].
            let cx = min(max(half, scrubX), availableWidth - half)
            img.resizable().scaledToFill()
                .frame(width: Self.previewSize, height: Self.previewSize)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12).stroke(Color.brandAccent, lineWidth: 3)
                }
                .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
                // topLeading anchor: x = clamped centre minus half; y lifts the whole box above the band.
                .offset(x: cx - half, y: -(Self.previewSize + Self.previewLift))
                .allowsHitTesting(false)
        }
    }
}
