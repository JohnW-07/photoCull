import CoreGraphics
import Foundation
import Observation
import PhotoCullCore

/// What a finished delete did: the shots whose every file was removed, and each file that could not be.
struct DeleteResult: Equatable {
    let deleted: [Shot]
    let failures: [DeleteFailure]
    var pcWaiting: Int? = nil       // nil: not sending to the PC; else PC files still to delete

    @MainActor var headline: String {
        let size = ReviewModel.sizeText(deleted)
        switch pcWaiting {
        case nil: return "Deleted \(deleted.count) photos (\(size))"
        case 0?: return "Deleted \(deleted.count) photos on card + PC (\(size))"
        case let waiting?: return "Deleted \(deleted.count) photos on card (\(size)) · \(waiting) files waiting to delete on PC"
        }
    }
}

/// Review state: the grid's tile thumbnails and the confirm → delete → result steps.
/// Thumbnails come from the preview cache's embedded previews only, one read at a time, for visible tiles only.
@MainActor @Observable
final class ReviewModel {
    private(set) var isActive = false
    private(set) var images: [Shot.ID: CGImage] = [:]
    private(set) var unavailable: Set<Shot.ID> = []
    private(set) var isConfirming = false          // the confirm step of the delete sheet is up
    private(set) var pendingShots: [Shot] = []     // what the confirm names; the only shots a confirm can delete
    private(set) var isDeleting = false
    private(set) var deletedCount = 0              // shots done so far in the running delete
    private(set) var deleteTotal = 0
    private(set) var result: DeleteResult?         // the result step of the delete sheet is up

    /// Bumped on open/close; a delete or thumbnail that finishes under another generation is dropped.
    @ObservationIgnored private(set) var generation = 0
    @ObservationIgnored private var cache: PreviewCache?
    @ObservationIgnored private var queue: [Shot] = []
    @ObservationIgnored private var visible: Set<Shot.ID> = []
    @ObservationIgnored private var isLoading = false

    /// Keys, clicks and a second delete request are ignored while this is true.
    var isBusy: Bool { isConfirming || isDeleting || result != nil }

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false   // "0 bytes", not "Zero KB"
        return formatter
    }()

    /// Same string in the header, the button and the result sheet.
    static func sizeText(_ shots: [Shot]) -> String {
        byteFormatter.string(fromByteCount: shots.reduce(0) { $0 + $1.byteSize })
    }

    func open(cache: PreviewCache?) {
        close()
        (isActive, self.cache) = (true, cache)
    }

    func close() {
        generation += 1
        (isActive, cache, isLoading, queue, visible) = (false, nil, false, [], [])
        (images, unavailable) = ([:], [])
        (isConfirming, pendingShots, isDeleting, result) = (false, [], false, nil)
    }

    // MARK: - Delete steps

    func confirm(_ shots: [Shot]) { (pendingShots, isConfirming) = (shots, true) }

    func cancelConfirm() { (pendingShots, isConfirming) = ([], false) }

    /// Hands out the confirmed shots once.
    func takePending() -> [Shot] {
        defer { (pendingShots, isConfirming) = ([], false) }
        return pendingShots
    }

    /// Returns the generation the delete must still match when it finishes.
    func beginDeleting(total: Int) -> Int {
        (isDeleting, deletedCount, deleteTotal) = (true, 0, total)
        return generation
    }

    var progressText: String { "Deleting \(min(deletedCount + 1, deleteTotal)) of \(deleteTotal)…" }

    /// Progress hops arrive as separate tasks, so they may land out of order.
    func progressed(_ done: Int, token: Int) {
        guard token == generation, isDeleting else { return }
        deletedCount = max(deletedCount, done)
    }

    func finishDeleting(_ result: DeleteResult) { (isDeleting, self.result) = (false, result) }

    func dismissResult() { result = nil }

    // MARK: - Thumbnails

    /// A tile appeared: queue its thumbnail unless it is shown or queued.
    func request(_ shot: Shot) {
        visible.insert(shot.id)
        guard images[shot.id] == nil, !queue.contains(where: { $0.id == shot.id }) else { return }
        queue.append(shot)
        pump()
    }

    /// A tile disappeared (scrolled away or un-rejected): drop its image so memory follows the visible tiles.
    func release(_ id: Shot.ID) {
        visible.remove(id)
        queue.removeAll { $0.id == id }
        images[id] = nil
        unavailable.remove(id)
    }

    private func pump() {
        guard !isLoading, let cache, !queue.isEmpty else { return }
        isLoading = true
        let (shot, token) = (queue.removeFirst(), generation)
        Task { [weak self] in
            let image = await cache.thumbnail(for: shot)
            self?.loaded(image, for: shot.id, token: token)
        }
    }

    private func loaded(_ image: CGImage?, for id: Shot.ID, token: Int) {
        guard token == generation else { return }
        isLoading = false
        if visible.contains(id) {
            if let image { images[id] = image } else { unavailable.insert(id) }
        }
        pump()
    }
}
