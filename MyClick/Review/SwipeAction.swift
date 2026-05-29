// MyClick/Review/SwipeAction.swift
import CoreGraphics

enum SwipeAction: Equatable { case save, discard, skip, undo, none }

/// Map a drag translation to a committed action once it passes `threshold`. The dominant axis
/// decides (horizontal wins ties): left=save, right=undo, up=skip, down=discard.
func swipeAction(translation t: CGSize, threshold: CGFloat) -> SwipeAction {
    if abs(t.width) >= abs(t.height) {
        if t.width <= -threshold { return .save }
        if t.width >= threshold { return .undo }
    } else {
        if t.height <= -threshold { return .skip }
        if t.height >= threshold { return .discard }
    }
    return .none
}

/// Map a downward drag distance to a 0...1 pixelation amount for the discard preview (CHANGE 3).
/// The live card progressively pixelates as it is dragged DOWN; it is fully pixelated a bit past
/// the discard threshold (at 1.3x threshold), so the hand-off into the trash pour starts from a
/// fully blocky card. Zero or upward drag -> 0; clamped to 1 above 1.3x threshold.
func discardPixelateAmount(dragHeight: CGFloat, threshold: CGFloat) -> CGFloat {
    guard threshold > 0 else { return 0 }
    return min(1, max(0, dragHeight / (threshold * 1.3)))
}
