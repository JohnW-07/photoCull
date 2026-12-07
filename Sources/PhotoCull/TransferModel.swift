import Foundation
import Observation
import PhotoCullCore
import os

private let log = Logger(subsystem: "io.github.johnw-07.photocull", category: "transfer")
private let doneToastDuration = Duration.seconds(4)
let defaultPCHost = "pc"
let defaultPCRoot = #"D:\Photos\DCIM"#

/// Send to PC for the open card: owns the Uploader, mirrors its progress for the stats column, banners,
/// toast and Settings, and keeps the Mac awake while files remain.
@MainActor @Observable
final class TransferModel {
    private(set) var progress: UploadProgress?
    private(set) var toast: String?
    private(set) var testResult: String?
    @ObservationIgnored private var uploader: Uploader?
    @ObservationIgnored private var progressTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var stopping: Task<Void, Never>?   // the previous Uploader's stop; a new one waits for it
    @ObservationIgnored private var hasToasted = false
    @ObservationIgnored private(set) var host = defaultPCHost

    var isActive: Bool { uploader != nil }

    var banners: [String] {
        switch progress?.error {
        case .offline: ["PC offline — sending resumes when it's back"]
        case .diskFull: ["PC disk full — sending stopped"]
        case .auth: ["Can't log in to `\(host)` — check Settings › PC"]
        case .missing: ["PC folder not found — check Settings › PC"]
        case .other, .exists, nil: []
        }
    }

    static func target() -> PCTarget {
        let defaults = UserDefaults.standard
        let host = defaults.string(forKey: "pcHost").flatMap { $0.isEmpty ? nil : $0 } ?? defaultPCHost
        let root = defaults.string(forKey: "pcRoot").flatMap { $0.isEmpty ? nil : $0 } ?? defaultPCRoot
        return PCTarget(host: host, root: root)
    }

    func begin(card: CardVolume, shots: [Shot], shouldPause: @escaping @Sendable () async -> Bool) {
        stop()
        let target = Self.target()
        host = target.host
        let support = URL.applicationSupportDirectory.appendingPathComponent("photoCull", isDirectory: true)
        let spoolDirectory = URL.cachesDirectory.appendingPathComponent("photoCull/spool", isDirectory: true)
            .appendingPathComponent(SessionStore.fileName(card.id), isDirectory: true)
        let uploader = Uploader(target: target, volumeUUID: card.id, store: TransferStore(directory: support),
                                spool: Spool(directory: spoolDirectory, shouldPause: shouldPause),
                                makeRemote: { SFTPStream(host: target.host) })
        self.uploader = uploader
        activity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "Sending photos to the PC")
        progressTask = Task { [weak self] in
            for await progress in uploader.progress { self?.received(progress) }
        }
        let items = shots.map { UploadItem(id: $0.id, files: $0.files, byteSize: $0.byteSize, isVideo: false) }
        let (dcim, previous) = (card.dcim, stopping)
        Task {
            await previous?.value      // same spool folder and state file: never two Uploaders at once
            let videos = await Task.detached(priority: .utility) {
                ((try? CardScanner.scanVideos(dcim: dcim)) ?? [])
                    .map { UploadItem(id: $0.id, files: [$0.url], byteSize: $0.byteSize, isVideo: true) }
            }.value
            await uploader.start(items: items, videos: videos)
        }
    }

    func update(_ state: CullState) {
        guard let uploader else { return }
        let (order, index, rejects) = (state.shots.map(\.id), state.index, state.rejects)
        Task { await uploader.update(cardOrder: order, index: index, rejects: rejects) }
    }

    /// PC side of a confirmed delete; nil when nothing is being sent.
    func committedDelete(_ ids: Set<String>) async -> (deleted: Int, waiting: Int)? {
        guard let uploader else { return nil }
        return await uploader.committedDelete(ids: ids)
    }

    func stop() {
        progressTask?.cancel()
        toastTask?.cancel()
        if let uploader {
            let previous = stopping
            stopping = Task {
                await previous?.value
                await uploader.stop()
            }
        }
        endActivity()
        (uploader, progress, toast, hasToasted) = (nil, nil, nil, false)
    }

    func test(host: String, root: String) {
        testResult = "Testing…"
        Task {
            let stream = SFTPStream(host: host.isEmpty ? defaultPCHost : host)
            let path = TransferPlan.sftpPath(root.isEmpty ? defaultPCRoot : root)
            do {
                let entries = try await stream.list(path)
                testResult = "OK · \(path) · \(entries.count) files at the top level"
            } catch {
                testResult = "Failed: \(error)"
            }
            await stream.close()
        }
    }

    private func received(_ next: UploadProgress) {
        progress = next
        guard next.isDone, next.pendingRemoteDeletes == 0 else {
            if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled,
                                                                                   reason: "Sending photos to the PC") }
            return
        }
        endActivity()
        guard !hasToasted else { return }
        hasToasted = true
        log.info("all \(next.totalKeepers) keepers on PC")
        toast = "All \(next.totalKeepers) keepers on PC ✓ · safe to eject"
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: doneToastDuration)
            self?.toast = nil
        }
    }

    private func endActivity() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
}
