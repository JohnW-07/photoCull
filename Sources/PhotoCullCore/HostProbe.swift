import Foundation
import os

/// Boot's `pc link` check: can we log in to the PC right now? Never waits past its deadline.
public enum HostProbe {
    public static let connectTimeout = 3
    public static let deadline = Duration.seconds(4)

    /// `ssh <host> exit` with no prompts; true when it logs in and exits 0.
    public static func ssh(host: String) async -> Bool {
        await run(URL(fileURLWithPath: "/usr/bin/ssh"),
                  ["-o", "ControlMaster=no", "-o", "BatchMode=yes", "-o", "ConnectTimeout=\(connectTimeout)", host, "exit"],
                  deadline: deadline)
    }

    /// True when `executable` exits 0 before `deadline`; a process still running then is terminated (false).
    public static func run(_ executable: URL, _ arguments: [String], deadline: Duration) async -> Bool {
        let process = Process()
        (process.executableURL, process.arguments) = (executable, arguments)
        (process.standardInput, process.standardOutput, process.standardError) =
            (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        let box = ProcessBox(process)
        return await withCheckedContinuation { continuation in
            let isResumed = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (Bool) -> Void = { result in
                if isResumed.withLock({ resumed in defer { resumed = true }; return !resumed }) {
                    continuation.resume(returning: result)
                }
            }
            process.terminationHandler = { finish($0.terminationReason == .exit && $0.terminationStatus == 0) }
            do { try process.run() } catch { return finish(false) }
            let (seconds, attoseconds) = deadline.components
            let delay = Double(seconds) + Double(attoseconds) / 1e18
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                if box.process.isRunning { box.process.terminate() }
                finish(false)
            }
        }
    }
}

/// `Process` is thread-safe for `isRunning`/`terminate`, but not marked Sendable.
final class ProcessBox: @unchecked Sendable {
    let process: Process
    init(_ process: Process) { self.process = process }
}
