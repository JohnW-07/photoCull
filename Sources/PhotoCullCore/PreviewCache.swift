import CoreGraphics
import Foundation

/// Sliding window of `1 + ahead + behind` decoded display images.
public actor PreviewCache {
    /// Thumbnail cache cap in decoded bytes.
    static let thumbnailBudgetBytes = 128 * 1024 * 1024

    private struct Job {
        let id: Shot.ID
        let task: Task<Void, Never>
        var isCancelled = false
    }

    private enum Outcome: Sendable {
        case image(CGImage)
        case failed(String)
        case cancelled
    }

    public nonisolated let events: AsyncStream<Shot.ID>
    private let continuation: AsyncStream<Shot.ID>.Continuation
    private let loader: any ImageLoading
    private var ahead: Int
    private var behind: Int
    private let workers: Int
    private let maxPixel: Int

    private var shots: [Shot] = []
    private var indexByID: [Shot.ID: Int] = [:]
    private var current = 0
    private var direction = Direction.forward
    private var window: [Int] = []                 // shot indices, priority order
    private var rank: [Shot.ID: Int] = [:]         // id → position in `window`
    private var images: [Shot.ID: CGImage] = [:]
    private var failures: [Shot.ID: String] = [:]
    private var jobs: [Int: Job] = [:]             // by token; a cancelled job holds its slot until it ends
    private var nextToken = 0
    private var thumbnails: [Shot.ID: CGImage] = [:]
    private var thumbnailOrder: [Shot.ID] = []     // insertion order, oldest first
    private var thumbnailBytes = 0
    private var hasFilled = false

    public init(loader: any ImageLoading, ahead: Int, behind: Int, workers: Int, maxPixel: Int) {
        self.loader = loader
        (self.ahead, self.behind) = (max(ahead, 0), max(behind, 0))
        self.workers = max(1, workers)
        self.maxPixel = maxPixel
        (events, continuation) = AsyncStream.makeStream(of: Shot.ID.self)
    }

    deinit { continuation.finish() }

    /// Recompute window around `index`; drop queued jobs outside it; cancel an in-flight job that
    /// is outside the window or is blocking an uncached current shot; start jobs by priority.
    /// A cancelled job is not a failure and may be retried later.
    public func focus(on index: Int, direction: Direction, in shots: [Shot]) {
        if shots != self.shots {
            self.shots = shots
            indexByID = Dictionary(shots.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
        current = min(max(index, 0), max(shots.count - 1, 0))
        self.direction = direction
        refreshWindow()
        cancelStaleJobs()
        startJobs()
    }

    /// A new window size, applied around the current shot.
    public func resize(ahead: Int, behind: Int) {
        (self.ahead, self.behind) = (max(ahead, 0), max(behind, 0))
        refreshWindow()
        evictOverCapacity()
        cancelStaleJobs()
        startJobs()
    }

    public func image(for id: Shot.ID) -> CGImage? { images[id] }

    public func failure(for id: Shot.ID) -> String? { failures[id] }

    public func cachedBytes() -> Int { images.values.reduce(0) { $0 + Self.bytes($1) } }

    public func cachedCount() -> Int { images.count }

    /// Every shot in the window has a display image or a failure.
    public func isWindowFilled() -> Bool {
        window.allSatisfy { images[shots[$0].id] != nil || failures[shots[$0].id] != nil }
    }

    /// The window has been filled at least once (misses before that are a cold start, not outrunning).
    public func wasFilled() -> Bool { hasFilled }

    /// Embedded thumbnail, cached (max 128 MB of decoded bytes). nil on failure.
    public func thumbnail(for shot: Shot) async -> CGImage? {
        if let cached = thumbnails[shot.id] { return cached }
        let (loader, url) = (self.loader, shot.primary)
        let loaded = await Task.detached(priority: .userInitiated) { try? loader.thumbnail(url) }.value
        guard let loaded else { return nil }
        if let cached = thumbnails[shot.id] { return cached }   // a concurrent call stored it first
        storeThumbnail(loaded, for: shot.id)
        return loaded
    }

    // MARK: - Window and jobs

    private var currentID: Shot.ID? { window.first.map { shots[$0].id } }

    private func refreshWindow() {
        window = CacheWindow.priority(index: current, direction: direction, count: shots.count, ahead: ahead, behind: behind)
        rank = Dictionary(window.enumerated().map { (shots[$1].id, $0) }, uniquingKeysWith: min)
    }

    private func hasActiveJob(_ id: Shot.ID) -> Bool {
        jobs.values.contains { $0.id == id && !$0.isCancelled }
    }

    private func needsLoad(_ id: Shot.ID) -> Bool {
        images[id] == nil && failures[id] == nil && !hasActiveJob(id)
    }

    /// Cancel jobs outside the window, and every non-current job while the current shot waits.
    private func cancelStaleJobs() {
        let currentID = self.currentID
        let isCurrentBlocked = currentID.map(needsLoad) ?? false
        for (token, job) in jobs where !job.isCancelled {
            guard rank[job.id] == nil || (isCurrentBlocked && job.id != currentID) else { continue }
            job.task.cancel()
            jobs[token]?.isCancelled = true
        }
    }

    private func startJobs() {
        for index in window {
            guard jobs.count < workers else { return }
            let id = shots[index].id
            guard needsLoad(id) else { continue }
            start(shots[index])
        }
    }

    private func start(_ shot: Shot) {
        let token = nextToken
        nextToken += 1
        let (loader, maxPixel, url, id) = (self.loader, self.maxPixel, shot.primary, shot.id)
        let task = Task.detached(priority: .userInitiated) {
            let outcome: Outcome
            do { outcome = .image(try loader.display(url, maxPixel: maxPixel)) }
            catch is CancellationError { outcome = .cancelled }
            catch { outcome = .failed(String(describing: error)) }
            await self.finish(token: token, id: id, outcome: outcome)
        }
        jobs[token] = Job(id: id, task: task)
    }

    private func finish(token: Int, id: Shot.ID, outcome: Outcome) {
        jobs[token] = nil
        switch outcome {
        case .image(let image):
            if rank[id] != nil, images[id] == nil {   // outside the window → discard
                images[id] = image
                evictOverCapacity()
                if images[id] != nil { continuation.yield(id) }
            }
        case .failed(let reason):
            failures[id] = reason                     // never retried
            continuation.yield(id)
        case .cancelled:
            break                                     // not a failure; may be retried later
        }
        if !hasFilled { hasFilled = isWindowFilled() }
        cancelStaleJobs()
        startJobs()
    }

    // MARK: - Eviction

    /// Farthest first: shots outside the window by index distance, then in-window by lowest priority.
    /// The current shot is never evicted.
    private func evictOverCapacity() {
        let currentID = self.currentID
        while images.count > 1 + ahead + behind,
              let victim = images.keys.filter({ $0 != currentID }).max(by: { evictionKey($0) < evictionKey($1) }) {
            images[victim] = nil
        }
    }

    private func evictionKey(_ id: Shot.ID) -> (Int, Int) {
        if let r = rank[id] { return (0, r) }
        return (1, indexByID[id].map { abs($0 - current) } ?? .max)
    }

    private func storeThumbnail(_ image: CGImage, for id: Shot.ID) {
        thumbnails[id] = image
        thumbnailOrder.append(id)
        thumbnailBytes += Self.bytes(image)
        while thumbnailBytes > Self.thumbnailBudgetBytes, thumbnailOrder.count > 1 {
            let oldest = thumbnailOrder.removeFirst()
            thumbnailBytes -= thumbnails.removeValue(forKey: oldest).map(Self.bytes) ?? 0
        }
    }

    private static func bytes(_ image: CGImage) -> Int { image.bytesPerRow * image.height }
}
