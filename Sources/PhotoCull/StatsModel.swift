import Foundation
import Observation
import PhotoCullCore

private let edgeToastDuration = Duration.milliseconds(1200)

/// An end-of-card nudge; a new `id` replays the animation.
struct EdgeBump: Equatable {
    let id: Int
    let direction: Direction
}

/// Stats column, the learned cache window and the end-of-card effect.
/// The window and the column's visibility persist in UserDefaults unless `--bench` turned persistence off.
@MainActor @Observable
final class StatsModel {
    private enum DefaultsKey {
        static let ahead = "cacheWindowAhead", behind = "cacheWindowBehind", isHidden = "statsHidden"
    }

    private(set) var stats = CullStats()
    private(set) var window: AdaptiveWindow
    private(set) var maxImages = AdaptiveWindow.initial.capacity
    private(set) var isVisible: Bool
    private(set) var edge: EdgeBump?
    private(set) var edgeToast: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isPersistent = true
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let (ahead, behind) = (defaults.integer(forKey: DefaultsKey.ahead), defaults.integer(forKey: DefaultsKey.behind))
        window = ahead > 0 ? AdaptiveWindow(ahead: ahead, behind: behind) : .initial
        isVisible = !defaults.bool(forKey: DefaultsKey.isHidden)
    }

    /// `--bench`: start from the burst window and write nothing.
    func disablePersistence() { (isPersistent, window) = (false, .initial) }

    /// Card open: fresh counters; the learned window clamped to this screen's cap.
    func begin(maxImages: Int) -> AdaptiveWindow {
        (stats, self.maxImages) = (CullStats(), maxImages)
        window = window.clamped(maxImages: maxImages)
        return window
    }

    func pressed(index: Int) { stats = stats.pressed(at: .now, index: index) }

    /// True when this landing starts a run of misses.
    func landed(isFull: Bool) -> Bool {
        let (next, startsMissRun) = stats.landed(isFull: isFull)
        stats = next
        return startsMissRun
    }

    /// One step larger; nil at the cap.
    func grow() -> AdaptiveWindow? {
        let grown = window.grown(maxImages: maxImages)
        guard grown != window else { return nil }
        setWindow(grown)
        return grown
    }

    func resetWindow() { setWindow(.initial) }

    func toggleVisible() {
        isVisible.toggle()
        if isPersistent { defaults.set(!isVisible, forKey: DefaultsKey.isHidden) }
    }

    func bump(_ direction: Direction) {
        edge = EdgeBump(id: (edge?.id ?? 0) + 1, direction: direction)
        edgeToast = direction == .forward ? "End of card · R to review" : "Start of card"
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: edgeToastDuration)
            guard !Task.isCancelled else { return }
            self?.edgeToast = nil
        }
    }

    private func setWindow(_ new: AdaptiveWindow) {
        window = new
        guard isPersistent else { return }
        defaults.set(new.ahead, forKey: DefaultsKey.ahead)
        defaults.set(new.behind, forKey: DefaultsKey.behind)
    }
}
