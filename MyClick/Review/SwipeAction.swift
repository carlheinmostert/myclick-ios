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

/// Map a leftward drag distance to a 0...1 SAVE FOLD amount (CHANGE 1), the save mirror of
/// `discardPixelateAmount`. The card progressively folds as it is dragged LEFT (toward the folder),
/// driven live by the drag; it is fully folded a bit past the save threshold (at 1.3x threshold), so
/// the hand-off into the folder continues seamlessly from a nearly-folded card. Rightward or zero
/// drag -> 0 (no fold); clamped to 1 above 1.3x threshold to the left.
func saveDragFold(dragWidth: CGFloat, threshold: CGFloat) -> CGFloat {
    guard threshold > 0 else { return 0 }
    guard dragWidth < 0 else { return 0 }
    return min(1, -dragWidth / (threshold * 1.3))
}

/// Pick the pre-rendered pixelation level to show during the discard DRAG, and how much to blend
/// toward the next coarser one (CHANGE 2). Given a normalised progress 0...1 across the drag and the
/// number of selectable levels (the fine -> standard window: levels 0...stop), returns the lower
/// index and a 0...1 blend toward index+1. At progress 0 the block size is the FINEST level (index
/// 0); at progress 1 it lands exactly on the standard level (`stop`), where the drag ends and the
/// pour begins. Clamped at both ends so the released drag and the pour start on the same block size.
/// `stop` is the index of the standard level (e.g. 2 = w/24 in a 5-level [w/48, w/34, w/24, w/13,
/// w/7] set); the drag only ever ramps across levels 0...stop.
func discardDragLevel(progress: CGFloat, stop: Int) -> (lower: Int, blend: CGFloat) {
    guard stop > 0 else { return (0, 0) }
    let p = min(1, max(0, progress))
    let scaled = p * CGFloat(stop)         // 0 ... stop
    let lower = min(stop - 1, Int(scaled)) // last index whose window we're in (clamped so blend stays valid at p == 1)
    let blend = min(1, max(0, scaled - CGFloat(lower)))
    return (lower, blend)
}
