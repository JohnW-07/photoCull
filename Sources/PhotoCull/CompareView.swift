import PhotoCullCore
import SwiftUI

/// Burst compare: the page of ≤ 4 tiles (1×2, 1×3 or 2×2). Click selects a tile.
struct CompareView: View {
    let model: AppModel

    private static let spacing: CGFloat = 4
    private static let gridColumns = 2   // 4 tiles → 2×2; fewer → one row

    var body: some View {
        let page = model.compare.page
        let columns = page.count > Self.gridColumns + 1 ? Self.gridColumns : max(page.count, 1)
        VStack(spacing: Self.spacing) {
            ForEach(Array(stride(from: 0, to: page.count, by: columns)), id: \.self) { start in
                HStack(spacing: Self.spacing) {
                    ForEach(page[start..<min(start + columns, page.count)], id: \.self, content: tile)
                }
            }
        }
        .padding(Self.spacing)
    }

    private func tile(_ id: Shot.ID) -> some View {
        CompareTile(image: model.compare.images[id], isUnavailable: model.compare.unavailable.contains(id),
                    filename: model.compare.filename(for: id),
                    isSelected: model.state.current?.id == id, isRejected: model.state.rejects.contains(id))
            .onTapGesture { model.selectInCompare(id) }
    }
}

/// One shot, GPU-scaled to fit: dimmed with a red tag when rejected, a highlight border when selected.
struct CompareTile: View {
    let image: CGImage?
    let isUnavailable: Bool
    let filename: String
    let isSelected: Bool
    let isRejected: Bool

    private static let selectedBorderWidth: CGFloat = 4
    private static let rejectedOpacity = 0.35
    private static let labelPadding: CGFloat = 8
    private static let labelBackgroundOpacity = 0.55

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                    .opacity(isRejected ? Self.rejectedOpacity : 1)
            } else if isUnavailable {
                Text("No preview").font(.callout).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomLeading) {
            label(filename, font: .caption, background: .black.opacity(Self.labelBackgroundOpacity))
        }
        .overlay(alignment: .topTrailing) {
            if isRejected { label("REJECTED", font: .headline.monospaced(), background: .red) }
        }
        .overlay {
            if isSelected { Rectangle().strokeBorder(Color.accentColor, lineWidth: Self.selectedBorderWidth) }
        }
        .contentShape(Rectangle())
    }

    private func label(_ text: String, font: Font, background: Color) -> some View {
        Text(text)
            .font(font)
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(background, in: RoundedRectangle(cornerRadius: 4))
            .padding(Self.labelPadding)
    }
}

/// Short non-blocking notice centered over the content; the model removes it after its duration.
struct ToastView: View {
    let text: String

    private static let backgroundOpacity = 0.75

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.black.opacity(Self.backgroundOpacity), in: Capsule())
            .allowsHitTesting(false)
    }
}
