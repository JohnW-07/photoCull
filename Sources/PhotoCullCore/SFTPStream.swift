import Foundation

/// One long-lived `sftp -b -` process = one TCP connection. Every command is `-`-prefixed so a failure doesn't
/// end the batch, stderr is merged into stdout to keep order, and a trailing `-pwd` marks where a reply ends.
public actor SFTPStream: RemoteFiles {
    private static let executable = URL(fileURLWithPath: "/usr/bin/sftp")
    private static let marker = "Remote working directory:"
    private static let echo = "sftp> "

    private let host: String
    private var process: Process?
    private var input: FileHandle?
    private var lines: AsyncLineSequence<FileHandle.AsyncBytes>.AsyncIterator?

    public init(host: String) { self.host = host }

    static func quote(_ path: String) -> String {
        "\"" + path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    public func list(_ directory: String) async throws -> [String: Int64] {
        let reply = try await run("ls -l \(Self.quote(directory))")
        let errors = reply.filter { !$0.hasPrefix("-") && !$0.hasPrefix("d") && !$0.hasPrefix("l") }
        if let error = errors.first {
            let kind = SFTPErrors.classify(error)
            if kind == .missing { return [:] }
            throw kind
        }
        return SFTPListing.parse(reply.joined(separator: "\n"))
    }

    public func makeDirectories(_ path: String) async throws {
        let parts = path.split(separator: "/").map(String.init)
        let prefix = path.hasPrefix("/") ? "/" : ""
        for depth in 1...max(parts.count, 1) where !(depth == 1 && parts.first?.hasSuffix(":") == true) {
            _ = try await run("mkdir \(Self.quote(prefix + parts.prefix(depth).joined(separator: "/")))")   // exists → "Failure"
        }
        // mkdir can't tell "exists" from "failed" (both say Failure): confirm the folder is there.
        if let error = try await run("ls -l \(Self.quote(path))").first(where: { SFTPErrors.classify($0) == .missing }) {
            throw SFTPErrors.classify(error)
        }
    }

    public func upload(_ local: URL, to remotePath: String) async throws -> Int64 {
        let part = remotePath + ".part"
        let localSize = (try? local.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? -1
        try check(await run("put \(Self.quote(local.path)) \(Self.quote(part))"), duringPut: true)
        // Windows' rename replaces an existing file: never rename onto a name that appeared since the listing.
        if !SFTPListing.parse(try await run("ls -l \(Self.quote(remotePath))").joined(separator: "\n")).isEmpty {
            _ = try await run("rm \(Self.quote(part))")
            throw RemoteError.exists
        }
        try check(await run("rename \(Self.quote(part)) \(Self.quote(remotePath))"))
        let reply = try await run("ls -l \(Self.quote(remotePath))")
        guard let size = SFTPListing.parse(reply.joined(separator: "\n")).values.first else {
            throw reply.first.map { SFTPErrors.classify($0) } ?? RemoteError.missing
        }
        guard size == localSize else { throw RemoteError.other("size mismatch: \(size) on PC, \(localSize) local") }
        return size
    }

    public func remove(_ remotePaths: [String]) async throws {
        for path in remotePaths {
            let errors = try await run("rm \(Self.quote(path))")
            if let error = errors.first, SFTPErrors.classify(error) != .missing { throw SFTPErrors.classify(error) }
        }
    }

    /// Removes empty directories, ignoring errors (test cleanup).
    public func removeDirectories(_ paths: [String]) async throws {
        for path in paths { _ = try await run("rmdir \(Self.quote(path))") }
    }

    public func close() async {
        try? input?.close()
        process?.terminate()
        (process, input, lines) = (nil, nil, nil)
    }

    // MARK: - Process

    private func check(_ reply: [String], duringPut: Bool = false) throws {
        guard !reply.isEmpty else { return }
        throw SFTPErrors.classify(reply.joined(separator: "\n"), duringPut: duringPut)
    }

    /// The reply lines between the command's echo and the marker. EOF means the connection is gone.
    private func run(_ command: String) async throws -> [String] {
        try startIfNeeded()
        guard let input, var iterator = lines else { throw RemoteError.offline }
        do { try input.write(contentsOf: Data("-\(command)\n-pwd\n".utf8)) } catch {
            await close()
            throw RemoteError.offline
        }
        var reply: [String] = []
        while let line = try await iterator.next() {
            if line.hasPrefix(Self.echo) { continue }
            if line.hasPrefix(Self.marker) { lines = iterator; return reply }
            reply.append(line)
        }
        await close()
        throw SFTPErrors.classify(reply.joined(separator: "\n")) == .auth ? RemoteError.auth : RemoteError.offline
    }

    private func startIfNeeded() throws {
        guard process == nil else { return }
        let process = Process()
        process.executableURL = Self.executable
        process.arguments = ["-o", "ControlMaster=no", "-o", "BatchMode=yes", "-o", "ServerAliveInterval=15",
                             "-o", "ServerAliveCountMax=2", "-o", "ConnectTimeout=10", "-b", "-", host]
        let stdin = Pipe(), stdout = Pipe()
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)   // a dead sftp must not SIGPIPE the app
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stdout
        do { try process.run() } catch { throw RemoteError.other("cannot start sftp: \(error.localizedDescription)") }
        (self.process, input, lines) = (process, stdin.fileHandleForWriting, stdout.fileHandleForReading.bytes.lines.makeAsyncIterator())
    }
}
