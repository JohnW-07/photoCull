import Foundation
import ImageIO
import Testing
@testable import PhotoCullCore

struct SendStagerTests {
    static func shot(_ id: String, root: URL, ext: String = "JPG") -> Shot {
        let url = root.appendingPathComponent("\(id).\(ext)")
        return Shot(id: id, files: [url], primary: url, byteSize: 0)
    }

    @Test func photoWithoutLookIsSentByteForByte() async throws {
        let (root, out) = (try Fixtures.tempDir(), try Fixtures.tempDir())
        let shot = Self.shot("2026-12-10/A", root: root)
        try Fixtures.writeImage(to: shot.primary)
        let report = await SendStager.stage([SendJob(shot: shot, look: nil, photo: nil)], files: LocalLibrary(root: root),
                                            into: out) { _ in }
        #expect(report.failures.isEmpty)
        #expect(report.staged.map(\.lastPathComponent) == ["A.JPG"])
        #expect(try Data(contentsOf: report.staged[0]) == Data(contentsOf: shot.primary))
    }

    @Test func lookedPhotoIsJPEGWithSourceExif() async throws {
        let (root, out) = (try Fixtures.tempDir(), try Fixtures.tempDir())
        let shot = Self.shot("2026-12-10/H", root: root, ext: "jpeg")
        try Fixtures.writeImage(to: shot.primary, date: "2026:12:10 09:30:00")
        let job = SendJob(shot: shot, look: .grade(RenderCommitterTests.warm), photo: nil)
        let report = await SendStager.stage([job], files: LocalLibrary(root: root), into: out) { _ in }
        #expect(report.staged.map(\.lastPathComponent) == ["H.JPG"])
        #expect(try Data(contentsOf: report.staged[0]) != Data(contentsOf: shot.primary))
        let props = try #require(CGImageSourceCreateWithURL(report.staged[0] as CFURL, nil)
            .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] })
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:12:10 09:30:00")
    }

    @Test func sameNameInTwoFoldersGetsSuffix() async throws {
        let (root, out) = (try Fixtures.tempDir(), try Fixtures.tempDir())
        let shots = [Self.shot("a/X", root: root), Self.shot("b/X", root: root)]
        for shot in shots { try Fixtures.writeImage(to: shot.primary) }
        let report = await SendStager.stage(shots.map { SendJob(shot: $0, look: nil, photo: nil) },
                                            files: LocalLibrary(root: root), into: out) { _ in }
        #expect(report.staged.map(\.lastPathComponent) == ["X.JPG", "X_1.JPG"])
    }

    @Test func failureIsListedAndOthersStaged() async throws {
        let (root, out) = (try Fixtures.tempDir(), try Fixtures.tempDir())
        let (missing, good) = (Self.shot("d/missing", root: root), Self.shot("d/good", root: root))
        try Fixtures.writeImage(to: good.primary)
        let report = await SendStager.stage([missing, good].map { SendJob(shot: $0, look: nil, photo: nil) },
                                            files: LocalLibrary(root: root), into: out) { _ in }
        #expect(report.failures.map(\.shotID) == [missing.id])
        #expect(report.staged.map(\.lastPathComponent) == ["good.JPG"])
    }

    @Test func parsesTaildropTargets() {
        let output = """
        100.64.0.2\tlaptop\toffline; last seen 2734h5m0s ago
        100.64.0.3\tserver

        100.64.0.4\tdesktop
        """
        #expect(Taildrop.targets(parsing: output) == [
            TaildropTarget(name: "laptop", status: "offline; last seen 2734h5m0s ago"),
            TaildropTarget(name: "server", status: nil),
            TaildropTarget(name: "desktop", status: nil),
        ])
        #expect(Taildrop.targets(parsing: output).map(\.isOnline) == [false, true, true])
    }

    /// Live: `PHOTOCULL_TAILDROP_TEST=<device> scripts/test.sh --filter taildropLive` lists targets and sends one photo.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTOCULL_TAILDROP_TEST"] != nil))
    func taildropLive() async throws {
        let host = try #require(ProcessInfo.processInfo.environment["PHOTOCULL_TAILDROP_TEST"])
        let targets = try await Taildrop.targets()
        #expect(targets.contains { $0.name == host && $0.isOnline })
        let file = try Fixtures.tempDir().appendingPathComponent("photoCull-taildrop-test.jpg")
        try Fixtures.writeImage(to: file)
        try await Taildrop.send([file], to: host)
        await #expect(throws: TaildropError.self) { try await Taildrop.send([file], to: "no-such-device-photocull") }
    }

    /// Live, the app's whole path: newest PC photo + a palette look → staged → Taildrop.
    /// `PHOTOCULL_TAILDROP_TEST=<device> PHOTOCULL_PC_TEST=1 scripts/test.sh --filter sendFromPCLive`
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTOCULL_TAILDROP_TEST"] != nil
                   && ProcessInfo.processInfo.environment["PHOTOCULL_PC_TEST"] == "1"))
    func sendFromPCLive() async throws {
        let host = try #require(ProcessInfo.processInfo.environment["PHOTOCULL_TAILDROP_TEST"])
        let files = RemoteLibrary(root: #"D:\Photos\DCIM"#, pool: LibraryAgentPool(size: 1) { LibraryAgent.ssh(host: "pc") },
                                  cache: nil)
        let shot = try #require(try await files.scan().sections.first?.shots.first)
        let out = try Fixtures.tempDir()
        let report = await SendStager.stage([SendJob(shot: shot, look: .palette(PalettePresets.all[0].swatches), photo: nil)],
                                            files: files, into: out) { _ in }
        await files.close()
        #expect(report.failures.isEmpty && report.staged.count == 1)
        try await Taildrop.send(report.staged, to: host)
    }
}
