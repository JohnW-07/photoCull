import CoreGraphics
import Foundation
import simd

/// One palette color in Lab with its share of the image.
public struct LabSwatch: Sendable, Equatable {
    public let lab: SIMD3<Double>
    public let weight: Double

    public init(lab: SIMD3<Double>, weight: Double) { (self.lab, self.weight) = (lab, weight) }
}

/// A stored palette color: sRGB hex (what the user sees and edits) and its weight. Invalid hex never decodes.
public struct PaletteSwatch: Codable, Sendable, Equatable, Hashable {
    public let hex: String      // "#RRGGBB"
    public let weight: Double

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    public init?(hex: String, weight: Double) {
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : Substring(hex)
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), weight.isFinite, weight >= 0 else { return nil }
        (self.hex, self.weight) = ("#" + digits.uppercased(), weight)
    }

    /// The nearest sRGB color to `lab` (clamped to the gamut).
    public init(lab: SIMD3<Double>, weight: Double) {
        let rgb = ColorLab.fromLab([lab], in: Self.sRGB)[0]
        let bytes = [rgb.x, rgb.y, rgb.z].map { Int(($0 * 255).rounded()) }
        self.init(hex: bytes.map { String(format: "%02X", $0) }.joined(), weight: max(weight, 0))!
    }

    public var rgb: SIMD3<Float> {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return SIMD3(Float((value >> 16) & 0xFF), Float((value >> 8) & 0xFF), Float(value & 0xFF)) / 255
    }

    public var lab: SIMD3<Double> { ColorLab.toLab([rgb], in: Self.sRGB)[0] }
    public var labSwatch: LabSwatch { LabSwatch(lab: lab, weight: weight) }

    private enum CodingKeys: String, CodingKey { case hex, weight }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let swatch = PaletteSwatch(hex: try container.decode(String.self, forKey: .hex),
                                         weight: try container.decode(Double.self, forKey: .weight))
        else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad swatch")) }
        self = swatch
    }
}

/// Dominant colors of an image: a Lab histogram, Chang et al.'s deterministic seeding, weighted k-means.
public enum PaletteExtractor {
    public static let defaultCount = 5
    static let binL = 5.0, binAB = 8.0       // histogram cell in Lab units
    static let seedSigma = 80.0              // seeding: how far a chosen color suppresses its neighbors
    static let iterations = 20

    public static func extract(_ image: CGImage, count: Int = defaultCount) -> [LabSwatch] {
        extract(lab: ColorLab.toLab(ColorLab.pixels(image, maxPixel: ColorLab.statsMaxPixel),
                                    in: ColorLab.workingSpace(of: image)), count: count)
    }

    /// At most `count` swatches, sorted by L*, weights summing to 1. Same input → same output.
    public static func extract(lab: [SIMD3<Double>], count: Int = defaultCount) -> [LabSwatch] {
        let (points, weights) = histogram(lab)
        guard !points.isEmpty, count > 0 else { return [] }
        var centers = seeds(points, weights, count: min(count, points.count))
        var labels = [Int](repeating: -1, count: points.count)
        for _ in 0..<iterations {
            let next = points.map { p in centers.indices.min { simd_distance_squared(p, centers[$0]) < simd_distance_squared(p, centers[$1]) }! }
            if next == labels { break }
            labels = next
            centers = centers.indices.map { c in
                let members = points.indices.filter { labels[$0] == c }
                let total = members.reduce(0) { $0 + weights[$1] }
                return total > 0 ? members.reduce(SIMD3<Double>.zero) { $0 + points[$1] * weights[$1] } / total : centers[c]
            }
        }
        let total = weights.reduce(0, +)
        return centers.indices
            .map { c in LabSwatch(lab: centers[c], weight: points.indices.filter { labels[$0] == c }.reduce(0) { $0 + weights[$1] } / total) }
            .filter { $0.weight > 0 }
            .sorted { $0.lab.x < $1.lab.x }
    }

    /// Bin means and pixel counts, heaviest first (ties by cell) so the order never depends on hashing.
    private static func histogram(_ lab: [SIMD3<Double>]) -> ([SIMD3<Double>], [Double]) {
        var bins: [SIMD3<Int>: (sum: SIMD3<Double>, count: Double)] = [:]
        for p in lab {
            let cell = SIMD3(Int((p.x / binL).rounded(.down)), Int((p.y / binAB).rounded(.down)), Int((p.z / binAB).rounded(.down)))
            let bin = bins[cell] ?? (.zero, 0)
            bins[cell] = (bin.sum + p, bin.count + 1)
        }
        let ordered = bins.sorted { a, b in
            a.value.count != b.value.count ? a.value.count > b.value.count
                : (a.key.x, a.key.y, a.key.z) < (b.key.x, b.key.y, b.key.z)
        }
        return (ordered.map { $0.value.sum / $0.value.count }, ordered.map(\.value.count))
    }

    /// Heaviest remaining bin, then attenuate every bin near it by `1 − exp(−d²/σ²)`.
    private static func seeds(_ points: [SIMD3<Double>], _ weights: [Double], count: Int) -> [SIMD3<Double>] {
        var remaining = weights, centers: [SIMD3<Double>] = []
        for _ in 0..<count {
            let best = remaining.indices.max { remaining[$0] < remaining[$1] || (remaining[$0] == remaining[$1] && $0 > $1) }!
            centers.append(points[best])
            for i in remaining.indices {
                remaining[i] *= 1 - exp(-simd_distance_squared(points[i], points[best]) / (seedSigma * seedSigma))
            }
        }
        return centers
    }
}

/// A photo measured once for every look kind: grade stats and its palette, from the same pixels.
public struct PhotoColors: Sendable, Equatable {
    public let stats: LookStats
    public let palette: [LabSwatch]

    public init(stats: LookStats, palette: [LabSwatch]) { (self.stats, self.palette) = (stats, palette) }

    public static func measure(_ image: CGImage) -> PhotoColors {
        measure(lab: ColorLab.toLab(ColorLab.pixels(image, maxPixel: ColorLab.statsMaxPixel), in: ColorLab.workingSpace(of: image)))
    }

    public static func measure(lab: [SIMD3<Double>]) -> PhotoColors {
        PhotoColors(stats: LookStats.measure(lab: lab), palette: PaletteExtractor.extract(lab: lab))
    }
}
