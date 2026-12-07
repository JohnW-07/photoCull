import CoreGraphics
import Foundation
import Testing
@testable import PhotoCullCore

struct LookPipelineTests {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    @Test func identityLutLeavesPixels() {
        let image = Self.gradient()
        let output = LookPipeline(lut: Self.identityLUT(size: 17), size: 17, space: Self.sRGB).render(image)
        #expect(output.width == image.width && output.height == image.height)
        #expect(Self.maxDifference(Self.bytes(image), Self.bytes(output)) <= 2)
    }
    @Test func lutChangesPixels() {
        let red = (0..<(9 * 9 * 9)).flatMap { _ -> [Float] in [1, 0, 0, 1] }
        let output = LookPipeline(lut: red.withUnsafeBytes { Data($0) }, size: 9, space: Self.sRGB).render(Self.gradient())
        let pixel = Self.bytes(output).prefix(3)
        #expect(Array(pixel) == [255, 0, 0])
    }
    @Test func grayscaleSourceRenders() {
        let gray = ColorLabTests.solid(space: CGColorSpaceCreateDeviceGray())
        let output = LookPipeline(lut: Self.identityLUT(size: 9), size: 9, space: Self.sRGB).render(gray)
        #expect(output.colorSpace?.model == .rgb)
        #expect(output.width == gray.width)
    }

    // MARK: - Helpers

    static func identityLUT(size: Int) -> Data {
        let step = Float(size - 1)
        let values = (0..<size * size * size).flatMap { i -> [Float] in
            [Float(i % size) / step, Float(i / size % size) / step, Float(i / (size * size)) / step, 1]
        }
        return values.withUnsafeBytes { Data($0) }
    }

    static func gradient(width: Int = 64, height: Int = 32) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let pixels = ctx.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
        for y in 0..<height { for x in 0..<width {
            let i = (y * width + x) * 4
            (pixels[i], pixels[i + 1], pixels[i + 2]) = (UInt8(x * 4), UInt8(y * 8), UInt8(255 - x * 2))
        } }
        return ctx.makeImage()!
    }

    /// RGBX bytes in sRGB.
    static func bytes(_ image: CGImage) -> [UInt8] {
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                            bytesPerRow: image.width * 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array(UnsafeBufferPointer(start: ctx.data!.bindMemory(to: UInt8.self, capacity: image.width * image.height * 4),
                                         count: image.width * image.height * 4))
    }

    static func maxDifference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        zip(a, b).enumerated().filter { $0.offset % 4 != 3 }.map { abs(Int($0.element.0) - Int($0.element.1)) }.max() ?? 0
    }
}
