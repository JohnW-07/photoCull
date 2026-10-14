import Foundation
import Testing
@testable import PhotoCullCore

struct AdaptiveWindowTests {
    @Test func startsAtTheBurstWindow() {
        #expect(AdaptiveWindow.initial == AdaptiveWindow(ahead: 12, behind: 6))
        #expect(AdaptiveWindow.initial.capacity == 19)
    }
    @Test func growsOneBurstSecondPerStep() {     // +6 ahead, +3 behind
        #expect(AdaptiveWindow.initial.grown(maxImages: 100) == AdaptiveWindow(ahead: 18, behind: 9))
    }
    @Test func stopsAtTheCap() {
        let capped = AdaptiveWindow(ahead: 40, behind: 20).grown(maxImages: 61)
        #expect(capped.capacity == 61)
        #expect(capped == AdaptiveWindow(ahead: 40, behind: 20))
        #expect(AdaptiveWindow(ahead: 36, behind: 18).grown(maxImages: 61) == AdaptiveWindow(ahead: 40, behind: 20))
    }
    @Test func clampKeepsAheadTwoThirds() {
        #expect(AdaptiveWindow(ahead: 100, behind: 50).clamped(maxImages: 31) == AdaptiveWindow(ahead: 20, behind: 10))
        #expect(AdaptiveWindow(ahead: 12, behind: 6).clamped(maxImages: 31) == AdaptiveWindow(ahead: 12, behind: 6))
    }
    @Test func capIsAQuarterOfMemory() {          // 16 GB, 3024 px 3:2 → 24.4 MB each
        #expect(AdaptiveWindow.maxImages(physicalMemory: 16 << 30, maxPixel: 3024) == 176)
        #expect(AdaptiveWindow.maxImages(physicalMemory: 16 << 30, maxPixel: 2560) == 245)
        #expect(AdaptiveWindow.maxImages(physicalMemory: 1 << 30, maxPixel: 3024) == 19)   // never below the burst window
    }
}

struct CullStatsTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 0)

    @Test func aRunOfMissesGrowsOnce() {
        var stats = CullStats()
        var grows = 0
        for isFull in [false, false, false, true, false, true, true] {
            let (next, startsRun) = stats.landed(isFull: isFull)
            (stats, grows) = (next, grows + (startsRun ? 1 : 0))
        }
        #expect(grows == 2)
        #expect(stats.landings == 7 && stats.misses == 4)
        #expect(stats.hitRate == 3.0 / 7.0)
    }
    @Test func noLandingsNoHitRate() { #expect(CullStats().hitRate == nil) }
    @Test func paceStartsAtTheFirstKey() {
        let stats = CullStats().pressed(at: t0, index: 10).pressed(at: t0.addingTimeInterval(5), index: 11)
        #expect(stats.keystrokes == 2)
        #expect(stats.photosPerMinute(index: 40, now: t0.addingTimeInterval(120)) == 15)
        #expect(stats.minutesLeft(index: 40, total: 101, now: t0.addingTimeInterval(120)) == 4)
    }
    @Test func paceNeedsTimeAndProgress() {
        let stats = CullStats().pressed(at: t0, index: 10)
        #expect(stats.photosPerMinute(index: 20, now: t0.addingTimeInterval(10)) == nil)    // < 30 s
        #expect(stats.photosPerMinute(index: 5, now: t0.addingTimeInterval(120)) == nil)    // went backward
        #expect(CullStats().photosPerMinute(index: 5, now: t0) == nil)
    }
}
