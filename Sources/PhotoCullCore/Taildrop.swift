import Foundation

/// A device Taildrop can send to; `status` is Tailscale's note ("offline; last seen …"), nil when reachable.
public struct TaildropTarget: Sendable, Equatable, Identifiable {
    public let name: String
    public let status: String?

    public var id: String { name }
    public var isOnline: Bool { status == nil }
}

public struct TaildropError: Error, CustomStringConvertible {
    public let description: String
}

/// Send to a Tailscale device with Taildrop: `tailscale file cp`. Works off the LAN;
/// on an iPhone the files land in Files › Tailscale.
public enum Taildrop {
    static let candidates = ["/Applications/Tailscale.app/Contents/MacOS/tailscale", "/usr/local/bin/tailscale",
                             "/opt/homebrew/bin/tailscale"]

    static var executable: URL? {
        candidates.first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    public static func targets() async throws -> [TaildropTarget] {
        targets(parsing: try await run(["file", "cp", "--targets"]))
    }

    /// One `file cp` for every file; cancelling the task stops it.
    public static func send(_ files: [URL], to host: String) async throws {
        _ = try await run(["file", "cp", "--update-interval=0"] + files.map(\.path) + ["\(host):"])
    }

    /// `<ip>\t<name>[\t<status>]` per line; anything else (warnings) is skipped.
    static func targets(parsing output: String) -> [TaildropTarget] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 2, !fields[1].isEmpty else { return nil }
            let status = fields.count > 2 && !fields[2].isEmpty ? fields[2] : nil
            return TaildropTarget(name: fields[1], status: status)
        }
    }

    /// Output (stdout and stderr merged); a non-zero exit throws with it.
    private static func run(_ arguments: [String]) async throws -> String {
        guard let executable else { throw TaildropError(description: "Tailscale isn't installed on this Mac") }
        let (process, pipe) = (Process(), Pipe())
        (process.executableURL, process.arguments) = (executable, arguments)
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, pipe, pipe)
        try process.run()
        let box = ProcessBox(process)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {      // blocking reads stay off the cooperative pool
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    box.process.waitUntilExit()
                    let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard box.process.terminationReason == .exit, box.process.terminationStatus == 0 else {
                        let detail = text.isEmpty ? "tailscale stopped (\(box.process.terminationStatus))" : text
                        return continuation.resume(throwing: TaildropError(description: detail))
                    }
                    continuation.resume(returning: text)
                }
            }
        } onCancel: {
            if box.process.isRunning { box.process.terminate() }
        }
    }
}
