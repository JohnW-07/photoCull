import AppKit
import PhotoCullCore
import UniformTypeIdentifiers

/// How a new look is learned from a reference image: its palette (hue clone) or its grade.
enum LookKind { case palette, grade }

/// Palette looks and favorites.
extension LibraryModel {
    func addPreset(_ preset: PalettePreset) {
        update(looks.adding(Look(name: preset.name, recipe: .palette(preset.swatches), thumbnail: Data())))
    }

    /// New swatches for a palette look: a new version, so its rendered copies are pending again.
    func editPalette(_ id: UUID, _ swatches: [PaletteSwatch]) {
        let next = looks.editingPalette(id, swatches)
        guard next != looks else { return }
        update(next)
        refreshLooks(shots.map(\.id).filter { look(for: $0)?.id == id })
    }

    func startEditingPalette(_ id: UUID) {
        guard case .palette(let swatches) = looks.look(id: id)?.recipe else { return }
        (paletteDraft, editingPaletteID) = (swatches, id)
    }

    func toggleFavorite(_ id: UUID) { update(looks.togglingFavorite(id)) }

    /// ⌘V: clone hues from the clipboard — image files copied in Finder, else image bytes (browser, Preview,
    /// screenshot). False when the clipboard holds no image, so the key passes on.
    func pasteReference(from pasteboard: NSPasteboard = .general) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true,
                                                             .urlReadingContentsConformToTypes: [UTType.image.identifier]]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
            urls.forEach { learn(.palette, from: $0) }
            return true
        }
        guard let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) else { return false }
        let name = "Pasted " + Date.now.formatted(date: .omitted, time: .shortened)
        learn(.palette, name: name) {
            try ImageLoader().image(data, maxPixel: referenceStatsPixel, url: URL(fileURLWithPath: name))
        }
        return true
    }
}
