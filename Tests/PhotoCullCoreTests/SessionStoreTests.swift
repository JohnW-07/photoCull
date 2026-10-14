import Testing
import Foundation
@testable import PhotoCullCore

struct SessionStoreTests {
    let all = shots(["a", "b", "c"])
    let dates: [Shot.ID: Date] = ["a": Date(timeIntervalSince1970: 100), "b": Date(timeIntervalSince1970: 200)]

    @Test func roundTrip() throws {
        let store = SessionStore(directory: try Fixtures.tempDir())
        let state = CullState(shots: all, index: 2, rejects: ["a", "b"])
        try store.save(state, volumeUUID: "V1", dates: dates)
        let r = store.load(volumeUUID: "V1", shots: all, dates: dates)
        #expect(r == SessionRestore(rejects: ["a", "b"], lastShotID: "c", unmatchedCount: 0))
    }
    @Test func mismatchedSizeOrDateIsDropped() throws {
        let store = SessionStore(directory: try Fixtures.tempDir())
        try store.save(CullState(shots: all, rejects: ["a", "b"]), volumeUUID: "V1", dates: dates)
        let u = URL(fileURLWithPath: "/f/a.jpg")
        let changed = [Shot(id: "a", files: [u], primary: u, byteSize: 999)] + Array(all.dropFirst())
        let newDates: [Shot.ID: Date] = ["a": dates["a"]!, "b": Date(timeIntervalSince1970: 999)]
        let r = store.load(volumeUUID: "V1", shots: changed, dates: newDates)
        #expect(r.rejects.isEmpty && r.unmatchedCount == 2)
    }
    @Test func savedDateButNoLoadedDatesStillRestores() throws {
        let store = SessionStore(directory: try Fixtures.tempDir())
        try store.save(CullState(shots: all, rejects: ["a", "b"]), volumeUUID: "V1", dates: dates)
        let r = store.load(volumeUUID: "V1", shots: all, dates: [:])
        #expect(r.rejects == ["a", "b"] && r.unmatchedCount == 0)
    }
    @Test func savedWithoutDateRestoresWhenLoadedWithDate() throws {
        let store = SessionStore(directory: try Fixtures.tempDir())
        try store.save(CullState(shots: all, rejects: ["a", "b"]), volumeUUID: "V1", dates: [:])
        let r = store.load(volumeUUID: "V1", shots: all, dates: dates)
        #expect(r.rejects == ["a", "b"] && r.unmatchedCount == 0)
    }
    @Test func missingFileIsEmpty() throws {
        let r = SessionStore(directory: try Fixtures.tempDir()).load(volumeUUID: "nope", shots: all, dates: [:])
        #expect(r == SessionRestore(rejects: [], lastShotID: nil, unmatchedCount: 0))
    }
    @Test func corruptFileRenamedAndEmpty() throws {
        let dir = try Fixtures.tempDir()
        try Data("{bad".utf8).write(to: dir.appendingPathComponent("V1.json"))
        let r = SessionStore(directory: dir).load(volumeUUID: "V1", shots: all, dates: [:])
        #expect(r.rejects.isEmpty)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("V1.json.corrupt").path))
    }
    @Test func pathStyleVolumeIDRoundTrips() throws {        // a volume without a UUID is identified by its path
        let store = SessionStore(directory: try Fixtures.tempDir())
        try store.save(CullState(shots: all, index: 1, rejects: ["a"]), volumeUUID: "/Volumes/X", dates: [:])
        let r = store.load(volumeUUID: "/Volumes/X", shots: all, dates: [:])
        #expect(r == SessionRestore(rejects: ["a"], lastShotID: "b", unmatchedCount: 0))
        #expect(SessionStore.fileName("/Volumes/X:1") == "_Volumes_X_1.json")
    }
    @Test func uuidFileNameUnchanged() {                      // no migration for existing sessions
        let uuid = "6F9619FF-8B86-D011-B42D-00CF4FC964FF"
        #expect(SessionStore.fileName(uuid) == "\(uuid).json")
    }
}
