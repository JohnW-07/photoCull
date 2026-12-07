import AppKit
import Darwin
import PhotoCullCore

/// `--bench`: cold reads at the end of the card, then N cached `next` flips through the same AppModel path as the
/// → key, each timed keyDown → `layer.contents` set (the "flip" signpost's points). Prints results and exits 0.
/// Then a held-key burst, taps that outrun the card, and the Settings calibration from mid-card on its own cache.
/// Writes nothing: session saves are disabled, and only `next` is ever sent.
@MainActor final class Bench {
    private static let coldShotCount = 20
    private static let shotTimeout = Duration.seconds(10)
    private static let firstImageTimeout = Duration.seconds(60)
    private static let bytesPerMB = 1_048_576.0
    private static let heldRepeatInterval = Duration.milliseconds(100)   // < the 150 ms settle: stays on the held path
    private static let outrunInterval = Duration.milliseconds(400)       // 2.5 taps/s vs the card's ~1.3 photos/s
    private static let outrunTaps = 40
    private static let outrunPasses = 2
    private static var current: Bench?          // keeps the run alive; a second `.task` call is ignored

    private let model: AppModel
    private let waiter = Waiter()
    private var cacheEvents: Set<Shot.ID> = []
    private var lastShown: (id: Shot.ID, image: CGImage?, at: ContinuousClock.Instant)?

    private init(model: AppModel) { self.model = model }

    static func start(model: AppModel, dcim path: String, flips: Int, upload: Bool) {
        guard current == nil else { return }
        guard !path.isEmpty, let card = VolumeService.card(at: URL(fileURLWithPath: path).deletingLastPathComponent()) else {
            fail("bench: no DCIM at \(path)", code: 2)
        }
        model.isTransferEnabled = upload
        (model.isHome, model.loading) = (false, nil)
        let bench = Bench(model: model)
        current = bench
        Task { await bench.run(card, flips: flips) }
    }

    private func run(_ card: CardVolume, flips requested: Int) async {
        let scan = await Task.detached(priority: .userInitiated) { Result { try CardScanner.scan(dcim: card.dcim) } }.value
        guard case .success(let shots) = scan, shots.count > 1 else {
            Self.fail("bench: need at least 2 photos in \(card.dcim.path) (\(scan))", code: 1)
        }
        let flips = min(requested, shots.count - 1)
        // Before the card is opened, so the cache's single worker is not reading at the same time.
        let coldShots = Array(shots[max(flips + 1, shots.count - Self.coldShotCount)...])
        let maxPixel = AppModel.screenMaxPixel()   // the same maxPixel the cache gets in AppModel.begin
        let cold = await Task.detached(priority: .userInitiated) { Self.measureCold(coldShots, maxPixel: maxPixel) }.value
        let (cache, openDisplay) = await openShowingFirst(card)
        let result = await flip(flips, cache: cache)
        let held = await heldBurst(cache: cache)
        let outrun = await outrun(cache: cache)
        let start = CalibrationModel.start(current: model.state.index, count: shots.count)
        let calibration = await BurstCalibration.run(
            cache: PreviewCache(loader: ImageLoader(), ahead: CacheWindow.ahead, behind: CacheWindow.behind,
                                workers: 1, maxPixel: maxPixel),
            shots: shots, from: start)
        Self.report(result, cold: cold, coldCount: coldShots.count, openDisplay: openDisplay)
        let lines = ["held_burst_full=\(held.full)/\(held.flips)"] + outrun + ["calibration from=\(start + 1)"] + calibration.summary
        FileHandle.standardOutput.write(Data(lines.map { $0 + "\n" }.joined().utf8))
        exit(0)
    }

    /// Opens the card with saves disabled and waits until index 0's display image is on the layer. Also returns the ms
    /// from `open` returning to that image being cached, read while the background metadata pass is running.
    private func openShowingFirst(_ card: CardVolume) async -> (PreviewCache, Double) {
        model.isSaveDisabled = true
        model.meter.disablePersistence()
        model.onCacheEvent = { [unowned self] id in
            cacheEvents.insert(id)
            waiter.poke()
        }
        model.flips.onEnd = { [unowned self] id in
            lastShown = (id, model.image, .now)
            waiter.poke()
        }
        await model.open(card)
        let opened = ContinuousClock.now
        guard let cache = model.cache, let first = model.state.shots.first else { Self.fail("bench: card did not open", code: 1) }
        if model.state.index != 0 { model.apply(model.state.jumped(to: first.id), direction: .backward) }   // restored session
        guard let full = await cachedImage(first.id, in: cache, timeout: Self.firstImageTimeout) else {
            Self.fail("bench: first display image not cached within \(Self.firstImageTimeout)", code: 1)
        }
        let openDisplay = Self.milliseconds(.now - opened)
        guard await waiter.wait(timeout: Self.firstImageTimeout, until: { self.lastShown?.id == first.id && self.lastShown?.image === full })
        else { Self.fail("bench: first display image not shown within \(Self.firstImageTimeout)", code: 1) }
        return (cache, openDisplay)
    }

    private struct FlipResult { let samples: [Double]; let skips: Int; let peakBytes: UInt64 }

    private func flip(_ count: Int, cache: PreviewCache) async -> FlipResult {
        var (samples, skips, peak) = ([Double](), 0, Self.footprintBytes())
        for _ in 0..<count {
            let shots = model.state.shots, next = model.state.index + 1
            guard next < shots.count else { break }
            let target = shots[next].id
            let cached = await cachedImage(target, in: cache, timeout: Self.shotTimeout)
            let start = ContinuousClock.now
            _ = model.handle(KeyInput(key: .right, isDown: true))
            _ = model.handle(KeyInput(key: .right, isDown: false))
            if let cached {
                var end: ContinuousClock.Instant?   // set at the check: the cached image itself reached the layer
                guard await waiter.wait(timeout: Self.shotTimeout, until: {
                    guard let shown = self.lastShown, shown.id == target, shown.image === cached else { return false }
                    end = shown.at
                    return true
                }), let end
                else { Self.fail("bench: \(target) not displayed within \(Self.shotTimeout)", code: 1) }
                samples.append(Self.milliseconds(end - start))
            } else {
                skips += 1
            }
            peak = max(peak, Self.footprintBytes())
        }
        return FlipResult(samples: samples, skips: skips, peakBytes: peak)
    }

    /// Waits for a filled window, then holds → for `CacheWindow.ahead` repeats: counts flips whose cached display image was on the
    /// layer when the next repeat arrived.
    private func heldBurst(cache: PreviewCache) async -> (full: Int, flips: Int) {
        await Self.waitFilled(cache)
        let shots = model.state.shots
        let flips = min(CacheWindow.ahead, shots.count - 1 - model.state.index)
        var full = 0
        for k in 0..<flips {
            let target = shots[model.state.index + 1].id
            let cached = await cache.image(for: target)
            _ = model.handle(KeyInput(key: .right, isDown: true, isRepeat: k > 0))
            try? await Task.sleep(for: Self.heldRepeatInterval)
            if let cached, lastShown?.id == target, lastShown?.image === cached { full += 1 }
        }
        _ = model.handle(KeyInput(key: .right, isDown: false))
        await Self.waitFilled(cache)   // the calibration must not share the card with this refill
        return (full, flips)
    }

    /// Passes of taps faster than the card refills, each from a filled window; the window grows once per run of misses.
    private func outrun(cache: PreviewCache) async -> [String] {
        var lines: [String] = []
        for pass in 1...Self.outrunPasses {
            await Self.waitFilled(cache)
            let (before, peak) = (model.meter.stats, Self.footprintBytes())
            let taps = min(Self.outrunTaps, model.state.shots.count - 1 - model.state.index)
            for _ in 0..<taps {
                _ = model.handle(KeyInput(key: .right, isDown: true))
                _ = model.handle(KeyInput(key: .right, isDown: false))
                try? await Task.sleep(for: Self.outrunInterval)
            }
            let (stats, window) = (model.meter.stats, model.meter.window)
            lines.append("outrun pass=\(pass) taps=\(stats.landings - before.landings) misses=\(stats.misses - before.misses) "
                         + "window=\(window.capacity) (\(window.ahead)+\(window.behind)) "
                         + "footprint_mb=\(Self.format(Double(max(peak, Self.footprintBytes())) / Self.bytesPerMB))")
        }
        await Self.waitFilled(cache)   // the calibration must not share the card with this refill
        return lines
    }

    private static func waitFilled(_ cache: PreviewCache) async {
        let deadline = ContinuousClock.now + firstImageTimeout
        while await !cache.isWindowFilled(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// The display image once the cache has it; nil after `timeout` or when the shot failed to load.
    /// Only events arriving from now on count, so a stale event (e.g. for an evicted id) cannot end the wait.
    private func cachedImage(_ id: Shot.ID, in cache: PreviewCache, timeout: Duration) async -> CGImage? {
        cacheEvents.remove(id)
        if let image = await cache.image(for: id) { return image }
        guard await waiter.wait(timeout: timeout, until: { self.cacheEvents.contains(id) }) else { return nil }
        return await cache.image(for: id)
    }

    // MARK: - Measurement and output

    private struct ColdResult: Sendable { let thumbs: [Double]; let displays: [Double] }

    /// All thumbnails first, then all display reads, so no display read warms a thumbnail read.
    nonisolated private static func measureCold(_ shots: [Shot], maxPixel: Int) -> ColdResult {
        let loader = ImageLoader()
        return ColdResult(thumbs: shots.compactMap { shot in timed { try loader.thumbnail(shot.primary) } },
                          displays: shots.compactMap { shot in timed { try loader.display(shot.primary, maxPixel: maxPixel) } })
    }

    /// Milliseconds taken by a successful `body`; nil when it throws.
    nonisolated private static func timed(_ body: () throws -> CGImage) -> Double? {
        let start = ContinuousClock.now
        guard (try? body()) != nil else { return nil }
        return milliseconds(.now - start)
    }

    nonisolated private static func milliseconds(_ duration: Duration) -> Double {
        let (seconds, attoseconds) = duration.components
        return Double(seconds) * 1_000 + Double(attoseconds) / 1e15
    }

    /// task_info(TASK_VM_INFO).phys_footprint; 0 if the call fails.
    nonisolated private static func footprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? info.phys_footprint : 0
    }

    /// Nearest-rank percentile with one decimal; "n/a" without samples.
    private static func percentile(_ fraction: Double, of values: [Double]) -> String {
        guard !values.isEmpty else { return "n/a" }
        let sorted = values.sorted()
        return format(sorted[max(Int((fraction * Double(sorted.count)).rounded(.up)), 1) - 1])
    }

    private static func format(_ value: Double) -> String { String(format: "%.1f", value) }

    private static func report(_ flips: FlipResult, cold: ColdResult, coldCount: Int, openDisplay: Double) {
        let lines = [
            "flip_ms p50=\(percentile(0.5, of: flips.samples)) p95=\(percentile(0.95, of: flips.samples)) n=\(flips.samples.count)",
            "cold_thumb_ms p50=\(percentile(0.5, of: cold.thumbs))",
            "cold_display_ms p50=\(percentile(0.5, of: cold.displays))",
            "footprint_mb=\(format(Double(flips.peakBytes) / bytesPerMB))",
            "uncached_skips=\(flips.skips)",
            "open_display_ms=\(format(openDisplay))",
            "note: cold = last \(coldCount) shots read before the flip run (thumb ok \(cold.thumbs.count), display ok "
                + "\(cold.displays.count)); the OS file cache can make re-runs warm",
        ]
        FileHandle.standardOutput.write(Data(lines.map { $0 + "\n" }.joined().utf8))
    }

    private static func fail(_ message: String, code: Int32) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(code)
    }
}

extension KeyInput {
    /// A synthetic key event (`--bench`).
    init(key: Key, isDown: Bool, isRepeat: Bool = false) { (self.key, self.isDown, self.isRepeat) = (key, isDown, isRepeat) }
}

/// One wait at a time, re-checked on every `poke()`; resolves false after its timeout.
@MainActor private final class Waiter {
    private var pending: (token: Int, isDone: () -> Bool, continuation: CheckedContinuation<Bool, Never>)?
    private var lastToken = 0

    func poke() {
        guard let pending, pending.isDone() else { return }
        finish(pending.token, result: true)
    }

    func wait(timeout: Duration, until isDone: @escaping () -> Bool) async -> Bool {
        if isDone() { return true }
        lastToken += 1
        let token = lastToken
        let timer = Task { try? await Task.sleep(for: timeout); finish(token, result: false) }
        defer { timer.cancel() }
        return await withCheckedContinuation { pending = (token, isDone, $0) }
    }

    private func finish(_ token: Int, result: Bool) {
        guard let pending, pending.token == token else { return }
        self.pending = nil
        pending.continuation.resume(returning: result)
    }
}
