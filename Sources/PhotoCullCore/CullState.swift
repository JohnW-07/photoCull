import Foundation

public struct CullState: Equatable, Sendable {
    private struct Snapshot: Equatable, Sendable {
        let rejects: Set<Shot.ID>
        let index: Int
    }

    public let shots: [Shot]
    public let index: Int
    public let rejects: Set<Shot.ID>
    private let undoStack: [Snapshot]

    public init(shots: [Shot], index: Int = 0, rejects: Set<Shot.ID> = []) {
        self.init(shots: shots, index: index, rejects: rejects, undoStack: [])
    }

    private init(shots: [Shot], index: Int, rejects: Set<Shot.ID>, undoStack: [Snapshot]) {
        self.shots = shots
        self.index = shots.isEmpty ? 0 : min(max(index, 0), shots.count - 1)
        self.rejects = rejects
        self.undoStack = undoStack
    }

    public var current: Shot? { shots.indices.contains(index) ? shots[index] : nil }
    public var isCurrentRejected: Bool { current.map { rejects.contains($0.id) } ?? false }
    public var canUndo: Bool { !undoStack.isEmpty }
    public var rejectedShots: [Shot] { shots.filter { rejects.contains($0.id) } }

    public func moved(_ direction: Direction) -> CullState {
        with(index: index + (direction == .forward ? 1 : -1))
    }

    public func jumped(to id: Shot.ID) -> CullState {
        guard let i = shots.firstIndex(where: { $0.id == id }) else { return self }
        return with(index: i)
    }

    /// Reject + advance (stay on last); un-reject stays.
    public func togglingReject() -> CullState {
        guard let id = current?.id else { return self }
        let wasRejected = rejects.contains(id)
        let toggled = marking(rejects: wasRejected ? rejects.subtracting([id]) : rejects.union([id]))
        return wasRejected ? toggled : toggled.moved(.forward)
    }

    public func togglingReject(_ id: Shot.ID) -> CullState {
        guard shots.contains(where: { $0.id == id }) else { return self }
        return marking(rejects: rejects.symmetricDifference([id]))
    }

    public func keepingOnly(_ id: Shot.ID, in burst: Burst) -> CullState {
        let others = Set(burst.shotIDs).subtracting([id])
        return marking(rejects: rejects.subtracting([id]).union(others))
    }

    public func undone() -> CullState {
        guard let last = undoStack.last else { return self }
        return CullState(shots: shots, index: last.index, rejects: last.rejects,
                         undoStack: Array(undoStack.dropLast()))
    }

    /// Keep current if it survives, else next survivor, else last; clears undo.
    public func removing(_ deleted: Set<Shot.ID>) -> CullState {
        let survivors = shots.filter { !deleted.contains($0.id) }
        // Survivors strictly before `index` shift the position; the current (or next survivor) lands right after them.
        let before = shots.prefix(index).filter { !deleted.contains($0.id) }.count
        return CullState(shots: survivors, index: before, rejects: rejects.subtracting(deleted), undoStack: [])
    }

    private func with(index: Int) -> CullState {
        CullState(shots: shots, index: index, rejects: rejects, undoStack: undoStack)
    }

    private func marking(rejects newRejects: Set<Shot.ID>) -> CullState {
        CullState(shots: shots, index: index, rejects: newRejects,
                  undoStack: undoStack + [Snapshot(rejects: rejects, index: index)])
    }
}
