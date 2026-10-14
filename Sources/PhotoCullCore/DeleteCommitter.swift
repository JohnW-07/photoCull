import Foundation
import os

public enum DeleteCommitter {
    /// Permanently removes every file of every shot. Never throws; per-file failures reported.
    /// A file that is already gone (e.g. a retry after a partial delete) counts as deleted.
    /// `progress` gets the number of shots done after each shot.
    public static func delete(_ shots: [Shot], fileManager: FileManager = .default,
                              progress: (Int) -> Void = { _ in }) -> DeleteReport {
        let logger = Logger(subsystem: "io.github.johnw-07.photocull", category: "delete")
        var deleted: [URL] = []
        var failed: [DeleteFailure] = []

        for (done, shot) in shots.enumerated() {
            defer { progress(done + 1) }
            for fileURL in shot.files {
                do {
                    try fileManager.removeItem(at: fileURL)
                    deleted.append(fileURL)
                } catch where isNoSuchFile(error) && fileManager.fileExists(atPath: fileURL.deletingLastPathComponent().path) {
                    // Gone from a still-present folder (retry after a partial delete); a vanished mount is a failure.
                    deleted.append(fileURL)
                } catch {
                    let failure = DeleteFailure(url: fileURL, reason: error.localizedDescription)
                    failed.append(failure)
                    logger.error("Failed to delete \(fileURL.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }

        return DeleteReport(deleted: deleted, failed: failed)
    }

    private static func isNoSuchFile(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileNoSuchFileError { return true }
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOENT) { return true }
        return (ns.userInfo[NSUnderlyingErrorKey] as? NSError).map(isNoSuchFile) ?? false
    }
}
