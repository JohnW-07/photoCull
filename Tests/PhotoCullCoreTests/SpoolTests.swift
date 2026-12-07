import Testing
import Foundation
@testable import PhotoCullCore

struct SpoolTests {
    private static let mb = 1 << 20

    private func randomFile(_ bytes: Int) throws -> URL {
        let url = try Fixtures.tempDir().appendingPathComponent("src.JPG")
        var data = Data(count: bytes)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, bytes) }
        try data.write(to: url)
        return url
    }

    private func spoolFiles(_ dir: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    }

    @Test func copiesBytesExactly() async throws {
        let dir = try Fixtures.tempDir()
        let spool = Spool(directory: dir, shouldPause: { false })
        let source = try randomFile(3 * Self.mb + Self.mb / 2)
        let copy = try await spool.copy(source)
        #expect(try Data(contentsOf: copy) == Data(contentsOf: source))
        #expect(await spool.usedBytes == Int64(3 * Self.mb + Self.mb / 2))
        await spool.release(copy)
        #expect(await spool.usedBytes == 0)
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }

    @Test func pausesWhileViewerWaits() async throws {
        let start = Date()
        let spool = Spool(directory: try Fixtures.tempDir(), shouldPause: { Date().timeIntervalSince(start) < 0.2 })
        _ = try await spool.copy(try randomFile(Self.mb))
        #expect(Date().timeIntervalSince(start) >= 0.2)
    }

    @Test func waitsWhenFull() async throws {
        let spool = Spool(directory: try Fixtures.tempDir(), capBytes: Int64(4 * Self.mb), shouldPause: { false })
        let first = try await spool.copy(try randomFile(3 * Self.mb))
        let second = Task { try await spool.copy(try randomFile(3 * Self.mb)) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(await spool.usedBytes == Int64(3 * Self.mb))      // second still waiting
        await spool.release(first)
        _ = try await second.value
        #expect(await spool.usedBytes == Int64(3 * Self.mb))
    }

    @Test func oversizeFileSpooledAlone() async throws {
        let spool = Spool(directory: try Fixtures.tempDir(), capBytes: Int64(4 * Self.mb), shouldPause: { false })
        let copy = try await spool.copy(try randomFile(5 * Self.mb))
        #expect(await spool.usedBytes == Int64(5 * Self.mb))
        await spool.release(copy)
    }

    @Test func cancelStopsBetweenChunks() async throws {
        let dir = try Fixtures.tempDir()
        let spool = Spool(directory: dir, shouldPause: { true })
        let source = try randomFile(2 * Self.mb)
        let task = Task { try await spool.copy(source) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(spoolFiles(dir).isEmpty)
        #expect(await spool.usedBytes == 0)
    }

    @Test func clearEmptiesDirectory() async throws {
        let dir = try Fixtures.tempDir()
        let spool = Spool(directory: dir, shouldPause: { false })
        _ = try await spool.copy(try randomFile(Self.mb))
        await spool.clear()
        #expect(spoolFiles(dir).isEmpty)
        #expect(await spool.usedBytes == 0)
    }
}
