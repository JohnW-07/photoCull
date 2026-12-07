import Foundation
import os

public struct UploadItem: Sendable, Hashable {
    public let id: String          // shot id ("101_FUJI/DSCF1") or video id ("101_FUJI/DSCF2.MOV")
    public let files: [URL]
    public let byteSize: Int64
    public let isVideo: Bool
    public init(id: String, files: [URL], byteSize: Int64, isVideo: Bool) {
        (self.id, self.files, self.byteSize, self.isVideo) = (id, files, byteSize, isVideo)
    }
}

public struct UploadProgress: Sendable, Equatable {
    public let sentKeepers: Int
    public let totalKeepers: Int
    public let bytesLeft: Int64
    public let streams: Int
    public let bytesPerSecond: Double
    public let failedIDs: [String]
    public let pendingRemoteDeletes: Int
    public let error: RemoteError?

    public var isDone: Bool { totalKeepers > 0 && sentKeepers == totalKeepers }
}

/// Sends a card's keepers and videos to the PC while you cull: planned order, spool-fed parallel sftp
/// streams, retries, resumable state, and PC deletes on commit.
public actor Uploader {
    private static let maxAttempts = 3
    private static let maxBackoff = Duration.seconds(60)
    private static let idlePoll = Duration.milliseconds(250)
    private let log = Logger(subsystem: "io.github.johnw-07.photocull", category: "upload")

    private let target: PCTarget
    private let volumeUUID: String
    private let store: TransferStore
    private let spool: Spool
    private let makeRemote: @Sendable () -> any RemoteFiles
    private let backoffBase: Duration
    private let tuneInterval: Duration
    private var tuner: StreamTuner

    private var items: [String: UploadItem] = [:]
    private var videoIDs: [String] = []
    private var cardOrder: [String] = []
    private var index = 0
    private var rejects: Set<String> = []
    private var state: TransferState
    private var inFlight: Set<String> = []
    private var attempts: [String: Int] = [:]
    private var failed: Set<String> = []
    private var deletedIDs: Set<String> = []
    private var madeDirectories: Set<String> = []
    private var listings: [String: [String: Int64]] = [:]
    private var desiredStreams = 0
    private var workers: [Int: Task<Void, Never>] = [:]
    private var tuneTask: Task<Void, Never>?
    private var windowBytes: Int64 = 0
    private var rate: Double = 0
    private var error: RemoteError?
    private var isStopped = false
    private var isVerified = false
    private var unverified: [String: SentItem] = [:]      // restored entries not yet checked against the PC
    private var remotes: [Int: any RemoteFiles] = [:]

    private let continuation: AsyncStream<UploadProgress>.Continuation
    public nonisolated let progress: AsyncStream<UploadProgress>

    public init(target: PCTarget, volumeUUID: String, store: TransferStore, spool: Spool,
                makeRemote: @escaping @Sendable () -> any RemoteFiles, tuner: StreamTuner = StreamTuner(),
                backoff: Duration = .seconds(2), tuneInterval: Duration = .seconds(10)) {
        (self.target, self.volumeUUID, self.store, self.spool, self.makeRemote) = (target, volumeUUID, store, spool, makeRemote)
        (self.tuner, self.backoffBase, self.tuneInterval) = (tuner, backoff, tuneInterval)
        state = TransferState(target: target)
        (progress, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    // MARK: - Control

    /// Clears the spool, restores what's already on the PC, and starts the streams.
    public func start(items shots: [UploadItem], videos: [UploadItem]) async {
        await spool.clear()
        let all = shots + videos
        items = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        videoIDs = videos.map(\.id)
        if cardOrder.isEmpty { cardOrder = shots.map(\.id) }
        let restored = store.load(volumeUUID: volumeUUID, target: target, items: all.map { ($0.id, $0.byteSize) })
        unverified = restored.sent
        state = TransferState(target: target, pendingRemoteDeletes: restored.pendingRemoteDeletes,
                              inFlightParts: restored.inFlightParts)
        desiredStreams = tuner.start
        (0..<desiredStreams).forEach(spawn)
        let interval = tuneInterval
        tuneTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                await self?.retune()
            }
        }
        publish()
    }

    public func update(cardOrder: [String], index: Int, rejects: Set<String>) {
        (self.cardOrder, self.index, self.rejects) = (cardOrder, index, rejects)
        publish()
    }

    /// Removes the committed shots from the PC (only files photoCull uploaded). Returns shots deleted on the PC now
    /// and PC files still owed (retried while the card is open, and on the next open).
    public func committedDelete(ids: Set<String>) async -> (deleted: Int, waiting: Int) {
        deletedIDs.formUnion(ids)
        ids.forEach { items[$0] = nil }
        rejects.subtract(ids)
        for id in ids { if let item = unverified.removeValue(forKey: id) { state = state.marking(item) } }
        let withFiles = ids.filter { state.sent[$0]?.files.contains(where: \.isUploaded) == true }
        let (next, paths) = state.deleting(ids: ids)
        state = next.queueingDeletes(paths)
        save()
        let remote = makeRemote()
        let isFlushed = await flushDeletes(remote)
        await remote.close()
        publish()
        return (isFlushed ? withFiles.count : 0, state.pendingRemoteDeletes.count)
    }

    public func stop() async {
        isStopped = true
        tuneTask?.cancel()
        let running = Array(workers.values)
        running.forEach { $0.cancel() }
        for remote in remotes.values { await remote.close() }    // ends an in-flight put instead of waiting it out
        for worker in running { await worker.value }
        await spool.clear()
        continuation.finish()
    }

    public func snapshot() -> UploadProgress {
        let keepers = items.values.filter { !rejects.contains($0.id) }
        let unsent = keepers.filter { state.sent[$0.id] == nil }
        return UploadProgress(sentKeepers: keepers.count - unsent.count, totalKeepers: keepers.count,
                              bytesLeft: unsent.reduce(0) { $0 + $1.byteSize }, streams: workers.count,
                              bytesPerSecond: rate, failedIDs: failed.sorted(),
                              pendingRemoteDeletes: state.pendingRemoteDeletes.count, error: error)
    }

    // MARK: - Workers

    private func spawn(_ slot: Int) {
        guard workers[slot] == nil else { return }
        workers[slot] = Task { [weak self] in await self?.runWorker(slot) }
    }

    private func runWorker(_ slot: Int) async {
        let remote = makeRemote()
        remotes[slot] = remote
        var backoff = backoffBase
        while !isStopped, !Task.isCancelled, slot < desiredStreams {
            if !isVerified {                              // stream 0 checks the PC; the others wait for it
                if slot == 0, !(await verify(remote)) { backoff = await wait(backoff) }
                else if slot != 0 { try? await Task.sleep(for: Self.idlePoll) }
                continue
            }
            if slot == 0, !state.pendingRemoteDeletes.isEmpty, !(await flushDeletes(remote)) {
                backoff = await wait(backoff)
                continue
            }
            guard let id = nextID() else {
                try? await Task.sleep(for: Self.idlePoll)
                continue
            }
            inFlight.insert(id)
            defer { inFlight.remove(id) }
            do {
                try await send(id, remote)
                (error, backoff) = (nil, backoffBase)
            } catch is CancellationError {
                break
            } catch RemoteError.exists {
                (madeDirectories, listings) = ([], [:])  // a name appeared on the PC: re-list and re-plan, no attempt spent
            } catch let remoteError as RemoteError where !Self.isItemError(remoteError) {
                (madeDirectories, listings) = ([], [:])  // the PC side changed under us: never trust old listings
                error = remoteError                       // offline, auth, disk full, root missing: whole target
                log.error("upload \(id, privacy: .public): \(String(describing: remoteError), privacy: .public)")
                publish()
                backoff = await wait(backoff)
            } catch {
                attempts[id, default: 0] += 1
                log.error("upload \(id, privacy: .public) attempt \(self.attempts[id] ?? 0): \(error, privacy: .public)")
                if attempts[id, default: 0] >= Self.maxAttempts { failed.insert(id) }
            }
            publish()
        }
        workers[slot] = nil
        remotes[slot] = nil
        await remote.close()
    }

    private static func isItemError(_ error: RemoteError) -> Bool {
        if case .other = error { return true }
        return false
    }

    private func wait(_ backoff: Duration) async -> Duration {
        try? await Task.sleep(for: backoff)
        return min(backoff * 2, Self.maxBackoff)
    }

    private func nextID() -> String? {
        let done = Set(state.sent.keys).union(inFlight).union(failed)
        return TransferPlan.order(cardOrder: cardOrder, index: index, rejects: rejects, done: done, videos: videoIDs)
            .first { items[$0] != nil }
    }

    /// Spool → date → folder → names → upload → record. Spooled copies are always released.
    private func send(_ id: String, _ remote: any RemoteFiles) async throws {
        guard let item = items[id] else { return }
        var spooled: [URL] = []
        do {
            for file in item.files { spooled.append(try await spool.copy(file)) }
            let sentFiles = try await upload(item, spooled: spooled, remote)
            for url in spooled { await spool.release(url) }
            guard !deletedIDs.contains(id) else {     // committed while in flight: take it back off the PC
                state = state.queueingDeletes(sentFiles.filter(\.isUploaded).map(\.remotePath))
                return save()
            }
            state = state.marking(SentItem(id: id, byteSize: item.byteSize, files: sentFiles))
            save()
        } catch {
            for url in spooled { await spool.release(url) }
            throw error
        }
    }

    private func upload(_ item: UploadItem, spooled: [URL], _ remote: any RemoteFiles) async throws -> [SentFile] {
        let date = await captureDate(item, spooled: spooled)
        let directory = TransferPlan.directory(root: TransferPlan.sftpPath(target.root), itemID: item.id, date: date)
        if !madeDirectories.contains(directory) {
            try await remote.makeDirectories(directory)
            madeDirectories.insert(directory)
        }
        if listings[directory] == nil {
            let listed = try await remote.list(directory)
            listings[directory] = listed.merging(listings[directory] ?? [:]) { _, mine in mine }
        }
        let sizes = item.files.map { Int64((try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        let names = TransferPlan.names(for: Array(zip(item.files.map(\.lastPathComponent), sizes)),
                                       existing: listings[directory] ?? [:])
        var sent: [SentFile] = []
        for (i, name) in names.enumerated() {
            let path = directory + "/" + name.name
            if !name.isAlreadyThere {
                state = state.addingPart(path + ".part")
                save()
                _ = try await remote.upload(spooled[i], to: path)
                state = state.removingPart(path + ".part")
                windowBytes += sizes[i]
                log.info("sent \(item.id, privacy: .public) → \(path, privacy: .public)")
            }
            listings[directory, default: [:]][name.name] = sizes[i]
            sent.append(SentFile(remotePath: path, isUploaded: !name.isAlreadyThere))
        }
        return sent
    }

    /// Photos: EXIF date read from the spooled copy (internal disk, no card read). Videos: card mtime (`VideoDate`). Else mtime.
    private func captureDate(_ item: UploadItem, spooled: [URL]) async -> Date {
        if item.isVideo, let file = item.files.first { return await VideoDate.load(file) }
        if let date = spooled.lazy.compactMap({ MetadataLoader.load($0).captureDate }).first { return date }
        let attributes = item.files.first.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path) }
        return attributes?[.modificationDate] as? Date ?? Date()
    }

    // MARK: - Deletes, tuning, state

    /// Once per start: removes `.part` files left by an interrupted run, then keeps a restored entry only if every one of
    /// its files is on the PC with sizes adding up to its byteSize; anything else is sent again.
    private func verify(_ remote: any RemoteFiles) async -> Bool {
        do {
            let parts = state.inFlightParts
            if !parts.isEmpty {
                try await remote.remove(parts)
                state = state.clearingParts(parts)
            }
            let directories = Set(unverified.values.flatMap { $0.files.map { ($0.remotePath as NSString).deletingLastPathComponent } })
            for directory in directories { listings[directory] = try await remote.list(directory) }
            for item in unverified.values {
                let sizes = item.files.compactMap { file in
                    listings[(file.remotePath as NSString).deletingLastPathComponent]?[(file.remotePath as NSString).lastPathComponent]
                }
                if sizes.count == item.files.count, sizes.reduce(0, +) == item.byteSize { state = state.marking(item) }
            }
            log.info("verified \(self.state.sent.count) of \(self.unverified.count) restored items on the PC")
            (unverified, isVerified, error) = ([:], true, nil)
            save()
            publish()
            return true
        } catch {
            self.error = (error as? RemoteError) ?? .other(error.localizedDescription)
            publish()
            return false
        }
    }

    private func flushDeletes(_ remote: any RemoteFiles) async -> Bool {
        let paths = state.pendingRemoteDeletes
        guard !paths.isEmpty else { return true }
        do {
            try await remote.remove(paths.flatMap { [$0, $0 + ".part"] })
            state = state.clearingDeletes(paths)
            paths.forEach(forgetListing)
            save()
            return true
        } catch {
            log.error("PC delete of \(paths.count) files failed: \(error, privacy: .public)")
            return false
        }
    }

    private func forgetListing(_ path: String) {
        let directory = (path as NSString).deletingLastPathComponent
        listings[directory]?[(path as NSString).lastPathComponent] = nil
    }

    private func retune() {
        guard !isStopped else { return }
        let seconds = Double(tuneInterval.components.seconds) + Double(tuneInterval.components.attoseconds) / 1e18
        rate = Double(windowBytes) / max(seconds, 0.001)
        windowBytes = 0
        let pending = TransferPlan.order(cardOrder: cardOrder, index: index, rejects: rejects,
                                         done: Set(state.sent.keys).union(failed), videos: videoIDs)
            .filter { items[$0] != nil }
        guard !pending.isEmpty else { return publish() }
        let next = tuner.tick(current: desiredStreams, rate: rate,
                              onlyRejectsLeft: pending.allSatisfy(rejects.contains))
        desiredStreams = next
        (0..<next).forEach(spawn)
        publish()
    }

    private func save() {
        do { try store.save(state, volumeUUID: volumeUUID) } catch {
            log.error("transfer state save failed: \(error, privacy: .public)")
        }
    }

    private func publish() { continuation.yield(snapshot()) }
}
