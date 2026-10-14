import CoreGraphics
import Observation
import PhotoCullCore

private let pageSize = 4                              // tiles on screen
private let toastDuration = Duration.milliseconds(1500)

/// Compare state: the burst it opened with (kept while bursts regrow), the page of ≤ 4 tiles around the selection,
/// and the page's tile images. Images come from the preview cache only — display image, else cached thumbnail.
@MainActor @Observable
final class CompareModel {
    private(set) var burst: Burst?
    private(set) var page: [Shot.ID] = []
    private(set) var images: [Shot.ID: CGImage] = [:]
    private(set) var unavailable: Set<Shot.ID> = []
    private(set) var toast: String?

    @ObservationIgnored private var shots: [Shot.ID: Shot] = [:]
    @ObservationIgnored private var cache: PreviewCache?
    @ObservationIgnored private var pageStart: Int?
    @ObservationIgnored private var fullIDs: Set<Shot.ID> = []
    @ObservationIgnored private var requested: Set<Shot.ID> = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    var isActive: Bool { burst != nil }

    func filename(for id: Shot.ID) -> String { shots[id]?.primary.lastPathComponent ?? "" }

    func open(_ burst: Burst, shots: [Shot], selection: Shot.ID?, cache: PreviewCache) {
        close()
        (self.burst, self.cache) = (burst, cache)
        self.shots = Dictionary(shots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        follow(selection)
    }

    func close() {
        generation += 1
        (burst, cache, pageStart, page) = (nil, nil, nil, [])
        (shots, images, unavailable, fullIDs, requested) = ([:], [:], [], [], [])
        toastTask?.cancel()
        toast = nil
    }

    /// Slides the page so it contains the selection, keeps only the page's images and requests missing ones.
    func follow(_ id: Shot.ID?) {
        guard let ids = burst?.shotIDs, let id, let i = ids.firstIndex(of: id) else { return }
        let start = Self.pageStart(previous: pageStart, selection: i, count: ids.count)
        let newPage = Array(ids[start..<min(start + pageSize, ids.count)])
        pageStart = start
        guard newPage != page else { return }
        page = newPage
        let kept = Set(newPage)
        images = images.filter { kept.contains($0.key) }
        (unavailable, fullIDs, requested) = (unavailable.intersection(kept), fullIDs.intersection(kept),
                                             requested.intersection(kept))
        newPage.filter { !requested.contains($0) }.compactMap { shots[$0] }.forEach(load)
    }

    /// The cache finished a display image: replace that tile's thumbnail.
    func cacheDidUpdate(_ id: Shot.ID) {
        guard page.contains(id), let cache else { return }
        let token = generation
        Task { [weak self] in
            guard let full = await cache.image(for: id) else { return }
            self?.set(full, for: id, isFull: true, token: token)
        }
    }

    func showToast(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: toastDuration)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    /// First page index: keeps the previous page while it contains the selection, else slides the minimum;
    /// initially the selection is second on the page. Clamped to the burst.
    static func pageStart(previous: Int?, selection: Int, count: Int) -> Int {
        let start = min(max(previous ?? selection - 1, selection - pageSize + 1), selection)
        return min(max(start, 0), max(count - pageSize, 0))
    }

    private func load(_ shot: Shot) {
        guard let cache else { return }
        requested.insert(shot.id)
        let token = generation
        Task { [weak self] in
            let full = await cache.image(for: shot.id)
            let image = if let full { full } else { await cache.thumbnail(for: shot) }
            self?.set(image, for: shot.id, isFull: full != nil, token: token)
        }
    }

    /// Drops stale results and never replaces a display image with a thumbnail.
    private func set(_ image: CGImage?, for id: Shot.ID, isFull: Bool, token: Int) {
        guard token == generation, page.contains(id), isFull || !fullIDs.contains(id) else { return }
        guard let image else {
            if images[id] == nil { unavailable.insert(id) }
            return
        }
        images[id] = image
        unavailable.remove(id)
        if isFull { fullIDs.insert(id) }
    }
}
