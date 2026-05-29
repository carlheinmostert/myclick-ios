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
