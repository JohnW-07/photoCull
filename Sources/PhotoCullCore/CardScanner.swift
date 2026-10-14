import Foundation

public enum CardScanner {
    public static let supportedExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "hif"]

    public static func scan(dcim: URL) throws -> [Shot] {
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

        var filesByID: [String: [(URL, Int64)]] = [:]

        for case let fileURL as URL in enumerator {
            guard !fileURL.lastPathComponent.hasPrefix(".") else { continue }

            let res = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard res?.isRegularFile == true else { continue }

            let ext = fileURL.pathExtension.lowercased()
            guard supportedExtensions.contains(ext) else { continue }

            let realBase = URL(fileURLWithPath: resolved.path, isDirectory: true).standardizedFileURL.path
            let realFile = fileURL.standardizedFileURL.path
            guard realFile.starts(with: realBase + "/") else { continue }
            let relPath = String(realFile.dropFirst(realBase.count + 1))
            let stem = (relPath as NSString).deletingPathExtension
            let size = Int64(res?.fileSize ?? 0)

            filesByID[stem, default: []].append((fileURL, size))
        }

        return filesByID.map { id, files in
            let sorted = files.sorted { $0.0.path < $1.0.path }
            let urls = sorted.map(\.0)
            let primary = determinePrimary(from: urls)
            let byteSize = sorted.reduce(0) { $0 + $1.1 }
            return Shot(id: id, files: urls, primary: primary, byteSize: byteSize)
        }.sorted { $0.id < $1.id }
    }

    private static func determinePrimary(from files: [URL]) -> URL {
        let jpegExt: Set<String> = ["jpg", "jpeg"]
        return files.first { jpegExt.contains($0.pathExtension.lowercased()) } ?? files[0]
    }
}
