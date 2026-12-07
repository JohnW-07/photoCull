import Testing
import Foundation
@testable import PhotoCullCore

struct TransferStoreTests {
    private let target = PCTarget(host: "pc", root: #"D:\Photos\DCIM"#)
    private let uuid = "C8BF5026-0077"

    private func item(_ id: String, _ size: Int64, _ files: [SentFile]) -> SentItem {
        SentItem(id: id, byteSize: size, files: files)
    }

    @Test func roundTrip() throws {
        let store = TransferStore(directory: try Fixtures.tempDir())
        let state = store.load(volumeUUID: uuid, target: target, items: [])
            .marking(item("101_FUJI/A", 10, [SentFile(remotePath: "/L:/a/A.JPG", isUploaded: true)]))
            .marking(item("101_FUJI/B", 20, [SentFile(remotePath: "/L:/a/B.JPG", isUploaded: false)]))
            .queueingDeletes(["/L:/a/C.JPG"])
        try store.save(state, volumeUUID: uuid)
        let loaded = store.load(volumeUUID: uuid, target: target, items: [("101_FUJI/A", 10), ("101_FUJI/B", 20)])
        #expect(loaded == state)
    }

    @Test func mismatchedSizeDropped() throws {
        let store = TransferStore(directory: try Fixtures.tempDir())
        let state = store.load(volumeUUID: uuid, target: target, items: [])
            .marking(item("101_FUJI/DSCF1", 10, [SentFile(remotePath: "/p", isUploaded: true)]))
            .queueingDeletes(["/q"])
        try store.save(state, volumeUUID: uuid)
        let loaded = store.load(volumeUUID: uuid, target: target, items: [("101_FUJI/DSCF1", 11)])
        #expect(loaded.sent.isEmpty)
        #expect(loaded.pendingRemoteDeletes == ["/q"])
    }

    @Test func otherTargetStartsFresh() throws {
        let store = TransferStore(directory: try Fixtures.tempDir())
        let state = store.load(volumeUUID: uuid, target: PCTarget(host: "pc", root: #"L:\a"#), items: [])
            .marking(item("X", 1, [SentFile(remotePath: "/p", isUploaded: true)]))
            .queueingDeletes(["/q"])
        try store.save(state, volumeUUID: uuid)
        let loaded = store.load(volumeUUID: uuid, target: PCTarget(host: "pc", root: #"L:\b"#), items: [("X", 1)])
        #expect(loaded.sent.isEmpty)
        #expect(loaded.pendingRemoteDeletes.isEmpty)       // owed deletes never run against another target
        #expect(loaded.target.root == #"L:\b"#)
    }

    @Test func trailingBackslashSameTarget() throws {
        let store = TransferStore(directory: try Fixtures.tempDir())
        let state = store.load(volumeUUID: uuid, target: PCTarget(host: "pc", root: #"D:\Photos\DCIM\"#), items: [])
            .marking(item("X", 1, [SentFile(remotePath: "/p", isUploaded: true)]))
        try store.save(state, volumeUUID: uuid)
        #expect(store.load(volumeUUID: uuid, target: target, items: [("X", 1)]).sent.count == 1)
    }

    @Test func inFlightPartsPersist() throws {
        let store = TransferStore(directory: try Fixtures.tempDir())
        let state = TransferState(target: target).addingPart("/a.part").addingPart("/b.part").addingPart("/a.part")
            .removingPart("/b.part")
        #expect(state.inFlightParts == ["/a.part"])
        try store.save(state, volumeUUID: uuid)
        #expect(store.load(volumeUUID: uuid, target: target, items: []).inFlightParts == ["/a.part"])
    }

    @Test func deleteOnlyUploaded() {
        let state = TransferState(target: target)
            .marking(item("A", 10, [SentFile(remotePath: "/p1", isUploaded: true),
                                    SentFile(remotePath: "/p2", isUploaded: false)]))
        let (after, paths) = state.deleting(ids: ["A", "missing"])
        #expect(paths == ["/p1"])
        #expect(after.sent.isEmpty)
    }

    @Test func clearingDeletesRemovesOnlyThose() {
        let state = TransferState(target: target).queueingDeletes(["/a", "/b", "/a"]).clearingDeletes(["/a"])
        #expect(state.pendingRemoteDeletes == ["/b"])
    }

    @Test func corruptFileRenamed() throws {
        let dir = try Fixtures.tempDir()
        let store = TransferStore(directory: dir)
        let path = dir.appendingPathComponent(SessionStore.fileName(uuid).replacingOccurrences(of: ".json", with: ".transfer.json"))
        try Data("garbage".utf8).write(to: path)
        let loaded = store.load(volumeUUID: uuid, target: target, items: [])
        #expect(loaded == TransferState(target: target))
        #expect(FileManager.default.fileExists(atPath: path.path + ".corrupt"))
    }
}
