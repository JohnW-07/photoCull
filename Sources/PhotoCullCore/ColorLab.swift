import CoreGraphics
import simd

/// RGB ↔ CIE Lab (D65) for the look math. Lab is `SIMD3<Double>(L, a, b)`. RGB values are encoded (non-linear)
/// components in one of three working spaces; any other source space is drawn into sRGB (or Display P3 when wide).
public enum ColorLab {
    public static let statsMaxPixel = 512

    private struct Space {
        let toXYZ: simd_double3x3
        let fromXYZ: simd_double3x3
        let gamma: Double?          // nil: the sRGB piecewise curve (sRGB and Display P3)

        init(rows: [SIMD3<Double>], gamma: Double?) {
            toXYZ = simd_double3x3(rows: rows)
            fromXYZ = toXYZ.inverse
            self.gamma = gamma
        }
    }

    // Linear RGB → XYZ (D65), Lindbloom.
    private static let sRGB = Space(rows: [SIMD3(0.4124564, 0.3575761, 0.1804375),
                                           SIMD3(0.2126729, 0.7151522, 0.0721750),
                                           SIMD3(0.0193339, 0.1191920, 0.9503041)], gamma: nil)
    private static let displayP3 = Space(rows: [SIMD3(0.4865709, 0.2656677, 0.1982173),
                                                SIMD3(0.2289746, 0.6917385, 0.0792869),
                                                SIMD3(0.0000000, 0.0451134, 1.0439444)], gamma: nil)
    private static let adobeRGB = Space(rows: [SIMD3(0.5767309, 0.1855540, 0.1881852),
                                               SIMD3(0.2973769, 0.6273491, 0.0752741),
                                               SIMD3(0.0270343, 0.0706872, 0.9911085)], gamma: 563.0 / 256.0)
    private static let white = SIMD3<Double>(0.9504700, 1.0, 1.0888500)   // sRGB matrix row sums = D65

    /// The space looks are computed and applied in: the source's own when it is sRGB, Display P3 or Adobe RGB;
    /// otherwise Display P3 for wide-gamut RGB and sRGB for everything else (gray, CMYK, HDR, unnamed narrow).
    public static func workingSpace(of image: CGImage) -> CGColorSpace {
        let names = [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.adobeRGB1998]
        if let source = image.colorSpace, let name = source.name, names.contains(name) { return source }
        let isWide = image.colorSpace.map { $0.model == .rgb && $0.isWideGamutRGB && !CGColorSpaceUsesITUR_2100TF($0) }
        return CGColorSpace(name: isWide == true ? CGColorSpace.displayP3 : CGColorSpace.sRGB)!
    }

    public static func toLab(_ rgb: [SIMD3<Float>], in space: CGColorSpace) -> [SIMD3<Double>] {
        let s = math(space)
        return rgb.map { lab(fromXYZ: s.toXYZ * linear(SIMD3<Double>($0), gamma: s.gamma)) }
    }

    /// Clamped to 0…1 in `space`.
    public static func fromLab(_ lab: [SIMD3<Double>], in space: CGColorSpace) -> [SIMD3<Float>] {
        let s = math(space)
        return lab.map { value in
            let rgb = simd_clamp(s.fromXYZ * xyz(fromLab: value), SIMD3(repeating: 0), SIMD3(repeating: 1))
            return SIMD3<Float>(encoded(rgb, gamma: s.gamma))
        }
    }

    /// Encoded RGB of `image` drawn into its working space, downsampled so the long side is at most `maxPixel`.
    public static func pixels(_ image: CGImage, maxPixel: Int) -> [SIMD3<Float>] {
        let scale = min(1, Double(maxPixel) / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        let info = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 32,
                                  bytesPerRow: width * 16, space: workingSpace(of: image), bitmapInfo: info),
              let base = { ctx.interpolationQuality = .medium; ctx.draw(image, in: CGRect(x: 0, y: 0, width: width,
                                                                                         height: height))
                           return ctx.data }()
        else { return [] }
        let floats = base.bindMemory(to: Float.self, capacity: width * height * 4)
        return (0..<width * height).map { SIMD3(floats[$0 * 4], floats[$0 * 4 + 1], floats[$0 * 4 + 2]) }
    }

    // MARK: - Math

    private static func math(_ space: CGColorSpace) -> Space {
        switch space.name {
        case CGColorSpace.displayP3: displayP3
        case CGColorSpace.adobeRGB1998: adobeRGB
        default: sRGB
        }
    }

    private static func linear(_ v: SIMD3<Double>, gamma: Double?) -> SIMD3<Double> {
        let c = simd_clamp(v, SIMD3(repeating: 0), SIMD3(repeating: 1))
        guard gamma == nil else { return SIMD3(pow(c.x, gamma!), pow(c.y, gamma!), pow(c.z, gamma!)) }
        func f(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return SIMD3(f(c.x), f(c.y), f(c.z))
    }

    private static func encoded(_ v: SIMD3<Double>, gamma: Double?) -> SIMD3<Double> {
        if let gamma { return SIMD3(pow(v.x, 1 / gamma), pow(v.y, 1 / gamma), pow(v.z, 1 / gamma)) }
        func f(_ x: Double) -> Double { x <= 0.0031308 ? x * 12.92 : 1.055 * pow(x, 1 / 2.4) - 0.055 }
        return SIMD3(f(v.x), f(v.y), f(v.z))
    }

    private static let epsilon = 216.0 / 24389.0
    private static let kappa = 24389.0 / 27.0

    private static func lab(fromXYZ xyz: SIMD3<Double>) -> SIMD3<Double> {
        func f(_ t: Double) -> Double { t > epsilon ? cbrt(t) : (kappa * t + 16) / 116 }
        let n = xyz / white
        let (fx, fy, fz) = (f(n.x), f(n.y), f(n.z))
        return SIMD3(116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    private static func xyz(fromLab lab: SIMD3<Double>) -> SIMD3<Double> {
        let fy = (lab.x + 16) / 116
        let fx = fy + lab.y / 500
        let fz = fy - lab.z / 200
        func inv(_ f: Double) -> Double { let f3 = f * f * f; return f3 > epsilon ? f3 : (116 * f - 16) / kappa }
        let y = lab.x > kappa * epsilon ? fy * fy * fy : lab.x / kappa
        return SIMD3(inv(fx), y, inv(fz)) * white
    }
}
