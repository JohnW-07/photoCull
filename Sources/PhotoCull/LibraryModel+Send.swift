import AppKit
import os
import Photos
import PhotoCullCore

private let log = Logger(subsystem: "io.github.johnw-07.photocull", category: "library")
private let photosUsageKey = "NSPhotoLibraryAddUsageDescription"

/// Where Send puts the selection.
enum SendDestination: Equatable {
    case photos
    case device(String)     // a Taildrop target's name

    var label: String {
        switch self {
        case .photos: "Photos"
        case .device(let name): name
        }
    }
}

/// Send sheet steps: prepare (fetch + look) → hand off → result. One sheet switches between them, like render.
enum SendStep: Equatable {
    case idle
    case preparing(done: Int, total: Int, to: SendDestination)
    case sending(count: Int, to: SendDestination)
    case result(sent: Int, to: SendDestination, failures: [RenderFailure], error: String?)

    var isBusy: Bool { self != .idle }
}

private struct SendError: LocalizedError {
    let errorDescription: String?
}

extension LibraryModel {
    func refreshDevices() { Task { await loadDevices() } }

    /// Taildrop targets now; on failure the menu shows why instead of an empty list.
    func loadDevices() async {
        do {
            (devices, devicesError) = (try await Taildrop.targets(), nil)
        } catch {
            log.error("taildrop targets: \(String(describing: error), privacy: .public)")
            (devices, devicesError) = ([], (error as? TaildropError)?.description ?? error.localizedDescription)
        }
    }

    /// The selection, as it looks here, into a temp folder, then to Photos or a Tailscale device; the folder goes after.
    func send(to destination: SendDestination) {
        guard let files, !send.isBusy, !selection.isEmpty else { return NSSound.beep() }
        if destination == .photos, Bundle.main.object(forInfoDictionaryKey: photosUsageKey) == nil {
            send = .result(sent: 0, to: destination, failures: [], error: "Open the bundled photoCull.app to add to Photos")
            return
        }
        let jobs = shots.filter { selection.contains($0.id) }.map {
            SendJob(shot: $0, look: look(for: $0.id)?.recipe, photo: raw[$0.id]?.colors)
        }
        let folder = URL.cachesDirectory.appending(path: "photoCull/send/\(UUID().uuidString)", directoryHint: .isDirectory)
        send = .preparing(done: 0, total: jobs.count, to: destination)
        sendTask = Task {
            defer { try? FileManager.default.removeItem(at: folder) }
            let report: SendReport
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let stager = SendStager.start(jobs, files: files, into: folder) { done in
                    Task { @MainActor in self.sendProgressed(done) }
                }
                report = await withTaskCancellationHandler { await stager.value } onCancel: { stager.cancel() }
                guard !Task.isCancelled else { return }
                if !report.staged.isEmpty {
                    send = .sending(count: report.staged.count, to: destination)
                    try await deliver(report.staged, to: destination)
                }
            } catch {
                guard !Task.isCancelled else { return }
                log.error("send to \(destination.label, privacy: .public): \(String(describing: error), privacy: .public)")
                let message = (error as? TaildropError)?.description ?? error.localizedDescription
                send = .result(sent: 0, to: destination, failures: [], error: message)
                return
            }
            guard !Task.isCancelled else { return }
            for failure in report.failures { log.error("send \(failure.shotID, privacy: .public): \(failure.reason, privacy: .public)") }
            send = .result(sent: report.staged.count, to: destination, failures: report.failures, error: nil)
        }
    }

    func cancelSend() {
        sendTask?.cancel()
        send = .idle
    }

    func dismissSendResult() { send = .idle }

    private func sendProgressed(_ done: Int) {
        guard case .preparing(let current, let total, let destination) = send, done > current else { return }
        send = .preparing(done: done, total: total, to: destination)
    }

    private func deliver(_ urls: [URL], to destination: SendDestination) async throws {
        switch destination {
        case .device(let name): try await Taildrop.send(urls, to: name)
        case .photos: try await Self.addToPhotos(urls)
        }
    }

    /// Add-only access: no album, no duplicate check (both need full read access to the Photos library).
    /// Nonisolated: Photos runs the change block on its own queue, and a main-actor closure traps there.
    nonisolated private static func addToPhotos(_ urls: [URL]) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw SendError(errorDescription: "photoCull may not add to Photos. Allow it in System Settings › Privacy & Security › Photos")
        }
        try await PHPhotoLibrary.shared().performChanges {
            for url in urls { PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil) }
        }
    }
}
