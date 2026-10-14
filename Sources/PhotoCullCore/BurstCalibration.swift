import Foundation

/// Burst calibration, read-only: fills a cache window from cold, flips at the burst rate and counts flips whose
/// display image was already cached, then times the window's refill. Runs on its own `PreviewCache`.
public struct BurstCalibration: Sendable {
    public static let defaultInterval = Duration.milliseconds(1000 / CacheWindow.burstRate)
    static let poll = Duration.milliseconds(20)

    public let fillSeconds: Double?      // nil: the window did not fill within the timeout
    public let refillSeconds: Double?
    public let hits: Int
    public let flips: Int
    public let windowCount: Int
    public let windowBytes: Int

    public static func run(cache: PreviewCache, shots: [Shot], from start: Int, flips: Int = CacheWindow.ahead,
                           interval: Duration = defaultInterval, timeout: Duration = .seconds(60)) async -> BurstCalibration {
        guard (0..<shots.count).contains(start) else {
            return BurstCalibration(fillSeconds: nil, refillSeconds: nil, hits: 0, flips: 0, windowCount: 0, windowBytes: 0)
        }
        await cache.focus(on: start, direction: .forward, in: shots)
        let fill = await secondsUntilFilled(cache, timeout: timeout)
        let (windowCount, windowBytes) = (await cache.cachedCount(), await cache.cachedBytes())
        let flips = min(flips, shots.count - 1 - start)
        var hits = 0
        for k in stride(from: 1, through: flips, by: 1) {
            try? await Task.sleep(for: interval)
            if await cache.image(for: shots[start + k].id) != nil { hits += 1 }
            await cache.focus(on: start + k, direction: .forward, in: shots)
        }
        let refill = await secondsUntilFilled(cache, timeout: timeout)
        return BurstCalibration(fillSeconds: fill, refillSeconds: refill, hits: hits, flips: flips,
                                windowCount: windowCount, windowBytes: windowBytes)
    }

    private static func secondsUntilFilled(_ cache: PreviewCache, timeout: Duration) async -> Double? {
        let clock = ContinuousClock(), begin = clock.now
        while await !cache.isWindowFilled() {
            guard clock.now - begin < timeout, !Task.isCancelled else { return nil }
            try? await Task.sleep(for: poll)
        }
        let (seconds, attoseconds) = (clock.now - begin).components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}

extension BurstCalibration {
    /// Human-readable result lines (Settings › Calibrate and `--bench`).
    public var summary: [String] {
        let mb = Double(windowBytes) / 1_048_576
        let fill = fillSeconds.map { String(format: "%.1f s (%.2f s per photo)", $0, $0 / Double(max(windowCount, 1))) }
        return [
            String(format: "Window: %d photos (%d ahead, %d behind) · %.0f MB",
                   windowCount, CacheWindow.ahead, CacheWindow.behind, mb),
            "Cold fill: " + (fill ?? "did not finish"),
            "Burst \(CacheWindow.burstRate)/s × \(CacheWindow.burstSeconds) s: \(hits)/\(flips) flips at full resolution",
            "Refill after burst: " + (refillSeconds.map { String(format: "%.1f s", $0) } ?? "did not finish"),
        ]
    }
}
