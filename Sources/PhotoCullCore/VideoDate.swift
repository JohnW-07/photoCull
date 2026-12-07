import Foundation

/// A card video: DCIM-relative path including the extension, e.g. "101_FUJI/DSCF0001.MOV".
public struct CardVideo: Sendable, Hashable {
    public let id: String
    public let url: URL
    public let byteSize: Int64
    public init(id: String, url: URL, byteSize: Int64) {
        self.id = id
        self.url = url
        self.byteSize = byteSize
    }
}

/// Date of a video for its PC folder: the card file's modification date, the camera's wall clock. Not the
/// container date: cameras write local time labelled UTC there (Olympus MOV: 13:42:18 "+0000" vs mtime 13:42:22 EST),
/// which would file a 00:30 clip under the previous day.
public enum VideoDate {
    public static func load(_ url: URL) async -> Date {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attributes?[.modificationDate] as? Date ?? Date()
    }
}
