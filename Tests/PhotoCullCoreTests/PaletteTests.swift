import CoreGraphics
import Foundation
import simd
import Testing
@testable import PhotoCullCore

struct PaletteTests {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Three tight clusters with 50 / 30 / 20 % of the pixels.
    static let clusters: [SIMD3<Double>] = {
        let centers: [(SIMD3<Double>, Int)] = [(SIMD3(30, 20, -30), 500), (SIMD3(55, -25, 30), 300), (SIMD3(80, 5, 60), 200)]
        var generator = SeededGenerator(seed: 7)
        return centers.flatMap { center, count in
            (0..<count).map { _ in
                center + SIMD3(.random(in: -2...2, using: &generator), .random(in: -2...2, using: &generator),
                               .random(in: -2...2, using: &generator))
            }
        }
    }()

    // MARK: - Extraction

    @Test func extractionRecoversClusters() {
        let swatches = PaletteExtractor.extract(lab: Self.clusters, count: 3)
        #expect(swatches.count == 3)
        #expect(zip(swatches, [30.0, 55, 80]).allSatisfy { abs($0.lab.x - $1) < 2 })   // sorted by L*
        #expect(zip(swatches, [0.5, 0.3, 0.2]).allSatisfy { abs($0.weight - $1) < 0.02 })
    }
    @Test func extractionIsDeterministicAndNormalized() {
        let a = PaletteExtractor.extract(lab: LookTransferTests.cloud(mean: SIMD3(50, 5, 5), spread: SIMD3(30, 40, 40), seed: 9))
        let b = PaletteExtractor.extract(lab: LookTransferTests.cloud(mean: SIMD3(50, 5, 5), spread: SIMD3(30, 40, 40), seed: 9))
        #expect(a == b)
        #expect(a.count == PaletteExtractor.defaultCount)
        #expect(abs(a.map(\.weight).reduce(0, +) - 1) < 1e-9)
        #expect(zip(a, a.dropFirst()).allSatisfy { $0.lab.x <= $1.lab.x })
    }
    @Test func extractionOfFlatImageIsOneSwatch() {
        let swatches = PaletteExtractor.extract(lab: Array(repeating: SIMD3(50, 0, 0), count: 100))
        #expect(swatches.count == 1)
        #expect(swatches[0].weight == 1)
    }

    // MARK: - Swatches

    @Test func hexRoundTrip() {
        let swatch = PaletteSwatch(hex: "f0a43a", weight: 0.2)
        #expect(swatch?.hex == "#F0A43A")
        #expect(PaletteSwatch(hex: "#12345", weight: 1) == nil)
        #expect(PaletteSwatch(hex: "#GG0000", weight: 1) == nil)
        let back = PaletteSwatch(lab: swatch!.lab, weight: 0.2)
        #expect(back.hex == "#F0A43A")
    }
    @Test func presetsAreValid() {
        #expect(PalettePresets.all.count == 36)
        #expect(Set(PalettePresets.all.map(\.name)).count == 36)
        #expect(PalettePresets.all.allSatisfy { (3...8).contains($0.swatches.count) })
    }

    // MARK: - Pairing

    @Test func pairingCoversEveryTarget() {
        let source = (0..<5).map { LabSwatch(lab: SIMD3(Double(10 + 18 * $0), 0, 0), weight: 0.2) }
        let target = [LabSwatch(lab: SIMD3(20, 30, 0), weight: 0.5), LabSwatch(lab: SIMD3(70, -30, 0), weight: 0.5)]
        let pairs = PaletteTransfer.pairs(source: source, target: target)
        #expect(Set(pairs) == [0, 1])
        #expect(pairs.first == 0 && pairs.last == 1)   // dark to dark, light to light
    }
    @Test func pairingSameIsIdentity() {
        let source = PaletteExtractor.extract(lab: Self.clusters, count: 3)
        #expect(PaletteTransfer.pairs(source: source, target: source) == [0, 1, 2])
    }

    // MARK: - Transfer

    @Test func identityLUTWhenSamePalette() {
        let palette = PaletteExtractor.extract(lab: Self.clusters, count: 3)
        let lut = PaletteTransfer.lut(source: palette, target: palette, space: Self.sRGB, size: 9)
        #expect(LookTransferTests.maxDeviationFromGrid(lut, size: 9) <= 1.0 / 255)
    }
    @Test func swatchLandsOnTargetHue() {
        let source = PaletteExtractor.extract(lab: Self.clusters, count: 3)
        let target = [LabSwatch(lab: SIMD3(30, -20, -20), weight: 0.5), LabSwatch(lab: SIMD3(55, 40, 10), weight: 0.3),
                      LabSwatch(lab: SIMD3(80, -10, 40), weight: 0.2)]
        let map = PaletteTransfer.transform(source: source, target: target)
        for (swatch, goal) in zip(source, target) {
            let moved = map(swatch.lab)
            #expect(abs(moved.y - goal.lab.y) < 1e-3 && abs(moved.z - goal.lab.z) < 1e-3)   // ridge 1e-6
        }
    }
    @Test func lightnessHalfFollowsAndStaysMonotone() {
        let source = [LabSwatch(lab: SIMD3(20, 0, 0), weight: 0.5), LabSwatch(lab: SIMD3(60, 0, 0), weight: 0.5)]
        let target = [LabSwatch(lab: SIMD3(60, 0, 0), weight: 0.5), LabSwatch(lab: SIMD3(90, 0, 0), weight: 0.5)]
        let map = PaletteTransfer.transform(source: source, target: target)
        #expect(abs(map(SIMD3(20, 0, 0)).x - 40) < 1e-6)
        let ls = stride(from: 0.0, through: 100, by: 0.5).map { map(SIMD3($0, 0, 0)).x }
        #expect(zip(ls, ls.dropFirst()).allSatisfy { $0 <= $1 + 1e-9 })
    }
    @Test func blackAndWhiteStayNeutral() {
        let source = PaletteExtractor.extract(lab: Self.clusters, count: 3)
        let target = source.map { LabSwatch(lab: SIMD3($0.lab.x, $0.lab.y + 40, $0.lab.z - 40), weight: $0.weight) }
        let map = PaletteTransfer.transform(source: source, target: target)
        for lab in [SIMD3<Double>(0, 0, 0), SIMD3(100, 0, 0)] {
            let moved = map(lab)
            #expect(abs(moved.y) < 1e-9 && abs(moved.z) < 1e-9)
        }
    }
    @Test func lutIsFiniteForOddPalettes() {
        let flat = [LabSwatch(lab: SIMD3(50, 0, 0), weight: 1)]
        let target = PalettePresets.all[0].swatches.map(\.labSwatch)
        let floats = LookTransferTests.floats(PaletteTransfer.lut(source: flat, target: target, space: Self.sRGB, size: 5))
        #expect(floats.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
    }
}
