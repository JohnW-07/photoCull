import Foundation

/// The only reader of the card for Send to PC. Copies one file at a time into a bounded folder on the internal
/// disk in 1 MB chunks, pausing between chunks while the viewer waits on the card; sftp then uploads from here.
public actor Spool {
    public static let capBytes: Int64 = 1 << 30
    public static let chunkBytes = 1 << 20
    private static let poll = Duration.milliseconds(50)     // same as the metadata yield poll

    private let directory: URL
    private let cap: Int64
    private let shouldPause: @Sendable () async -> Bool
    private var sizes: [URL: Int64] = [:]
    private var isCopying = false
    public private(set) var usedBytes: Int64 = 0

    public init(directory: URL, shouldPause: @escaping @Sendable () async -> Bool) {
        self.init(directory: directory, capBytes: Self.capBytes, shouldPause: shouldPause)
    }

    init(directory: URL, capBytes: Int64, shouldPause: @escaping @Sendable () async -> Bool) {
        self.directory = directory
        self.cap = capBytes
        self.shouldPause = shouldPause
    }

    /// Waits until no other copy runs and the file fits (an oversize file waits for an empty spool), then copies it.
    public func copy(_ source: URL) async throws -> URL {
        let size = Int64((try source.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0)
        while isCopying || (usedBytes > 0 && usedBytes + size > cap) {
            try await Task.sleep(for: Self.poll)
        }
        isCopying = true
        defer { isCopying = false }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent(UUID().uuidString + "-" + source.lastPathComponent)
        usedBytes += size
        do {
            try await copyChunks(from: source, to: target)
            sizes[target] = size
            return target
        } catch {
            usedBytes -= size
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    public func release(_ spooled: URL) {
        try? FileManager.default.removeItem(at: spooled)
        usedBytes -= sizes.removeValue(forKey: spooled) ?? 0
    }

    public func clear() {
        try? FileManager.default.removeItem(at: directory)
        (sizes, usedBytes) = ([:], 0)
    }

    private func copyChunks(from source: URL, to target: URL) async throws {
        let reader = try FileHandle(forReadingFrom: source)
        defer { try? reader.close() }
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let writer = try FileHandle(forWritingTo: target)
        defer { try? writer.close() }
        while true {
            while await shouldPause() {
                try Task.checkCancellation()
                try await Task.sleep(for: Self.poll)
            }
            try Task.checkCancellation()
            let chunk: Data? = try autoreleasepool { try reader.read(upToCount: Self.chunkBytes) }
            guard let chunk, !chunk.isEmpty else { return }
            try writer.write(contentsOf: chunk)
        }
    }
}
