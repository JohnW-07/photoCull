import Testing
import Foundation
import CoreGraphics
@testable import PhotoCullCore

/// Stand-in for `ImageLoadError.decodeFailed`.
struct FakeDecodeError: Error {}

/// Fake loader: fixed-size images, optional delay, failing ids, concurrency tracking.
final class FakeLoader: ImageLoading, @unchecked Sendable {
    let lock = NSLock()
    var inFlight = 0, maxInFlight = 0, calls: [String] = []
    let delay: TimeInterval, failing: Set<String>, side: Int
    init(delay: TimeInterval = 0, failing: Set<String> = [], side: Int = 100) {
        self.delay = delay; self.failing = failing; self.side = side
    }
    func image() -> CGImage {
        let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return ctx.makeImage()!
    }
    func display(_ url: URL, maxPixel: Int) throws -> CGImage {
        lock.withLock { inFlight += 1; maxInFlight = max(maxInFlight, inFlight); calls.append(url.lastPathComponent) }
        defer { lock.withLock { inFlight -= 1 } }
        Thread.sleep(forTimeInterval: delay)
        if failing.contains(url.lastPathComponent) { throw FakeDecodeError() }
        return image()
    }
    func thumbnail(_ url: URL) throws -> CGImage { image() }
    func full(_ url: URL) throws -> CGImage { image() }
}

/// Sleeps in 10 ms slices and honors cancellation like ImageLoader.
final class CancellableLoader: ImageLoading, @unchecked Sendable {
    let delay: TimeInterval
    init(delay: TimeInterval) { self.delay = delay }
    func display(_ url: URL, maxPixel: Int) throws -> CGImage {
        let end = Date().addingTimeInterval(delay)
        while Date() < end {
            if Task.isCancelled { throw CancellationError() }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return FakeLoader().image()
    }
    func thumbnail(_ url: URL) throws -> CGImage { FakeLoader().image() }
    func full(_ url: URL) throws -> CGImage { FakeLoader().image() }
}

func shots(_ n: Int) -> [Shot] {
    (0..<n).map { i in
        let u = URL(fileURLWithPath: "/fake/\(i).jpg")
        return Shot(id: "\(i)", files: [u], primary: u, byteSize: 1)
    }
}

let imageBytes = 100 * 100 * 4

struct CacheWindowTests {
    @Test func forwardPriority() {
        #expect(CacheWindow.priority(index: 10, direction: .forward, count: 100, ahead: 6, behind: 3)
                == [10, 11, 9, 12, 13, 8, 14, 15, 7, 16])  // 6 ahead, 3 behind (+current)
    }
    @Test func backwardMirrors() {
        #expect(CacheWindow.priority(index: 10, direction: .backward, count: 100, ahead: 6, behind: 3).prefix(3) == [10, 9, 11])
    }
    @Test func clampsAtStartAndReassigns() {
        let p = CacheWindow.priority(index: 0, direction: .forward, count: 100, ahead: 3, behind: 1)
        #expect(Set(p) == [0, 1, 2, 3, 4])
    }
    @Test func clampsAtEndMovesSpareBehind() {
        #expect(Set(CacheWindow.priority(index: 638, direction: .forward, count: 640)) == Set(621...639))
    }
    @Test func smallerThanCapacity() {
        #expect(Set(CacheWindow.priority(index: 1, direction: .forward, count: 3, ahead: 6, behind: 3)) == [0, 1, 2])
    }
    @Test func defaultCoversTwoSecondBurst() {     // 6 flips/s for 2 s ahead, 1 s behind
        #expect((CacheWindow.ahead, CacheWindow.behind) == (12, 6))
        let p = CacheWindow.priority(index: 100, direction: .forward, count: 640)
        #expect(p.count == 19 && Set(101...112).isSubset(of: Set(p)))
    }
}

struct PreviewCacheTests {
    func waitUntil(_ cond: @escaping () async -> Bool) async throws {
        for _ in 0..<200 { if await cond() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record("timed out")
    }

    @Test func loadsWindowWithinBudget() async throws {
        let cache = PreviewCache(loader: FakeLoader(), ahead: 3, behind: 1, workers: 2, maxPixel: 100)
        let s = shots(50)
        await cache.focus(on: 10, direction: .forward, in: s)
        try await waitUntil {
            let (a, b) = (await cache.image(for: "10"), await cache.image(for: "11"))
            return a != nil && b != nil
        }
        #expect(await cache.cachedBytes() <= imageBytes * 5)
    }

    @Test func neverExceedsWorkerCount() async throws {
        let loader = FakeLoader(delay: 0.02)
        let cache = PreviewCache(loader: loader, ahead: 6, behind: 3, workers: 2, maxPixel: 100)
        await cache.focus(on: 0, direction: .forward, in: shots(30))
        try await waitUntil { await cache.image(for: "5") != nil }
        #expect(loader.lock.withLock { loader.maxInFlight } <= 2)
    }

    @Test func rapidFocusDropsStaleJobs() async throws {     // Review Focus 1
        let loader = FakeLoader(delay: 0.02)
        let cache = PreviewCache(loader: loader, ahead: 3, behind: 1, workers: 2, maxPixel: 100)
        let s = shots(500)
        for i in 0..<100 { await cache.focus(on: i, direction: .forward, in: s) }
        try await waitUntil { await cache.image(for: "99") != nil }
        try await Task.sleep(for: .milliseconds(200))
        let calls = loader.lock.withLock { loader.calls.count }
        #expect(calls < 30)      // not ~100 × window
        #expect(await cache.cachedBytes() <= imageBytes * 5)
    }

    @Test func failureRecordedOnceAndEmitted() async throws {  // Review Focus 2
        let loader = FakeLoader(failing: ["3.jpg"])
        let cache = PreviewCache(loader: loader, ahead: 3, behind: 1, workers: 1, maxPixel: 100)
        let s = shots(10)
        await cache.focus(on: 3, direction: .forward, in: s)
        var it = cache.events.makeAsyncIterator()
        _ = await it.next()
        try await waitUntil { await cache.failure(for: "3") != nil }
        await cache.focus(on: 3, direction: .forward, in: s)
        try await Task.sleep(for: .milliseconds(100))
        #expect(loader.lock.withLock { loader.calls.filter { $0 == "3.jpg" }.count } == 1)
        #expect(await cache.image(for: "3") == nil)
    }

    @Test func preemptsPrefetchForUncachedCurrent() async throws {
        let loader = CancellableLoader(delay: 0.5)
        let cache = PreviewCache(loader: loader, ahead: 3, behind: 1, workers: 1, maxPixel: 100)
        let s = shots(100)
        await cache.focus(on: 0, direction: .forward, in: s)
        try await waitUntil { await cache.image(for: "0") != nil }   // now prefetching 1
        try await Task.sleep(for: .milliseconds(50))
        let start = Date()
        await cache.focus(on: 50, direction: .forward, in: s)        // 1 is out of window → cancel
        try await waitUntil { await cache.image(for: "50") != nil }
        #expect(Date().timeIntervalSince(start) < 0.9)              // not 0.45 s leftover + 0.5 s
        #expect(await cache.failure(for: "1") == nil)               // cancellation is not failure
    }

    @Test func evictsFarthestOnMove() async throws {
        let cache = PreviewCache(loader: FakeLoader(), ahead: 1, behind: 1, workers: 2, maxPixel: 100)
        let s = shots(50)
        await cache.focus(on: 0, direction: .forward, in: s)
        try await waitUntil { await cache.image(for: "0") != nil }
        await cache.focus(on: 30, direction: .forward, in: s)
        try await waitUntil { await cache.image(for: "30") != nil }
        #expect(await cache.image(for: "0") == nil)
    }

    @Test func capacityIsPhotoCountNotBytes() async throws {    // large images do not shrink the window
        let cache = PreviewCache(loader: FakeLoader(side: 1000), ahead: 3, behind: 1, workers: 2, maxPixel: 1000)
        await cache.focus(on: 10, direction: .forward, in: shots(50))
        try await waitUntil { await cache.isWindowFilled() }
        for id in ["9", "10", "11", "12", "13"] { #expect(await cache.image(for: id) != nil) }
    }

    @Test func resizeGrowsTheWindow() async throws {
        let cache = PreviewCache(loader: FakeLoader(), ahead: 2, behind: 1, workers: 1, maxPixel: 100)
        await cache.focus(on: 10, direction: .forward, in: shots(50))
        try await waitUntil { await cache.isWindowFilled() }
        #expect(await cache.wasFilled())
        await cache.resize(ahead: 6, behind: 3)
        #expect(await !cache.isWindowFilled())
        #expect(await cache.wasFilled())                        // once filled stays true
        try await waitUntil { await cache.isWindowFilled() }
        #expect(await cache.cachedCount() == 10)
        #expect(await cache.image(for: "16") != nil)
        #expect(await cache.image(for: "7") != nil)
    }

    @Test func notFilledBeforeTheFirstFill() async {
        let cache = PreviewCache(loader: FakeLoader(delay: 0.2), ahead: 2, behind: 1, workers: 1, maxPixel: 100)
        await cache.focus(on: 0, direction: .forward, in: shots(10))
        #expect(await !cache.wasFilled())
    }
}

struct BurstCalibrationTests {
    @Test func fastLoaderHitsEveryFlip() async {
        let cache = PreviewCache(loader: FakeLoader(delay: 0.001), ahead: 12, behind: 6, workers: 1, maxPixel: 100)
        let r = await BurstCalibration.run(cache: cache, shots: shots(100), from: 20, interval: .milliseconds(10))
        #expect(r.fillSeconds != nil && r.refillSeconds != nil)
        #expect((r.hits, r.flips, r.windowCount) == (12, 12, 19))
    }

    @Test func slowLoaderMissesAfterTheWindow() async {
        let cache = PreviewCache(loader: CancellableLoader(delay: 0.05), ahead: 1, behind: 1, workers: 1, maxPixel: 100)
        let r = await BurstCalibration.run(cache: cache, shots: shots(100), from: 20, flips: 3, interval: .milliseconds(1))
        #expect((r.hits, r.flips) == (1, 3))       // only the one prefetched shot is ready
    }

    @Test func flipsStopAtTheLastShot() async {
        let cache = PreviewCache(loader: FakeLoader(), ahead: 12, behind: 6, workers: 1, maxPixel: 100)
        let r = await BurstCalibration.run(cache: cache, shots: shots(5), from: 2, interval: .milliseconds(1))
        #expect(r.flips == 2)
    }
}
