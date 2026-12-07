import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One photo to render: its look, when already measured (the grid's preview) its own colors, and where the copy goes.
public struct RenderJob: Sendable {
    public let shot: Shot
    public let look: LookRecipe
    public let photo: PhotoColors?   // nil: measured from the decoded photo
    public let output: String        // library-relative (`outputPath`)

    public init(shot: Shot, look: LookRecipe, photo: PhotoColors?, output: String) {
        (self.shot, self.look, self.photo, self.output) = (shot, look, photo, output)
    }
}

public struct RenderFailure: Sendable, Equatable {
    public let shotID: Shot.ID
    public let reason: String
}

public struct RenderReport: Sendable, Equatable {
    public let rendered: [Shot.ID]
    public let failures: [RenderFailure]
}

/// Writes looked copies to `<section>-photoCullEdit/` beside each folder. Sources are only ever read.
public enum RenderCommitter {
    public static let jpegQuality = 0.95

    /// `2026-12-10/a/DSCF1` in section `2026-12-10` → `2026-12-10-photoCullEdit/a/DSCF1.JPG`.
    public static func outputPath(for shotID: Shot.ID, section: String) -> String {
        "\(section)\(LibraryScanner.editSuffix)\(shotID.dropFirst(section.count)).JPG"
    }

    /// `render` off the main actor; cancelling the returned task stops the batch after the current photo.
    public static func start(_ jobs: [RenderJob], files: any LibraryFiles, progress: @escaping @Sendable (Int) -> Void)
        -> Task<RenderReport, Never> {
        Task.detached(priority: .userInitiated) { await render(jobs, files: files, progress: progress) }
    }

    /// Renders in order; a failure is recorded and the batch goes on. `progress` gets the count done after each job.
    /// Stops early when the task is cancelled.
    public static func render(_ jobs: [RenderJob], files: any LibraryFiles, progress: @Sendable (Int) -> Void) async
        -> RenderReport {
        var rendered: [Shot.ID] = [], failures: [RenderFailure] = []
        for (index, job) in jobs.enumerated() {
            if Task.isCancelled { break }
            do {
                let source = try await files.original(job.shot)
                let copy = try autoreleasepool { try encode(job, source: source) }
                try await files.write(copy, to: job.output)
                rendered.append(job.shot.id)
            } catch {
                failures.append(RenderFailure(shotID: job.shot.id,
                                              reason: (error as? LibraryAgentError)?.description ?? error.localizedDescription))
            }
            progress(index + 1)
        }
        return RenderReport(rendered: rendered, failures: failures)
    }

    /// The looked JPEG for `source`, the original file's bytes.
    static func encode(_ job: RenderJob, source: Data) throws -> Data {
        let image = try ImageLoader().full(source, url: job.shot.primary)
        let space = ColorLab.workingSpace(of: image)
        let pipeline = Looks.pipeline(photo: job.photo ?? PhotoColors.measure(image), recipe: job.look, space: space)
        let looked = pipeline.render(image)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, looked, properties(of: source) as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }

    /// The source's metadata (EXIF, GPS, TIFF…) for an upright, re-encoded copy.
    private static func properties(of source: Data) -> [CFString: Any] {
        var props = CGImageSourceCreateWithData(source as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
            .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
        for key in [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight, kCGImagePropertyProfileName,
                    kCGImagePropertyColorModel, kCGImagePropertyDepth] { props[key] = nil }
        props[kCGImagePropertyOrientation] = 1
        if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            props[kCGImagePropertyTIFFDictionary] = tiff
        }
        props[kCGImageDestinationLossyCompressionQuality] = jpegQuality
        return props
    }
}
