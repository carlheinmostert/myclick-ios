// MyClick/Review/ReviewQueue.swift
import SwiftUI
import CoreGraphics

/// The private in-app review tray. Holds pending items in memory (never to disk). The front item
/// is the current card. Save renders the obscured image and writes it to Photos; discard destroys;
/// skip rotates to the back; undo restores the last discarded/skipped card (not saves).
@MainActor
final class ReviewQueue: ObservableObject {
    @Published private(set) var items: [ReviewItem] = []

    private let obscurer: ImageObscuring
    private let saver: PhotoSaving

    private enum Disposition { case discarded, skipped }
    private var lastDispatched: (item: ReviewItem, disposition: Disposition)?

    init(obscurer: ImageObscuring, saver: PhotoSaving) {
        self.obscurer = obscurer
        self.saver = saver
    }

    var current: ReviewItem? { items.first }
    var count: Int { items.count }

    func enqueue(_ item: ReviewItem) { items.append(item) }

    /// Obscured render of an item (for display and save). Nil if rendering fails.
    func obscured(_ item: ReviewItem) -> CGImage? { obscuredImage(for: item, using: obscurer) }

    /// Flip a face's hide/show state on the front card (tap-to-fix).
    func toggleFace(_ index: Int) {
        guard !items.isEmpty, items[0].faces.indices.contains(index) else { return }
        items[0].faces[index].isHidden.toggle()
    }

    /// Render the obscured image and write it to Photos, then drop the front item. Fail-closed:
    /// if rendering fails, nothing is saved and the item stays in the tray. Saves are not undoable.
    func save() async {
        guard let item = items.first, let out = obscured(item) else { return }
        do {
            try await saver.save(out)
            items.removeFirst()
            lastDispatched = nil
        } catch {
            // leave the item in the tray; the screen surfaces the error
        }
    }

    /// Destroy the front item; nothing is written.
    func discard() {
        guard !items.isEmpty else { return }
        let item = items.removeFirst()
        lastDispatched = (item, .discarded)
    }

    /// Move the front item to the back (decide later).
    func skip() {
        guard !items.isEmpty else { return }
        let item = items.removeFirst()
        items.append(item)
        lastDispatched = (item, .skipped)
    }

    /// Restore the last discarded/skipped card to the front. No-op after a save.
    func undo() async {
        guard let last = lastDispatched else { return }
        switch last.disposition {
        case .discarded:
            items.insert(last.item, at: 0)
        case .skipped:
            if let idx = items.firstIndex(where: { $0.id == last.item.id }) {
                let it = items.remove(at: idx); items.insert(it, at: 0)
            } else {
                items.insert(last.item, at: 0)
            }
        }
        lastDispatched = nil
    }
}
