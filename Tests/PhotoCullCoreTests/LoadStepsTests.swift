import Testing
@testable import PhotoCullCore

struct LoadStepsTests {
    @Test func cardStepsInOrder() {
        let progress = LoadProgress.card(name: "SDCARD")
        #expect(progress.steps.map(\.id) == ["card", "scan", "session", "photo"])
        #expect(progress.steps.map(\.status) == [.ok, .run, .wait, .wait])
        #expect(progress.steps[0].detail == "SDCARD")
    }
    @Test func okAdvancesNext() {
        let progress = LoadProgress.card(name: "c").updating("scan", .ok, detail: "640 photos")
        #expect(progress.steps.map(\.status) == [.ok, .ok, .run, .wait])
        #expect(progress.steps[1].detail == "640 photos")
    }
    @Test func failStopsOtherRunningSteps() {
        let progress = LoadProgress.library(path: "/x").failing("folder", detail: "missing", hint: "plug in")
        #expect(progress.steps.map(\.status) == [.fail, .wait])
    }
    @Test func failHaltsWithHint() {
        let progress = LoadProgress.card(name: "c").failing("scan", detail: "denied", hint: "check permissions")
        #expect(progress.failed?.id == "scan")
        #expect(progress.failed?.detail == "denied")
        #expect(progress.hint == "check permissions")
        #expect(!progress.isDone)
    }
    @Test func isDoneWhenAllOk() {
        let done = LoadProgress.library(path: "/ssd").updating("scan", .ok)
        #expect(LoadProgress.library(path: "/ssd").steps.map(\.id) == ["folder", "scan"])
        #expect(done.isDone)
        #expect(done.failed == nil)
    }
    @Test func bootStepsSkipWithoutHalting() {
        let boot = LoadProgress.boot()
        #expect(boot.steps.map(\.id) == ["app", "looks", "cards", "pc", "home"])
        #expect(boot.steps.map(\.status) == [.ok, .run, .wait, .wait, .wait])
        let offline = boot.updating("looks", .ok, detail: "3 looks").updating("cards", .ok, detail: "none")
            .updating("pc", .skip, detail: "offline")
        #expect(offline.steps.map(\.status) == [.ok, .ok, .ok, .skip, .run])
        #expect(offline.failed == nil)
        #expect(offline.updating("home", .ok).isDone)
    }
}
