import Foundation
import os
import PhotoCullCore

private let log = Logger(subsystem: "io.github.johnw-07.photocull", category: "delete")

/// Review grid and permanent delete. The ONLY delete path: review screen → the Delete button (click only,
/// `requestDelete`) → confirm sheet → its destructive "Delete" button (`confirmDelete`). Every step re-checks
/// that the card is present and writable and that the confirmed shots are exactly the current rejects.
extension AppModel {
    /// Writable, present card with at least one reject.
    var canDelete: Bool {
        guard let card, !card.isReadOnly, !isEjected, cards.contains(where: { $0.id == card.id }) else { return false }
        return !state.rejects.isEmpty
    }

    func openReview() {
        guard card != nil, cache != nil else { return }   // not during the scan: tiles need the cache
        review.open(cache: cache)
    }

    /// Key repeat is ignored so a held key toggles nothing; nothing runs while the confirm, a delete or the result is up.
    func performReview(_ command: Command, isRepeat: Bool) {
        guard !isRepeat, !review.isBusy else { return }
        switch command {
        case .undo: apply(state.undone(), direction: .forward)
        case .close: closeReview()
        case .previous, .next, .toggleReject, .toggleZoom, .toggleInfo, .toggleStats, .openCompare, .keepOnlySelection,
             .openReview, .openLibrary, .showOriginal, .openCull, .goHome:
            break   // not bound on review
        }
    }

    /// Click on a tile: un-reject (no advance); the tile leaves the grid.
    func unrejectInReview(_ id: Shot.ID) {
        guard review.isActive, !review.isBusy, !isEjected, state.rejects.contains(id) else { return }
        apply(state.togglingReject(id), direction: .forward)
    }

    /// Back to the viewer on the current shot (already clamped if shots were removed).
    func closeReview() {
        review.close()
        show()
    }

    // MARK: - Delete

    /// The Delete button (click only): opens the confirm sheet for the current rejects.
    func requestDelete() {
        guard review.isActive, !review.isBusy, canDelete else { return }
        review.confirm(state.rejectedShots)
    }

    func cancelDelete() { review.cancelConfirm() }

    /// The confirm sheet's destructive "Delete" button only (no keyboard shortcut).
    func confirmDelete() {
        let shots = review.takePending()
        guard review.isActive, !review.isDeleting, canDelete, !shots.isEmpty,
              shots.map(\.id) == state.rejectedShots.map(\.id) else {
            return log.error("delete refused: state changed since the confirm")
        }
        let token = review.beginDeleting(total: shots.count)
        log.info("deleting \(shots.count) shots")
        Task { await commitDelete(shots, token: token) }
    }

    func dismissDeleteResult() { review.dismissResult() }

    /// Deletes off the main actor; a shot counts as deleted only if every one of its files was removed.
    private func commitDelete(_ shots: [Shot], token: Int) async {
        let review = self.review
        let report = await Task.detached(priority: .userInitiated) {
            DeleteCommitter.delete(shots, progress: { done in Task { @MainActor in review.progressed(done, token: token) } })
        }.value
        let removed = Set(report.deleted)
        let deleted = shots.filter { !$0.files.isEmpty && $0.files.allSatisfy(removed.contains) }
        log.info("deleted \(deleted.count)/\(shots.count) shots; \(report.failed.count) files failed")
        guard token == review.generation else { return log.error("delete finished after the card was closed") }
        if !deleted.isEmpty { removeShots(Set(deleted.map(\.id))) }
        let pc = deleted.isEmpty ? nil : await transfer.committedDelete(Set(deleted.map(\.id)))
        guard token == review.generation else { return log.error("delete finished after the card was closed") }
        review.finishDeleting(DeleteResult(deleted: deleted, failures: report.failed, pcWaiting: pc?.waiting))
    }

    /// Removal saved as usual; bursts regrouped and the cache refocused on the new shots array.
    private func removeShots(_ ids: Set<Shot.ID>) {
        apply(state.removing(ids), direction: .forward)
        addDates([:], token: generation)
        guard let cache else { return }
        let (index, shots) = (state.index, state.shots)
        Task { await cache.focus(on: index, direction: .forward, in: shots) }
    }
}
