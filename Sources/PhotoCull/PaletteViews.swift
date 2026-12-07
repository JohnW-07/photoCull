import AppKit
import PhotoCullCore
import SwiftUI

extension PaletteSwatch {
    var color: Color { Color(.sRGB, red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z)) }

    /// The swatch for a picked color (converted to sRGB); `weight` kept.
    func with(_ color: Color) -> PaletteSwatch {
        guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return self }
        let hex = [srgb.redComponent, srgb.greenComponent, srgb.blueComponent]
            .map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
        return PaletteSwatch(hex: hex, weight: weight) ?? self
    }
}

/// Equal-width color bars, dark to light: how a palette reads at a glance.
struct SwatchStrip: View {
    let swatches: [PaletteSwatch]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(swatches.enumerated()), id: \.offset) { _, swatch in swatch.color }
        }
    }
}

/// Edit palette: a color picker and hex per swatch, add or remove swatches, Apply makes a new version.
struct PaletteEditor: View {
    let model: LibraryModel
    let lookID: UUID

    static let maxSwatches = 8
    private static let chip: CGFloat = 28

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PALETTE").font(LibraryStyle.mono).foregroundStyle(.secondary)
            SwatchStrip(swatches: model.paletteDraft).frame(height: 18).clipShape(RoundedRectangle(cornerRadius: 3))
            ForEach(Array(model.paletteDraft.enumerated()), id: \.offset) { index, swatch in
                HStack(spacing: 10) {
                    ColorPicker("", selection: binding(index), supportsOpacity: false).labelsHidden()
                        .frame(width: Self.chip)
                    Text(swatch.hex).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Button { model.paletteDraft.remove(at: index) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).disabled(model.paletteDraft.count <= 1)
                }
            }
            HStack {
                Button("Add swatch") {
                    if let last = model.paletteDraft.last { model.paletteDraft.append(last) }
                }
                .disabled(model.paletteDraft.count >= Self.maxSwatches)
                Spacer()
                Button("Cancel") { model.editingPaletteID = nil }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    model.editPalette(lookID, model.paletteDraft)
                    model.editingPaletteID = nil
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 260)
    }

    private func binding(_ index: Int) -> Binding<Color> {
        Binding(get: { model.paletteDraft.indices.contains(index) ? model.paletteDraft[index].color : .clear },
                set: { color in
                    guard model.paletteDraft.indices.contains(index) else { return }
                    model.paletteDraft[index] = model.paletteDraft[index].with(color)
                })
    }
}

/// The 36 built-in palettes: click one to add it as a look.
struct PresetGrid: View {
    let model: LibraryModel

    private static let columns = [GridItem(.adaptive(minimum: 120), spacing: 10)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Self.columns, spacing: 10) {
                ForEach(PalettePresets.all) { preset in
                    Button {
                        model.addPreset(preset)
                        model.isShowingPresets = false
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            SwatchStrip(swatches: preset.swatches).frame(height: 26)
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                            Text(preset.name).font(.caption).lineLimit(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
        }
        .frame(width: 420, height: 460)
    }
}
