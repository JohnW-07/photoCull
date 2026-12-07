import CoreGraphics
import Foundation
import simd
import Testing
@testable import PhotoCullCore

struct LookTransferTests {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    @Test func identityWhenSameStats() {
        let stats = LookStats.measure(lab: Self.cloud(mean: SIMD3(55, 8, -12), spread: SIMD3(18, 10, 14), seed: 1))
        let lut = LookTransfer.lut(source: stats, reference: stats, space: Self.sRGB, size: 9)
        #expect(Self.maxDeviationFromGrid(lut, size: 9) <= 1.0 / 255)
    }
    @Test func nightShotKeepsRange() {
        let source = [3.0, 6, 10, 15, 22, 40, 70]
        let reference = [4.0, 10, 40, 60, 80, 93, 97]
        let targets = LookTransfer.toneTargets(source: source, reference: reference)
        #expect(abs(targets[0] - 1.0) < 1e-9)
        #expect(abs(targets[3] - 15) < 1e-9)
        #expect(abs(targets[6] - 93.625) < 1e-9)
    }
    @Test func toneCurveMonotone() {
        let curve = LookTransfer.toneCurve(x: [3, 6, 10, 15, 22, 40, 70], y: [1, 2.5, 10, 15, 30, 82, 93.6])
        let samples = stride(from: 0.0, through: 100, by: 0.1).map(curve)
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 <= $1 + 1e-9 })
        #expect(abs(curve(0)) < 1e-9 && abs(curve(100) - 100) < 1e-9)
    }
    @Test func transferMatchesReferenceChroma() {
        let a = Self.cloud(mean: SIMD3(50, -5, 20), spread: SIMD3(15, 6, 9), seed: 2)
        let b = LookStats.measure(lab: Self.cloud(mean: SIMD3(60, 12, -8), spread: SIMD3(20, 14, 5), seed: 3))
        let sa = LookStats.measure(lab: a)
        let t = LookTransfer.matrix(source: sa, reference: b)
        let moved = LookStats.measure(lab: a.map { t * ($0 - sa.meanVector) + b.meanVector })
        #expect(abs(moved.mean[1] - b.mean[1]) < 0.5 && abs(moved.mean[2] - b.mean[2]) < 0.5)
        #expect(abs(moved.cov[4] - b.cov[4]) / b.cov[4] < 0.05)   // a* variance
        #expect(abs(moved.cov[8] - b.cov[8]) / b.cov[8] < 0.05)   // b* variance
    }
    @Test func flatImageHasNoNaN() {
        let flat = LookStats.measure(lab: Array(repeating: SIMD3(50, 0, 0), count: 100))
        let reference = LookStats.measure(lab: Self.cloud(mean: SIMD3(60, 10, 10), spread: SIMD3(20, 10, 10), seed: 4))
        let floats = Self.floats(LookTransfer.lut(source: flat, reference: reference, space: Self.sRGB, size: 5))
        #expect(floats.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
    }

    // MARK: - Helpers

    static func cloud(mean: SIMD3<Double>, spread: SIMD3<Double>, seed: UInt64, count: Int = 4000) -> [SIMD3<Double>] {
        var generator = SeededGenerator(seed: seed)
        return (0..<count).map { _ in
            let u = SIMD3<Double>(.random(in: -1...1, using: &generator), .random(in: -1...1, using: &generator),
                                  .random(in: -1...1, using: &generator))
            let correlated = SIMD3(u.x, u.y + 0.3 * u.x, u.z - 0.2 * u.y)
            return mean + correlated * spread
        }
    }

    static func floats(_ data: Data) -> [Float] { data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } }

    static func maxDeviationFromGrid(_ data: Data, size: Int) -> Float {
        let values = floats(data)
        var worst: Float = 0
        for b in 0..<size { for g in 0..<size { for r in 0..<size {
            let i = ((b * size + g) * size + r) * 4
            let expected = SIMD3<Float>(Float(r), Float(g), Float(b)) / Float(size - 1)
            worst = max(worst, simd_abs(SIMD3(values[i], values[i + 1], values[i + 2]) - expected).max())
        } } }
        return worst
    }
}
