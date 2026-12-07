import Testing
import Foundation
@testable import PhotoCullCore

/// In-memory PC: `upload` honors the `.part` → rename contract by clearing `<path>.part`.
actor FakeRemote: RemoteFiles {
    private(set) var files: [String: Int64]
    private(set) var uploads: [String] = []
    private(set) var closeCount = 0
    private var failing: [String: Int]
    private var offlineCalls: Int
    private let delay: Duration
    private var injected: [String: (RemoteError, Int64?)] = [:]
    private let isUninterruptible: Bool
    private var isClosed = false

    init(files: [String: Int64] = [:], failing: [String: Int] = [:], offlineCalls: Int = 0, delay: Duration = .zero,
         isUninterruptible: Bool = false) {
        (self.files, self.failing, self.offlineCalls, self.delay) = (files, failing, offlineCalls, delay)
        self.isUninterruptible = isUninterruptible
    }

    func goOffline(_ calls: Int) { offlineCalls = calls }
    func remove(path: String) { files[path] = nil }
    /// The next upload to `path` throws `error`; a size also puts a file there (someone else's copy appearing).
    func inject(_ error: RemoteError, at path: String, appearing size: Int64? = nil) { injected[path] = (error, size) }

    func list(_ directory: String) async throws -> [String: Int64] {
        try gate()
        let prefix = directory + "/"
        return Dictionary(uniqueKeysWithValues: files.compactMap { path, size in
            let rest = path.dropFirst(prefix.count)
            return path.hasPrefix(prefix) && !rest.contains("/") ? (String(rest), size) : nil
        })
    }

    func makeDirectories(_ path: String) async throws { try gate() }

    func upload(_ local: URL, to remotePath: String) async throws -> Int64 {
        try gate()
        if let left = failing[remotePath], left > 0 {
            failing[remotePath] = left - 1
            throw RemoteError.other("injected")
        }
        if let (error, appearing) = injected.removeValue(forKey: remotePath) {
            if let appearing { files[remotePath] = appearing }
            throw error
        }
        if isUninterruptible {
            isClosed = false
            let end = ContinuousClock.now + delay
            while ContinuousClock.now < end, !isClosed { try? await Task.sleep(for: .milliseconds(10)) }
            if isClosed { throw RemoteError.offline }
        } else {
            try await Task.sleep(for: delay)
        }
        let size = Int64(try local.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        files[remotePath] = size
        files[remotePath + ".part"] = nil
        uploads.append(remotePath)
        return size
    }

    func remove(_ remotePaths: [String]) async throws {
        try gate()
        remotePaths.forEach { files[$0] = nil }
    }

    func close() async { closeCount += 1; isClosed = true }

    private func gate() throws {
        guard offlineCalls > 0 else { return }
        offlineCalls -= 1
        throw RemoteError.offline
    }
}

struct UploaderTests {
    private let target = PCTarget(host: "pc", root: #"D:\Photos\DCIM"#)
    private let dir = "/D:/Photos/DCIM/101_FUJI/2026/2026-10-03"     // Fixtures' EXIF date 2026:10:03 12:00:00

    private struct Rig {
        let uploader: Uploader
        let remote: FakeRemote
        let items: [UploadItem]
    }

    private func rig(_ ids: [String], video: Bool = false, remote: FakeRemote = FakeRemote(),
                     tuner: StreamTuner = StreamTuner(), store: TransferStore? = nil) throws -> Rig {
        let card = try Fixtures.tempDir()
        let items = try ids.map { id -> UploadItem in
            let url = try Fixtures.writeImage(to: card.appendingPathComponent("\(id).JPG"), width: 64, height: 48)
            let size = Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            return UploadItem(id: "101_FUJI/\(id)", files: [url], byteSize: size, isVideo: false)
        }
        var all = items
        if video {
            let url = card.appendingPathComponent("V1.MOV")
            try Data(count: 1000).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_767_355_200)],
                                                  ofItemAtPath: url.path)   // 2026-01-02 12:00 UTC
            all.append(UploadItem(id: "101_FUJI/V1.MOV", files: [url], byteSize: 1000, isVideo: true))
        }
        let resolvedStore = try store ?? TransferStore(directory: Fixtures.tempDir())
        let uploader = Uploader(target: target, volumeUUID: "U", store: resolvedStore,
                                spool: Spool(directory: try Fixtures.tempDir(), shouldPause: { false }),
                                makeRemote: { remote }, tuner: tuner, backoff: .milliseconds(10), tuneInterval: .seconds(60))
        return Rig(uploader: uploader, remote: remote, items: all)
    }

    private func start(_ rig: Rig) async {
        await rig.uploader.start(items: rig.items.filter { !$0.isVideo }, videos: rig.items.filter(\.isVideo))
    }

    private func waitUntil(_ uploader: Uploader, _ condition: @escaping (UploadProgress) -> Bool) async throws -> UploadProgress {
        for _ in 0..<250 {
            let progress = await uploader.snapshot()
            if condition(progress) { return progress }
            try await Task.sleep(for: .milliseconds(20))
        }
        let last = await uploader.snapshot()
        Issue.record("timed out: \(last)")
        return await uploader.snapshot()
    }

    private func isDone(_ p: UploadProgress) -> Bool { p.totalKeepers > 0 && p.sentKeepers == p.totalKeepers }

    @Test func uploadsAllInLayout() async throws {
        let r = try rig(["A", "B", "C", "D", "E", "F"], video: true)
        await start(r)
        let progress = try await waitUntil(r.uploader, isDone)
        #expect(progress.totalKeepers == 7)
        let files = await r.remote.files
        for id in ["A", "B", "C", "D", "E", "F"] { #expect(files["\(dir)/\(id).JPG"] != nil) }
        let videoDay = TransferPlan.directory(root: "/D:/Photos/DCIM", itemID: "101_FUJI/V1.MOV",
                                              date: Date(timeIntervalSince1970: 1_767_355_200))
        #expect(files["\(videoDay)/V1.MOV"] == 1000)
        await r.uploader.stop()
    }

    @Test func followsPlanOrder() async throws {
        let r = try rig(["a", "b", "c", "d", "e", "f"], video: true, tuner: StreamTuner(min: 1, max: 1, start: 1))
        await r.uploader.update(cardOrder: ["a", "b", "c", "d", "e", "f"].map { "101_FUJI/\($0)" }, index: 3,
                                rejects: ["101_FUJI/b", "101_FUJI/e"])
        await start(r)
        for _ in 0..<250 where await r.remote.uploads.count < 7 { try await Task.sleep(for: .milliseconds(20)) }
        let names = await r.remote.uploads.map { ($0 as NSString).lastPathComponent }
        #expect(names == ["c.JPG", "a.JPG", "d.JPG", "f.JPG", "V1.MOV", "b.JPG", "e.JPG"])
        await r.uploader.stop()
    }

    @Test func retriesThenFails() async throws {
        let r = try rig(["A", "B"], remote: FakeRemote(failing: ["/D:/Photos/DCIM/101_FUJI/2026/2026-10-03/A.JPG": 3]))
        await start(r)
        let progress = try await waitUntil(r.uploader) { $0.failedIDs == ["101_FUJI/A"] && $0.sentKeepers == 1 }
        #expect(progress.sentKeepers == 1)
        await r.uploader.stop()
    }

    @Test func offlineBacksOffAndResumes() async throws {
        let r = try rig(["A", "B"], remote: FakeRemote(offlineCalls: 3))
        await start(r)
        _ = try await waitUntil(r.uploader, isDone)
        #expect(await r.uploader.snapshot().error == nil)
        await r.uploader.stop()
    }

    @Test func offlineIsReported() async throws {
        let r = try rig(["A"], remote: FakeRemote(offlineCalls: 1_000_000))
        await start(r)
        let progress = try await waitUntil(r.uploader) { $0.error != nil }
        #expect(progress.error == .offline)
        await r.uploader.stop()
    }

    @Test func alreadyThereNotUploaded() async throws {
        let card = try rig(["A"])
        let size = card.items[0].byteSize
        let r = try rig(["A"], remote: FakeRemote(files: ["\(dir)/A.JPG": size]))
        // rig() writes a fresh fixture of the same dimensions → same size
        #expect(r.items[0].byteSize == size)
        await start(r)
        _ = try await waitUntil(r.uploader, isDone)
        #expect(await r.remote.uploads.isEmpty)
        _ = await r.uploader.committedDelete(ids: ["101_FUJI/A"])
        #expect(await r.remote.files["\(dir)/A.JPG"] == size)
        await r.uploader.stop()
    }

    @Test func commitDeletesUploadedOnly() async throws {
        let r = try rig(["A", "B"])
        await start(r)
        _ = try await waitUntil(r.uploader, isDone)
        let result = await r.uploader.committedDelete(ids: ["101_FUJI/A"])
        #expect(result.deleted == 1 && result.waiting == 0)
        let files = await r.remote.files
        #expect(files["\(dir)/A.JPG"] == nil && files["\(dir)/B.JPG"] != nil)
        #expect(await r.uploader.snapshot().totalKeepers == 1)
        await r.uploader.stop()
    }

    @Test func deleteWhileOfflineQueues() async throws {
        let r = try rig(["A", "B"])
        await start(r)
        _ = try await waitUntil(r.uploader, isDone)
        await r.remote.goOffline(1)
        let result = await r.uploader.committedDelete(ids: ["101_FUJI/A"])
        #expect(result.deleted == 0 && result.waiting == 1)
        _ = try await waitUntil(r.uploader) { $0.pendingRemoteDeletes == 0 }
        #expect(await r.remote.files["\(dir)/A.JPG"] == nil)
        await r.uploader.stop()
    }

    @Test func staleParts() async throws {
        let r = try rig(["X"], remote: FakeRemote(files: ["\(dir)/X.JPG.part": 5]))
        await start(r)
        _ = try await waitUntil(r.uploader, isDone)
        #expect(await r.remote.files.keys.filter { $0.hasSuffix(".part") }.isEmpty)
        await r.uploader.stop()
    }

    @Test func resumeSkipsSent() async throws {
        let store = TransferStore(directory: try Fixtures.tempDir())
        let remote = FakeRemote()
        let first = try rig(["A", "B"], remote: remote, store: store)
        await start(first)
        _ = try await waitUntil(first.uploader, isDone)
        await first.uploader.stop()
        let second = Uploader(target: target, volumeUUID: "U", store: store,
                              spool: Spool(directory: try Fixtures.tempDir(), shouldPause: { false }),
                              makeRemote: { remote }, backoff: .milliseconds(10))
        await second.start(items: first.items, videos: [])
        _ = try await waitUntil(second, isDone)
        #expect(await remote.uploads.count == 2)
        await second.stop()
    }

    @Test func restoreVerifiesAgainstPC() async throws {        // review #1: a lost PC copy is re-sent
        let store = TransferStore(directory: try Fixtures.tempDir())
        let remote = FakeRemote()
        let first = try rig(["A", "B"], remote: remote, store: store)
        await start(first)
        _ = try await waitUntil(first.uploader, isDone)
        await first.uploader.stop()
        await remote.remove(path: "\(dir)/B.JPG")
        let second = Uploader(target: target, volumeUUID: "U", store: store,
                              spool: Spool(directory: try Fixtures.tempDir(), shouldPause: { false }),
                              makeRemote: { remote }, backoff: .milliseconds(10))
        await second.start(items: first.items, videos: [])
        _ = try await waitUntil(second, isDone)
        #expect(await remote.files["\(dir)/B.JPG"] != nil)
        #expect(await remote.uploads.count == 3)
        await second.stop()
    }

    @Test func staleInFlightPartRemovedOnNextStart() async throws {   // review #2
        let store = TransferStore(directory: try Fixtures.tempDir())
        try store.save(TransferState(target: target).addingPart("\(dir)/X.JPG.part"), volumeUUID: "U")
        let r = try rig(["A"], remote: FakeRemote(files: ["\(dir)/X.JPG.part": 5]), store: store)
        await start(r)
        _ = try await waitUntil(r.uploader, isDone)
        #expect(await r.remote.files["\(dir)/X.JPG.part"] == nil)
        #expect(store.load(volumeUUID: "U", target: target, items: []).inFlightParts.isEmpty)
        await r.uploader.stop()
    }

    @Test func existingFileBeforeRenameIsNotOverwritten() async throws {   // review #3: rename overwrites on Windows
        let r = try rig(["A"])
        let size = r.items[0].byteSize
        await r.remote.inject(.exists, at: "\(dir)/A.JPG", appearing: size)
        await start(r)
        _ = try await waitUntil(r.uploader, isDone)
        #expect(await r.remote.uploads.isEmpty)
        _ = await r.uploader.committedDelete(ids: ["101_FUJI/A"])
        #expect(await r.remote.files["\(dir)/A.JPG"] == size)      // not ours: never deleted
        await r.uploader.stop()
    }

    @Test func listingRefreshedAfterTargetError() async throws {    // review #3: stale empty listing
        let r = try rig(["A"])
        let size = r.items[0].byteSize
        await r.remote.inject(.missing, at: "\(dir)/A.JPG", appearing: size)   // drive back with the owner's copy
        await start(r)
        _ = try await waitUntil(r.uploader, isDone)
        #expect(await r.remote.uploads.isEmpty)
        await r.uploader.stop()
    }

    @Test func stopClosesStreamsPromptly() async throws {          // review #4
        let r = try rig(["A"], remote: FakeRemote(delay: .seconds(5), isUninterruptible: true),
                      tuner: StreamTuner(min: 1, max: 1, start: 1))      // no idle stream to close the fake
        await start(r)
        try await Task.sleep(for: .milliseconds(300))
        let begin = ContinuousClock.now
        await r.uploader.stop()
        #expect(ContinuousClock.now - begin < .seconds(2))
        #expect(await r.remote.closeCount > 0)
    }

    @Test func tunerProbesThenHolds() {
        var tuner = StreamTuner()
        #expect(tuner.start == 4)
        #expect(tuner.tick(current: 4, rate: 10, onlyRejectsLeft: false) == 5)     // first probe
        #expect(tuner.tick(current: 5, rate: 12, onlyRejectsLeft: false) == 6)     // +20 %: keep probing
        #expect(tuner.tick(current: 6, rate: 12.5, onlyRejectsLeft: false) == 5)   // +4 %: drop it, hold
        #expect(tuner.tick(current: 5, rate: 12, onlyRejectsLeft: false) == 5)     // holding
    }

    @Test func tunerBounds() {
        var high = StreamTuner()
        #expect(high.tick(current: 8, rate: 10, onlyRejectsLeft: false) == 8)
        var low = StreamTuner()
        _ = low.tick(current: 2, rate: 10, onlyRejectsLeft: false)
        #expect(low.tick(current: 3, rate: 5, onlyRejectsLeft: false) == 2)
        var rejectsOnly = StreamTuner()
        #expect(rejectsOnly.tick(current: 4, rate: 10, onlyRejectsLeft: true) == 4)
    }

    @Test func tunerReprobesAfterHolding() {
        var tuner = StreamTuner()
        _ = tuner.tick(current: 4, rate: 10, onlyRejectsLeft: false)               // → 5
        _ = tuner.tick(current: 5, rate: 10, onlyRejectsLeft: false)               // → 4, hold
        let held = (0..<StreamTuner.holdTicks - 1).map { _ in tuner.tick(current: 4, rate: 10, onlyRejectsLeft: false) }
        #expect(held.allSatisfy { $0 == 4 })
        #expect(tuner.tick(current: 4, rate: 10, onlyRejectsLeft: false) == 5)
    }
}
