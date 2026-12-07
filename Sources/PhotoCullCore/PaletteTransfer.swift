import CoreGraphics
import Foundation
import simd

/// Photo palette → target palette as a 3D LUT (after Chang et al. 2015): each photo swatch is paired with a
/// target swatch; a*b* shifts blend by RBF weights, L* follows a monotone curve halfway to the targets.
public enum PaletteTransfer {
    /// How far L* moves toward the target swatch: 0 keeps exposure, 1 takes the palette's lightness.
    static let lightnessFollow = 0.5
    /// L* distance from black or white over which the hue shift fades in: pure black and white stay neutral.
    static let neutralRamp = 12.0
    static let minSigma = 5.0
    static let ridge = 1e-6
    /// Above this many assignments pairing falls back to nearest lightness.
    static let maxPairings = 200_000

    /// For each source swatch, the index of its target swatch. When there are at least as many sources as targets,
    /// every target is used, none more than ⌈k/m⌉ times. Cost: L* gap / 100 + weight gap. Ties keep the first found.
    public static func pairs(source: [LabSwatch], target: [LabSwatch]) -> [Int] {
        let (k, m) = (source.count, target.count)
        guard k > 0, m > 0 else { return [] }
        func cost(_ i: Int, _ j: Int) -> Double {
            abs(source[i].lab.x - target[j].lab.x) / 100 + abs(source[i].weight - target[j].weight)
        }
        guard pow(Double(m), Double(k)) <= Double(maxPairings) else {
            return source.indices.map { i in target.indices.min { cost(i, $0) < cost(i, $1) }! }
        }
        let cap = (k + m - 1) / m
        var best: [Int] = [], bestCost = Double.infinity
        var choice = [Int](repeating: 0, count: k)
        func search(_ i: Int, _ used: [Int], _ total: Double) {
            guard total < bestCost else { return }
            if i == k {
                if k < m || used.allSatisfy({ $0 > 0 }) { (best, bestCost) = (choice, total) }
                return
            }
            for j in 0..<m where used[j] < cap {
                choice[i] = j
                var next = used
                next[j] += 1
                search(i + 1, next, total + cost(i, j))
            }
        }
        search(0, [Int](repeating: 0, count: m), 0)
        return best
    }

    /// The Lab → Lab map for one photo.
    public static func transform(source: [LabSwatch], target: [LabSwatch]) -> @Sendable (SIMD3<Double>) -> SIMD3<Double> {
        let paired = pairs(source: source, target: target)
        guard !paired.isEmpty else { return { $0 } }
        let centers = source.map(\.lab)
        let shifts = zip(source, paired).map { s, j in SIMD2(target[j].lab.y - s.lab.y, target[j].lab.z - s.lab.z) }
        let curve = LookTransfer.toneCurve(x: source.map(\.lab.x), y: zip(source, paired).map { s, j in
            s.lab.x + lightnessFollow * (target[j].lab.x - s.lab.x)
        })
        let sigma = max(meanDistance(centers), minSigma)
        let lambda = inverse(centers.map { a in centers.map { b in rbf(a, b, sigma) } })
        return { lab in
            let phi = centers.map { rbf(lab, $0, sigma) }
            let raw = lambda.map { row in max(0, zip(row, phi).reduce(0) { $0 + $1.0 * $1.1 }) }
            let sum = raw.reduce(0, +)
            let weights = sum > 1e-12 ? raw.map { $0 / sum } : raw.indices.map { $0 == nearest(lab, centers) ? 1 : 0 }
            let shift = zip(weights, shifts).reduce(SIMD2<Double>.zero) { $0 + $1.0 * $1.1 }
                * min(max(min(lab.x, 100 - lab.x) / neutralRamp, 0), 1)
            return SIMD3(curve(lab.x), lab.y + shift.x, lab.z + shift.y)
        }
    }

    public static func lut(source: [LabSwatch], target: [LabSwatch], space: CGColorSpace,
                           size: Int = LookTransfer.lutSize) -> Data {
        LookTransfer.bake(space: space, size: size, transform(source: source, target: target))
    }

    // MARK: - Math

    private static func rbf(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ sigma: Double) -> Double {
        exp(-simd_distance_squared(a, b) / (2 * sigma * sigma))
    }

    private static func meanDistance(_ points: [SIMD3<Double>]) -> Double {
        let distances = points.indices.flatMap { i in points.indices.filter { $0 > i }.map { simd_distance(points[i], points[$0]) } }
        return distances.isEmpty ? 0 : distances.reduce(0, +) / Double(distances.count)
    }

    private static func nearest(_ lab: SIMD3<Double>, _ centers: [SIMD3<Double>]) -> Int {
        centers.indices.min { simd_distance_squared(lab, centers[$0]) < simd_distance_squared(lab, centers[$1]) } ?? 0
    }

    /// Gauss–Jordan with partial pivoting on a small symmetric matrix (+ ridge on the diagonal).
    static func inverse(_ matrix: [[Double]]) -> [[Double]] {
        let n = matrix.count
        var a = matrix.enumerated().map { i, row in
            row.enumerated().map { j, v in v + (i == j ? ridge : 0) } + (0..<n).map { $0 == i ? 1.0 : 0 }
        }
        for col in 0..<n {
            let pivot = (col..<n).max { abs(a[$0][col]) < abs(a[$1][col]) }!
            a.swapAt(col, pivot)
            let p = a[col][col]
            a[col] = a[col].map { $0 / p }
            for row in 0..<n where row != col {
                let factor = a[row][col]
                a[row] = zip(a[row], a[col]).map { $0 - factor * $1 }
            }
        }
        return a.map { Array($0[n...]) }
    }
}
