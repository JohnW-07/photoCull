import Testing
import Foundation
@testable import PhotoCullCore

struct CardScannerTests {
    func makeCard() throws -> URL {
        let dcim = try Fixtures.tempDir().appendingPathComponent("DCIM")
        let a = dcim.appendingPathComponent("101_FUJI"), b = dcim.appendingPathComponent("102_FUJI")
        try Fixtures.writeImage(to: a.appendingPathComponent("DSCF0002.JPG"))
        try Fixtures.writeImage(to: a.appendingPathComponent("DSCF0001.JPG"))
        try Fixtures.writeImage(to: a.appendingPathComponent("DSCF0001.HIF"), type: .heic)
        try Fixtures.writeImage(to: b.appendingPathComponent("dscf0003.jpeg"))
        try Fixtures.writeImage(to: b.appendingPathComponent("x.heic"), type: .heic)
        try Data("junk".utf8).write(to: a.appendingPathComponent("._DSCF0002.JPG"))
        try Data("mov".utf8).write(to: a.appendingPathComponent("DSCF0004.MOV"))
        try Data().write(to: a.appendingPathComponent(".hidden.jpg"))
        return dcim
    }

    @Test func findsSupportedFilesSortedAndPaired() throws {
        let shots = try CardScanner.scan(dcim: makeCard())
        #expect(shots.map(\.id) == ["101_FUJI/DSCF0001", "101_FUJI/DSCF0002",
                                    "102_FUJI/dscf0003", "102_FUJI/x"])
        let pair = shots[0]
        #expect(pair.files.count == 2)
        #expect(pair.primary.pathExtension == "JPG")       // JPEG preferred
        #expect(pair.byteSize == pair.files.reduce(0) { $0 + (try! $1.resourceValues(forKeys: [.fileSizeKey]).fileSize.map(Int64.init)!) })
    }

    @Test func heifOnlyShotUsesHeifAsPrimary() throws {
        let shot = try CardScanner.scan(dcim: makeCard()).last!
        #expect(shot.primary.lastPathComponent == "x.heic")
    }

    @Test func throwsForMissingDirectory() {
        #expect(throws: (any Error).self) {
            try CardScanner.scan(dcim: URL(fileURLWithPath: "/nonexistent/DCIM"))
        }
    }

    @Test func emptyDirectoryGivesNoShots() throws {
        #expect(try CardScanner.scan(dcim: Fixtures.tempDir()).isEmpty)
    }

    @Test func symlinkDCIMResolvesCorrectly() throws {
        let parent = try Fixtures.tempDir()
        let real = parent.appendingPathComponent("DCIM")
        let folder = real.appendingPathComponent("101_FUJI")
        try Fixtures.writeImage(to: folder.appendingPathComponent("DSCF0001.JPG"))

        let link = parent.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        let shots = try CardScanner.scan(dcim: link)
        #expect(shots.count == 1)
        #expect(shots[0].id == "101_FUJI/DSCF0001")
    }

    @Test func sameStemInDifferentDirectoriesCreatesSeparateShots() throws {
        let dcim = try Fixtures.tempDir().appendingPathComponent("DCIM")
        let a = dcim.appendingPathComponent("101_FUJI"), b = dcim.appendingPathComponent("102_FUJI")
        try Fixtures.writeImage(to: a.appendingPathComponent("A.JPG"))
        try Fixtures.writeImage(to: b.appendingPathComponent("A.JPG"))

        let shots = try CardScanner.scan(dcim: dcim)
        #expect(shots.count == 2)
        #expect(shots.map(\.id) == ["101_FUJI/A", "102_FUJI/A"])
    }

    @Test func scanVideosFindsMovAndMp4CaseInsensitive() throws {
        let dcim = try Fixtures.tempDir().appendingPathComponent("DCIM")
        let dir = dcim.appendingPathComponent("100X")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(count: 7).write(to: dir.appendingPathComponent("A.MOV"))
        try Data(count: 5).write(to: dir.appendingPathComponent("b.mp4"))
        try Data(count: 3).write(to: dir.appendingPathComponent("._C.MOV"))
        try Fixtures.writeImage(to: dir.appendingPathComponent("D.JPG"))
        let videos = try CardScanner.scanVideos(dcim: dcim)
        #expect(videos.map(\.id) == ["100X/A.MOV", "100X/b.mp4"])
        #expect(videos.map(\.byteSize) == [7, 5])
        #expect(try CardScanner.scan(dcim: dcim).map(\.id) == ["100X/D"])
    }

    @Test func videoDateIsCardWallClockNotContainerUTC() async throws {   // review #5
        let url = try Fixtures.tempDir().appendingPathComponent("clip.mov")
        try await Fixtures.writeMovie(to: url, creationDate: Date(timeIntervalSince1970: 1_767_312_000))  // 2026-01-02 00:00Z
        let mtime = Date(timeIntervalSince1970: 1_767_400_000)
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
        #expect(await VideoDate.load(url) == mtime)
    }

    @Test func videoDateFallsBackToMtime() async throws {
        let url = try Fixtures.tempDir().appendingPathComponent("x.mov")
        try Data(count: 10).write(to: url)
        let mtime = Date(timeIntervalSince1970: 1_767_312_000)   // 2026-01-02 00:00 UTC
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
        #expect(await VideoDate.load(url) == mtime)
    }
}
