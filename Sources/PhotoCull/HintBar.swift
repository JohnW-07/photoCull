import PhotoCullCore
import SwiftUI

/// Always-visible key hints for the current screen: dim monospace keys with labels.
/// Screens without key bindings show `emptyText` as one dim line instead.
struct HintBar: View {
    let hints: [KeyHint]
    let emptyText: String

    private static let height: CGFloat = 26
    private static let spacing: CGFloat = 16

    var body: some View {
        HStack(spacing: Self.spacing) {
            if hints.isEmpty { Text(emptyText).font(.caption).foregroundStyle(.tertiary) }
            ForEach(hints, id: \.key) { hint in
                HStack(spacing: 4) {
                    Text(hint.key).font(.caption.monospaced()).foregroundStyle(.tertiary)
                    Text(hint.label).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.height)
        .background(Color(white: 0.08))
    }
}
