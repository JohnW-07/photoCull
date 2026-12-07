import Testing
@testable import PhotoCullCore

struct KeyMapTests {
    @Test func viewerBindings() {
        #expect(KeyMap.command(for: .character("x"), on: .viewer) == .toggleReject)
        #expect(KeyMap.command(for: .character("X"), on: .viewer) == .toggleReject)
        #expect(KeyMap.command(for: .right, on: .viewer) == .next)
        #expect(KeyMap.command(for: .space, on: .viewer) == .toggleZoom)
        #expect(KeyMap.command(for: .character("k"), on: .viewer) == nil)
    }
    @Test func screenSpecific() {
        #expect(KeyMap.command(for: .character("v"), on: .compare) == .keepOnlySelection)
        #expect(KeyMap.command(for: .character("s"), on: .viewer) == .toggleStats)
        #expect(KeyMap.command(for: .character("s"), on: .zoom) == nil)
        #expect(KeyMap.command(for: .escape, on: .zoom) == .close)
    }
    @Test func reviewHasNoDeleteKey() {           // the delete is click-only
        #expect(!KeyMap.hints(for: .review).contains { $0.label.contains("delete") })
    }
    @Test func rejectHintSaysToggle() {
        for s in [Screen.viewer, .zoom, .compare] {
            #expect(KeyMap.hints(for: s).contains(KeyHint(key: "X", label: "toggle reject")))
        }
    }
    @Test func everyScreenButPickerHasHints() {
        for s in [Screen.viewer, .zoom, .compare, .review] { #expect(!KeyMap.hints(for: s).isEmpty) }
    }
    @Test func hintsMatchBindings() {     // the hint bar can never advertise a dead key
        let keys: [String: Key] = ["←": .left, "→": .right, "Space": .space, "Esc": .escape]
        for s in [Screen.viewer, .zoom, .compare, .review] {
            for h in KeyMap.hints(for: s) {
                let key = keys[h.key] ?? .character(Character(h.key.lowercased()))
                #expect(KeyMap.command(for: key, on: s) != nil, "\(s) hint \(h.key)")
            }
        }
    }
    @Test func libraryKeys() {
        #expect(KeyMap.command(for: .character("l"), on: .picker) == .openLibrary)
        #expect(KeyMap.command(for: .character("L"), on: .viewer) == .openLibrary)
        #expect(KeyMap.command(for: .escape, on: .library) == .close)
        #expect(KeyMap.command(for: .space, on: .library) == .toggleZoom)
        #expect(KeyMap.command(for: .character("x"), on: .library) == nil)       // no culling in the library
        #expect(KeyMap.command(for: .right, on: .libraryPhoto) == .next)
        #expect(KeyMap.command(for: .character("\\"), on: .libraryPhoto) == .showOriginal)
        #expect(KeyMap.command(for: .escape, on: .libraryPhoto) == .close)
    }
    @Test func hintsForLibrary() {
        let keys: [String: Key] = ["←": .left, "→": .right, "Space": .space, "Esc": .escape]
        for s in [Screen.picker, .library, .libraryPhoto] {
            #expect(!KeyMap.hints(for: s).isEmpty)
            for h in KeyMap.hints(for: s) {
                let key = keys[h.key] ?? .character(Character(h.key.lowercased()))
                #expect(KeyMap.command(for: key, on: s) != nil, "\(s) hint \(h.key)")
            }
        }
    }
    @Test func homeKeys() {
        #expect(KeyMap.command(for: .character("c"), on: .home) == .openCull)
        #expect(KeyMap.command(for: .character("R"), on: .home) == .openLibrary)
        #expect(KeyMap.command(for: .character("l"), on: .home) == .openLibrary)
        #expect(KeyMap.command(for: .character("x"), on: .home) == nil)
        #expect(KeyMap.command(for: .escape, on: .picker) == .goHome)
        #expect(KeyMap.command(for: .escape, on: .viewer) == .goHome)
        #expect(KeyMap.command(for: .escape, on: .zoom) == .close)              // Esc still backs out one level
        let keys: [String: Key] = ["←": .left, "→": .right, "Space": .space, "Esc": .escape]
        for s in [Screen.home, .picker, .viewer] {
            for h in KeyMap.hints(for: s) {
                #expect(KeyMap.command(for: keys[h.key] ?? .character(Character(h.key.lowercased())), on: s) != nil)
            }
        }
    }
}
