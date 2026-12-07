import AppKit
import PhotoCullCore
import SwiftUI

/// Looks: drop photos from the grid on a row to give them that look ("None" clears). Drop an image file on
/// "New look", or click it, to learn a look from a reference. Right-click: rename, relearn, delete.
struct LookSidebar: View {
    let model: LibraryModel

    static let noneTarget = "none"
    static let newTarget = "new"
    private static let thumbSize: CGFloat = 34
    private static let rowCorner: CGFloat = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("LOOKS").font(LibraryStyle.mono).foregroundStyle(.secondary)
                .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 8)
            ScrollView {
                VStack(spacing: 2) {
                    noneRow
                    ForEach(model.looks.looks) { lookRow($0) }
                }
                .padding(.horizontal, 8)
            }
            Divider()
            newLookRow.padding(8)
        }
        .background(LibraryStyle.surface)
    }

    private var noneRow: some View {
        row(target: Self.noneTarget) {
            RoundedRectangle(cornerRadius: 3).strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                .frame(width: Self.thumbSize, height: Self.thumbSize)
            Text("None")
            Spacer()
        }
        .dropDestination(for: String.self) { items, _ in model.drop(items, on: nil) } isTargeted: {
            target(Self.noneTarget, $0)
        }
    }

    private func lookRow(_ look: Look) -> some View {
        row(target: look.id.uuidString) {
            thumbnail(look)
            Text(look.name).lineLimit(1).truncationMode(.tail)
            Spacer()
            Text("\(model.looks.count(of: look.id))").font(LibraryStyle.mono).foregroundStyle(.secondary)
        }
        .onTapGesture(count: 2) { model.rename(look.id) }
        .contextMenu {
            Button("Rename…") { model.rename(look.id) }
            Button("Relearn from Image…") { model.chooseReference(relearning: look.id) }
            Divider()
            Button("Delete", role: .destructive) { model.delete(look.id) }
        }
        .dropDestination(for: String.self) { items, _ in model.drop(items, on: look.id) } isTargeted: {
            target(look.id.uuidString, $0)
        }
        .help("v\(look.version) · drop photos here to give them this look")
    }

    private var newLookRow: some View {
        Button { model.chooseReference() } label: {
            row(target: Self.newTarget) {
                Image(systemName: "plus").frame(width: Self.thumbSize, height: Self.thumbSize)
                VStack(alignment: .leading, spacing: 1) {
                    Text("New look")
                    Text("click or drop a reference image").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .dropDestination(for: URL.self) { urls, _ in
            urls.forEach { model.learn(from: $0) }
            return !urls.isEmpty
        } isTargeted: { target(Self.newTarget, $0) }
    }

    private func row(target: String, @ViewBuilder _ content: () -> some View) -> some View {
        let isTargeted = model.dropTarget == target
        return HStack(spacing: 10) { content() }
            .padding(6)
            .background(isTargeted ? LibraryStyle.amber.opacity(0.22) : .clear,
                        in: RoundedRectangle(cornerRadius: Self.rowCorner))
            .overlay {
                RoundedRectangle(cornerRadius: Self.rowCorner)
                    .strokeBorder(isTargeted ? LibraryStyle.amber : .clear, lineWidth: 1.5)
            }
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.12), value: isTargeted)
    }

    private func thumbnail(_ look: Look) -> some View {
        Group {
            if let image = NSImage(data: look.thumbnail) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                LibraryStyle.raised
            }
        }
        .frame(width: Self.thumbSize, height: Self.thumbSize)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }

    private func target(_ id: String, _ isTargeted: Bool) {
        if isTargeted { model.dropTarget = id } else if model.dropTarget == id { model.dropTarget = nil }
    }
}
