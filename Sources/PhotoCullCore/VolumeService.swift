import Foundation
@preconcurrency import AppKit

public struct CardVolume: Sendable, Equatable, Identifiable {
    public let id: String        // volume UUID (falls back to volume path)
    public let name: String
    public let url: URL
    public let dcim: URL
    public let isReadOnly: Bool
}

private class NotificationManager: @unchecked Sendable {
    let notificationCenter = NSWorkspace.shared.notificationCenter
    var didMountObserver: NSObjectProtocol?
    var didUnmountObserver: NSObjectProtocol?

    func setupObservers(continuation: AsyncStream<Void>.Continuation) {
        didMountObserver = notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: nil
        ) { _ in
            continuation.yield()
        }

        didUnmountObserver = notificationCenter.addObserver(
            forName: NSWorkspace.didUnmountNotification,
            object: nil,
            queue: nil
        ) { _ in
            continuation.yield()
        }
    }

    func cleanup() {
        if let observer = didMountObserver {
            notificationCenter.removeObserver(observer)
        }
        if let observer = didUnmountObserver {
            notificationCenter.removeObserver(observer)
        }
    }

    deinit {
        cleanup()
    }
}

public enum VolumeService {
    /// nil unless `volumeURL/DCIM` is a directory.
    public static func card(at volumeURL: URL) -> CardVolume? {
        let dcimURL = volumeURL.appendingPathComponent("DCIM")

        // Check if DCIM is a directory
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dcimURL.path, isDirectory: &isDir),
              isDir.boolValue else {
            return nil
        }

        // Read resource values
        let keysToRead: Set<URLResourceKey> = [
            .volumeUUIDStringKey,
            .volumeNameKey,
            .volumeIsReadOnlyKey
        ]

        let resourceValues = (try? volumeURL.resourceValues(forKeys: keysToRead)) ?? URLResourceValues()

        // Get id: UUID string, or fall back to path
        let id: String = resourceValues.volumeUUIDString ?? volumeURL.path

        // Get name: volume name, or fall back to lastPathComponent
        let name: String = resourceValues.volumeName ?? volumeURL.lastPathComponent

        // Get isReadOnly
        let isReadOnly: Bool = resourceValues.volumeIsReadOnly ?? false

        return CardVolume(
            id: id,
            name: name,
            url: volumeURL,
            dcim: dcimURL,
            isReadOnly: isReadOnly
        )
    }

    /// Mounted removable or ejectable volumes that contain DCIM.
    public static func cards() -> [CardVolume] {
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeIsRemovableKey, .volumeIsEjectableKey],
            options: [.skipHiddenVolumes]
        ) ?? []

        let keysToRead: Set<URLResourceKey> = [
            .volumeIsRemovableKey,
            .volumeIsEjectableKey
        ]

        return urls.compactMap { volumeURL in
            let resourceValues = (try? volumeURL.resourceValues(forKeys: keysToRead)) ?? URLResourceValues()

            let isRemovable = resourceValues.volumeIsRemovable ?? false
            let isEjectable = resourceValues.volumeIsEjectable ?? false

            if isRemovable || isEjectable {
                return card(at: volumeURL)
            }
            return nil
        }
    }

    /// Yields once per mount/unmount notification.
    public static func changes() -> AsyncStream<Void> {
        return AsyncStream { continuation in
            let manager = NotificationManager()
            manager.setupObservers(continuation: continuation)

            continuation.onTermination = { _ in
                manager.cleanup()
            }
        }
    }
}
