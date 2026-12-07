import AppKit
import PhotoCullCore

private let fallbackMaxPixel = 3024                // display width when the screen cannot be read
/// The locked-card banner and the review header's note.
let lockedCardText = "Card is locked — you can mark, not delete"

/// Card-open helpers, moved verbatim out of AppModel.swift to keep that file under 300 lines.
extension AppModel {
    static func banners(card: CardVolume, shots: [Shot], restore: SessionRestore) -> [String] {
        let extensions = CardScanner.supportedExtensions.sorted().joined(separator: ", ")
        return [
            card.isReadOnly ? lockedCardText : nil,
            restore.unmatchedCount > 0 ? "\(restore.unmatchedCount) saved rejects no longer match this card" : nil,
            shots.isEmpty ? "No supported photos on this card (\(extensions))" : nil,
        ].compactMap { $0 }
    }

    /// Every mounted card, or only `pinnedVolume` (`--card`) when set; an empty pinned path matches no card.
    func availableCards() -> [CardVolume] {
        guard let pinnedVolume else { return VolumeService.cards() }
        guard !pinnedVolume.isEmpty else { return [] }
        return VolumeService.card(at: URL(fileURLWithPath: pinnedVolume)).map { [$0] } ?? []
    }

    static func screenMaxPixel() -> Int {
        guard let screen = NSApp.keyWindow?.screen ?? NSApp.windows.first?.screen ?? NSScreen.main else {
            return fallbackMaxPixel
        }
        let size = screen.frame.size
        return Int(max(size.width, size.height) * screen.backingScaleFactor)
    }
}
