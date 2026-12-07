import PhotoCullCore

private let notInBurstText = "Not part of a burst"

/// Burst compare: opening, keys and closing. Selection = `state.current`, moved only within the burst
/// compare opened with. X/K/C/Esc ignore key repeat so a held key does not toggle back and forth.
extension AppModel {
    var burstPosition: (index: Int, count: Int)? {
        guard let id = state.current?.id, let shotIDs = burstByID[id]?.shotIDs, shotIDs.count > 1,
              let i = shotIDs.firstIndex(of: id) else { return nil }
        return (i + 1, shotIDs.count)
    }

    /// Opens compare on the current shot's burst and focuses the cache on the burst's middle shot.
    func openCompare() {
        guard let cache, let shot = state.current else { return }
        guard let burst = burstByID[shot.id], burst.shotIDs.count > 1 else { return compare.showToast(notInBurstText) }
        let members = Set(burst.shotIDs)
        let middleID = burst.shotIDs[burst.shotIDs.count / 2]
        let shots = state.shots
        compare.open(burst, shots: shots.filter { members.contains($0.id) }, selection: shot.id, cache: cache)
        guard let middle = shots.firstIndex(where: { $0.id == middleID }) else { return }
        Task { await cache.focus(on: middle, direction: .forward, in: shots) }
    }

    func performCompare(_ command: Command, isRepeat: Bool) {
        guard let id = state.current?.id, let burst = compare.burst else { return }
        switch command {
        case .previous: moveSelection(.backward, in: burst)
        case .next: moveSelection(.forward, in: burst)
        case .toggleReject: if !isRepeat { apply(state.togglingReject(id), direction: .forward) }
        case .keepOnlySelection: if !isRepeat { apply(state.keepingOnly(id, in: burst), direction: .forward) }
        case .undo: apply(undoneInBurst(burst, selection: id), direction: .forward)
        case .close: if !isRepeat { closeCompare() }
        case .toggleZoom, .toggleInfo, .openCompare, .openReview, .toggleStats, .openLibrary, .showOriginal,
             .openCull, .goHome:
            break   // not bound on compare
        }
    }

    /// Click on a tile.
    func selectInCompare(_ id: Shot.ID) {
        guard compare.burst?.shotIDs.contains(id) == true else { return }
        apply(state.jumped(to: id), direction: .forward)
    }

    /// Back to the viewer on the selected shot through the normal display path.
    func closeCompare() {
        compare.close()
        show()
    }

    /// Clamped at the burst ends (no wrap).
    private func moveSelection(_ direction: Direction, in burst: Burst) {
        guard let id = state.current?.id, let i = burst.shotIDs.firstIndex(of: id) else { return }
        let next = i + (direction == .forward ? 1 : -1)
        guard burst.shotIDs.indices.contains(next) else { return }
        apply(state.jumped(to: burst.shotIDs[next]), direction: direction)
    }

    /// Undo restores rejects; a restored position outside the burst (a mark made before compare) keeps the selection.
    private func undoneInBurst(_ burst: Burst, selection: Shot.ID) -> CullState {
        let undone = state.undone()
        guard let restored = undone.current?.id, !burst.shotIDs.contains(restored) else { return undone }
        return undone.jumped(to: selection)
    }
}
