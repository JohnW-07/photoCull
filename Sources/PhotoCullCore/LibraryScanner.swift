import Foundation

/// One dated folder of the library (`2026-12-10`). Shot ids are root-relative: `2026-12-10/a/DSCF0001`.
public struct LibrarySection: Identifiable, Sendable, Equatable {
    public let id: String
    public let shots: [Shot]
}

public struct LibraryScan: Sendable, Equatable {
    public let sections: [LibrarySection]   // newest folder name first
    public let looseCount: Int              // photos directly in root: not shown (they have no sibling edit folder)
}

/// Library root → sections. Reads names only, like `CardScanner`; skips `*-photoCullEdit` output folders.
public enum LibraryScanner {
    public static let editSuffix = "-photoCullEdit"

    public static func scan(root: URL) throws -> LibraryScan {
        let entries = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        let isFolder = { (url: URL) in (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        let folders = entries.filter { isFolder($0) && !$0.lastPathComponent.hasSuffix(editSuffix) }
        let sections = folders.compactMap { folder -> LibrarySection? in
            let name = folder.lastPathComponent
            guard let shots = try? CardScanner.scan(dcim: folder), !shots.isEmpty else { return nil }
            return LibrarySection(id: name, shots: shots.map {
                Shot(id: "\(name)/\($0.id)", files: $0.files, primary: $0.primary, byteSize: $0.byteSize)
            })
        }
        let looseCount = entries.filter {
            !isFolder($0) && CardScanner.supportedExtensions.contains($0.pathExtension.lowercased())
        }.count
        return LibraryScan(sections: sections.sorted { $0.id > $1.id }, looseCount: looseCount)
    }

    /// The assignment key: root-relative path of the shot's primary file (`2026-12-10/a/DSCF0001.JPG`).
    public static func key(_ shot: Shot) -> String { "\(shot.id).\(shot.primary.pathExtension)" }
}
