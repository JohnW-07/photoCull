import Testing
import Foundation
@testable import PhotoCullCore

struct BurstGrouperTests {
    let t0 = Date(timeIntervalSince1970: 1_000)

    @Test func groupsWithinGapAndSplitsBeyond() {
        let input: [(id: Shot.ID, date: Date?)] = [
            ("a", t0), ("b", t0 + 0.4), ("c", t0 + 1.4), ("d", t0 + 3.0), ("e", nil), ("f", t0 + 3.2)]
        let bursts = BurstGrouper.group(input, maxGap: 1.0)
        #expect(bursts.map(\.shotIDs) == [["a", "b", "c"], ["d"], ["e"], ["f"]])
    }

    @Test func gapExactlyMaxGapJoins() {
        let bursts = BurstGrouper.group([("a", t0), ("b", t0 + 1.0)], maxGap: 1.0)
        #expect(bursts.map(\.shotIDs) == [["a", "b"]])
    }

    @Test func emptyInput() {
        #expect(BurstGrouper.group([], maxGap: 1.0).isEmpty)
    }
}
