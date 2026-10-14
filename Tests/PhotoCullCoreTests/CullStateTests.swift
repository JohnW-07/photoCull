import Testing
import Foundation
@testable import PhotoCullCore

func shots(_ ids: [String]) -> [Shot] {
    ids.map { let u = URL(fileURLWithPath: "/f/\($0).jpg"); return Shot(id: $0, files: [u], primary: u, byteSize: 10) }
}

struct CullStateTests {
    let s0 = CullState(shots: shots(["a", "b", "c", "d"]))

    @Test func rejectAdvancesAndUnrejectStays() {
        let s1 = s0.togglingReject()
        #expect(s1.rejects == ["a"] && s1.index == 1)
        let s2 = s1.moved(.backward).togglingReject()
        #expect(s2.rejects.isEmpty && s2.index == 0)
    }
    @Test func rejectOnLastStays() {
        let s = s0.jumped(to: "d").togglingReject()
        #expect(s.rejects == ["d"] && s.index == 3)
    }
    @Test func moveClamps() {
        #expect(s0.moved(.backward).index == 0)
        #expect(s0.jumped(to: "d").moved(.forward).index == 3)
        #expect(s0.jumped(to: "zz") == s0)
    }
    @Test func undoRestoresRejectsAndIndex() {
        let s = s0.togglingReject().togglingReject()   // rejects a, b; index 2
        let u = s.undone()
        #expect(u.rejects == ["a"] && u.index == 1)
        #expect(u.undone().undone().rejects.isEmpty)   // extra undo is a no-op
        #expect(!s0.canUndo && s.canUndo)
    }
    @Test func keepOnlyRejectsRestOfBurstAsOneUndo() {
        let burst = Burst(shotIDs: ["a", "b", "c"])
        let s = s0.togglingReject("b").keepingOnly("b", in: burst)
        #expect(s.rejects == ["a", "c"])
        #expect(s.undone().rejects == ["b"])
    }
    @Test func removingCurrentMovesToNextSurvivor() {         // Review Focus 4
        let s = s0.jumped(to: "b").removing(["b", "c"])
        #expect(s.shots.map(\.id) == ["a", "d"] && s.current?.id == "d")
        #expect(!s.canUndo)
    }
    @Test func removingLastAndAll() {
        #expect(s0.jumped(to: "d").removing(["d"]).current?.id == "c")
        let empty = s0.removing(["a", "b", "c", "d"])
        #expect(empty.current == nil && empty.index == 0 && empty.rejects.isEmpty)
        #expect(empty.togglingReject() == empty && empty.moved(.forward) == empty)
    }
    @Test func rejectedShotsInDisplayOrder() {
        #expect(s0.togglingReject("c").togglingReject("a").rejectedShots.map(\.id) == ["a", "c"])
    }
}
