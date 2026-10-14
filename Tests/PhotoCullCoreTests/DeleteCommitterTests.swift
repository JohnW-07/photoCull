import Testing
import Foundation
@testable import PhotoCullCore

struct DeleteCommitterTests {
    @Test func deletesAllFilesOfEachShot() throws {
        let dir = try Fixtures.tempDir()
        let j = try Fixtures.writeImage(to: dir.appendingPathComponent("A.JPG"))
        let h = try Fixtures.writeImage(to: dir.appendingPathComponent("A.HIF"), type: .heic)
        let keep = try Fixtures.writeImage(to: dir.appendingPathComponent("B.JPG"))
        let report = DeleteCommitter.delete([Shot(id: "A", files: [h, j], primary: j, byteSize: 0)])
        #expect(Set(report.deleted) == [j, h] && report.failed.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: j.path))
        #expect(FileManager.default.fileExists(atPath: keep.path))
    }

    @Test func reportsProgressPerShot() throws {
        let dir = try Fixtures.tempDir()
        let files = try (0..<3).map { try Fixtures.writeImage(to: dir.appendingPathComponent("\($0).JPG")) }
        let done = Locked<[Int]>([])
        _ = DeleteCommitter.delete(files.map { Shot(id: $0.lastPathComponent, files: [$0], primary: $0, byteSize: 0) },
                                   progress: { n in done.withLock { $0.append(n) } })
        #expect(done.withLock { $0 } == [1, 2, 3])
    }

    @Test func failureDoesNotAbortRest() throws {            // Review Focus 2
        let dir = try Fixtures.tempDir()
        let locked = dir.appendingPathComponent("locked")
        let bad = try Fixtures.writeImage(to: locked.appendingPathComponent("X.JPG"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let missing = dir.appendingPathComponent("gone.JPG")
        let ok = try Fixtures.writeImage(to: dir.appendingPathComponent("OK.JPG"))
        let report = DeleteCommitter.delete([
            Shot(id: "X", files: [bad], primary: bad, byteSize: 0),
            Shot(id: "G", files: [missing], primary: missing, byteSize: 0),
            Shot(id: "OK", files: [ok], primary: ok, byteSize: 0)])
        #expect(report.deleted == [missing, ok])          // already gone counts as deleted
        #expect(report.failed.map(\.url) == [bad])
        #expect(report.failed.allSatisfy { !$0.reason.isEmpty })
    }

    @Test func alreadyRemovedFileCountsAsDeleted() throws {   // retry after a partial delete
        let dir = try Fixtures.tempDir()
        let j = try Fixtures.writeImage(to: dir.appendingPathComponent("A.JPG"))
        let h = try Fixtures.writeImage(to: dir.appendingPathComponent("A.HIF"), type: .heic)
        try FileManager.default.removeItem(at: h)
        let report = DeleteCommitter.delete([Shot(id: "A", files: [h, j], primary: j, byteSize: 0)])
        #expect(Set(report.deleted) == [j, h] && report.failed.isEmpty)
    }

    @Test func missingFolderIsAFailure() throws {   // card ejected mid-delete
        let gone = try Fixtures.tempDir().appendingPathComponent("EJECTED/A.JPG")
        let report = DeleteCommitter.delete([Shot(id: "A", files: [gone], primary: gone, byteSize: 0)])
        #expect(report.deleted.isEmpty && report.failed.map(\.url) == [gone])
    }
}

final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<R>(_ body: (inout Value) -> R) -> R { lock.withLock { body(&value) } }
}
