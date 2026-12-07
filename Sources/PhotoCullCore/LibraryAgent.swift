import Foundation

/// One request to the library helper (`LibraryAgentScript`): a JSON line, plus `len` bytes after it for `write`.
public struct AgentRequest: Encodable, Sendable, Equatable {
    let op: String
    var root: String?
    var path: String?
    var px: Int?
    var len: Int?
    var paths: [String]?

    public static let ping = AgentRequest(op: "ping")
    public static func scan(_ root: String) -> AgentRequest { AgentRequest(op: "scan", root: root) }
    public static func tile(_ path: String, px: Int) -> AgentRequest { AgentRequest(op: "tile", path: path, px: px) }
    public static func preview(_ path: String, px: Int) -> AgentRequest { AgentRequest(op: "preview", path: path, px: px) }
    public static func read(_ path: String) -> AgentRequest { AgentRequest(op: "read", path: path) }
    public static func write(_ path: String, bytes: Int) -> AgentRequest { AgentRequest(op: "write", path: path, len: bytes) }
    public static func exists(_ paths: [String]) -> AgentRequest { AgentRequest(op: "exists", paths: paths) }
}

public enum LibraryAgentError: Error, Equatable, CustomStringConvertible {
    case unreachable(String)    // ssh or python isn't running: what it printed before it stopped
    case failed(String)         // the helper ran the request and reported an error (missing file, undecodable image…)

    public var description: String {
        switch self {
        case .unreachable(let message): message.isEmpty ? "the PC isn't answering" : message
        case .failed(let message): message
        }
    }
}

/// One helper process: `ssh <host> python -u -c <bootstrap>` reads the script from stdin, then serves requests
/// one at a time. Blocking pipe I/O runs on a private serial queue, never the cooperative pool. A dead process is
/// started again on the next call.
public final class LibraryAgent: @unchecked Sendable {     // process state: `lock`; pipe I/O: `queue`
    static let bootstrap = "import sys;exec(sys.stdin.buffer.read(int(sys.stdin.buffer.readline())))"
    private static let stderrTail = 400

    private let executable: URL
    private let arguments: [String]
    private let queue = DispatchQueue(label: "io.github.johnw-07.photocull.library-agent")
    private let lock = NSLock()
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var errorLog: URL?

    public init(executable: URL, arguments: [String]) { (self.executable, self.arguments) = (executable, arguments) }

    /// The helper on the PC. Windows OpenSSH runs the command through cmd.exe, which keeps the quoted code whole.
    public static func ssh(host: String, python: String = "python") -> LibraryAgent {
        LibraryAgent(executable: URL(fileURLWithPath: "/usr/bin/ssh"),
                     arguments: ["-o", "ControlMaster=no", "-o", "BatchMode=yes", "-o", "ServerAliveInterval=15",
                                 "-o", "ServerAliveCountMax=2", "-o", "ConnectTimeout=10", host,
                                 "\(python) -u -c \"\(bootstrap)\""])
    }

    /// The helper on this Mac (tests).
    public static func local(python: String = "python3") -> LibraryAgent {
        LibraryAgent(executable: URL(fileURLWithPath: "/usr/bin/env"), arguments: [python, "-u", "-c", bootstrap])
    }

    /// Sends `request` (and `payload` for a write) and returns the reply's body.
    public func call(_ request: AgentRequest, payload: Data = Data()) async throws -> Data {
        let line = try JSONEncoder().encode(request) + Data("\n".utf8)
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try self.exchange(line + payload) }) }
        }
    }

    /// Starts the process now so the first request doesn't pay for the ssh handshake.
    public func prepare() async {
        await withCheckedContinuation { continuation in
            queue.async { _ = try? self.startIfNeeded(); continuation.resume() }
        }
    }

    /// Ends the process; an exchange in flight fails as unreachable.
    public func close() {
        lock.withLock { () -> Process? in
            defer { process = nil }        // the next call starts a fresh one
            return process
        }?.terminate()
    }

    // MARK: - On `queue`

    private struct Reply: Decodable {
        let ok: Bool
        let len: Int
        let error: String?
    }

    private func exchange(_ bytes: Data) throws -> Data {
        let (input, output) = try startIfNeeded()
        do { try input.write(contentsOf: bytes) } catch { throw stopped() }
        guard let header = readLine(output), let reply = try? JSONDecoder().decode(Reply.self, from: header),
              let body = read(output, count: reply.len)
        else { throw stopped() }
        guard reply.ok else { throw LibraryAgentError.failed(reply.error ?? "unknown error") }
        return body
    }

    private func startIfNeeded() throws -> (FileHandle, FileHandle) {
        if let input, let output, lock.withLock({ process?.isRunning == true }) { return (input, output) }
        try? input?.close()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let stdin = Pipe(), stdout = Pipe()
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)   // a dead helper must not SIGPIPE the app
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("photocull-agent-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let errors = try? FileHandle(forWritingTo: log)
        (process.standardInput, process.standardOutput, process.standardError) = (stdin, stdout, errors)
        defer { try? errors?.close() }      // the child has its own copy
        do { try process.run() } catch {
            throw LibraryAgentError.unreachable("cannot start \(executable.lastPathComponent): \(error.localizedDescription)")
        }
        let script = Data(LibraryAgentScript.source.utf8)
        try? stdin.fileHandleForWriting.write(contentsOf: Data("\(script.count)\n".utf8) + script)
        lock.withLock { self.process = process }
        (input, output, errorLog) = (stdin.fileHandleForWriting, stdout.fileHandleForReading, log)
        return (stdin.fileHandleForWriting, stdout.fileHandleForReading)
    }

    /// The process ended (or broke the protocol): stop it and report what it printed.
    private func stopped() -> LibraryAgentError {
        let process = lock.withLock { () -> Process? in
            defer { self.process = nil }
            return self.process
        }
        process?.terminate()
        process?.waitUntilExit()
        try? input?.close()
        let text = errorLog.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        errorLog.map { try? FileManager.default.removeItem(at: $0) }
        (input, output, errorLog) = (nil, nil, nil)
        return .unreachable(String(text.trimmingCharacters(in: .whitespacesAndNewlines).suffix(Self.stderrTail)))
    }

    private func readLine(_ handle: FileHandle) -> Data? {
        var line = Data()
        while let byte = try? handle.read(upToCount: 1), let first = byte.first {
            if first == UInt8(ascii: "\n") { return line }
            line.append(first)
        }
        return nil
    }

    private func read(_ handle: FileHandle, count: Int) -> Data? {
        var data = Data(capacity: count)
        while data.count < count {
            guard let chunk = try? handle.read(upToCount: count - data.count), !chunk.isEmpty else { return nil }
            data.append(chunk)
        }
        return data
    }
}

/// Up to `size` helpers shared by the grid, the large view and render; a caller waits when all are busy.
public actor LibraryAgentPool {
    private let size: Int
    private let make: @Sendable () -> LibraryAgent
    private var all: [LibraryAgent] = []
    private var idle: [LibraryAgent] = []
    private var waiters: [CheckedContinuation<LibraryAgent, Never>] = []

    public init(size: Int, make: @escaping @Sendable () -> LibraryAgent) { (self.size, self.make) = (size, make) }

    public func call(_ request: AgentRequest, payload: Data = Data()) async throws -> Data {
        let agent = await acquire()
        defer { release(agent) }
        return try await agent.call(request, payload: payload)
    }

    /// Starts `count` helpers at once (the library just opened; the grid wants them all).
    public func warm(_ count: Int) async {
        while all.count < min(count, size) {
            let agent = make()
            (all, idle) = (all + [agent], idle + [agent])
        }
        let agents = all
        await withTaskGroup(of: Void.self) { group in
            for agent in agents { group.addTask { await agent.prepare() } }
        }
    }

    public func close() {
        all.forEach { $0.close() }
    }

    private func acquire() async -> LibraryAgent {
        if let agent = idle.popLast() { return agent }
        if all.count < size {
            let agent = make()
            all.append(agent)
            return agent
        }
        return await withCheckedContinuation { waiters.append($0) }
    }

    private func release(_ agent: LibraryAgent) {
        if waiters.isEmpty { idle.append(agent) } else { waiters.removeFirst().resume(returning: agent) }
    }
}
