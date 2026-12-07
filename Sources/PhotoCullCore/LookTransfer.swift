import CoreGraphics
import Foundation
import simd

/// Photo stats → reference stats as a 3D LUT: MKL linear transfer for a*/b*, a median-anchored tone curve for L*.
public enum LookTransfer {
    public static let lutSize = 33
    /// Added to both covariances' diagonals (Lab units²): a near-flat photo doesn't divide by ~0.
    static let regularization = 1e-3
    /// MKL gain limits per eigen-direction: a low-chroma photo isn't blown to 20× saturation.
    static let gainRange = 0.2...5.0

    /// `T = Σs^-½ (Σs^½ Σr Σs^½)^½ Σs^-½`, symmetric; eigenvalues clamped to `gainRange`.
    public static func matrix(source: LookStats, reference: LookStats) -> simd_double3x3 {
        let ridge = simd_double3x3(diagonal: SIMD3(repeating: regularization))
        let (s, r) = (source.covMatrix + ridge, reference.covMatrix + ridge)
        let sHalf = power(s, 0.5), sInvHalf = power(s, -0.5)
        let t = sInvHalf * power(sHalf * r * sHalf, 0.5) * sInvHalf
        return map(symmetrized(t)) { min(max($0, gainRange.lowerBound), gainRange.upperBound) }
    }

    /// Keep the photo's median; take the reference's spread, scaled to the headroom on each side.
    public static func toneTargets(source: [Double], reference: [Double]) -> [Double] {
        let mid = LookStats.quantiles.firstIndex(of: 0.5)!
        let (ms, mr) = (source[mid], reference[mid])
        return reference.map { q in
            let target = q <= mr
                ? (mr > 0 ? ms * q / mr : ms)
                : (mr < 100 ? ms + (100 - ms) * (q - mr) / (100 - mr) : ms)
            return min(max(target, 0), 100)
        }
    }

    /// Monotone cubic (Fritsch–Carlson) through (0,0), the knots and (100,100); repeated x keep the first knot.
    public static func toneCurve(x: [Double], y: [Double]) -> @Sendable (Double) -> Double {
        var xs = [0.0], ys = [0.0]
        for (px, py) in zip(x, y).sorted(by: { $0.0 < $1.0 }) + [(100, 100)] where px > xs.last! + 1e-6 {
            xs.append(px)
            ys.append(max(py, ys.last!))
        }
        let slopes = fritschCarlson(xs, ys)
        return { [xs, ys] value in
            let v = min(max(value, 0), 100)
            guard let k = xs.indices.dropLast().last(where: { xs[$0] <= v }) else { return ys[0] }
            let h = xs[k + 1] - xs[k], t = (v - xs[k]) / h
            let (t2, t3) = (t * t, t * t * t)
            return (2 * t3 - 3 * t2 + 1) * ys[k] + (t3 - 2 * t2 + t) * h * slopes[k]
                + (-2 * t3 + 3 * t2) * ys[k + 1] + (t3 - t2) * h * slopes[k + 1]
        }
    }

    /// `size`³ RGBA Float32 nodes, red fastest (`CIColorCubeWithColorSpace` layout), encoded in `space`.
    public static func lut(source: LookStats, reference: LookStats, space: CGColorSpace, size: Int = lutSize) -> Data {
        let t = matrix(source: source, reference: reference)
        let curve = toneCurve(x: source.lQuantiles, y: toneTargets(source: source.lQuantiles,
                                                                    reference: reference.lQuantiles))
        let (ms, mr) = (source.meanVector, reference.meanVector)
        return bake(space: space, size: size) { lab in
            let chroma = t * (lab - ms) + mr
            return SIMD3(curve(lab.x), chroma.y, chroma.z)
        }
    }

    /// `transform` (Lab → Lab) evaluated at every node of a `size`³ grid in `space`, clamped to the gamut.
    static func bake(space: CGColorSpace, size: Int, _ transform: (SIMD3<Double>) -> SIMD3<Double>) -> Data {
        let step = Float(size - 1)
        let nodes = (0..<size * size * size).map { i in
            SIMD3<Float>(Float(i % size), Float(i / size % size), Float(i / (size * size))) / step
        }
        let moved = ColorLab.toLab(nodes, in: space).map(transform)
        var rgba = [Float]()
        rgba.reserveCapacity(moved.count * 4)
        for color in ColorLab.fromLab(moved, in: space) { rgba += [color.x, color.y, color.z, 1] }
        return rgba.withUnsafeBytes { Data($0) }
    }

    // MARK: - Math

    private static func fritschCarlson(_ x: [Double], _ y: [Double]) -> [Double] {
        let n = x.count
        let secants = (0..<n - 1).map { (y[$0 + 1] - y[$0]) / (x[$0 + 1] - x[$0]) }
        var m = (0..<n).map { i in
            i == 0 ? secants[0] : i == n - 1 ? secants[n - 2]
                : secants[i - 1] * secants[i] <= 0 ? 0 : (secants[i - 1] + secants[i]) / 2
        }
        for k in 0..<n - 1 {
            guard secants[k] != 0 else { (m[k], m[k + 1]) = (0, 0); continue }
            let (a, b) = (m[k] / secants[k], m[k + 1] / secants[k])
            let s = a * a + b * b
            if s > 9 { (m[k], m[k + 1]) = (3 / s.squareRoot() * a * secants[k], 3 / s.squareRoot() * b * secants[k]) }
        }
        return m
    }

    private static func symmetrized(_ m: simd_double3x3) -> simd_double3x3 { (m + m.transpose) * 0.5 }

    /// `m^p` for a symmetric positive-definite matrix (eigenvalues floored at 1e-9).
    static func power(_ m: simd_double3x3, _ p: Double) -> simd_double3x3 { map(m) { pow(max($0, 1e-9), p) } }

    /// Applies `f` to the eigenvalues of symmetric `m`.
    static func map(_ m: simd_double3x3, _ f: (Double) -> Double) -> simd_double3x3 {
        let (values, vectors) = jacobiEigen(m)
        return vectors * simd_double3x3(diagonal: SIMD3(f(values.x), f(values.y), f(values.z))) * vectors.transpose
    }

    /// Cyclic Jacobi rotations: eigenvalues and eigenvectors (columns) of a symmetric 3×3.
    static func jacobiEigen(_ input: simd_double3x3) -> (SIMD3<Double>, simd_double3x3) {
        var a = input, v = matrix_identity_double3x3
        for _ in 0..<50 {
            let off = a[1][0] * a[1][0] + a[2][0] * a[2][0] + a[2][1] * a[2][1]
            if off < 1e-24 { break }
            for (p, q) in [(0, 1), (0, 2), (1, 2)] where abs(a[q][p]) > 1e-300 {
                let theta = (a[q][q] - a[p][p]) / (2 * a[q][p])
                let t = (theta >= 0 ? 1 : -1) / (abs(theta) + (theta * theta + 1).squareRoot())
                let c = 1 / (t * t + 1).squareRoot(), s = t * c
                var r = matrix_identity_double3x3
                (r[p][p], r[q][q], r[q][p], r[p][q]) = (c, c, s, -s)
                a = r.transpose * a * r
                v = v * r
            }
        }
        return (SIMD3(a[0][0], a[1][1], a[2][2]), v)
    }
}
