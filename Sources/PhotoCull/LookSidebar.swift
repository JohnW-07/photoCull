import AppKit
import PhotoCullCore
import SwiftUI

/// Looks: click a row, or drop photos on it, to give the selection that look ("None" clears).
/// The selection's shared look is tinted. Favorites sort first.
/// Bottom: clone hues from an image (click or drop), add a preset palette, or match an image's grade (click or drop).
/// Right-click a look: favorite, rename, edit palette, relearn, delete.
struct LookSidebar: View {
    let model: LibraryModel

    static let noneTarget = "none"
    static let paletteTarget = "palette"
    static let gradeTarget = "grade"
    private static let thumbSize: CGFloat = 34
    private static let rowCorner: CGFloat = 5

    var body: some View {
        let current = model.selectionLookID
        VStack(alignment: .leading, spacing: 0) {
            Text("LOOKS").font(LibraryStyle.mono).foregroundStyle(.secondary)
                .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 8)
            ScrollView {
                VStack(spacing: 2) {
                    noneRow(isCurrent: current == .some(nil))
                    ForEach(model.looks.sortedLooks) { lookRow($0, isCurrent: current == .some($0.id)) }
                }
                .padding(.horizontal, 8)
            }
            Divider()
            VStack(spacing: 2) {
                newRow(.palette, target: Self.paletteTarget, icon: "eyedropper.halffull", title: "Clone hues",
                       detail: "click, drop or ⌘V an image")
                presetsRow
                newRow(.grade, target: Self.gradeTarget, icon: "camera.filters", title: "Match grade",
                       detail: "click or drop an image")
            }
            .padding(8)
        }
        .background(LibraryStyle.surface)
    }

    private func noneRow(isCurrent: Bool) -> some View {
        row(target: Self.noneTarget, isCurrent: isCurrent) {
            RoundedRectangle(cornerRadius: 3).strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                .frame(width: Self.thumbSize, height: Self.thumbSize)
            Text("None")
            Spacer()
        }
        .onTapGesture { model.assignToSelection(nil) }
        .dropDestination(for: String.self) { items, _ in model.drop(items, on: nil) } isTargeted: {
            target(Self.noneTarget, $0)
        }
        .help("Click to clear the selected photos’ look, or drop photos here")
    }

    private func lookRow(_ look: Look, isCurrent: Bool) -> some View {
        row(target: look.id.uuidString, isCurrent: isCurrent) {
            thumbnail(look)
            VStack(alignment: .leading, spacing: 3) {
                Text(look.name).lineLimit(1).truncationMode(.tail)
                if case .palette(let swatches) = look.recipe {
                    SwatchStrip(swatches: swatches).frame(height: 6).clipShape(RoundedRectangle(cornerRadius: 2))
                }
            }
            Spacer(minLength: 4)
            Button { model.toggleFavorite(look.id) } label: {
                Image(systemName: look.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(look.isFavorite ? LibraryStyle.amber : Color.secondary.opacity(0.5))
            }
            .buttonStyle(.plain)
            .help(look.isFavorite ? "Unfavorite" : "Favorite: keep it at the top")
            Text("\(model.looks.count(of: look.id))").font(LibraryStyle.mono).foregroundStyle(.secondary)
        }
        .onTapGesture { model.assignToSelection(look.id) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.rename(look.id) })
        .contextMenu { menu(look) }
        .dropDestination(for: String.self) { items, _ in model.drop(items, on: look.id) } isTargeted: {
            target(look.id.uuidString, $0)
        }
        .popover(isPresented: editorBinding(look.id), arrowEdge: .trailing) { PaletteEditor(model: model, lookID: look.id) }
        .help("v\(look.version) · click to give the selected photos this look, or drop photos here · double-click to rename")
    }

    @ViewBuilder private func menu(_ look: Look) -> some View {
        Button(look.isFavorite ? "Unfavorite" : "Favorite") { model.toggleFavorite(look.id) }
        Button("Rename…") { model.rename(look.id) }
        switch look.recipe {
        case .palette:
            Button("Edit Palette…") { model.startEditingPalette(look.id) }
            Button("Clone Hues from Image…") { model.chooseReference(.palette, relearning: look.id) }
        case .grade:
            Button("Relearn from Image…") { model.chooseReference(.grade, relearning: look.id) }
        }
        Divider()
        Button("Delete", role: .destructive) { model.delete(look.id) }
    }

    private func newRow(_ kind: LookKind, target: String, icon: String, title: String, detail: String) -> some View {
        Button { model.chooseReference(kind) } label: {
            row(target: target) { label(icon: icon, title: title, detail: detail) }
        }
        .buttonStyle(.plain)
        .dropDestination(for: URL.self) { urls, _ in
            urls.forEach { model.learn(kind, from: $0) }
            return !urls.isEmpty
        } isTargeted: { self.target(target, $0) }
    }

    private var presetsRow: some View {
        Button { model.isShowingPresets = true } label: {
            row(target: "presets") { label(icon: "swatchpalette", title: "Presets", detail: "36 palettes") }
        }
        .buttonStyle(.plain)
        .popover(isPresented: Binding(get: { model.isShowingPresets }, set: { model.isShowingPresets = $0 }),
                 arrowEdge: .trailing) { PresetGrid(model: model) }
    }

    private func label(icon: String, title: String, detail: String) -> some View {
        Group {
            Image(systemName: icon).frame(width: Self.thumbSize, height: Self.thumbSize)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    /// Amber while a drop hovers it; a faint amber fill when it is the selection's look.
    private func row(target: String, isCurrent: Bool = false, @ViewBuilder _ content: () -> some View) -> some View {
        let isTargeted = model.dropTarget == target
        let fill = isTargeted ? LibraryStyle.amber.opacity(0.22) : isCurrent ? LibraryStyle.amber.opacity(0.10) : .clear
        return HStack(spacing: 10) { content() }
            .padding(6)
            .background(fill, in: RoundedRectangle(cornerRadius: Self.rowCorner))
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
            } else if case .palette(let swatches) = look.recipe {
                SwatchStrip(swatches: swatches)
            } else {
                LibraryStyle.raised
            }
        }
        .frame(width: Self.thumbSize, height: Self.thumbSize)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }

    private func editorBinding(_ id: UUID) -> Binding<Bool> {
        Binding(get: { model.editingPaletteID == id }, set: { if !$0, model.editingPaletteID == id { model.editingPaletteID = nil } })
    }

    private func target(_ id: String, _ isTargeted: Bool) {
        if isTargeted { model.dropTarget = id } else if model.dropTarget == id { model.dropTarget = nil }
    }
}
