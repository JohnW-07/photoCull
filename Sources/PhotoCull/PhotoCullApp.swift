import AppKit
import SwiftUI
import PhotoCullCore

@main
struct PhotoCullApp: App {
    // One model for the app's lifetime. Not `@State`: SwiftUI's macro plugin is absent without Xcode.
    private static let model = AppModel()
    private static let options = LaunchOptions(CommandLine.arguments)

    var body: some Scene {
        Window("photoCull", id: "main") {
            RootView(model: Self.model).task { Self.launch() }
        }
        .defaultSize(width: 1200, height: 800)
        Settings { SettingsView(model: Self.model) }
    }

    @MainActor private static func launch() {
        if let dcim = options.benchDCIM { return Bench.start(model: model, dcim: dcim, flips: options.flips, upload: options.isUploadBench) }
        model.pinnedVolume = options.cardVolume
        model.start()
    }
}

/// `--bench <dcim-path> [--flips N] [--upload]` and `--card <volume-path>`; anything else is ignored.
/// `--upload` sends to the PC (Settings › PC) during the bench to measure flips under upload; without it the bench sends nothing.
/// A present flag with no value yields "" (bench: no DCIM, exit 2; card: pinned to nothing).
struct LaunchOptions {
    static let defaultFlips = 100

    let benchDCIM: String?
    let flips: Int
    let cardVolume: String?
    let isUploadBench: Bool

    init(_ arguments: [String]) {
        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag) else { return nil }
            return index + 1 < arguments.count ? arguments[index + 1] : ""
        }
        benchDCIM = value(after: "--bench")
        flips = value(after: "--flips").flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil } ?? Self.defaultFlips
        cardVolume = value(after: "--card")
        isUploadBench = arguments.contains("--upload")
    }
}

/// Picker, message or viewer above the status and hint bars, with banners on top.
struct RootView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) { BannerStack(banners: model.isHome ? [] : model.banners + model.transfer.banners) }
                .overlay {
                    if let toast = model.compare.toast ?? model.meter.edgeToast ?? model.transfer.toast { ToastView(text: toast).transition(.opacity) }
                }
                .animation(.easeInOut(duration: 0.2), value: model.meter.edgeToast)
                .animation(.easeInOut(duration: 0.2), value: model.transfer.toast)
            if let shot = model.state.current, !model.library.isActive, !model.isHome {
                StatusBar(index: model.state.index, total: model.state.shots.count,
                          rejectCount: model.state.rejects.count, burst: model.burstPosition,
                          filename: shot.primary.lastPathComponent)
            }
            HintBar(hints: KeyMap.hints(for: model.screen),
                    emptyText: model.cards.isEmpty ? "Insert an SD card" : "Click a card to open")
        }
        .background(Color.black)
        .modifier(SplashOverlay(progress: model.loading, onRetry: model.retryLoading, onBack: model.closeCard))
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var content: some View {
        if model.library.isActive {
            LibraryView(model: model.library)
        } else if model.isHome {
            HomeView(model: model)
        } else if model.card == nil, !model.cards.isEmpty {
            CardPickerView(cards: model.cards) { card in Task { await model.open(card) } }
        } else if model.card == nil {
            message("Insert an SD card")
        } else if model.review.isActive {
            ReviewView(model: model)   // before the no-photos check: review stays open after deleting every shot
        } else if model.state.current == nil {
            message(model.isScanning ? "Reading card…" : "No photos to show")
        } else if model.compare.isActive {
            CompareView(model: model)
        } else {
            PhotoView(model: model)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.title2).foregroundStyle(.secondary)
    }
}

/// Stacked one-line notices (locked card, unmatched rejects, ejected, no photos).
struct BannerStack: View {
    let banners: [String]

    var body: some View {
        VStack(spacing: 4) {
            ForEach(banners, id: \.self) { banner in
                Text(banner)
                    .font(.callout)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.orange.opacity(0.85), in: Capsule())
                    .foregroundStyle(.black)
            }
        }
        .padding(.top, 8)
    }
}

/// A keyDown/keyUp event as a `Key` (arrows, Space, Esc by key code; else the first character).
/// Other ⌘/⌃/⌥ combinations are nil so system shortcuts pass through. Arrows carry .function/.numericPad, so
/// only these three modifiers are tested.
struct KeyInput {
    let key: Key
    let isDown: Bool
    let isRepeat: Bool

    private static let keyCodes: [UInt16: Key] = [123: .left, 124: .right, 49: .space, 53: .escape]
    private static let shortcutModifiers: NSEvent.ModifierFlags = [.command, .control, .option]

    init?(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(Self.shortcutModifiers)
        if !modifiers.isEmpty { return nil }
        else if let mapped = Self.keyCodes[event.keyCode] { key = mapped }
        else if let char = event.charactersIgnoringModifiers?.first { key = .character(char) }
        else { return nil }
        (isDown, isRepeat) = (event.type == .keyDown, event.isARepeat)
    }
}
