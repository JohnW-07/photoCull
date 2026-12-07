import Foundation
import os

/// A learned look: the reference's stats plus a small JPEG of the reference for the sidebar.
public struct Look: Codable, Identifiable, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let version: Int          // bumped on relearn: copies rendered with an older version are pending again
    public let stats: LookStats
    public let thumbnail: Data

    public init(id: UUID = UUID(), name: String, version: Int = 1, stats: LookStats, thumbnail: Data) {
        (self.id, self.name, self.version, self.stats, self.thumbnail) = (id, name, version, stats, thumbnail)
    }
}

public struct RenderedMark: Codable, Sendable, Equatable {
    public let lookID: UUID
    public let version: Int

    public init(lookID: UUID, version: Int) { (self.lookID, self.version) = (lookID, version) }
}

/// A photo's look (nil = None) and what its copy in `-photoCullEdit` was last rendered with.
public struct Assignment: Codable, Sendable, Equatable {
    public let lookID: UUID?
    public let rendered: RenderedMark?
}

/// Looks and per-photo assignments, keyed by `LibraryScanner.key`. Immutable: every change returns a new value.
public struct LookLibrary: Codable, Sendable, Equatable {
    public let looks: [Look]
    public let assignments: [String: Assignment]

    public init(looks: [Look] = [], assignments: [String: Assignment] = [:]) {
        (self.looks, self.assignments) = (looks, assignments)
    }

    public func adding(_ look: Look) -> LookLibrary { LookLibrary(looks: looks + [look], assignments: assignments) }

    public func renaming(_ id: UUID, to name: String) -> LookLibrary {
        replacing(id) { Look(id: $0.id, name: name, version: $0.version, stats: $0.stats, thumbnail: $0.thumbnail) }
    }

    public func relearning(_ id: UUID, stats: LookStats, thumbnail: Data) -> LookLibrary {
        replacing(id) { Look(id: $0.id, name: $0.name, version: $0.version + 1, stats: stats, thumbnail: thumbnail) }
    }

    /// Photos that had the look go back to None; their rendered marks stay (the copies still exist).
    public func deleting(_ id: UUID) -> LookLibrary {
        let cleared = assignments.mapValues { $0.lookID == id ? Assignment(lookID: nil, rendered: $0.rendered) : $0 }
        return LookLibrary(looks: looks.filter { $0.id != id }, assignments: cleared)
    }

    public func assigning(_ lookID: UUID?, to keys: [String]) -> LookLibrary {
        var next = assignments
        for key in keys { next[key] = Assignment(lookID: lookID, rendered: assignments[key]?.rendered) }
        return LookLibrary(looks: looks, assignments: next)
    }

    /// Marks the copy as rendered with the photo's current look.
    public func markingRendered(_ key: String) -> LookLibrary {
        guard let look = self.look(for: key) else { return self }
        return markingRendered(key, as: RenderedMark(lookID: look.id, version: look.version))
    }

    /// Marks the copy as rendered with `mark` (the look the render used); the assignment itself is kept.
    public func markingRendered(_ key: String, as mark: RenderedMark) -> LookLibrary {
        var next = assignments
        next[key] = Assignment(lookID: assignments[key]?.lookID, rendered: mark)
        return LookLibrary(looks: looks, assignments: next)
    }

    /// Keys with a look that was never rendered, or rendered with another look or an older version of it.
    public func pending(keys: [String]) -> [String] {
        keys.filter { key in
            guard let assignment = assignments[key], let look = assignment.lookID.flatMap(look(id:)) else { return false }
            return assignment.rendered != RenderedMark(lookID: look.id, version: look.version)
        }
    }

    public func count(of id: UUID) -> Int { assignments.values.filter { $0.lookID == id }.count }
    public func look(id: UUID) -> Look? { looks.first { $0.id == id } }
    public func look(for key: String) -> Look? { assignments[key]?.lookID.flatMap(look(id:)) }

    private func replacing(_ id: UUID, _ transform: (Look) -> Look) -> LookLibrary {
        LookLibrary(looks: looks.map { $0.id == id ? transform($0) : $0 }, assignments: assignments)
    }
}

/// `looks.json` + `library-edits.json` in Application Support. Never writes next to a photo.
public struct LookStore: Sendable {
    private let looksURL: URL
    private let editsURL: URL

    public init(directory: URL) {
        looksURL = directory.appendingPathComponent("looks.json")
        editsURL = directory.appendingPathComponent("library-edits.json")
    }

    /// Missing files load as empty. An unreadable file also loads as empty, but is first copied to
    /// `<name>.unreadable.json` so the next save can't destroy the only copy.
    public func load() -> LookLibrary {
        LookLibrary(looks: Self.decode([Look].self, from: looksURL) ?? [],
                    assignments: Self.decode([String: Assignment].self, from: editsURL) ?? [:])
    }

    private static func decode<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let value = try? JSONDecoder().decode(type, from: data) { return value }
        let backup = url.deletingPathExtension().appendingPathExtension("unreadable.json")
        let logger = Logger(subsystem: "io.github.johnw-07.photocull", category: "looks")
        do {
            try data.write(to: backup, options: .atomic)
            logger.error("unreadable \(url.lastPathComponent, privacy: .public); kept as \(backup.lastPathComponent, privacy: .public)")
        } catch {
            logger.error("unreadable \(url.lastPathComponent, privacy: .public); backup failed: \(error, privacy: .public)")
        }
        return nil
    }

    public func save(_ library: LookLibrary) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(library.looks).write(to: looksURL, options: .atomic)
        try encoder.encode(library.assignments).write(to: editsURL, options: .atomic)
    }
}
