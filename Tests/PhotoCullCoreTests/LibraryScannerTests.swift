import Foundation
import Testing
@testable import PhotoCullCore

struct LibraryScannerTests {
    /// Scanning reads names only, so empty files stand in for photos.
    static func makeLibrary(_ paths: [String]) throws -> URL {
        let root = try Fixtures.tempDir()
        for path in paths {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        return root
    }

    @Test func sectionsNewestFirst() throws {
        let root = try Self.makeLibrary(["2026-12-10/B.JPG", "2026-12-10/A.JPG", "2026-12-24/C.JPG"])
        let scan = try LibraryScanner.scan(root: root)
        #expect(scan.sections.map(\.id) == ["2026-12-24", "2026-12-10"])
        #expect(scan.sections[1].shots.map(\.id) == ["2026-12-10/A", "2026-12-10/B"])
    }
    @Test func skipsEditFolders() throws {
        let root = try Self.makeLibrary(["2026-12-10/A.JPG", "2026-12-10-photoCullEdit/A.JPG"])
        #expect(try LibraryScanner.scan(root: root).sections.map(\.id) == ["2026-12-10"])
    }
    @Test func countsLooseFiles() throws {
        let root = try Self.makeLibrary(["2026-12-10/A.JPG", "loose.jpg", "other.HEIC", "notes.txt"])
        let scan = try LibraryScanner.scan(root: root)
        #expect(scan.looseCount == 2)
        #expect(scan.sections.flatMap(\.shots).count == 1)
    }
    @Test func nestedPhotosInSection() throws {
        let root = try Self.makeLibrary(["2026-12-10/a/X.JPG", "2026-12-10/b/X.JPG"])
        let shots = try LibraryScanner.scan(root: root).sections[0].shots
        #expect(shots.map(\.id) == ["2026-12-10/a/X", "2026-12-10/b/X"])
        #expect(shots.map(LibraryScanner.key) == ["2026-12-10/a/X.JPG", "2026-12-10/b/X.JPG"])
    }
    @Test func emptyFoldersHaveNoSection() throws {
        let root = try Self.makeLibrary(["2026-12-10/A.JPG", "2026-12-11/notes.txt"])
        #expect(try LibraryScanner.scan(root: root).sections.map(\.id) == ["2026-12-10"])
    }
    @Test func missingRootThrows() {
        #expect(throws: (any Error).self) {
            try LibraryScanner.scan(root: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)"))
        }
    }
}
