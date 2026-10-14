import CoreGraphics
import Foundation

public struct Shot: Identifiable, Hashable, Sendable {
    public let id: String          // DCIM-relative stem path, e.g. "101_FUJI/DSCF3914"
    public let files: [URL]        // every file sharing the stem, sorted by path
    public let primary: URL        // display file: JPEG preferred over HEIF
    public let byteSize: Int64     // sum over files
    public init(id: String, files: [URL], primary: URL, byteSize: Int64) {
        self.id = id
        self.files = files
        self.primary = primary
        self.byteSize = byteSize
    }
}

public struct ShotMetadata: Sendable, Equatable {
    public let captureDate: Date?
    public let shutter: String?     // "1/250", "2s"
    public let aperture: Double?    // f-number
    public let iso: Int?
    public let focalLength: Double? // mm
    public let pixelSize: CGSize?   // after orientation is applied
    public init(captureDate: Date? = nil, shutter: String? = nil, aperture: Double? = nil,
                iso: Int? = nil, focalLength: Double? = nil, pixelSize: CGSize? = nil) {
        self.captureDate = captureDate
        self.shutter = shutter
        self.aperture = aperture
        self.iso = iso
        self.focalLength = focalLength
        self.pixelSize = pixelSize
    }
    public static let empty = ShotMetadata()
}

public struct Burst: Sendable, Equatable {
    public let shotIDs: [Shot.ID]
    public init(shotIDs: [Shot.ID]) { self.shotIDs = shotIDs }
}

public enum Direction: Sendable, Equatable { case forward, backward }

public protocol ImageLoading: Sendable {
    func thumbnail(_ url: URL) throws -> CGImage                  // embedded preview only
    func display(_ url: URL, maxPixel: Int) throws -> CGImage     // downsampled, upright
    func full(_ url: URL) throws -> CGImage                       // full resolution, upright
}

public protocol RenderPipeline: Sendable { func render(_ image: CGImage) -> CGImage }
public struct IdentityPipeline: RenderPipeline {
    public init() {}
    public func render(_ image: CGImage) -> CGImage { image }   // returns image unchanged
}

public struct DeleteFailure: Sendable, Equatable {
    public let url: URL
    public let reason: String
    public init(url: URL, reason: String) {
        self.url = url
        self.reason = reason
    }
}
public struct DeleteReport: Sendable, Equatable {
    public let deleted: [URL]
    public let failed: [DeleteFailure]
    public init(deleted: [URL], failed: [DeleteFailure]) {
        self.deleted = deleted
        self.failed = failed
    }
}
