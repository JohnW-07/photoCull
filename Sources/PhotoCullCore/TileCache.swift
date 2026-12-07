import CryptoKit
import Foundation

/// Grid tiles from the PC kept on the Mac: one JPEG per key, oldest-used dropped first by `trim`.
public struct TileCache: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    func url(for key: String) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name).appendingPathExtension("jpg")
    }

    /// A hit counts as a use for `trim`.
    public func data(for key: String) -> Data? {
        let url = url(for: key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return data
    }

    public func store(_ data: Data, for key: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url(for: key), options: .atomic)
    }

    /// Deletes least recently used tiles until the folder holds at most `bytes`.
    public func trim(toBytes bytes: Int64) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? [])
            .compactMap { url -> (url: URL, size: Int64, date: Date)? in
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
                return (url, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast)
            }
            .sorted { $0.date < $1.date }
        var total = files.reduce(0) { $0 + $1.size }
        for file in files where total > bytes {
            try? FileManager.default.removeItem(at: file.url)
            total -= file.size
        }
    }
}
