import PhotoCullCore
import SwiftUI

/// Loading splash: a spinning ring, the name and a step checklist. A failed step
/// stops the ring, turns it red and shows a hint with retry/back.
struct SplashView: View {
    let progress: LoadProgress
    let onRetry: () -> Void
    let onBack: () -> Void

    nonisolated static let amber = Color(red: 0.94, green: 0.64, blue: 0.23)
    private static let red = Color(red: 0.88, green: 0.35, blue: 0.30)
    private static let glyph: [StepStatus: String] = [.ok: "✓", .run: "◌", .fail: "✕", .wait: "·"]
    private static let labelWidth: CGFloat = 120
    private static let detailWidth: CGFloat = 260

    var body: some View {
        let isHalted = progress.failed != nil
        VStack(spacing: 18) {
            SpinnerRing(color: isHalted ? Self.red : Self.amber, isSpinning: !isHalted)
            Text("photoCull").font(.system(size: 24, weight: .medium, design: .monospaced))
            VStack(alignment: .leading, spacing: 3) {
                ForEach(progress.steps) { row($0) }
            }
            .font(.system(.body, design: .monospaced))
            Text(progress.hint).foregroundStyle(isHalted ? Self.red : .secondary).frame(minHeight: 18)
            if isHalted {
                HStack(spacing: 16) {
                    Button("Retry", action: onRetry).keyboardShortcut(.defaultAction)
                    Button("Back", action: onBack).keyboardShortcut(.cancelAction)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private func row(_ step: LoadStep) -> some View {
        HStack(spacing: 10) {
            Text(Self.glyph[step.status] ?? "·")
                .foregroundStyle(step.status == .fail ? Self.red : step.status == .wait ? .secondary : Self.amber)
                .phaseAnimator([1.0, 0.3]) { glyph, opacity in glyph.opacity(step.status == .run ? opacity : 1) }
            Text(step.label).frame(width: Self.labelWidth, alignment: .leading)
                .foregroundStyle(step.status == .wait ? .secondary : step.status == .fail ? Self.red : .primary)
            Text(step.detail).lineLimit(1).truncationMode(.middle).frame(width: Self.detailWidth, alignment: .leading)
                .foregroundStyle(step.status == .fail ? Self.red : .secondary)
        }
    }
}

/// A dim track with a short amber arc that turns once per 1.1 s; static under Reduce Motion.
struct SpinnerRing: View {
    let color: Color
    let isSpinning: Bool

    @Environment(\.accessibilityReduceMotion) private var isReduceMotion
    private static let size: CGFloat = 52
    private static let lineWidth: CGFloat = 3.5
    private static let period = 1.1

    var body: some View {
        // TimelineView, not @State + repeatForever: SwiftUI's macro plugin is absent without Xcode.
        TimelineView(.animation(paused: !isSpinning || isReduceMotion)) { context in
            let turns = context.date.timeIntervalSinceReferenceDate / Self.period
            ZStack {
                Circle().stroke(Color(white: 0.2), lineWidth: Self.lineWidth)
                Circle().trim(from: 0, to: isSpinning ? 0.2 : 1)
                    .stroke(color, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(isSpinning ? (turns - turns.rounded(.down)) * 360 : 0))
            }
        }
        .frame(width: Self.size, height: Self.size)
    }
}

/// The splash over its content; leaving fades it with a 1.5 % grow over 250 ms, or instantly under Reduce Motion.
struct SplashOverlay: ViewModifier {
    let progress: LoadProgress?
    let onRetry: () -> Void
    let onBack: () -> Void

    @Environment(\.accessibilityReduceMotion) private var isReduceMotion
    private static let fade = 0.25

    func body(content: Content) -> some View {
        content.overlay {
            if let progress {
                SplashView(progress: progress, onRetry: onRetry, onBack: onBack)
                    .transition(isReduceMotion ? .identity : .opacity.combined(with: .scale(scale: 1.015)))
            }
        }
        .animation(isReduceMotion ? nil : .easeOut(duration: Self.fade), value: progress == nil)
    }
}
