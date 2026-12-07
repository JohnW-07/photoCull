import CoreGraphics
import Foundation

/// Where the library's photos live: a folder on this Mac, or the PC through the helper (`RemoteLibrary`).
/// Paths are relative to the library root, with `/`.
public protocol LibraryFiles: Sendable {
    var location: String { get }                             // for the splash and Settings
    func scan() async throws -> LibraryScan
    func tile(_ shot: Shot) async throws -> CGImage          // grid
    func display(_ shot: Shot, maxPixel: Int) async throws -> CGImage
    func original(_ shot: Shot) async throws -> Data         // render source
    func existing(_ paths: [String]) async -> Set<String>
    func write(_ data: Data, to path: String) async throws
    func close() async
}

/// A library folder on this Mac: the scan and decode it always had.
public struct LocalLibrary: LibraryFiles {
    private static let tileFallbackPixel = 640    // no embedded preview (exported/edited JPEGs): a downsampled decode

    public let root: URL

    public init(root: URL) { self.root = root }

    public var location: String { root.path }

    public func scan() async throws -> LibraryScan { try LibraryScanner.scan(root: root) }

    public func tile(_ shot: Shot) async throws -> CGImage {
        let loader = ImageLoader()
        return try (try? loader.thumbnail(shot.primary)) ?? loader.display(shot.primary, maxPixel: Self.tileFallbackPixel)
    }

    public func display(_ shot: Shot, maxPixel: Int) async throws -> CGImage {
        try ImageLoader().display(shot.primary, maxPixel: maxPixel)
    }

    public func original(_ shot: Shot) async throws -> Data { try Data(contentsOf: shot.primary) }

    public func existing(_ paths: [String]) async -> Set<String> {
        Set(paths.filter { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) })
    }

    public func write(_ data: Data, to path: String) async throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    public func close() async {}
}
