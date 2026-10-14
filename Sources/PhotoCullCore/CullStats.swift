import Foundation

/// Per-card counters behind the stats column and the adaptive window. Immutable: every event returns a
/// new value.
public struct CullStats: Sendable, Equatable {
    static let minPaceSeconds: TimeInterval = 30

    public private(set) var keystrokes = 0
    public private(set) var landings = 0          // arrow presses that changed the shot
    public private(set) var misses = 0            // … that landed without the display image
    public private(set) var isInMissRun = false
    public private(set) var startedAt: Date?      // first key after the card opened
    public private(set) var startIndex = 0

    public init() {}

    public func pressed(at now: Date, index: Int) -> CullStats {
        var next = self
        next.keystrokes += 1
        if startedAt == nil { (next.startedAt, next.startIndex) = (now, index) }
        return next
    }

    /// The new stats, and whether this landing starts a run of misses (consecutive misses count once).
    public func landed(isFull: Bool) -> (stats: CullStats, startsMissRun: Bool) {
        var next = self
        next.landings += 1
        if !isFull { next.misses += 1 }
        next.isInMissRun = !isFull
        return (next, !isFull && !isInMissRun)
    }

    public var hitRate: Double? { landings > 0 ? Double(landings - misses) / Double(landings) : nil }

    /// Net photos advanced per minute since the first key; nil before 30 s or without forward progress.
    public func photosPerMinute(index: Int, now: Date) -> Double? {
        guard let startedAt else { return nil }
        let seconds = now.timeIntervalSince(startedAt)
        guard seconds >= Self.minPaceSeconds, index > startIndex else { return nil }
        return Double(index - startIndex) / (seconds / 60)
    }

    public func minutesLeft(index: Int, total: Int, now: Date) -> Double? {
        photosPerMinute(index: index, now: now).map { Double(max(total - 1 - index, 0)) / $0 }
    }
}
