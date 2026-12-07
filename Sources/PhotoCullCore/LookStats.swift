import CoreGraphics
import simd

/// The color statistics of one image in Lab: what a look stores about its reference, and what each photo is
/// measured by before the look is applied to it.
public struct LookStats: Codable, Sendable, Equatable {
    public static let quantiles: [Double] = [0.01, 0.05, 0.25, 0.50, 0.75, 0.95, 0.99]

    public let mean: [Double]         // L, a, b
    public let cov: [Double]          // 3×3, row-major
    public let lQuantiles: [Double]   // L* at `quantiles`

    public init(mean: [Double], cov: [Double], lQuantiles: [Double]) {
        (self.mean, self.cov, self.lQuantiles) = (mean, cov, lQuantiles)
    }

    private enum CodingKeys: String, CodingKey { case mean, cov, lQuantiles }

    /// Rejects arrays of the wrong length (a hand-edited or future file) instead of crashing in `meanVector`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let (mean, cov, lQuantiles) = (try container.decode([Double].self, forKey: .mean),
                                       try container.decode([Double].self, forKey: .cov),
                                       try container.decode([Double].self, forKey: .lQuantiles))
        guard mean.count == 3, cov.count == 9, lQuantiles.count == Self.quantiles.count else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "LookStats array lengths"))
        }
        self.init(mean: mean, cov: cov, lQuantiles: lQuantiles)
    }

    public var meanVector: SIMD3<Double> { SIMD3(mean[0], mean[1], mean[2]) }
    public var covMatrix: simd_double3x3 {
        simd_double3x3(rows: [SIMD3(cov[0], cov[1], cov[2]), SIMD3(cov[3], cov[4], cov[5]), SIMD3(cov[6], cov[7], cov[8])])
    }

    /// Measured on a ≤ 512 px downsample in the image's working space.
    public static func measure(_ image: CGImage) -> LookStats {
        measure(lab: ColorLab.toLab(ColorLab.pixels(image, maxPixel: ColorLab.statsMaxPixel),
                                    in: ColorLab.workingSpace(of: image)))
    }

    public static func measure(lab: [SIMD3<Double>]) -> LookStats {
        guard !lab.isEmpty else { return LookStats(mean: [50, 0, 0], cov: Array(repeating: 0, count: 9),
                                                   lQuantiles: quantiles.map { $0 * 100 }) }
        let n = Double(lab.count)
        let mean = lab.reduce(SIMD3<Double>(repeating: 0), +) / n
        var cov = simd_double3x3(0)
        for value in lab {
            let d = value - mean
            cov += simd_double3x3(columns: (d * d.x, d * d.y, d * d.z))
        }
        cov = cov * (1 / n)
        let sortedL = lab.map(\.x).sorted()
        let lQuantiles = quantiles.map { q -> Double in
            let position = q * Double(sortedL.count - 1)
            let (low, high) = (Int(position.rounded(.down)), Int(position.rounded(.up)))
            return sortedL[low] + (sortedL[high] - sortedL[low]) * (position - Double(low))
        }
        let rows = (0..<3).flatMap { r in (0..<3).map { c in cov[c][r] } }
        return LookStats(mean: [mean.x, mean.y, mean.z], cov: rows, lQuantiles: lQuantiles)
    }
}
