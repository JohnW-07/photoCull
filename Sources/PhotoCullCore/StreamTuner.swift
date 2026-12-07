/// How many parallel sftp streams to run. Probes upward while each added stream raises throughput by ≥ 10 %;
/// the first one that doesn't is removed and the count holds, re-probing after `holdTicks` quiet windows.
public struct StreamTuner: Sendable {
    public static let holdTicks = 6
    private static let gain = 1.1

    public let min: Int
    public let max: Int
    public let start: Int
    private var previousRate: Double?
    private var isProbing = true
    private var heldTicks = 0

    public init(min: Int = 2, max: Int = 8, start: Int = 4) {
        (self.min, self.max, self.start) = (min, max, start)
    }

    /// Called once per tune window with the window's throughput; returns the stream count to run next.
    public mutating func tick(current: Int, rate: Double, onlyRejectsLeft: Bool) -> Int {
        guard !onlyRejectsLeft else { return current }
        if isProbing {
            if let previousRate, rate < previousRate * Self.gain {
                (isProbing, heldTicks, self.previousRate) = (false, 0, nil)
                return Swift.max(current - 1, min)
            }
            previousRate = rate
            return Swift.min(current + 1, max)
        }
        heldTicks += 1
        guard heldTicks >= Self.holdTicks else { return current }
        (isProbing, previousRate) = (true, rate)
        return Swift.min(current + 1, max)
    }
}
