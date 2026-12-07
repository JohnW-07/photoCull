import Foundation

public enum StepStatus: Sendable, Equatable { case wait, run, ok, skip, fail }   // skip: didn't apply, not an error

/// One row of the loading splash: `✓ scan   640 photos`.
public struct LoadStep: Identifiable, Sendable, Equatable {
    public let id: String
    public let label: String
    public let status: StepStatus
    public let detail: String
}

/// The splash's checklist while a card or the library opens. Immutable: every change
/// returns a new value. An `ok` step starts the next waiting one; a failed step halts the list with a hint.
public struct LoadProgress: Sendable, Equatable {
    public let steps: [LoadStep]
    public let hint: String

    public static func card(name: String) -> LoadProgress {
        LoadProgress(steps: [
            LoadStep(id: "card", label: "card", status: .ok, detail: name),
            LoadStep(id: "scan", label: "scan DCIM", status: .run, detail: ""),
            LoadStep(id: "session", label: "session", status: .wait, detail: ""),
            LoadStep(id: "photo", label: "first photo", status: .wait, detail: ""),
        ], hint: "")
    }

    /// Launch: real checks, none of which can halt it; an offline PC is a skip.
    public static func boot() -> LoadProgress {
        LoadProgress(steps: [
            LoadStep(id: "app", label: "photoCull", status: .ok, detail: "ready"),
            LoadStep(id: "looks", label: "looks", status: .run, detail: ""),
            LoadStep(id: "cards", label: "sd cards", status: .wait, detail: ""),
            LoadStep(id: "pc", label: "pc link", status: .wait, detail: ""),
            LoadStep(id: "home", label: "home", status: .wait, detail: ""),
        ], hint: "")
    }

    public static func library(path: String) -> LoadProgress {
        LoadProgress(steps: [
            LoadStep(id: "folder", label: "library folder", status: .ok, detail: path),
            LoadStep(id: "scan", label: "scan photos", status: .run, detail: ""),
        ], hint: "")
    }

    public func updating(_ id: String, _ status: StepStatus, detail: String = "") -> LoadProgress {
        var isNextStarted = status != .ok && status != .skip
        let updated = steps.map { step -> LoadStep in
            if step.id == id { return LoadStep(id: id, label: step.label, status: status, detail: detail) }
            guard !isNextStarted, step.status == .wait, isAfter(step.id, id) else { return step }
            isNextStarted = true
            return LoadStep(id: step.id, label: step.label, status: .run, detail: step.detail)
        }
        return LoadProgress(steps: updated, hint: hint)
    }

    /// The failed step halts the list: any other running step goes back to waiting.
    public func failing(_ id: String, detail: String, hint: String) -> LoadProgress {
        let halted = updating(id, .fail, detail: detail).steps.map { step in
            step.status == .run ? LoadStep(id: step.id, label: step.label, status: .wait, detail: step.detail) : step
        }
        return LoadProgress(steps: halted, hint: hint)
    }

    public var isDone: Bool { steps.allSatisfy { $0.status == .ok || $0.status == .skip } }
    public var failed: LoadStep? { steps.first { $0.status == .fail } }

    private func isAfter(_ candidate: String, _ id: String) -> Bool {
        guard let a = steps.firstIndex(where: { $0.id == candidate }), let b = steps.firstIndex(where: { $0.id == id })
        else { return false }
        return a > b
    }
}
