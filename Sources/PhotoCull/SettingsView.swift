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
            PCSection(transfer: model.transfer)
            LibrarySettingsSection(library: model.library)
        }
        .formStyle(.grouped)
        .frame(width: 480)
    }
}

/// Settings › Library: the PC (through Settings › PC's ssh host) or a folder on this Mac.
struct LibrarySettingsSection: View {
    let library: LibraryModel
    @AppStorage("libraryOnPC") private var isOnPC = true
    @AppStorage("libraryPCFolder") private var pcFolder = ""

    var body: some View {
        Section("Library") {
            Text("The folder holding your dated photo folders. Recolored copies go in a "
                 + "\(LibraryScanner.editSuffix) sibling of each folder.").foregroundStyle(.secondary)
            Picker("Location", selection: $isOnPC) {
                Text("PC").tag(true)
                Text("This Mac").tag(false)
            }
            .pickerStyle(.segmented)
            .onChange(of: isOnPC) { library.locationChanged() }
            if isOnPC {
                TextField("Folder on PC", text: $pcFolder, prompt: Text(TransferModel.target().root))
                    .onSubmit(library.locationChanged)
                Text("Empty uses Settings › PC's folder. Tiles and previews are made on the PC; Return applies.")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent("Folder", value: library.rootPath ?? "Not set")
                Button("Choose…", action: library.chooseRoot)
            }
        }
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

/// Settings › PC: where keepers are sent. Changes apply the next time a card opens.
struct PCSection: View {
    let transfer: TransferModel
    @AppStorage("pcHost") private var host = defaultPCHost
    @AppStorage("pcRoot") private var root = defaultPCRoot

    var body: some View {
        Section("PC") {
            Text("Keepers and videos are sent to <folder>\\<card folder>\\<year>\\<date> over ssh while you cull. "
                 + "Changes apply the next time a card opens.").foregroundStyle(.secondary)
            TextField("ssh host", text: $host)
            TextField("Folder", text: $root)
            HStack {
                Button("Test") { transfer.test(host: host, root: root) }
                if let result = transfer.testResult { Text(result).foregroundStyle(.secondary).lineLimit(2) }
            }
            if let p = transfer.progress {
                LabeledContent("Now", value: "\(p.streams) streams · " + String(format: "%.1f MB/s", p.bytesPerSecond / 1e6))
            }
        }
    }
}
