import PhotoCullCore

/// Keys while the Library is up. The card's session is untouched underneath; Esc on the grid returns to it.
extension AppModel {
    func handleLibrary(_ input: KeyInput) -> Bool {
        guard !library.render.isBusy, let command = KeyMap.command(for: input.key, on: screen) else { return false }
        switch command {
        case .previous: library.move(.backward)
        case .next: library.move(.forward)
        case .showOriginal: library.showOriginal(true)
        case .toggleZoom where screen == .library: if !input.isRepeat { library.openSelected() }
        case .toggleZoom, .close: if !input.isRepeat { library.close() }
        default: return false
        }
        return true
    }
}
