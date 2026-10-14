import Foundation

public enum BurstGrouper {
    public static let defaultMaxGap: TimeInterval = 1.0

    /// Input in display order. Every input id appears in exactly one Burst, order preserved.
    /// Consecutive dated shots with gap <= maxGap share a burst; undated shots are singletons.
    public static func group(_ dated: [(id: Shot.ID, date: Date?)], maxGap: TimeInterval) -> [Burst] {
        guard !dated.isEmpty else { return [] }

        var bursts: [Burst] = []
        var currentBurst: [Shot.ID] = []
        var lastDate: Date?

        for (id, date) in dated {
            if let date = date {
                // Dated shot
                if let lastDate = lastDate {
                    let gap = date.timeIntervalSince(lastDate)
                    if gap <= maxGap {
                        // Add to current burst
                        currentBurst.append(id)
                    } else {
                        // Start new burst
                        if !currentBurst.isEmpty {
                            bursts.append(Burst(shotIDs: currentBurst))
                        }
                        currentBurst = [id]
                    }
                } else {
                    // Dated shot after undated (currentBurst always empty here)
                    currentBurst = [id]
                }
                lastDate = date
            } else {
                // Undated shot - always singleton
                if !currentBurst.isEmpty {
                    bursts.append(Burst(shotIDs: currentBurst))
                    currentBurst = []
                }
                bursts.append(Burst(shotIDs: [id]))
                lastDate = nil
            }
        }

        // Add final burst
        if !currentBurst.isEmpty {
            bursts.append(Burst(shotIDs: currentBurst))
        }

        return bursts
    }
}
