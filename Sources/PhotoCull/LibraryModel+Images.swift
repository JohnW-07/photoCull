import AppKit
import PhotoCullCore

private let tileWorkers = 6            // a few at once keep the grid filling while scrolling; PC tiles take ~0.1 s each
private let previewsAhead = 6          // large view: screen-size images kept in the direction of travel…
private let previewsBehind = 3         // …and behind; ~24 MB each at 3024 px, so ~240 MB for the window
private let previewWorkers = 5         // fetches at once, the open photo's included: 5 measured 4.9–6.3/s, ~the PC's uplink

/// Grid tiles and the large view: raw image + its stats, then the look applied off the main actor.
extension LibraryModel {
    // MARK: - Tiles

    /// A tile appeared: queue its image unless it is shown or queued.
    func request(_ shot: Shot) {
        visible.insert(shot.id)
        guard tiles[shot.id] == nil, !unavailable.contains(shot.id), !queue.contains(where: { $0.id == shot.id })
        else { return }
        queue.append(shot)
        pump()
    }

    /// A tile disappeared: memory follows the visible tiles.
    func release(_ id: Shot.ID) {
        visible.remove(id)
        queue.removeAll { $0.id == id }
        (tiles[id], raw[id]) = (nil, nil)
        tileFrames[id] = nil
    }

    private func pump() {
        guard let files else { return }
        while inFlight < tileWorkers, !queue.isEmpty {
            let (shot, token) = (queue.removeFirst(), generation)
            let look = look(for: shot.id)?.recipe
            inFlight += 1
            Task {
                let loaded = await Task.detached(priority: .userInitiated) { await Self.loadTile(shot, files: files, look: look) }.value
                guard token == generation else { return }
                inFlight -= 1
                if visible.contains(shot.id) {
                    if let loaded {
                        (raw[shot.id], tiles[shot.id]) = ((loaded.raw, loaded.colors), loaded.shown)
                        if self.look(for: shot.id)?.recipe != look { refreshLooks([shot.id]) }   // assigned while loading
                    } else {
                        unavailable.insert(shot.id)
                    }
                }
                pump()
            }
        }
    }

    nonisolated private static func loadTile(_ shot: Shot, files: any LibraryFiles, look: LookRecipe?) async
        -> (raw: CGImage, colors: PhotoColors, shown: CGImage)? {
        guard let image = try? await files.tile(shot) else { return nil }
        let colors = PhotoColors.measure(image)
        return (image, colors, looked(image, colors: colors, look: look, size: Looks.previewLutSize))
    }

    nonisolated static func looked(_ image: CGImage, colors: PhotoColors, look: LookRecipe?, size: Int) -> CGImage {
        guard let look else { return image }
        return Looks.pipeline(photo: colors, recipe: look, space: ColorLab.workingSpace(of: image), size: size).render(image)
    }

    /// After an assignment or relearn: re-apply looks to the loaded tiles and the open photo.
    func refreshLooks(_ ids: [Shot.ID]) {
        let token = generation
        for id in ids {
            guard let (image, colors) = raw[id] else { continue }
            let look = look(for: id)?.recipe
            Task {
                let shown = await Task.detached(priority: .userInitiated) {
                    Self.looked(image, colors: colors, look: look, size: Looks.previewLutSize)
                }.value
                guard token == generation, raw[id] != nil, self.look(for: id)?.recipe == look else { return }   // newer assign won
                tiles[id] = shown
            }
        }
        if let openedID, ids.contains(openedID) { loadPhoto() }
    }

    // MARK: - Large view

    func openPhoto(_ id: Shot.ID) {
        guard shot(id) != nil else { return }
        (openedID, selection, isShowingOriginal) = (id, [id], false)
        (photo, original, photoFailure) = (tiles[id], raw[id]?.image, nil)   // the tile until the display decode lands
        loadPhoto()
    }

    /// Space on the grid: the first selected photo, or the first photo.
    func openSelected() {
        guard let id = shots.map(\.id).first(where: selection.contains) ?? shots.first?.id else { return }
        openPhoto(id)
    }

    func move(_ direction: Direction) {
        guard let openedID, let index = position[openedID] else { return }
        let next = direction == .forward ? index + 1 : index - 1
        guard shots.indices.contains(next) else { return NSSound.beep() }
        previewDirection = direction
        openPhoto(shots[next].id)
    }

    func closePhoto() {
        (openedID, photo, original, photoFailure, isShowingOriginal) = (nil, nil, nil, nil, false)
        (previews, previewTasks, previewDirection) = ([:], [:], .forward)
    }

    func showOriginal(_ isShowing: Bool) {
        guard openedID != nil else { return }
        isShowingOriginal = isShowing
    }

    func loadPhoto() {
        guard let openedID, let shot = shot(openedID) else { return }
        let (look, colors) = (look(for: openedID)?.recipe, raw[openedID]?.colors)
        let fetch = previewTask(shot, priority: .userInitiated)
        pumpPreviews()
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<(CGImage, CGImage), Error> in
                await fetch.value.map { image in
                    (image, Self.looked(image, colors: colors ?? PhotoColors.measure(image), look: look, size: LookTransfer.lutSize))
                }
            }.value
            guard self.openedID == openedID, self.look(for: openedID)?.recipe == look else { return }
            switch result {
            case .success(let (image, shown)): (original, photo, photoFailure) = (image, shown, nil)
            case .failure(let error):
                photoFailure = "\(shot.primary.lastPathComponent)\n\((error as? LibraryAgentError)?.description ?? error.localizedDescription)"
            }
        }
    }

    /// The window around the open photo, nearest first, leaning the way you're clicking (`CacheWindow.priority`).
    private var previewWindow: [Shot] {
        guard let openedID, let index = position[openedID] else { return [] }
        return CacheWindow.priority(index: index, direction: previewDirection, count: shots.count,
                                    ahead: previewsAhead, behind: previewsBehind).map { shots[$0] }
    }

    /// Fetches the window's missing images, `previewWorkers` at a time, and drops images that left it.
    func pumpPreviews() {
        let window = previewWindow
        let keep = Set(window.map(\.id))
        previews = previews.filter { keep.contains($0.key) }
        for shot in window where previewTasks.count < previewWorkers
            && previews[shot.id] == nil && previewTasks[shot.id] == nil {
            _ = previewTask(shot, priority: .utility)
        }
    }

    /// A photo's screen-size image: kept, already in flight (a prefetch you just landed on), or fetched now.
    private func previewTask(_ shot: Shot, priority: TaskPriority) -> Task<Result<CGImage, Error>, Never> {
        if let image = previews[shot.id] { return Task { .success(image) } }
        if let task = previewTasks[shot.id] { return task }
        guard let files else { return Task { .failure(CancellationError()) } }
        let (maxPixel, token) = (AppModel.screenMaxPixel(), generation)
        let task = Task.detached(priority: priority) { () -> Result<CGImage, Error> in
            do { return .success(try await files.display(shot, maxPixel: maxPixel)) } catch { return .failure(error) }
        }
        previewTasks[shot.id] = task
        Task {
            let result = await task.value
            guard token == generation, previewTasks[shot.id] != nil else { return }   // rescanned or closed meanwhile
            previewTasks[shot.id] = nil
            if case .success(let image) = result, previewWindow.contains(where: { $0.id == shot.id }) {
                previews[shot.id] = image
            }
            pumpPreviews()
        }
        return task
    }
}
