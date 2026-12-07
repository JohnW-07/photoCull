import Foundation

public enum RemoteError: Error, Sendable, Equatable {
    case offline, auth, diskFull, missing
    case exists         // the target name appeared before the rename (Windows' rename would overwrite it)
    case other(String)
}

/// The PC side of Send to PC. Paths are in sftp form (`/D:/Photos/DCIM/...`). One caller at a time per instance.
public protocol RemoteFiles: Sendable {
    /// File name → size for regular files in `directory`; a missing directory is `[:]`.
    func list(_ directory: String) async throws -> [String: Int64]
    /// Creates every missing level of `path`.
    func makeDirectories(_ path: String) async throws
    /// Uploads to `<remotePath>.part`, renames it to `remotePath`, and returns the verified remote size.
    func upload(_ local: URL, to remotePath: String) async throws -> Int64
    /// Missing files are not errors.
    func remove(_ remotePaths: [String]) async throws
    func close() async
}

/// `ls -l` lines from Windows OpenSSH: `-rw-******    1 -        -         3000000 Dec  6 20:33 name with spaces`.
public enum SFTPListing {
    private static let fieldsBeforeName = 8

    public static func parse(_ output: String) -> [String: Int64] {
        var sizes: [String: Int64] = [:]
        for line in output.split(separator: "\n") where line.hasPrefix("-") {
            let fields = line.split(separator: " ", maxSplits: fieldsBeforeName, omittingEmptySubsequences: true)
            guard fields.count == fieldsBeforeName + 1, let size = Int64(fields[4]) else { continue }
            sizes[String(fields[fieldsBeforeName])] = size
        }
        return sizes
    }
}

public enum SFTPErrors {
    public static func classify(_ text: String, duringPut: Bool = false) -> RemoteError {
        let has = { (needles: [String]) in needles.contains { text.localizedCaseInsensitiveContains($0) } }
        if has(["Permission denied"]) { return .auth }
        if has(["Could not resolve", "Connection closed", "timed out", "Connection refused", "Network is unreachable",
                "Broken pipe", "Connection reset"]) { return .offline }
        if has(["No space", "disk full", "quota"]) || (duringPut && has(["Failure"])) { return .diskFull }
        if has(["not found", "No such file"]) { return .missing }
        return .other(text)
    }
}
