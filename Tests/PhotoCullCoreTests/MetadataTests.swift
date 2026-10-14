import Testing
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import PhotoCullCore

@Test func readsCaptureDateWithSubseconds() throws {
    let url = try Fixtures.writeImage(to: Fixtures.tempDir().appendingPathComponent("a.jpg"),
                                      date: "2026:10:03 12:00:01", subsec: "50")
    let meta = MetadataLoader.load(url)
    var c = DateComponents(); c.year = 2026; c.month = 10; c.day = 3; c.hour = 12; c.minute = 0; c.second = 1
    let base = Calendar.current.date(from: c)!            // EXIF dates are local time
    #expect(abs(meta.captureDate!.timeIntervalSince(base) - 0.5) < 0.001)
}

@Test func pixelSizeAccountsForOrientation() throws {
    let url = try Fixtures.writeImage(to: Fixtures.tempDir().appendingPathComponent("p.jpg"),
                                      width: 600, height: 400, orientation: 6)
    #expect(MetadataLoader.load(url).pixelSize == CGSize(width: 400, height: 600))
}

@Test func unreadableFileGivesEmpty() throws {
    let url = try Fixtures.tempDir().appendingPathComponent("bad.jpg")
    try Data("nope".utf8).write(to: url)
    #expect(MetadataLoader.load(url) == .empty)
}

@Test func orderIsNearestFirst() {
    #expect(MetadataLoader.order(count: 5, from: 2) == [2, 3, 1, 4, 0])
    #expect(MetadataLoader.order(count: 0, from: 0) == [])
    #expect(MetadataLoader.order(count: 5, from: 0) == [0, 1, 2, 3, 4])
    #expect(MetadataLoader.order(count: 5, from: 4) == [4, 3, 2, 1, 0])
    #expect(MetadataLoader.order(count: 1, from: 0) == [0])
}

@Test func readsExifFields() throws {
    let url = try Fixtures.tempDir().appendingPathComponent("exif.jpg")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

    let ctx = CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8,
                        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(red: 0.5, green: 0.6, blue: 0.7, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 480))

    guard let dest = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }

    let exif: [CFString: Any] = [
        kCGImagePropertyExifDateTimeOriginal: "2026:10:03 12:00:00",
        kCGImagePropertyExifExposureTime: NSNumber(value: 1.0 / 93.0),
        kCGImagePropertyExifFNumber: NSNumber(value: 2.8),
        kCGImagePropertyExifISOSpeedRatings: [NSNumber(value: 400)],
        kCGImagePropertyExifFocalLength: NSNumber(value: 23.0)
    ]

    let props: [CFString: Any] = [
        kCGImagePropertyExifDictionary: exif,
        kCGImageDestinationEmbedThumbnail: true
    ]

    CGImageDestinationAddImage(dest, ctx.makeImage()!, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }

    let meta = MetadataLoader.load(url)
    #expect(meta.shutter == "1/93")
    #expect(meta.aperture == 2.8)
    #expect(meta.iso == 400)
    #expect(meta.focalLength == 23.0)
}

@Test func subsecParsing() throws {
    let url1 = try Fixtures.writeImage(to: Fixtures.tempDir().appendingPathComponent("s1.jpg"),
                                       date: "2026:10:03 12:00:00", subsec: "5")
    let meta1 = MetadataLoader.load(url1)
    var c = DateComponents(); c.year = 2026; c.month = 10; c.day = 3; c.hour = 12; c.minute = 0; c.second = 0
    let base = Calendar.current.date(from: c)!
    #expect(abs(meta1.captureDate!.timeIntervalSince(base) - 0.5) < 0.001)

    let url2 = try Fixtures.writeImage(to: Fixtures.tempDir().appendingPathComponent("s2.jpg"),
                                       date: "2026:10:03 12:00:00", subsec: "123")
    let meta2 = MetadataLoader.load(url2)
    #expect(abs(meta2.captureDate!.timeIntervalSince(base) - 0.123) < 0.001)
}
