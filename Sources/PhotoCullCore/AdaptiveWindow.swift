/// The cache window starts at the burst window and grows by one second of burst (6 ahead, 3 behind) after
/// each run of misses, up to `maxImages`: the display images that fit in a quarter of RAM.
public struct AdaptiveWindow: Sendable, Equatable {
    public static let initial = AdaptiveWindow(ahead: CacheWindow.ahead, behind: CacheWindow.behind)
    public static let step = (ahead: CacheWindow.burstRate, behind: CacheWindow.burstRate / 2)
    public static let memoryFraction = 0.25
    static let bytesPerPixel = 4.0
    static let aspect = 2.0 / 3.0                  // 3:2 photos

    public let ahead: Int
    public let behind: Int

    public init(ahead: Int, behind: Int) { (self.ahead, self.behind) = (max(ahead, 0), max(behind, 0)) }

    public var capacity: Int { 1 + ahead + behind }

    /// One step larger, clamped to `maxImages`.
    public func grown(maxImages: Int) -> AdaptiveWindow {
        AdaptiveWindow(ahead: ahead + Self.step.ahead, behind: behind + Self.step.behind).clamped(maxImages: maxImages)
    }

    /// Fits `maxImages`; when it must shrink, behind gets at most a third of the room.
    public func clamped(maxImages: Int) -> AdaptiveWindow {
        let room = max(maxImages - 1, 0)
        guard ahead + behind > room else { return self }
        let a = min(ahead, room - min(behind, room / 3))
        return AdaptiveWindow(ahead: a, behind: min(behind, room - a))
    }

    /// Display images at `maxPixel` that fit in `memoryFraction` of `physicalMemory`; never below the burst window.
    public static func maxImages(physicalMemory: UInt64, maxPixel: Int) -> Int {
        let bytes = Double(maxPixel) * Double(maxPixel) * aspect * bytesPerPixel
        return max(Int(Double(physicalMemory) * memoryFraction / bytes), initial.capacity)
    }
}
