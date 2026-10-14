import SwiftUI

/// Position, reject count, burst badge and filename of the current photo.
struct StatusBar: View {
    let index: Int
    let total: Int
    let rejectCount: Int
    let burst: (index: Int, count: Int)?
    let filename: String

    private static let height: CGFloat = 24
    private static let spacing: CGFloat = 16

    var body: some View {
        HStack(spacing: Self.spacing) {
            Text("\(index + 1) / \(total)").monospacedDigit()
            Text("\(rejectCount) rejected").foregroundStyle(rejectCount > 0 ? .red : .secondary)
            if let burst { Text("\(burst.index)/\(burst.count) in burst") }
            Spacer()
            Text(filename).foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(.horizontal)
        .frame(minHeight: Self.height)
        .background(Color(white: 0.12))
    }
}
