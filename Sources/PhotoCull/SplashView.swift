import PhotoCullCore
import SwiftUI

/// App palette: warm near-black, amber, muted sand.
enum Theme {
    static let base = Color(red: 0x12 / 255, green: 0x11 / 255, blue: 0x0E / 255)      // #12110e
    static let line = Color(red: 0x2E / 255, green: 0x2A / 255, blue: 0x23 / 255)      // #2e2a23
    static let text = Color(red: 0xD8 / 255, green: 0xD0 / 255, blue: 0xBF / 255)      // #d8d0bf
    static let mute = Color(red: 0x6D / 255, green: 0x66 / 255, blue: 0x5A / 255)      // #6d665a
    static let amber = Color(red: 0xF0 / 255, green: 0xA4 / 255, blue: 0x3A / 255)     // #f0a43a
    static let red = Color(red: 0xE0 / 255, green: 0x58 / 255, blue: 0x4C / 255)       // #e0584c
}

/// Loading splash: a spinning ring, the name and a step checklist. A failed step
/// stops the ring, turns it red and shows a hint with retry/back.
struct SplashView: View {
    let progress: LoadProgress
    let onRetry: () -> Void
    let onBack: () -> Void

    nonisolated static let amber = Theme.amber
    private static let red = Theme.red
    private static let glyph: [StepStatus: String] = [.ok: "✓", .run: "◌", .fail: "✕", .skip: "–", .wait: "·"]
    private static let labelWidth: CGFloat = 120
    private static let detailWidth: CGFloat = 260

    var body: some View {
        let isHalted = progress.failed != nil
        VStack(spacing: 18) {
            SpinnerRing(color: isHalted ? Self.red : Self.amber, isSpinning: !isHalted)
            Text("photoCull").font(.system(size: 24, weight: .medium, design: .monospaced)).tracking(-0.5)
                .foregroundStyle(Theme.text)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(progress.steps) { row($0) }
            }
            .font(.system(.body, design: .monospaced))
            Text(progress.hint).foregroundStyle(isHalted ? Self.red : Theme.mute).frame(minHeight: 18)
            if isHalted {
                HStack(spacing: 16) {
                    Button("Retry", action: onRetry).keyboardShortcut(.defaultAction)
                    Button("Back", action: onBack).keyboardShortcut(.cancelAction)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.base)
    }

    private func row(_ step: LoadStep) -> some View {
        HStack(spacing: 10) {
            let isDim = step.status == .wait || step.status == .skip
            Blink(isOn: step.status == .run) {
                Text(Self.glyph[step.status] ?? "·")
                    .foregroundStyle(step.status == .fail ? Self.red : isDim ? Theme.mute : Self.amber)
            }
            Text(step.label).frame(width: Self.labelWidth, alignment: .leading)
                .foregroundStyle(isDim ? Theme.mute : step.status == .fail ? Self.red : Theme.text)
            Text(step.detail).lineLimit(1).truncationMode(.middle).frame(width: Self.detailWidth, alignment: .leading)
                .foregroundStyle(step.status == .fail ? Self.red : Theme.mute)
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
    private static let arc = 0.25        // dasharray 32 of 126

    var body: some View {
        // TimelineView, not @State + repeatForever: SwiftUI's macro plugin is absent without Xcode.
        TimelineView(.animation(paused: !isSpinning || isReduceMotion)) { context in
            let turns = context.date.timeIntervalSinceReferenceDate / Self.period
            ZStack {
                Circle().stroke(Theme.line, lineWidth: Self.lineWidth)
                Circle().trim(from: 0, to: isSpinning ? Self.arc : 1)
                    .stroke(color, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(isSpinning ? (turns - turns.rounded(.down)) * 360 : 0))
            }
        }
        .frame(width: Self.size, height: Self.size)
    }
}

/// `blink 1s steps(2)`: a hard on/off between full and 25 % opacity; steady under Reduce Motion.
struct Blink<Content: View>: View {
    let isOn: Bool
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var isReduceMotion
    private static var period: Double { 1.0 }
    private static var dim: Double { 0.25 }

    var body: some View {
        TimelineView(.periodic(from: .now, by: Self.period / 2)) { context in
            let isDimPhase = Int(context.date.timeIntervalSinceReferenceDate / (Self.period / 2)) % 2 == 1
            content.opacity(isOn && !isReduceMotion && isDimPhase ? Self.dim : 1)
        }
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
                    .transition(isReduceMotion ? .identity                // there from the first frame, fades only out
                        : .asymmetric(insertion: .identity, removal: .opacity.combined(with: .scale(scale: 1.015))))
            }
        }
        .animation(isReduceMotion ? nil : .easeOut(duration: Self.fade), value: progress == nil)
    }
}
