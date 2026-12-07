import AppKit
import os
import PhotoCullCore

private let log = Logger(subsystem: "io.github.johnw-07.photocull", category: "library")

/// Render sheet steps: confirm → progress → result. One sheet switches between them, like delete.
enum RenderStep: Equatable {
    case idle
    case confirming(count: Int, folders: [String], overwrites: Int)
    case rendering(done: Int, total: Int)
    case result(rendered: Int, failures: [RenderFailure])

    var isBusy: Bool { self != .idle }
}

extension LibraryModel {
    /// Photos with a look that was never rendered or changed since.
    var pendingShots: [Shot] {
        let pending = Set(looks.pending(keys: shots.map(LibraryScanner.key)))
        return shots.filter { pending.contains(LibraryScanner.key($0)) }
    }

    func output(_ shot: Shot) -> String {
        RenderCommitter.outputPath(for: shot.id, section: sectionOf[shot.id] ?? String(shot.id.split(separator: "/")[0]))
    }

    func requestRender() {
        guard let files, !render.isBusy, !isCheckingRender else { return }
        let shots = pendingShots
        guard !shots.isEmpty else { return }
        let outputs = shots.map(output)
        let folders = Set(shots.map { (sectionOf[$0.id] ?? "") + LibraryScanner.editSuffix })
        isCheckingRender = true                           // over the PC the overwrite check is a round trip
        Task {
            let overwrites = await files.existing(outputs).count
            isCheckingRender = false
            guard render == .idle else { return }
            render = .confirming(count: shots.count, folders: folders.sorted(), overwrites: overwrites)
        }
    }

    func cancelRender() {
        renderTask?.cancel()
        if case .confirming = render { render = .idle }
    }

    func confirmRender() {
        guard case .confirming = render, let files else { return }
        let assigned = pendingShots.compactMap { shot in look(for: shot.id).map { (shot, $0) } }
        let jobs = assigned.map { RenderJob(shot: $0.0, look: $0.1.recipe, photo: raw[$0.0.id]?.colors, output: output($0.0)) }
        let marks = Dictionary(uniqueKeysWithValues: assigned.map {
            ($0.0.id, (key: LibraryScanner.key($0.0), mark: RenderedMark(lookID: $0.1.id, version: $0.1.version)))
        })
        render = .rendering(done: 0, total: jobs.count)
        let committer = RenderCommitter.start(jobs, files: files) { done in      // Stop cancels this handle
            Task { @MainActor in self.progressed(done, total: jobs.count) }
        }
        renderTask = committer
        Task { finish(await committer.value, marks: marks) }
    }

    private func progressed(_ done: Int, total: Int) {
        guard case .rendering(let current, _) = render, done > current else { return }
        render = .rendering(done: done, total: total)
    }

    /// Marks follow the look each photo had when the render started (a reassignment mid-render is pending again).
    private func finish(_ report: RenderReport, marks: [Shot.ID: (key: String, mark: RenderedMark)]) {
        let rendered = report.rendered.compactMap { marks[$0] }
        update(rendered.reduce(looks) { $0.markingRendered($1.key, as: $1.mark) })
        for failure in report.failures { log.error("render \(failure.shotID, privacy: .public): \(failure.reason, privacy: .public)") }
        render = .result(rendered: report.rendered.count, failures: report.failures)
    }

    func dismissRenderResult() { render = .idle }
}
