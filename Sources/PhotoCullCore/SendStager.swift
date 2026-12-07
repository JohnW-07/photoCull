import Foundation

/// One photo to send: its look when it has one, and its measured colors when the grid already has them.
public struct SendJob: Sendable {
    public let shot: Shot
    public let look: LookRecipe?
    public let photo: PhotoColors?

    public init(shot: Shot, look: LookRecipe?, photo: PhotoColors?) {
        (self.shot, self.look, self.photo) = (shot, look, photo)
    }
}

public struct SendReport: Sendable, Equatable {
    public let staged: [URL]
    public let failures: [RenderFailure]
}

/// Send: copies the selection into a local folder as it looks in the library — a looked photo as a JPEG like
/// Render's, a photo without a look as its original bytes. Library files are only ever read.
public enum SendStager {
    /// `stage` off the main actor; cancelling the returned task stops after the current photo.
    public static func start(_ jobs: [SendJob], files: any LibraryFiles, into folder: URL,
                             progress: @escaping @Sendable (Int) -> Void) -> Task<SendReport, Never> {
        Task.detached(priority: .userInitiated) { await stage(jobs, files: files, into: folder, progress: progress) }
    }

    /// Stages in order; a failure is recorded and the batch goes on. Same file name twice → `_1`, `_2`, …
    public static func stage(_ jobs: [SendJob], files: any LibraryFiles, into folder: URL,
                             progress: @Sendable (Int) -> Void) async -> SendReport {
        var staged: [URL] = [], failures: [RenderFailure] = [], taken: Set<String> = []
        for (index, job) in jobs.enumerated() {
            if Task.isCancelled { break }
            do {
                let source = try await files.original(job.shot)
                let data = try job.look.map { look in
                    try autoreleasepool {
                        try RenderCommitter.encode(RenderJob(shot: job.shot, look: look, photo: job.photo, output: ""),
                                                   source: source)
                    }
                } ?? source
                let name = unique(fileName(job), taken: taken)
                let url = folder.appendingPathComponent(name)
                try data.write(to: url, options: .withoutOverwriting)
                taken.insert(name.lowercased())
                staged.append(url)
            } catch {
                failures.append(RenderFailure(shotID: job.shot.id,
                                              reason: (error as? LibraryAgentError)?.description ?? error.localizedDescription))
            }
            progress(index + 1)
        }
        return SendReport(staged: staged, failures: failures)
    }

    /// A looked photo is re-encoded, so it gets `.JPG`; otherwise the original's own name.
    static func fileName(_ job: SendJob) -> String {
        job.look == nil ? job.shot.primary.lastPathComponent
            : job.shot.primary.deletingPathExtension().lastPathComponent + ".JPG"
    }

    /// Case-insensitive, like the Mac's disk.
    private static func unique(_ name: String, taken: Set<String>) -> String {
        var n = 0
        while taken.contains(TransferPlan.suffixed(name, n).lowercased()) { n += 1 }
        return TransferPlan.suffixed(name, n)
    }
}
