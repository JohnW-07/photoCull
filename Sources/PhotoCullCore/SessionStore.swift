import Foundation

public struct SessionRestore: Sendable, Equatable {
    public let rejects: Set<Shot.ID>
    public let lastShotID: Shot.ID?
    public let unmatchedCount: Int
    public init(rejects: Set<Shot.ID>, lastShotID: Shot.ID?, unmatchedCount: Int) {
        self.rejects = rejects
        self.lastShotID = lastShotID
        self.unmatchedCount = unmatchedCount
    }
}

public struct SessionStore: Sendable {
    private static let version = 1
    private static let dateTolerance: TimeInterval = 1

    private struct Entry: Codable {
        let id: String
        let byteSize: Int64
        let captureDate: Double?
    }
    private struct File: Codable {
        let version: Int
        let volumeUUID: String
        let lastShotID: String?
        let rejects: [Entry]
    }

    private let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// "/" and ":" become "_" so a path-style id (a volume without a UUID) is a valid file name; UUIDs are unchanged.
    public static func fileName(_ volumeUUID: String) -> String {
        volumeUUID.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_") + ".json"
    }

    private func url(_ uuid: String) -> URL { directory.appendingPathComponent(Self.fileName(uuid)) }

    public func save(_ state: CullState, volumeUUID: String, dates: [Shot.ID: Date]) throws {
        let entries = state.rejectedShots.map {
            Entry(id: $0.id, byteSize: $0.byteSize, captureDate: dates[$0.id]?.timeIntervalSince1970)
        }
        let file = File(version: Self.version, volumeUUID: volumeUUID,
                        lastShotID: state.current?.id, rejects: entries)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(file).write(to: url(volumeUUID), options: .atomic)
    }

    public func load(volumeUUID: String, shots: [Shot], dates: [Shot.ID: Date]) -> SessionRestore {
        let empty = SessionRestore(rejects: [], lastShotID: nil, unmatchedCount: 0)
        let path = url(volumeUUID)
        guard let data = try? Data(contentsOf: path) else { return empty }
        guard let file = try? JSONDecoder().decode(File.self, from: data), file.version == Self.version else {
            let corrupt = path.appendingPathExtension("corrupt")
            try? FileManager.default.removeItem(at: corrupt)
            try? FileManager.default.moveItem(at: path, to: corrupt)
            return empty
        }
        let byID = Dictionary(shots.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let matched = file.rejects.filter { e in
            guard let shot = byID[e.id], shot.byteSize == e.byteSize else { return false }
            guard let saved = e.captureDate, let now = dates[e.id] else { return true }
            return abs(saved - now.timeIntervalSince1970) <= Self.dateTolerance
        }
        let last = file.lastShotID.flatMap { byID[$0] != nil ? $0 : nil }
        return SessionRestore(rejects: Set(matched.map(\.id)), lastShotID: last,
                              unmatchedCount: file.rejects.count - matched.count)
    }
}
