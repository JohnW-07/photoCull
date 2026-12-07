import CoreGraphics
import Foundation
import Testing
@testable import PhotoCullCore

/// The PC library, with the helper run locally by python3 against a temp folder: no ssh, no PC.
struct RemoteLibraryTests {
    static let warm = RenderCommitterTests.warm

    private func library(_ root: URL, cache: TileCache? = nil) -> RemoteLibrary {
        RemoteLibrary(root: root.path, pool: LibraryAgentPool(size: 2) { LibraryAgent.local() }, cache: cache)
    }

    @Test func sectionsAreFoldersHoldingPhotos() {
        let scan = RemoteLibrary.scan(from: [
            RemoteFolder(d: "", n: ["loose.JPG"], s: [1]),
            RemoteFolder(d: "101_FUJI/2026/2026-10-02", n: ["DSCF1.JPG", "DSCF1.HIF", "DSCF2.JPG"], s: [10, 5, 20]),
            RemoteFolder(d: "101_FUJI/2026/2026-10-05", n: ["DSCF9.JPG"], s: [7]),
            RemoteFolder(d: "100OLYMP", n: ["P1.JPG"], s: [3]),
        ])
        #expect(scan.looseCount == 1)
        #expect(scan.sections.map(\.id) == ["101_FUJI/2026/2026-10-05", "101_FUJI/2026/2026-10-02", "100OLYMP"])
        let pair = scan.sections[1].shots[0]
        #expect(pair.id == "101_FUJI/2026/2026-10-02/DSCF1")
        #expect(pair.byteSize == 15)
        #expect(LibraryScanner.key(pair) == "101_FUJI/2026/2026-10-02/DSCF1.JPG")   // JPEG is primary
    }

    @Test func outputSitsBesideTheSection() {
        #expect(RenderCommitter.outputPath(for: "101_FUJI/2026/2026-10-02/DSCF1", section: "101_FUJI/2026/2026-10-02")
                == "101_FUJI/2026/2026-10-02-photoCullEdit/DSCF1.JPG")
        #expect(RenderCommitter.outputPath(for: "2026-12-10/a/DSCF1", section: "2026-12-10")
                == "2026-12-10-photoCullEdit/a/DSCF1.JPG")
    }

    @Test func scanSkipsEditsAndHiddenFolders() async throws {
        let root = try Fixtures.tempDir()
        try Fixtures.writeImage(to: root.appendingPathComponent("A/2026-10-02/DSCF1.JPG"))
        try Fixtures.writeImage(to: root.appendingPathComponent("A/2026-10-02-photoCullEdit/DSCF1.JPG"))
        try Fixtures.writeImage(to: root.appendingPathComponent(".hidden/X.JPG"))
        try Data("x".utf8).write(to: root.appendingPathComponent("A/2026-10-02/notes.txt"))
        let files = library(root)
        let scan = try await files.scan()
        #expect(scan.sections.map(\.id) == ["A/2026-10-02"])
        #expect(scan.sections[0].shots.map(\.id) == ["A/2026-10-02/DSCF1"])
        await files.close()
    }

    @Test func missingRootFails() async {
        let files = library(URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)"))
        await #expect(throws: LibraryAgentError.self) { try await files.scan() }
        await files.close()
    }

    @Test func tileAndDisplayAreSized() async throws {
        let root = try Fixtures.tempDir()
        try Fixtures.writeImage(to: root.appendingPathComponent("A/B/DSCF1.JPG"), width: 1200, height: 800, orientation: 6)
        let files = library(root)
        let shot = try await files.scan().sections[0].shots[0]
        let tile = try await files.tile(shot)
        #expect(max(tile.width, tile.height) <= RemoteLibrary.tilePixel)
        #expect(tile.height > tile.width)                                   // upright
        let display = try await files.display(shot, maxPixel: 300)
        #expect(max(display.width, display.height) == 300)
        await files.close()
    }

    @Test func tileServedFromCacheWhenPCIsGone() async throws {
        let root = try Fixtures.tempDir()
        try Fixtures.writeImage(to: root.appendingPathComponent("A/B/DSCF1.JPG"))
        let cache = TileCache(directory: try Fixtures.tempDir())
        let files = library(root, cache: cache)
        let shot = try await files.scan().sections[0].shots[0]
        _ = try await files.tile(shot)
        await files.close()
        try FileManager.default.removeItem(at: root)
        let cached = try await library(root, cache: cache).tile(shot)
        #expect(cached.width > 0)
    }

    @Test func writeReadAndExists() async throws {
        let root = try Fixtures.tempDir()
        let files = library(root)
        try await files.write(Data("abc".utf8), to: "A/B-photoCullEdit/x.JPG")
        #expect(try Data(contentsOf: root.appendingPathComponent("A/B-photoCullEdit/x.JPG")) == Data("abc".utf8))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("A/B-photoCullEdit/x.JPG.part").path))
        #expect(await files.existing(["A/B-photoCullEdit/x.JPG", "A/nope.JPG"]) == ["A/B-photoCullEdit/x.JPG"])
        await files.close()
    }

    @Test func failedOpKeepsTheHelper() async throws {
        let agent = LibraryAgent.local()
        await #expect(throws: LibraryAgentError.self) { try await agent.call(.read("/nonexistent-\(UUID().uuidString)")) }
        let path = try Fixtures.tempDir().appendingPathComponent("f.bin")
        try Data([1, 2, 3]).write(to: path)
        #expect(try await agent.call(.read(path.path)) == Data([1, 2, 3]))
        agent.close()
    }

    @Test func deadHelperRestarts() async throws {
        let agent = LibraryAgent.local()
        _ = try await agent.call(.ping)
        agent.close()                                               // as if the link dropped
        #expect(try await agent.call(.ping).isEmpty)
        agent.close()
    }

    @Test func unreachableHelperReportsStderr() async {
        let agent = LibraryAgent(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "echo nope >&2; exit 1"])
        await #expect(throws: LibraryAgentError.unreachable("nope")) { try await agent.call(.ping) }
    }

    @Test func rendersOverTheHelper() async throws {
        let root = try Fixtures.tempDir()
        try Fixtures.writeImage(to: root.appendingPathComponent("A/2026-10-02/DSCF1.JPG"), date: "2026:10:02 09:30:00")
        let files = library(root)
        let section = try await files.scan().sections[0]
        let output = RenderCommitter.outputPath(for: section.shots[0].id, section: section.id)
        let report = await RenderCommitter.render(
            [RenderJob(shot: section.shots[0], look: .grade(Self.warm), photo: nil, output: output)], files: files) { _ in }
        #expect(report.rendered == [section.shots[0].id])
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("A/2026-10-02-photoCullEdit/DSCF1.JPG").path))
        await files.close()
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTOCULL_PC_TEST"] == "1"))
    func pcLibrary() async throws {
        let files = RemoteLibrary(root: #"D:\Photos\DCIM"#, pool: LibraryAgentPool(size: 2) { LibraryAgent.ssh(host: "pc") },
                                  cache: nil)
        let scan = try await files.scan()
        let shot = try #require(scan.sections.first?.shots.first)
        let tile = try await files.tile(shot)
        #expect(max(tile.width, tile.height) == RemoteLibrary.tilePixel)
        await files.close()
    }
}

struct TileCacheTests {
    @Test func roundTripAndTrim() throws {
        let cache = TileCache(directory: try Fixtures.tempDir())
        #expect(cache.data(for: "a") == nil)
        cache.store(Data(count: 100), for: "a")
        cache.store(Data(count: 100), for: "b")
        #expect(cache.data(for: "a")?.count == 100)
        let old = Date(timeIntervalSinceNow: -60)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: cache.url(for: "b").path)
        cache.trim(toBytes: 150)
        #expect(cache.data(for: "b") == nil)                           // oldest goes first
        #expect(cache.data(for: "a") != nil)
    }
}
