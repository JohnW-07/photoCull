import AppKit
import Observation
import os
import PhotoCullCore

private let log = Logger(subsystem: "io.github.johnw-07.photocull", category: "zoom")

/// 100 % zoom state: the full-resolution image of the current shot only, never cached.
/// The read runs off the main actor and is cancelled on zoom-out and navigation (chunked read).
@MainActor @Observable
final class ZoomModel {
    private(set) var isActive = false
    private(set) var image: CGImage?
    private(set) var failureText: String?
    /// Mouse location in screen coordinates when zoom opened; the view centers the image on it.
    private(set) var cursor: CGPoint?

    @ObservationIgnored private let loader: any ImageLoading = ImageLoader()
    @ObservationIgnored private var shotID: Shot.ID?
    @ObservationIgnored private var task: Task<Void, Never>?

    func toggle(_ shot: Shot?) {
        if isActive { return close() }
        guard let shot else { return }
        (isActive, cursor) = (true, NSEvent.mouseLocation)
        load(shot)
    }

    /// Cancels the read and releases the full image.
    func close() {
        release()
        (isActive, cursor) = (false, nil)
    }

    /// While zoomed, a new current shot releases the old full image; the new one loads once settled
    /// (not on every key-repeat step).
    func follow(_ shot: Shot?, isSettled: Bool) {
        guard isActive, shot?.id != shotID else { return }
        guard let shot else { return close() }
        guard isSettled else { return release() }
        load(shot)
    }

    private func release() {
        task?.cancel()
        (task, shotID, image, failureText) = (nil, nil, nil, nil)
    }

    private func load(_ shot: Shot) {
        task?.cancel()
        (shotID, image, failureText) = (shot.id, nil, nil)
        let loader = loader
        task = Task { [weak self] in
            let result = await Self.readFull(shot.primary, with: loader)
            guard let self, !Task.isCancelled, self.shotID == shot.id else { return }
            switch result {
            case .success(let full): self.image = full
            case .failure(is CancellationError): return
            case .failure(let error):
                log.error("cannot zoom \(shot.primary.path, privacy: .public): \(error, privacy: .public)")
                self.failureText = "\(shot.primary.lastPathComponent)\n\(error)"
            }
        }
    }

    /// Decodes on a detached task; cancelling the caller cancels the chunked read.
    private nonisolated static func readFull(_ url: URL, with loader: any ImageLoading) async -> Result<CGImage, any Error> {
        let work = Task.detached(priority: .userInitiated) { Result { try loader.full(url) } }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }
}
