import Foundation
import Testing
@testable import PhotoCullCore

struct LookStoreTests {
    static let stats = LookStats(mean: [50, 0, 0], cov: Array(repeating: 0, count: 9), lQuantiles: Array(repeating: 50, count: 7))
    static func look(_ name: String) -> Look { Look(name: name, stats: stats, thumbnail: Data([1, 2, 3])) }

    @Test func pendingNewAndChanged() {
        let (warm, teal) = (Self.look("Warm"), Self.look("Teal"))
        let library = LookLibrary().adding(warm).adding(teal)
            .assigning(warm.id, to: ["a.JPG", "b.JPG"]).markingRendered("a.JPG")
            .assigning(teal.id, to: ["a.JPG"])
        #expect(library.pending(keys: ["a.JPG", "b.JPG", "c.JPG"]) == ["a.JPG", "b.JPG"])
    }
    @Test func renderedNotPending() {
        let warm = Self.look("Warm")
        let library = LookLibrary().adding(warm).assigning(warm.id, to: ["a.JPG"]).markingRendered("a.JPG")
        #expect(library.pending(keys: ["a.JPG"]).isEmpty)
    }
    @Test func noneIsNotPending() {
        let warm = Self.look("Warm")
        let library = LookLibrary().adding(warm).assigning(warm.id, to: ["a.JPG"]).markingRendered("a.JPG")
            .assigning(nil, to: ["a.JPG"])
        #expect(library.pending(keys: ["a.JPG"]).isEmpty)
        #expect(library.assignments["a.JPG"]?.rendered != nil)   // the old copy is remembered
    }
    @Test func relearnBumpsVersion() {
        let warm = Self.look("Warm")
        let library = LookLibrary().adding(warm).assigning(warm.id, to: ["a.JPG"]).markingRendered("a.JPG")
            .relearning(warm.id, recipe: .grade(Self.stats), thumbnail: Data())
        #expect(library.looks[0].version == 2)
        #expect(library.pending(keys: ["a.JPG"]) == ["a.JPG"])
    }
    @Test func deletingLookClearsAssignments() {
        let warm = Self.look("Warm")
        let library = LookLibrary().adding(warm).assigning(warm.id, to: ["a.JPG", "b.JPG"]).deleting(warm.id)
        #expect(library.looks.isEmpty)
        #expect(library.assignments.values.allSatisfy { $0.lookID == nil })
        #expect(library.count(of: warm.id) == 0)
    }
    @Test func renamesAndCounts() {
        let warm = Self.look("Warm")
        let library = LookLibrary().adding(warm).renaming(warm.id, to: "Warm 2").assigning(warm.id, to: ["a.JPG", "b.JPG"])
        #expect(library.looks[0].name == "Warm 2")
        #expect(library.count(of: warm.id) == 2)
        #expect(library.look(for: "a.JPG")?.id == warm.id)
    }
    @Test func markWithRenderedLookKeepsReassignmentPending() {
        let (warm, teal) = (Self.look("Warm"), Self.look("Teal"))
        let library = LookLibrary().adding(warm).adding(teal).assigning(warm.id, to: ["a.JPG"])
            .assigning(teal.id, to: ["a.JPG"])                                   // reassigned while rendering warm
            .markingRendered("a.JPG", as: RenderedMark(lookID: warm.id, version: 1))
        #expect(library.assignments["a.JPG"]?.lookID == teal.id)
        #expect(library.pending(keys: ["a.JPG"]) == ["a.JPG"])
    }
    @Test func unreadableLooksAreBackedUpNotLost() throws {
        let dir = try Fixtures.tempDir()
        let garbage = Data("{ not json".utf8)
        try garbage.write(to: dir.appendingPathComponent("looks.json"))
        let store = LookStore(directory: dir)
        #expect(store.load().looks.isEmpty)
        try store.save(LookLibrary())                     // the next save must not be the only copy left
        #expect(try Data(contentsOf: dir.appendingPathComponent("looks.unreadable.json")) == garbage)
    }
    @Test func statsWithWrongLengthsDoNotDecode() {
        let json = Data(#"{"mean":[50,0],"cov":[0,0,0,0,0,0,0,0,0],"lQuantiles":[1,2,3,4,5,6,7]}"#.utf8)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(LookStats.self, from: json) }
    }
    @Test func oldLooksFileDecodesAsGrade() throws {
        let id = UUID()
        let json = Data(#"[{"id":"\#(id.uuidString)","name":"Old","version":3,"thumbnail":"AQI=","#.utf8)
            + Data(#""stats":{"mean":[50,0,0],"cov":[0,0,0,0,0,0,0,0,0],"lQuantiles":[50,50,50,50,50,50,50]}}]"#.utf8)
        let looks = try JSONDecoder().decode([Look].self, from: json)
        #expect(looks[0].recipe == .grade(Self.stats))
        #expect(looks[0].version == 3 && !looks[0].isFavorite)
    }
    @Test func paletteLookRoundTripsAndEditsBumpVersion() throws {
        let swatches = PalettePresets.all[1].swatches
        let teal = Look(name: "Teal", recipe: .palette(swatches), thumbnail: Data())
        let library = LookLibrary().adding(teal).assigning(teal.id, to: ["a.JPG"]).markingRendered("a.JPG")
        let decoded = try JSONDecoder().decode([Look].self, from: JSONEncoder().encode(library.looks))
        #expect(decoded == library.looks)
        let edited = library.editingPalette(teal.id, Array(swatches.reversed()))
        #expect(edited.looks[0].version == 2)
        #expect(edited.looks[0].recipe == .palette(Array(swatches.reversed())))
        #expect(edited.pending(keys: ["a.JPG"]) == ["a.JPG"])
    }
    @Test func favoritesSortFirstAndSurviveEdits() {
        let (warm, teal, gold) = (Self.look("Warm"), Self.look("Teal"), Self.look("Gold"))
        let library = LookLibrary().adding(warm).adding(teal).adding(gold).togglingFavorite(gold.id)
            .renaming(gold.id, to: "Gold 2").relearning(gold.id, recipe: .grade(Self.stats), thumbnail: Data())
        #expect(library.sortedLooks.map(\.name) == ["Gold 2", "Warm", "Teal"])
        #expect(library.look(id: gold.id)?.isFavorite == true)
        #expect(library.look(id: gold.id)?.version == 2)               // favoriting alone doesn't make renders stale
        #expect(library.togglingFavorite(gold.id).look(id: gold.id)?.isFavorite == false)
    }
    @Test func roundTripsThroughDisk() throws {
        let store = LookStore(directory: try Fixtures.tempDir())
        #expect(store.load() == LookLibrary())
        let warm = Self.look("Warm")
        let library = LookLibrary().adding(warm).assigning(warm.id, to: ["a.JPG"]).markingRendered("a.JPG")
        try store.save(library)
        #expect(store.load() == library)
    }
}
