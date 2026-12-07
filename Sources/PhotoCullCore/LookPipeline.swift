import CoreGraphics
import CoreImage
import Foundation

/// A look applied through the effects seam: one 3D LUT in the photo's working space.
public struct LookPipeline: RenderPipeline, @unchecked Sendable {   // Data + CGColorSpace are immutable here
    // CIContext is thread-safe; one per process keeps its GPU resources shared.
    private static let context = CIContext(options: [.cacheIntermediates: false])

    private let lut: Data
    private let size: Int
    private let space: CGColorSpace

    public init(lut: Data, size: Int, space: CGColorSpace) {
        (self.lut, self.size, self.space) = (lut, size, space)
    }

    /// The image through the LUT, 8-bit in the working space; the input unchanged if Core Image fails.
    public func render(_ image: CGImage) -> CGImage {
        guard let filter = CIFilter(name: "CIColorCubeWithColorSpace") else { return image }
        filter.setValue(CIImage(cgImage: image), forKey: kCIInputImageKey)
        filter.setValue(size, forKey: "inputCubeDimension")
        filter.setValue(lut, forKey: "inputCubeData")
        filter.setValue(space, forKey: "inputColorSpace")
        guard let output = filter.outputImage,
              let rendered = Self.context.createCGImage(output, from: output.extent, format: .RGBA8, colorSpace: space)
        else { return image }
        return rendered
    }
}

public enum Looks {
    /// Thumbnails use `previewLutSize` (≈ 7× faster to bake); full photos and renders the full 33³.
    public static let previewLutSize = 17

    /// The pipeline that moves `photo`'s colors to the look's (grade or palette), in `space` (its working space).
    public static func pipeline(photo: PhotoColors, recipe: LookRecipe, space: CGColorSpace,
                                size: Int = LookTransfer.lutSize) -> LookPipeline {
        let lut = switch recipe {
        case .grade(let stats): LookTransfer.lut(source: photo.stats, reference: stats, space: space, size: size)
        case .palette(let swatches):
            PaletteTransfer.lut(source: photo.palette, target: swatches.map(\.labSwatch), space: space, size: size)
        }
        return LookPipeline(lut: lut, size: size, space: space)
    }
}
