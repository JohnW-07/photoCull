import CoreGraphics
import Foundation
import ImageIO

public enum ImageLoadError: Error, Equatable {
    case unreadable(URL)     // source could not be opened
    case noThumbnail(URL)    // file has no embedded preview
    case decodeFailed(URL)
}

public struct ImageLoader: ImageLoading {
    private static let headerBytes = 256 * 1024
    private static let chunkBytes = 1024 * 1024
    private static let jpegMagic: [UInt8] = [0xFF, 0xD8, 0xFF]
    private static let scanStart = 2   // skips the outer file's own SOI
    private static var noCache: CFDictionary { [kCGImageSourceShouldCache: false] as CFDictionary }

    public init() {}

    // MARK: ImageLoading

    public func thumbnail(_ url: URL) throws -> CGImage {
        let header = try readHeader(url)
        if let best = Self.largestEmbeddedJPEG(in: header),
           let raw = CGImageSourceCreateThumbnailAtIndex(best.source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceThumbnailMaxPixelSize: best.maxSide,
               kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) {
            return Self.oriented(raw, Self.orientation(of: header))
        }
        // A JPEG's previews are embedded JPEGs the scan already found; ImageIO could only full-decode.
        guard !header.starts(with: Self.jpegMagic.prefix(2)) else { throw ImageLoadError.noThumbnail(url) }
        // Non-JPEG (HEIF): ImageIO's embedded thumbnail; with neither FromImage flag it returns nil
        // rather than full-decoding.
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
        else { throw ImageLoadError.noThumbnail(url) }
        return img
    }

    public func display(_ url: URL, maxPixel: Int) throws -> CGImage {
        try image(try readAll(url), maxPixel: maxPixel, url: url)
    }

    /// `display` for bytes already in memory (the PC library); `url` names the file in errors.
    public func image(_ data: Data, maxPixel: Int, url: URL) throws -> CGImage {
        let img = try decode(data, maxPixel: maxPixel, url: url)
        guard let owned = Self.ownedBitmap(img) else { throw ImageLoadError.decodeFailed(url) }
        return owned
    }

    /// Zoom is uncached, so no `ownedBitmap` copy (it would add a second full-size buffer and latency).
    public func full(_ url: URL) throws -> CGImage {
        try full(try readAll(url), url: url)
    }

    public func full(_ data: Data, url: URL) throws -> CGImage {
        guard let src = CGImageSourceCreateWithData(data as CFData, Self.noCache),
              let size = Self.pixelSize(of: src)
        else { throw ImageLoadError.decodeFailed(url) }
        return try decode(data, maxPixel: max(size.width, size.height), url: url)
    }

    // MARK: Decoding

    private func decode(_ data: Data, maxPixel: Int, url: URL) throws -> CGImage {
        guard let src = CGImageSourceCreateWithData(data as CFData, Self.noCache),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { throw ImageLoadError.decodeFailed(url) }
        return img
    }

    /// Copies `image` into a bitmap this process owns (32-bit, CoreAnimation's native byte order), so a cached image is
    /// fully decoded, non-purgeable pixels of exactly bytesPerRow × height. ImageIO's own backing turns non-purgeable
    /// once drawn and then sits beside a CoreAnimation render copy (mem-investigation.md). Already upright, so drawn 1:1.
    static func ownedBitmap(_ image: CGImage) -> CGImage? {
        let hasAlpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let alpha: CGImageAlphaInfo = hasAlpha ? .premultipliedFirst : .noneSkipFirst
        let info = alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let context = { (space: CGColorSpace) in
            CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: info)
        }
        // A source space that can't back an RGB bitmap (gray, indexed, Lab…) falls back to sRGB, as does HLG/PQ
        // (ITU-R 2100): 8 bpc in an HDR space bands, so CG tone-maps to sRGB once here instead.
        let source = image.colorSpace.flatMap { $0.model == .rgb && !CGColorSpaceUsesITUR_2100TF($0) ? $0 : nil }
        guard let ctx = source.flatMap(context) ?? CGColorSpace(name: CGColorSpace.sRGB).flatMap(context)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    // MARK: Reading

    /// Chunked read that checks cancellation before every chunk.
    private func readAll(_ url: URL) throws -> Data {
        let handle: FileHandle
        do { handle = try FileHandle(forReadingFrom: url) } catch { throw ImageLoadError.unreadable(url) }
        defer { try? handle.close() }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        var data = Data()
        data.reserveCapacity(size)
        do {
            while true {
                if Task.isCancelled { throw CancellationError() }
                // `read(upToCount:)` returns autoreleased NSData; drain each chunk so a read doesn't pin ~file-size of it.
                let isDone = try autoreleasepool {
                    guard let chunk = try handle.read(upToCount: Self.chunkBytes), !chunk.isEmpty else { return true }
                    data.append(chunk)
                    return false
                }
                if isDone { return data }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ImageLoadError.unreadable(url)
        }
    }

    private func readHeader(_ url: URL) throws -> Data {
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            return try handle.read(upToCount: Self.headerBytes) ?? Data()
        } catch {
            throw ImageLoadError.unreadable(url)
        }
    }

    // MARK: Embedded JPEG scan

    private struct Candidate { let source: CGImageSource; let maxSide: Int; let area: Int }

    private static func pixelSize(of src: CGImageSource) -> (width: Int, height: Int)? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    private static func orientation(of header: Data) -> Int {
        guard let src = CGImageSourceCreateWithData(header as CFData, noCache),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let o = props[kCGImagePropertyOrientation] as? Int else { return 1 }
        return o
    }

    /// Largest complete JPEG (by pixel area) starting at any `FF D8 FF` after the outer SOI.
    /// The candidate runs to the end of the header buffer; ImageIO stops at its own EOI.
    private static func largestEmbeddedJPEG(in header: Data) -> Candidate? {
        let bytes = [UInt8](header)
        guard bytes.count >= scanStart + jpegMagic.count else { return nil }
        var best: Candidate?
        for i in scanStart...(bytes.count - jpegMagic.count)
        where bytes[i] == jpegMagic[0] && bytes[i + 1] == jpegMagic[1] && bytes[i + 2] == jpegMagic[2] {
            guard let src = CGImageSourceCreateWithData(Data(bytes[i...]) as CFData, noCache),
                  CGImageSourceGetStatusAtIndex(src, 0) == .statusComplete,
                  let size = pixelSize(of: src) else { continue }
            let area = size.width * size.height
            if area > (best?.area ?? 0) {
                best = Candidate(source: src, maxSide: max(size.width, size.height), area: area)
            }
        }
        return best
    }

    // MARK: Orientation

    /// Embedded previews carry no orientation of their own; apply the outer file's (EXIF 1...8).
    static func oriented(_ image: CGImage, _ orientation: Int) -> CGImage {
        guard (2...8).contains(orientation) else { return image }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let swaps = orientation >= 5
        var t = CGAffineTransform.identity
        switch orientation {
        case 2: t = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)
        case 3: t = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case 4: t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        case 5: t = CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: h, ty: w)
        case 6: t = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)
        case 7: t = CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        default: t = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)
        }
        let outW = swaps ? image.height : image.width, outH = swaps ? image.width : image.height
        guard let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.concatenate(t)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }
}
