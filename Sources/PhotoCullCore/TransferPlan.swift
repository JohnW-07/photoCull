import Foundation

/// Where the PC copies go: an ssh host alias and a Windows root folder, e.g. `pc` and `D:\Photos\DCIM`.
public struct PCTarget: Sendable, Equatable, Codable {
    public let host: String
    public let root: String
    public init(host: String, root: String) {
        self.host = host
        self.root = root
    }
}

public struct RemoteName: Sendable, Equatable {
    public let name: String
    public let isAlreadyThere: Bool     // same name and size already on the PC: not uploaded, never deleted by us
    public init(name: String, isAlreadyThere: Bool) {
        self.name = name
        self.isAlreadyThere = isAlreadyThere
    }
}

/// Pure planning for Send to PC: destination folders, name collisions, upload order.
public enum TransferPlan {
    /// `D:\Photos\DCIM` → `/D:/Photos/DCIM` (the path form Windows OpenSSH's sftp accepts).
    public static func sftpPath(_ windowsPath: String) -> String {
        let parts = windowsPath.trimmingCharacters(in: .whitespaces)
            .split(whereSeparator: { $0 == "\\" || $0 == "/" })
        return "/" + parts.joined(separator: "/")
    }

    /// `<root>/<card folder>/<yyyy>/<yyyy-MM-dd>`; the date is formatted in the zone EXIF dates are parsed in.
    public static func directory(root: String, itemID: String, date: Date) -> String {
        let cardFolder = itemID.split(separator: "/").first.map(String.init) ?? ""
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let year = String(format: "%04d", c.year ?? 0)
        let day = String(format: "%@-%02d-%02d", year, c.month ?? 0, c.day ?? 0)
        return [root, cardFolder, year, day].joined(separator: "/")
    }

    /// Tries the plain names, then `_1`, `_2`, … (one suffix shared by every file of the shot). The first set where no
    /// name holds a file of another size wins; files already there with the same size are marked, not re-sent.
    public static func names(for files: [(name: String, size: Int64)], existing: [String: Int64]) -> [RemoteName] {
        var n = 0
        while files.contains(where: { file in existing[suffixed(file.name, n)].map { $0 != file.size } ?? false }) { n += 1 }
        return files.map { RemoteName(name: suffixed($0.name, n), isAlreadyThere: existing[suffixed($0.name, n)] == $0.size) }
    }

    /// Passed keepers (most recent first) → current and ahead (nearest first) → videos → rejects (card order).
    public static func order(cardOrder: [String], index: Int, rejects: Set<String>, done: Set<String>,
                             videos: [String]) -> [String] {
        let pending = { (id: String) in !done.contains(id) }
        let split = min(max(index, 0), cardOrder.count)
        let passed = cardOrder[..<split].reversed().filter { pending($0) && !rejects.contains($0) }
        let ahead = cardOrder[split...].filter { pending($0) && !rejects.contains($0) }
        let rejected = cardOrder.filter { pending($0) && rejects.contains($0) }
        return passed + ahead + videos.filter(pending) + rejected
    }

    private static func suffixed(_ name: String, _ n: Int) -> String {
        guard n > 0 else { return name }
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        return ext.isEmpty ? "\(stem)_\(n)" : "\(stem)_\(n).\(ext)"
    }
}
