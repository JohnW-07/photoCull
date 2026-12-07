import Foundation
import ImageIO
import Synchronization
import Testing
@testable import PhotoCullCore

struct RenderCommitterTests {
    static let warm = LookStats(mean: [60, 15, 25], cov: [200, 0, 0, 0, 40, 0, 0, 0, 40],
                                lQuantiles: [5, 15, 40, 60, 78, 92, 97])

    static func shot(_ id: String, root: URL, ext: String = "JPG") -> Shot {
        let url = root.appendingPathComponent("\(id).\(ext)")
        return Shot(id: id, files: [url], primary: url, byteSize: 0)
    }

    static func job(_ shot: Shot) -> RenderJob {
        let section = String(shot.id.split(separator: "/")[0])
        return RenderJob(shot: shot, look: .grade(warm), photo: nil, output: RenderCommitter.outputPath(for: shot.id, section: section))
    }

    @Test func outputMirrorsNestedPath() {
        #expect(RenderCommitter.outputPath(for: "2026-12-10/DSCF1", section: "2026-12-10") == "2026-12-10-photoCullEdit/DSCF1.JPG")
        #expect(RenderCommitter.outputPath(for: "2026-12-10/a/DSCF1", section: "2026-12-10")
                == "2026-12-10-photoCullEdit/a/DSCF1.JPG")
    }
    @Test func nestedPathsMirror() {
        #expect(RenderCommitter.outputPath(for: "2026-12-10/a/X", section: "2026-12-10")
                != RenderCommitter.outputPath(for: "2026-12-10/b/X", section: "2026-12-10"))
    }
    @Test func rendersPaletteLook() async throws {
        let root = try Fixtures.tempDir()
        let shot = Self.shot("2026-12-10/P", root: root)
        try Fixtures.writeImage(to: shot.primary, date: "2026:12:10 09:30:00")
        let job = RenderJob(shot: shot, look: .palette(PalettePresets.all[6].swatches), photo: nil,
                            output: RenderCommitter.outputPath(for: shot.id, section: "2026-12-10"))
        let report = await RenderCommitter.render([job], files: LocalLibrary(root: root)) { _ in }
        #expect(report.rendered == [shot.id] && report.failures.isEmpty)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(job.output).path))
    }
    @Test func writesCopyAndLeavesSource() async throws {
        let root = try Fixtures.tempDir()
        let shot = Self.shot("2026-12-10/A", root: root)
        try Fixtures.writeImage(to: shot.primary, date: "2026:12:10 09:30:00", orientation: 6)
        let before = try Data(contentsOf: shot.primary)
        let modified = try shot.primary.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate

        let report = await RenderCommitter.render([Self.job(shot)], files: LocalLibrary(root: root)) { _ in }

        #expect(report.rendered == [shot.id] && report.failures.isEmpty)
        #expect(try Data(contentsOf: shot.primary) == before)
        #expect(try shot.primary.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == modified)
        let output = root.appendingPathComponent(Self.job(shot).output)
        let props = try #require(CGImageSourceCreateWithURL(output as CFURL, nil)
            .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] })
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:12:10 09:30:00")
        #expect(props[kCGImagePropertyOrientation] as? Int == 1)
        #expect(props[kCGImagePropertyPixelWidth] as? Int == 400)   // 600×400 rotated upright by orientation 6
    }
    @Test func failureDoesNotStopBatch() async throws {
        let root = try Fixtures.tempDir()
        let (missing, good) = (Self.shot("2026-12-10/missing", root: root), Self.shot("2026-12-10/good", root: root))
        try Fixtures.writeImage(to: good.primary)
        let steps = Mutex<[Int]>([])
        let report = await RenderCommitter.render([Self.job(missing), Self.job(good)], files: LocalLibrary(root: root)) {
            done in steps.withLock { $0.append(done) }
        }
        #expect(report.rendered == [good.id])
        #expect(report.failures.map(\.shotID) == [missing.id])
        #expect(steps.withLock { $0 } == [1, 2])
    }
    @Test func cancellingTheHandleStopsTheBatch() async throws {
        let root = try Fixtures.tempDir()
        let shots = try (1...4).map { index -> Shot in
            let shot = Self.shot("2026-12-10/S\(index)", root: root)
            try Fixtures.writeImage(to: shot.primary)
            return shot
        }
        let handle = Mutex<Task<RenderReport, Never>?>(nil)
        let isStored = DispatchSemaphore(value: 0)
        let task = RenderCommitter.start(shots.map(Self.job), files: LocalLibrary(root: root)) { done in
            guard done == 1 else { return }
            isStored.wait()
            handle.withLock { $0?.cancel() }     // Stop pressed after the first copy
        }
        handle.withLock { $0 = task }
        isStored.signal()
        #expect(await task.value.rendered == [shots[0].id])
    }
}
