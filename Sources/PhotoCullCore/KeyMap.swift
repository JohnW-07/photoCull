import Foundation

public enum Screen: Sendable, Equatable { case home, picker, viewer, zoom, compare, review, library, libraryPhoto }
public enum Key: Sendable, Equatable, Hashable { case left, right, space, escape, character(Character) }
public enum Command: Sendable, Equatable {
    case previous, next, toggleReject, undo, toggleZoom, toggleInfo, toggleStats
    case openCompare, keepOnlySelection, openReview, close
    case openLibrary, showOriginal   // library; showOriginal is held: key-up ends it
    case openCull, goHome            // home
}
public struct KeyHint: Sendable, Equatable { public let key: String; public let label: String }

public enum KeyMap {
    // MARK: - Bindings per Screen

    private static let viewerBindings: [Key: Command] = [
        .left: .previous,
        .right: .next,
        .character("x"): .toggleReject,
        .character("X"): .toggleReject,
        .character("z"): .undo,
        .character("Z"): .undo,
        .space: .toggleZoom,
        .character("i"): .toggleInfo,
        .character("I"): .toggleInfo,
        .character("c"): .openCompare,
        .character("C"): .openCompare,
        .character("r"): .openReview,
        .character("R"): .openReview,
        .character("s"): .toggleStats,
        .character("S"): .toggleStats,
        .character("l"): .openLibrary,
        .character("L"): .openLibrary,
        .escape: .goHome,
    ]

    private static let zoomBindings: [Key: Command] = [
        .left: .previous,
        .right: .next,
        .character("x"): .toggleReject,
        .character("X"): .toggleReject,
        .character("z"): .undo,
        .character("Z"): .undo,
        .space: .toggleZoom,
        .character("i"): .toggleInfo,
        .character("I"): .toggleInfo,
        .escape: .close,
    ]

    private static let compareBindings: [Key: Command] = [
        .left: .previous,
        .right: .next,
        .character("x"): .toggleReject,
        .character("X"): .toggleReject,
        .character("z"): .undo,
        .character("Z"): .undo,
        .character("c"): .close,
        .character("C"): .close,
        .character("v"): .keepOnlySelection,
        .character("V"): .keepOnlySelection,
        .escape: .close,
    ]

    private static let reviewBindings: [Key: Command] = [
        .character("z"): .undo,
        .character("Z"): .undo,
        .character("r"): .close,
        .character("R"): .close,
        .escape: .close,
    ]

    private static let pickerBindings: [Key: Command] = [
        .character("l"): .openLibrary,
        .character("L"): .openLibrary,
        .escape: .goHome,
    ]

    private static let homeBindings: [Key: Command] = [
        .character("c"): .openCull,
        .character("C"): .openCull,
        .character("r"): .openLibrary,
        .character("R"): .openLibrary,
        .character("l"): .openLibrary,
        .character("L"): .openLibrary,
    ]

    private static let libraryBindings: [Key: Command] = [
        .space: .toggleZoom,
        .escape: .close,
    ]

    private static let libraryPhotoBindings: [Key: Command] = [
        .left: .previous,
        .right: .next,
        .character("\\"): .showOriginal,
        .space: .close,
        .escape: .close,
    ]

    // MARK: - Hints per Screen

    private static let viewerHints: [KeyHint] = [
        KeyHint(key: "←", label: "prev"),
        KeyHint(key: "→", label: "next"),
        KeyHint(key: "X", label: "toggle reject"),
        KeyHint(key: "Z", label: "undo"),
        KeyHint(key: "Space", label: "zoom"),
        KeyHint(key: "I", label: "info"),
        KeyHint(key: "C", label: "compare"),
        KeyHint(key: "R", label: "review"),
        KeyHint(key: "S", label: "stats"),
        KeyHint(key: "L", label: "library"),
        KeyHint(key: "Esc", label: "home"),
    ]

    private static let zoomHints: [KeyHint] = [
        KeyHint(key: "←", label: "prev"),
        KeyHint(key: "→", label: "next"),
        KeyHint(key: "X", label: "toggle reject"),
        KeyHint(key: "Z", label: "undo"),
        KeyHint(key: "Space", label: "zoom"),
        KeyHint(key: "I", label: "info"),
        KeyHint(key: "Esc", label: "close"),
    ]

    private static let compareHints: [KeyHint] = [
        KeyHint(key: "←", label: "prev"),
        KeyHint(key: "→", label: "next"),
        KeyHint(key: "X", label: "toggle reject"),
        KeyHint(key: "Z", label: "undo"),
        KeyHint(key: "C", label: "close"),
        KeyHint(key: "V", label: "keep only"),
        KeyHint(key: "Esc", label: "close"),
    ]

    private static let reviewHints: [KeyHint] = [
        KeyHint(key: "Z", label: "undo"),
        KeyHint(key: "R", label: "close"),
        KeyHint(key: "Esc", label: "close"),
    ]

    private static let pickerHints: [KeyHint] = [
        KeyHint(key: "L", label: "library"),
        KeyHint(key: "Esc", label: "home"),
    ]

    private static let homeHints: [KeyHint] = [
        KeyHint(key: "C", label: "cull"),
        KeyHint(key: "R", label: "recolor"),
    ]

    private static let libraryHints: [KeyHint] = [
        KeyHint(key: "Space", label: "open"),
        KeyHint(key: "Esc", label: "close"),
    ]

    private static let libraryPhotoHints: [KeyHint] = [
        KeyHint(key: "←", label: "prev"),
        KeyHint(key: "→", label: "next"),
        KeyHint(key: "\\", label: "hold for original"),
        KeyHint(key: "Esc", label: "back to grid"),
    ]

    // MARK: - Public API

    public static func command(for key: Key, on screen: Screen) -> Command? {
        switch screen {
        case .home:
            return homeBindings[key]
        case .picker:
            return pickerBindings[key]
        case .viewer:
            return viewerBindings[key]
        case .zoom:
            return zoomBindings[key]
        case .compare:
            return compareBindings[key]
        case .review:
            return reviewBindings[key]
        case .library:
            return libraryBindings[key]
        case .libraryPhoto:
            return libraryPhotoBindings[key]
        }
    }

    public static func hints(for screen: Screen) -> [KeyHint] {
        switch screen {
        case .home:
            return homeHints
        case .picker:
            return pickerHints
        case .viewer:
            return viewerHints
        case .zoom:
            return zoomHints
        case .compare:
            return compareHints
        case .review:
            return reviewHints
        case .library:
            return libraryHints
        case .libraryPhoto:
            return libraryPhotoHints
        }
    }
}
