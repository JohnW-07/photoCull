import CoreGraphics
import os
import PhotoCullCore

private let log = Logger(subsystem: "io.github.johnw-07.photocull", category: "app")

/// Display path, moved out of AppModel.swift to keep that file under 300 lines.
extension AppModel {
    /// Settled: focus the cache and show the display image if ready. Otherwise falls back to the thumbnail.
    /// An arrow press that moved records a full-res hit or a miss.
    /// Key held: show a cached display image and slide the window with it; an uncached shot shows its thumbnail
    /// without moving the window, so holding through uncached shots does not start and cancel a read per photo.
    func show() {
        guard !review.isActive else { return }            // closing review shows the current shot
        guard !compare.isActive else { return compare.follow(state.current?.id) }
        zoom.follow(state.current, isSettled: !isRepeating)
        if !isRepeating { info.follow(state.current) }
        guard let cache, let shot = state.current else { return }
        let (index, direction, shots, isRepeating, isLanding) = (state.index, direction, state.shots, isRepeating, isLanding)
        Task {
            if isRepeating {
                let full = await cache.image(for: shot.id)
                if isLanding { recordLanding(isFull: full != nil, cache: cache) }
                guard let full else { return requestThumbnail() }
                display(full, for: shot.id, isFull: true)
                return await cache.focus(on: index, direction: direction, in: shots)
            }
            await cache.focus(on: index, direction: direction, in: shots)
            let isShown = await showCached(shot, from: cache)
            if isLanding { recordLanding(isFull: isShown, cache: cache) }
            if !isShown { requestThumbnail() }
        }
    }

    /// The first miss of a run grows the window by one burst second, once the window has been filled after
    /// the card opened (earlier misses are the cold start, not outrunning the card).
    private func recordLanding(isFull: Bool, cache: PreviewCache) {
        guard meter.landed(isFull: isFull) else { return }
        Task {
            guard await cache.wasFilled(), let window = meter.grow() else { return }
            log.info("cache window grew to \(window.capacity) photos")
            await cache.resize(ahead: window.ahead, behind: window.behind)
        }
    }

    /// Settings › Reset: back to the burst window.
    func resetCacheWindow() {
        meter.resetWindow()
        guard let cache else { return }
        let window = meter.window
        Task { await cache.resize(ahead: window.ahead, behind: window.behind) }
    }

    /// At most one thumbnail read in flight; when it returns, the then-current shot is requested if it changed.
    private func requestThumbnail() {
        guard !isThumbnailPending, let cache, let shot = state.current else { return }
        isThumbnailPending = true
        let token = generation
        Task {
            let thumbnail = await cache.thumbnail(for: shot)
            guard token == generation else { return }
            isThumbnailPending = false
            display(thumbnail, for: shot.id, isFull: false)
            if state.current?.id != shot.id { requestThumbnail() }
        }
    }

    func cacheDidUpdate(_ id: Shot.ID) {
        compare.cacheDidUpdate(id)
        guard let cache, let shot = state.current, shot.id == id else { return }
        Task { _ = await showCached(shot, from: cache) }
    }

    /// Shows the display image or the failure; false when neither is available yet.
    private func showCached(_ shot: Shot, from cache: PreviewCache) async -> Bool {
        if let full = await cache.image(for: shot.id) {
            display(full, for: shot.id, isFull: true)
            return true
        }
        guard let reason = await cache.failure(for: shot.id) else { return false }
        log.error("cannot load \(shot.primary.path, privacy: .public): \(reason, privacy: .public)")
        display(nil, for: shot.id, isFull: true, failure: "\(shot.primary.lastPathComponent)\n\(reason)")
        return true
    }

    private func display(_ newImage: CGImage?, for id: Shot.ID, isFull: Bool, failure: String? = nil) {
        guard id == state.current?.id else { return }
        let keepsFull = !isFull && imageID == id && isFullImage
        let isUnchanged = newImage != nil && newImage === image
        if !keepsFull { (image, imageID, isFullImage, failureText) = (newImage, id, isFull, failure) }
        if isFull { finishLoading() }
        // The viewer reports only changed, non-nil images; end the flip here when it will not.
        if failure != nil || newImage == nil || keepsFull || isUnchanged { flips.end(id) }
    }

    /// True while the viewer's current shot has neither a display image nor a failure: the background metadata pass
    /// waits so its header reads do not contend with that display read. Never true in review or compare.
    func isDisplayPending() async -> Bool {
        guard let cache, let id = state.current?.id, !review.isActive, !compare.isActive else { return false }
        if await cache.image(for: id) != nil { return false }
        return await cache.failure(for: id) == nil
    }

    /// Called by the viewer right after it sets `layer.contents` for `id`.
    func didDisplay(_ id: Shot.ID) { flips.end(id) }
}
