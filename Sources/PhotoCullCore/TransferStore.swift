import Foundation

public struct SentFile: Sendable, Equatable, Codable {
    public let remotePath: String
    public let isUploaded: Bool        // false: same name and size was already on the PC; never deleted by us
    public init(remotePath: String, isUploaded: Bool) {
        self.remotePath = remotePath
        self.isUploaded = isUploaded
    }
}

public struct SentItem: Sendable, Equatable, Codable {
    public let id: String
    public let byteSize: Int64
    public let files: [SentFile]
    public init(id: String, byteSize: Int64, files: [SentFile]) {
        self.id = id
        self.byteSize = byteSize
        self.files = files
    }
}

/// What is on the PC for one card, and PC deletes still owed. Immutable: every change returns a copy.
public struct TransferState: Sendable, Equatable, Codable {
    public static let currentVersion = 1
    public let version: Int
    public let target: PCTarget
    public let sent: [String: SentItem]
    public let pendingRemoteDeletes: [String]
    public let inFlightParts: [String]      // `.part` paths being written; removed on the next start if left behind

    public init(target: PCTarget, sent: [String: SentItem] = [:], pendingRemoteDeletes: [String] = [],
                inFlightParts: [String] = []) {
        self.version = Self.currentVersion
        self.target = target
        self.sent = sent
        self.pendingRemoteDeletes = pendingRemoteDeletes
        self.inFlightParts = inFlightParts
    }

    private func with(sent: [String: SentItem]? = nil, deletes: [String]? = nil, parts: [String]? = nil) -> TransferState {
        TransferState(target: target, sent: sent ?? self.sent, pendingRemoteDeletes: deletes ?? pendingRemoteDeletes,
                      inFlightParts: parts ?? inFlightParts)
    }

    public func addingPart(_ path: String) -> TransferState {
        inFlightParts.contains(path) ? self : with(parts: inFlightParts + [path])
    }

    public func removingPart(_ path: String) -> TransferState { with(parts: inFlightParts.filter { $0 != path }) }

    public func clearingParts(_ paths: [String]) -> TransferState {
        let cleared = Set(paths)
        return with(parts: inFlightParts.filter { !cleared.contains($0) })
    }

    public func marking(_ item: SentItem) -> TransferState {
        with(sent: sent.merging([item.id: item]) { _, new in new })
    }

    /// Drops the items; returns only the paths photoCull uploaded itself.
    public func deleting(ids: Set<String>) -> (TransferState, remotePaths: [String]) {
        let paths = ids.sorted().flatMap { sent[$0]?.files.filter(\.isUploaded).map(\.remotePath) ?? [] }
        let kept = sent.filter { !ids.contains($0.key) }
        return (with(sent: kept), paths)
    }

    public func queueingDeletes(_ paths: [String]) -> TransferState {
        var seen = Set(pendingRemoteDeletes)
        let added = paths.filter { seen.insert($0).inserted }
        return with(deletes: pendingRemoteDeletes + added)
    }

    public func clearingDeletes(_ paths: [String]) -> TransferState {
        let cleared = Set(paths)
        return with(deletes: pendingRemoteDeletes.filter { !cleared.contains($0) })
    }
}

/// `<volume-uuid>.transfer.json` next to the session file, written atomically.
public struct TransferStore: Sendable {
    private let directory: URL

    public init(directory: URL) { self.directory = directory }

    private func url(_ uuid: String) -> URL {
        let session = SessionStore.fileName(uuid)
        return directory.appendingPathComponent(String(session.dropLast(".json".count)) + ".transfer.json")
    }

    /// Sent entries restore only if id and byteSize match a current item and the target is unchanged; owed deletes always restore.
    public func load(volumeUUID: String, target: PCTarget, items: [(id: String, byteSize: Int64)]) -> TransferState {
        let path = url(volumeUUID)
        guard let data = try? Data(contentsOf: path) else { return TransferState(target: target) }
        guard let saved = try? JSONDecoder().decode(TransferState.self, from: data),
              saved.version == TransferState.currentVersion else {
            let corrupt = path.appendingPathExtension("corrupt")
            try? FileManager.default.removeItem(at: corrupt)
            try? FileManager.default.moveItem(at: path, to: corrupt)
            return TransferState(target: target)
        }
        let isSameTarget = saved.target.host == target.host
            && TransferPlan.sftpPath(saved.target.root) == TransferPlan.sftpPath(target.root)
        guard isSameTarget else { return TransferState(target: target) }   // owed deletes never run on another target
        let sizes = Dictionary(items.map { ($0.id, $0.byteSize) }, uniquingKeysWith: { a, _ in a })
        let matched = saved.sent.filter { sizes[$0.key] == $0.value.byteSize }
        return TransferState(target: target, sent: matched, pendingRemoteDeletes: saved.pendingRemoteDeletes,
                             inFlightParts: saved.inFlightParts)
    }

    public func save(_ state: TransferState, volumeUUID: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: url(volumeUUID), options: .atomic)
    }
}
