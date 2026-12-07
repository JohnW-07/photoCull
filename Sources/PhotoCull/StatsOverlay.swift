import PhotoCullCore
import SwiftUI

private let refreshInterval: TimeInterval = 1
private let rowSpacing: CGFloat = 10
private let barHeight: CGFloat = 4
private let width: CGFloat = 168
private let backgroundOpacity = 0.55

/// Stats column in the viewer's left margin. S hides it; zoom, compare and review never show it.
struct StatsOverlay: View {
    let model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: refreshInterval)) { context in
            VStack(alignment: .leading, spacing: rowSpacing) { rows(now: context.date) }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .padding(12)
                .frame(width: width, alignment: .leading)
                .background(.black.opacity(backgroundOpacity), in: RoundedRectangle(cornerRadius: 8))
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private func rows(now: Date) -> some View {
        let (state, stats) = (model.state, model.meter.stats)
        let (index, total) = (state.index, state.shots.count)
        let seen = state.shots.prefix(index + 1)
        let rejected = seen.filter { state.rejects.contains($0.id) }.count
        row("Card", "\(index + 1) / \(total) · \(percent(Double(index + 1) / Double(max(total, 1))))")
        ProgressView(value: Double(index + 1), total: Double(max(total, 1))).tint(.white)
        row("Kept · rejected", "\(seen.count - rejected) · \(rejected)")
        RatioBar(kept: seen.count - rejected, rejected: rejected)
        row("To free", ReviewModel.sizeText(state.rejectedShots))
        row("Pace", stats.photosPerMinute(index: index, now: now).map { "\(Int($0.rounded())) / min" } ?? "—")
        row("Time left", stats.minutesLeft(index: index, total: total, now: now).map(minutesText) ?? "—")
        row("Full-res", stats.hitRate.map(percent) ?? "—")
        row("Cache", "\(model.meter.window.capacity) photos")
        row("Keys", "\(stats.keystrokes)")
        if let upload = model.transfer.progress { transferRows(upload) }
    }

    /// Send to PC: keepers sent, what's left, streams and speed.
    @ViewBuilder private func transferRows(_ p: UploadProgress) -> some View {
        row("↑ PC", "\(p.sentKeepers) / \(p.totalKeepers) sent")
        ProgressView(value: Double(p.sentKeepers), total: Double(max(p.totalKeepers, 1))).tint(.cyan)
        row("Left", p.isDone ? "done ✓" : leftText(p))
        row("Streams", "\(p.streams) · " + (p.bytesPerSecond > 0 ? String(format: "%.1f MB/s", p.bytesPerSecond / 1e6) : "—"))
        if !p.failedIDs.isEmpty { row("Failed", "\(p.failedIDs.count)") }
        if p.pendingRemoteDeletes > 0 { row("PC deletes", "\(p.pendingRemoteDeletes) waiting") }
    }

    private func leftText(_ p: UploadProgress) -> String {
        let size = ByteCountFormatter.string(fromByteCount: p.bytesLeft, countStyle: .file)
        guard p.bytesPerSecond > 0 else { return size }
        return size + " · ~" + minutesText(Double(p.bytesLeft) / p.bytesPerSecond / 60)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(.secondary); Spacer(); Text(value) }
    }

    private func percent(_ fraction: Double) -> String { "\(Int((fraction * 100).rounded()))%" }

    private func minutesText(_ minutes: Double) -> String {
        minutes < 1 ? "< 1 min" : minutes < 60 ? "\(Int(minutes.rounded())) min"
            : "\(Int(minutes) / 60) h \(Int(minutes) % 60) min"
    }
}

/// Green kept / red rejected, proportional; gray before anything is seen.
private struct RatioBar: View {
    let kept: Int
    let rejected: Int

    var body: some View {
        GeometryReader { geometry in
            let total = max(kept + rejected, 1)
            HStack(spacing: 0) {
                Rectangle().fill(.green).frame(width: geometry.size.width * CGFloat(kept) / CGFloat(total))
                Rectangle().fill(.red)
            }
        }
        .frame(height: barHeight)
        .clipShape(Capsule())
    }
}
