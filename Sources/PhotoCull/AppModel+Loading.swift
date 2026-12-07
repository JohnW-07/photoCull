import Foundation
import PhotoCullCore

private let permissionHint = "Check System Settings › Privacy & Security › Files and Folders, then retry"

/// The card splash's steps: card → scan → session → first photo. The splash closes on the first full display.
extension AppModel {
    func scanFinished(photos: Int, restoredRejects: Int) {
        guard photos > 0 else { loading = nil; return }   // empty card: the banner says why, nothing to wait for
        loading = loading?
            .updating("scan", .ok, detail: "\(photos) photos")
            .updating("session", .ok, detail: restoredRejects > 0 ? "\(restoredRejects) rejects restored" : "new")
    }

    func failLoading(_ error: Error) {
        loading = loading?.failing("scan", detail: error.localizedDescription, hint: permissionHint)
    }

    func finishLoading() {
        guard loading?.failed == nil, loading != nil else { return }
        loading = nil
    }

    func retryLoading() {
        guard let card else { return }
        Task { await open(card) }
    }
}
