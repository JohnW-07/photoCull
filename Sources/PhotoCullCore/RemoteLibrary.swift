import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One folder in the helper's scan reply: path relative to the root ("" = the root), photo names and sizes.
public struct RemoteFolder: Decodable, Sendable, Equatable {
    let d: String
    let n: [String]
    let s: [Int64]
}

/// The library on the PC. The helper scans, makes tiles and screen-size previews there, and reads and
/// writes files for render; only small JPEGs cross the network until a render needs the original.
public struct RemoteLibrary: LibraryFiles {
    public static let tilePixel = 512

    let root: String          // as typed in Settings, e.g. D:\Photos\DCIM
    let pool: LibraryAgentPool
    let cache: TileCache?

    public init(root: String, pool: LibraryAgentPool, cache: TileCache?) { (self.root, self.pool, self.cache) = (root, pool, cache) }

    public var location: String { root }

    /// Sections = folders that directly hold photos, named by their path, newest folder name first.
    /// Photos in the root itself are counted, not shown (no folder to put their edits beside).
    static func scan(from folders: [RemoteFolder]) -> LibraryScan {
        let looseCount = folders.filter { $0.d.isEmpty }.reduce(0) { $0 + $1.n.count }
        let sections = folders.filter { !$0.d.isEmpty }.map { folder in
            let files = zip(folder.n, folder.s).map { name, size in
                let relPath = "\(folder.d)/\(name)"
                return (relPath: relPath, url: URL(fileURLWithPath: "/" + relPath), size: size)
            }
            return LibrarySection(id: folder.d, shots: CardScanner.group(files))
        }
        let name = { (section: LibrarySection) in section.id.split(separator: "/").last.map(String.init) ?? section.id }
        return LibraryScan(sections: sections.sorted { (name($0), $0.id) > (name($1), $1.id) }, looseCount: looseCount)
    }

    public func scan() async throws -> LibraryScan {
        Task { await pool.warm(.max) }                    // the grid asks for tiles as soon as the scan lands
        let body = try await pool.call(.scan(root))
        do { return Self.scan(from: try JSONDecoder().decode([RemoteFolder].self, from: body)) } catch {
            throw LibraryAgentError.failed("unreadable scan reply: \(error.localizedDescription)")
        }
    }

    public func tile(_ shot: Shot) async throws -> CGImage {
        let key = "\(path(of: shot))|\(shot.byteSize)|\(Self.tilePixel)"
        if let data = cache?.data(for: key), let image = try? decode(data, maxPixel: Self.tilePixel, shot: shot) {
            return image
        }
        do {
            let data = try await pool.call(.tile(path(of: shot), px: Self.tilePixel))
            let image = try decode(data, maxPixel: Self.tilePixel, shot: shot)
            cache?.store(data, for: key)
            return image
        } catch LibraryAgentError.failed {
            let image = try await decodedHere(shot, maxPixel: Self.tilePixel)
            if let data = Self.jpeg(image) { cache?.store(data, for: key) }    // whole files are costly: fetch once
            return image
        }
    }

    public func display(_ shot: Shot, maxPixel: Int) async throws -> CGImage {
        do {
            return try decode(try await pool.call(.preview(path(of: shot), px: maxPixel)), maxPixel: maxPixel, shot: shot)
        } catch LibraryAgentError.failed {
            return try await decodedHere(shot, maxPixel: maxPixel)
        }
    }

    public func original(_ shot: Shot) async throws -> Data { try await pool.call(.read(path(of: shot))) }

    public func existing(_ paths: [String]) async -> Set<String> {
        guard let body = try? await pool.call(.exists(paths.map { path($0) })),
              let found = try? JSONDecoder().decode([String].self, from: body) else { return [] }
        let relative = Dictionary(paths.map { (path($0), $0) }, uniquingKeysWith: { first, _ in first })
        return Set(found.compactMap { relative[$0] })
    }

    public func write(_ data: Data, to path: String) async throws {
        _ = try await pool.call(.write(self.path(path), bytes: data.count), payload: data)
    }

    public func close() async { await pool.close() }

    // MARK: - Paths and decoding

    func path(_ relative: String) -> String {
        let trimmed = root.hasSuffix("/") || root.hasSuffix("\\") ? String(root.dropLast()) : root
        return trimmed + "/" + relative
    }

    private func path(of shot: Shot) -> String { path(LibraryScanner.key(shot)) }

    private func decode(_ data: Data, maxPixel: Int, shot: Shot) throws -> CGImage {
        try ImageLoader().image(data, maxPixel: maxPixel, url: shot.primary)
    }

    private static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The PC couldn't make the image (no Pillow, or a format it can't open): fetch the file and decode it here.
    private func decodedHere(_ shot: Shot, maxPixel: Int) async throws -> CGImage {
        try decode(try await original(shot), maxPixel: maxPixel, shot: shot)
    }
}
