import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum Fixtures {
    static func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("photocull-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Solid-color image with EXIF date/subsec/orientation and an embedded thumbnail.
    @discardableResult
    static func writeImage(to url: URL, width: Int = 600, height: Int = 400, type: UTType = .jpeg,
                           date: String? = "2026:10:03 12:00:00", subsec: String? = nil,
                           orientation: Int = 1) throws -> URL {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: 0.8, green: 0.3, blue: 0.2, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL, type.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        var exif: [CFString: Any] = [:]
        if let date { exif[kCGImagePropertyExifDateTimeOriginal] = date }
        if let subsec { exif[kCGImagePropertyExifSubsecTimeOriginal] = subsec }
        let props: [CFString: Any] = [kCGImagePropertyOrientation: orientation,
                                      kCGImagePropertyExifDictionary: exif,
                                      kCGImageDestinationEmbedThumbnail: true]
        CGImageDestinationAddImage(dest, ctx.makeImage()!, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        return url
    }
}
