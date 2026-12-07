import CoreGraphics
import simd
import Testing
@testable import PhotoCullCore

struct ColorLabTests {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let p3 = CGColorSpace(name: CGColorSpace.displayP3)!

    @Test func whiteIsL100() {
        let lab = ColorLab.toLab([SIMD3<Float>(1, 1, 1)], in: Self.sRGB)[0]
        #expect(abs(lab.x - 100) < 0.1)
        #expect(abs(lab.y) < 0.1 && abs(lab.z) < 0.1)
    }
    @Test func redHasPositiveA() {
        let lab = ColorLab.toLab([SIMD3<Float>(1, 0, 0)], in: Self.sRGB)[0]
        #expect(abs(lab.x - 53.24) < 0.1)   // CIE reference for sRGB red: L 53.24, a 80.09, b 67.20
        #expect(abs(lab.y - 80.09) < 0.2)
        #expect(abs(lab.z - 67.20) < 0.2)
    }
    @Test(arguments: ["srgb", "p3", "adobe"]) func roundTrips(_ name: String) {
        let space = ["srgb": Self.sRGB, "p3": Self.p3, "adobe": CGColorSpace(name: CGColorSpace.adobeRGB1998)!][name]!
        var generator = SeededGenerator(seed: 7)
        let colors = (0..<200).map { _ in SIMD3<Float>(.random(in: 0...1, using: &generator),
                                                       .random(in: 0...1, using: &generator),
                                                       .random(in: 0...1, using: &generator)) }
        let back = ColorLab.fromLab(ColorLab.toLab(colors, in: space), in: space)
        let worst = zip(colors, back).map { simd_abs($0 - $1).max() }.max()!
        #expect(worst < 1e-4)
    }
    @Test func workingSpaceKeepsP3AndFallsBackToSRGB() {
        #expect(ColorLab.workingSpace(of: Self.solid(space: Self.p3)).name == CGColorSpace.displayP3)
        #expect(ColorLab.workingSpace(of: Self.solid(space: CGColorSpaceCreateDeviceGray())).name == CGColorSpace.sRGB)
    }
    @Test func pixelsAreDownsampled() {
        let pixels = ColorLab.pixels(Self.solid(space: Self.sRGB, width: 2000, height: 1000), maxPixel: 512)
        #expect(pixels.count == 512 * 256)
        #expect(abs(pixels[0].x - 0.8) < 0.01, "\(pixels[0])")
    }
    @Test func statsOfSolidImage() {
        let stats = LookStats.measure(Self.solid(space: Self.sRGB))
        #expect(stats.cov.allSatisfy { abs($0) < 1e-3 })
        #expect(Set(stats.lQuantiles.map { ($0 * 100).rounded() }).count == 1)
        #expect(stats.lQuantiles.count == 7 && stats.mean.count == 3 && stats.cov.count == 9)
    }

    /// A solid (0.8, 0.3, 0.2) image (gray spaces get 0.8).
    static func solid(space: CGColorSpace, width: Int = 64, height: Int = 48) -> CGImage {
        let isGray = space.model == .monochrome
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: isGray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!
        if isGray { ctx.setFillColor(gray: 0.8, alpha: 1) } else { ctx.setFillColor(red: 0.8, green: 0.3, blue: 0.2, alpha: 1) }
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }
}

/// Deterministic generator for reproducible random test data (SplitMix64).
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
