import Foundation

public enum CardScanner {
    public static let supportedExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "hif"]

    public static let videoExtensions: Set<String> = ["mov", "mp4"]

    public static func scan(dcim: URL) throws -> [Shot] {
        group(try list(dcim: dcim, extensions: supportedExtensions))
    }

    /// Files sharing a path minus extension are one shot (JPEG primary), sorted by id.
    static func group(_ files: [(relPath: String, url: URL, size: Int64)]) -> [Shot] {
        var filesByID: [String: [(URL, Int64)]] = [:]
        for file in files {
            filesByID[(file.relPath as NSString).deletingPathExtension, default: []].append((file.url, file.size))
        }
        return filesByID.map { id, files in
            let sorted = files.sorted { $0.0.path < $1.0.path }
            let urls = sorted.map(\.0)
            let primary = determinePrimary(from: urls)
            let byteSize = sorted.reduce(0) { $0 + $1.1 }
            return Shot(id: id, files: urls, primary: primary, byteSize: byteSize)
        }.sorted { $0.id < $1.id }
    }

    /// Videos under `DCIM/` (sent to the PC as keepers; the cull never shows them).
    public static func scanVideos(dcim: URL) throws -> [CardVideo] {
        try list(dcim: dcim, extensions: videoExtensions)
            .map { CardVideo(id: $0.relPath, url: $0.url, byteSize: $0.size) }
            .sorted { $0.id < $1.id }
    }

    /// Regular, non-hidden files under the resolved `dcim` with one of `extensions` (case-insensitive).
    private static func list(dcim: URL, extensions: Set<String>) throws -> [(relPath: String, url: URL, size: Int64)] {
        let fm = FileManager.default
        let resolved = dcim.resolvingSymlinksInPath()

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolved.path, isDirectory: &isDir), isDir.boolValue else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        guard let enumerator = fm.enumerator(
            at: resolved,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw CocoaError(.fileReadNoSuchFile)
        }

        let realBase = URL(fileURLWithPath: resolved.path, isDirectory: true).standardizedFileURL.path
        var files: [(relPath: String, url: URL, size: Int64)] = []
        for case let fileURL as URL in enumerator {
            guard !fileURL.lastPathComponent.hasPrefix(".") else { continue }
            let res = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard res?.isRegularFile == true, extensions.contains(fileURL.pathExtension.lowercased()) else { continue }
            let realFile = fileURL.standardizedFileURL.path
            guard realFile.starts(with: realBase + "/") else { continue }
            files.append((String(realFile.dropFirst(realBase.count + 1)), fileURL, Int64(res?.fileSize ?? 0)))
        }
        return files
    }

    private static func determinePrimary(from files: [URL]) -> URL {
        let jpegExt: Set<String> = ["jpg", "jpeg"]
        return files.first { jpegExt.contains($0.pathExtension.lowercased()) } ?? files[0]
    }
}
