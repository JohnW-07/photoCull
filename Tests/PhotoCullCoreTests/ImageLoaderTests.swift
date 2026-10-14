import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import PhotoCullCore

struct ImageLoaderTests {
    let loader = ImageLoader()

    @Test func displayIsBoundedByMaxPixel() throws {
        let url = try Fixtures.writeImage(to: Fixtures.tempDir().appendingPathComponent("a.jpg"),
                                          width: 1200, height: 800)
        let img = try loader.display(url, maxPixel: 300)
        #expect(max(img.width, img.height) <= 300)
        #expect(img.width == 300)
    }

    @Test func portraitIsUprightAndBounded() throws {   // Review Focus 3
        let url = try Fixtures.writeImage(to: Fixtures.tempDir().appendingPathComponent("p.jpg"),
                                          width: 1200, height: 800, orientation: 6)
        let img = try loader.display(url, maxPixel: 300)
        #expect(img.height == 300 && img.width == 200)
        let full = try loader.full(url)
        #expect(full.width == 800 && full.height == 1200)
    }

    @Test func heifDecodes() throws {
        let url = try Fixtures.writeImage(to: Fixtures.tempDir().appendingPathComponent("a.heic"),
                                          width: 1200, height: 800, type: .heic)
        #expect(try loader.display(url, maxPixel: 600).width == 600)
    }

    @Test func heifThumbnailIsSmallerThanFull() throws {
        let url = try Fixtures.writeImage(to: Fixtures.tempDir().appendingPathComponent("t.heic"),
                                          width: 1200, height: 800, type: .heic)
        let thumb = try loader.thumbnail(url)
        #expect(max(thumb.width, thumb.height) < 1200)
    }

    @Test func heifWithoutThumbnailThrows() throws {
        let url = try Fixtures.tempDir().appendingPathComponent("n.heic")
        let ctx = CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.heic" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!,
                                   [kCGImageDestinationEmbedThumbnail: false] as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        #expect(throws: ImageLoadError.noThumbnail(url)) { try loader.thumbnail(url) }
    }

    @Test func thumbnailIsSmallEmbeddedPreview() throws {
        let url = try Fixtures.writeImage(to: Fixtures.tempDir().appendingPathComponent("a.jpg"),
                                          width: 1200, height: 800)
        let thumb = try loader.thumbnail(url)
        #expect(max(thumb.width, thumb.height) < 1200)
    }

    @Test func thumbnailPicksLargestEmbeddedJPEG() throws {   // Fuji 160px + 640px previews
        let dir = try Fixtures.tempDir()
        let small = try Data(contentsOf: Fixtures.writeImage(to: dir.appendingPathComponent("s.jpg"), width: 160, height: 120, date: nil))
        let large = try Data(contentsOf: Fixtures.writeImage(to: dir.appendingPathComponent("l.jpg"), width: 640, height: 480, date: nil))
        let main = try Data(contentsOf: Fixtures.writeImage(to: dir.appendingPathComponent("m.jpg"), width: 2000, height: 1500, date: nil))
        // Simulated container: main JPEG header bytes + two embedded JPEGs inside an APP segment-like blob.
        var blob = Data(main.prefix(2))                     // SOI of the outer file
        blob.append(contentsOf: [0xFF, 0xE9] as [UInt8])     // fake APP9 marker
        let payload = small + large
        blob.append(contentsOf: withUnsafeBytes(of: UInt16(payload.count + 2).bigEndian, Array.init))
        blob.append(payload)
        blob.append(main.dropFirst(2))
        let url = dir.appendingPathComponent("fuji-like.jpg")
        try blob.write(to: url)
        let thumb = try loader.thumbnail(url)
        #expect(thumb.width == 640 && thumb.height == 480)
    }

    @Test func noEmbeddedPreviewThrowsInsteadOfFullDecode() throws {
        let dir = try Fixtures.tempDir()
        let src = try Fixtures.writeImage(to: dir.appendingPathComponent("a.jpg"), width: 1200, height: 800)
        // Re-encode without thumbnail.
        let img = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(src as CFURL, nil)!, 0, nil)!
        let url = dir.appendingPathComponent("bare.jpg")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
        #expect(throws: ImageLoadError.noThumbnail(url)) { try loader.thumbnail(url) }
    }

    @Test func displayHonorsCancellation() async throws {
        let url = try Fixtures.writeImage(to: Fixtures.tempDir().appendingPathComponent("big.jpg"),
                                          width: 4000, height: 3000)
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }   // deterministic: cancelled before the first chunk
            return try ImageLoader().display(url, maxPixel: 3000)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    /// Colour of the pixel at the centre of each quadrant (TL, TR, BL, BR), as 4-bit-quantised RGB.
    private func quadrantColors(_ img: CGImage) -> [[Int]] {
        var px = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ctx = CGContext(data: &px, width: img.width, height: img.height, bitsPerComponent: 8,
                            bytesPerRow: img.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))   // row 0 = top
        return [(1, 1), (3, 1), (1, 3), (3, 3)].map { (qx, qy) in
            let i = ((img.height * qy / 4) * img.width + img.width * qx / 4) * 4
            return (0..<3).map { Int(px[i + $0]) / 64 }
        }
    }

    /// 80×40 JPEG with red/green/blue/yellow quadrants (TL TR BL BR) tagged with EXIF `orientation`.
    private func quadrantJPEG(orientation: Int) throws -> URL {
        let w = 80, h = 40
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let colors: [(CGFloat, CGFloat, CGFloat)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 0)]  // TL TR BL BR
        for (i, c) in colors.enumerated() {
            ctx.setFillColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
            ctx.fill(CGRect(x: (i % 2) * w / 2, y: h / 2 - (i / 2) * h / 2, width: w / 2, height: h / 2))
        }
        let url = try Fixtures.tempDir().appendingPathComponent("q.jpg")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, [
            kCGImagePropertyOrientation: orientation,
            kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    /// ImageIO's own upright decode: the reference for orientation and pixel content.
    private func imageIOUpright(_ url: URL) -> CGImage {
        CGImageSourceCreateThumbnailAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 1000,
            kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)!
    }

    @Test(arguments: 1...8) func orientedMatchesImageIO(orientation: Int) throws {
        let url = try quadrantJPEG(orientation: orientation)
        let expected = imageIOUpright(url)
        let raw = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)!
        let actual = ImageLoader.oriented(raw, orientation)
        #expect(actual.width == expected.width && actual.height == expected.height)
        #expect(quadrantColors(actual) == quadrantColors(expected))
    }

    /// Solid mid-gray image in `space`, written as `type` (no thumbnail, no EXIF).
    private func writeSolid(space: CGColorSpace, bitmapInfo: UInt32, bitsPerComponent: Int = 8,
                            type: String = "public.jpeg") throws -> URL {
        let url = try Fixtures.tempDir().appendingPathComponent("c.img")
        let ctx = CGContext(data: nil, width: 120, height: 80, bitsPerComponent: bitsPerComponent, bytesPerRow: 0,
                            space: space, bitmapInfo: bitmapInfo)!
        ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        let dest = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    @Test func displayIsOwnedNativeBitmapAndFullIsUpright() throws {   // cache holds plain decoded pixels
        let url = try quadrantJPEG(orientation: 6)
        let expected = imageIOUpright(url)
        #expect(expected.width == 40 && expected.height == 80)   // orientation 6 → portrait
        let display = try loader.display(url, maxPixel: 1000)
        #expect(display.alphaInfo == .noneSkipFirst)
        #expect(display.byteOrderInfo == .order32Little)
        #expect(display.colorSpace?.name == CGColorSpace.sRGB)
        for img in [display, try loader.full(url)] {   // full() skips the owned copy (zoom is uncached)
            #expect(img.width == expected.width && img.height == expected.height)
            #expect(quadrantColors(img) == quadrantColors(expected))
        }
    }

    @Test func displayKeepsColorSpaceOrFallsBackToSRGB() throws {
        let opaque = CGImageAlphaInfo.noneSkipLast.rawValue
        let p3 = try writeSolid(space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: opaque)
        #expect(try loader.display(p3, maxPixel: 60).colorSpace?.name == CGColorSpace.displayP3)
        let gray = try writeSolid(space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        #expect(try loader.display(gray, maxPixel: 60).colorSpace?.name == CGColorSpace.sRGB)
    }

    @Test func hdrTransferFunctionFallsBackToSRGB() throws {   // HLG/PQ: CG tone-maps once, not an 8-bpc HDR copy
        let hlg16 = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        let url = try writeSolid(space: CGColorSpace(name: CGColorSpace.itur_2100_HLG)!, bitmapInfo: hlg16,
                                 bitsPerComponent: 16, type: "public.heic")
        let img = try loader.display(url, maxPixel: 60)
        #expect(img.colorSpace?.name == CGColorSpace.sRGB)
        #expect(img.bitsPerComponent == 8)
    }

    @Test func garbageFileThrows() throws {
        let url = try Fixtures.tempDir().appendingPathComponent("bad.jpg")
        try Data("nope".utf8).write(to: url)
        #expect(throws: ImageLoadError.self) { try loader.display(url, maxPixel: 300) }
    }
}
