import PhotoCullCore
import SwiftUI

/// Settings › Calibrate: runs `BurstCalibration` on the open card with its own cache. Reads only.
@MainActor @Observable
final class CalibrationModel {
    private(set) var isRunning = false
    private(set) var lines: [String] = []

    func run(shots: [Shot], current: Int, maxPixel: Int) {
        guard !isRunning, shots.count > 1 else { return }
        let start = Self.start(current: current, count: shots.count)
        isRunning = true
        lines = ["Calibrating from photo \(start + 1) of \(shots.count)…"]
        Task {
            let cache = PreviewCache(loader: ImageLoader(), ahead: CacheWindow.ahead, behind: CacheWindow.behind,
                                     workers: 1, maxPixel: maxPixel)
            let result = await BurstCalibration.run(cache: cache, shots: shots, from: start)
            lines = ["From photo \(start + 1) of \(shots.count)"] + result.summary
            isRunning = false
        }
    }

    /// Far from the viewer's window (its photos are decoded and likely in the OS file cache), with room for the
    /// burst and the refilled window after it.
    static func start(current: Int, count: Int) -> Int {
        min((current + count / 2) % count, max(count - 1 - 2 * CacheWindow.ahead, 0))
    }
}

extension AppModel {
    func calibrate() {
        calibration.run(shots: state.shots, current: state.index, maxPixel: Self.screenMaxPixel())
    }
}

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
            Section("Calibration") {
                Text("Times the open card: a cold cache fill, a \(CacheWindow.burstRate)/s × \(CacheWindow.burstSeconds) s "
                     + "burst, and the refill after it. Reads only, about 30 s. Don't flip while it runs.")
                    .foregroundStyle(.secondary)
                HStack {
                    Button(model.calibration.isRunning ? "Calibrating…" : "Calibrate") { model.calibrate() }
                        .disabled(model.calibration.isRunning || model.state.shots.count < 2)
                    if model.state.shots.count < 2 { Text("Open a card first").foregroundStyle(.secondary) }
                }
                ForEach(model.calibration.lines, id: \.self) { Text($0).monospacedDigit() }
            }
            CacheSection(meter: model.meter, onReset: model.resetCacheWindow)
        }
        .formStyle(.grouped)
        .frame(width: 480)
    }
}

/// Settings › Cache: the learned window, this card's misses and a reset to the burst window.
struct CacheSection: View {
    let meter: StatsModel
    let onReset: () -> Void

    var body: some View {
        let (window, stats, initial) = (meter.window, meter.stats, AdaptiveWindow.initial)
        Section("Cache") {
            Text("When a photo lands before its full-resolution image is ready, the window grows by "
                 + "\(AdaptiveWindow.step.ahead + AdaptiveWindow.step.behind) photos (up to \(meter.maxImages), "
                 + "a quarter of memory). The size is kept across launches.")
                .foregroundStyle(.secondary)
            LabeledContent("Window", value: "\(window.capacity) photos (\(window.ahead) ahead, \(window.behind) behind)")
            LabeledContent("This card", value: "\(stats.misses) misses in \(stats.landings) flips")
            Button("Reset to \(initial.capacity) photos", action: onReset).disabled(window == initial)
        }
        .monospacedDigit()
    }
}
