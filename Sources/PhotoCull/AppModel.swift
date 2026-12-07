import AppKit
import Observation
import os
import PhotoCullCore

private let log = Logger(subsystem: "io.github.johnw-07.photocull", category: "app")
private let cacheWorkers = 1
private let burstRecomputeBatch = 50               // dates per burst recompute
private let repeatSettleDelay = Duration.milliseconds(150)
private let settingsWindowID = "com_apple_SwiftUI_Settings_window"   // keys there never reach culling
private let metadataYieldPoll = Duration.milliseconds(50)   // Header reads wait for the display read

/// Startup, card selection, navigation and image display for the single-window app.
@MainActor @Observable
final class AppModel {
    private(set) var cards: [CardVolume] = []
    private(set) var card: CardVolume?
    private(set) var isScanning = false
    private(set) var state = CullState(shots: [])
    private(set) var banners: [String] = []
    var isHome = true                       // the Cull / Recolor choice; the open card stays underneath
    var isPCOnline: Bool?                   // set by AppModel+Home: boot's `pc link`; nil until checked
    var loading: LoadProgress? = .boot()    // the splash: boot (AppModel+Home), then while a card opens
    var image: CGImage?                     // image … isFullImage: set only by AppModel+Display
    var imageID: Shot.ID?
    var failureText: String?
    private(set) var burstByID: [Shot.ID: Burst] = [:]
    let zoom = ZoomModel()
    let info = InfoModel()
    let compare = CompareModel()
    let review = ReviewModel()
    let calibration = CalibrationModel()
    let meter = StatsModel()
    let library: LibraryModel
    let transfer = TransferModel()

    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private(set) var cache: PreviewCache?
    @ObservationIgnored private var dates: [Shot.ID: Date] = [:]
    @ObservationIgnored private(set) var direction = Direction.forward
    @ObservationIgnored private(set) var isEjected = false
    @ObservationIgnored private(set) var isRepeating = false
    @ObservationIgnored var isFullImage = false
    @ObservationIgnored private(set) var generation = 0
    @ObservationIgnored var isThumbnailPending = false
    @ObservationIgnored private(set) var isLanding = false      // show() runs for an arrow press that moved
    @ObservationIgnored private var isAtEdge = false
    @ObservationIgnored let flips = FlipSignpost()
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var changesTask: Task<Void, Never>?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var metadataTask: Task<Void, Never>?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored var isSaveDisabled = false      // --bench: the session loads but is never written
    @ObservationIgnored var isTransferEnabled = true    // --bench without --upload: nothing is sent to the PC
    @ObservationIgnored var pinnedVolume: String?       // --card: the only volume ever listed or auto-opened
    @ObservationIgnored var onCacheEvent: ((Shot.ID) -> Void)?   // --bench: after each cache event

    init() {
        let directory = URL.applicationSupportDirectory.appendingPathComponent("photoCull", isDirectory: true)
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { log.error("cannot create \(directory.path, privacy: .public): \(error, privacy: .public)") }
        store = SessionStore(directory: directory)
        library = LibraryModel(directory: directory)
    }

    var screen: Screen {
        if library.isActive { return library.openedID == nil ? .library : .libraryPhoto }
        if isHome { return .home }
        return card == nil ? .picker : review.isActive ? .review : compare.isActive ? .compare : zoom.isActive ? .zoom : .viewer
    }

    // MARK: - Cards

    func start() {
        guard changesTask == nil else { return }
        NSApp.activate()
        installKeyMonitor()
        cards = availableCards()
        changesTask = Task { [weak self] in
            for await _ in VolumeService.changes() { self?.refreshCards() }
        }
        Task { await boot() }
    }

    /// Cull from home: back to the open card, or open the only card (a re-inserted ejected card resumes).
    func enterCull() {
        isHome = false
        if isEjected, let card, let back = cards.first(where: { $0.id == card.id }) { Task { await open(back) }; return }
        if card == nil, cards.count == 1, let only = cards.first { Task { await open(only) } }
    }

    /// Home keeps the open card, its session and its upload running.
    func goHome() {
        zoom.close()
        isHome = true
    }

    private func refreshCards() {
        let previous = Set(cards.map(\.id))
        cards = availableCards()
        if let card, !cards.contains(where: { $0.id == card.id }), !isEjected {
            isEjected = true
            metadataTask?.cancel()
            transfer.stop()
            banners.append("Card ejected — marks are saved; reinsert it to resume")
        }
        guard !isHome, let mounted = cards.first(where: { !previous.contains($0.id) }), card == nil || isEjected else { return }
        Task { await open(mounted) }
    }

    func open(_ card: CardVolume) async {
        reset()
        let token = generation
        self.card = card
        loading = .card(name: card.name)
        isScanning = true
        let result = await Task.detached(priority: .userInitiated) { Result { try CardScanner.scan(dcim: card.dcim) } }.value
        await saveTask?.value   // load must see the last save (remount)
        guard token == generation else { return }
        isScanning = false
        guard !isEjected else { loading = nil; return }   // ejected mid-scan: keep the eject banner
        switch result {
        case .failure(let error):
            log.error("scan failed: \(error, privacy: .public)")
            failLoading(error)
            banners = ["Cannot read the card: \(error.localizedDescription) — check System Settings › "
                       + "Privacy & Security › Files and Folders"]
        case .success(let shots):
            begin(card, shots: shots)
        }
    }

    private func begin(_ card: CardVolume, shots: [Shot]) {
        let restore = store.load(volumeUUID: card.id, shots: shots, dates: [:])
        let initial = CullState(shots: shots, rejects: restore.rejects)
        state = restore.lastShotID.map(initial.jumped(to:)) ?? initial
        banners = Self.banners(card: card, shots: shots, restore: restore)
        scanFinished(photos: shots.count, restoredRejects: restore.rejects.count)
        let maxPixel = Self.screenMaxPixel()
        let window = meter.begin(maxImages: AdaptiveWindow.maxImages(physicalMemory: ProcessInfo.processInfo.physicalMemory,
                                                                     maxPixel: maxPixel))
        let cache = PreviewCache(loader: ImageLoader(), ahead: window.ahead, behind: window.behind,
                                 workers: cacheWorkers, maxPixel: maxPixel)
        self.cache = cache
        eventsTask = Task { [weak self] in
            for await id in cache.events { self?.cacheDidUpdate(id); self?.onCacheEvent?(id) }
        }
        loadMetadata(shots, from: state.index, token: generation)
        if isTransferEnabled {
            transfer.begin(card: card, shots: shots, shouldPause: { [weak self] in await self?.isDisplayPending() ?? false })
            transfer.update(state)
        }
        show()
    }

    /// Splash › back: leave the card that failed to open.
    func closeCard() { reset() }

    private func reset() {
        generation += 1
        loading = nil
        transfer.stop()
        [eventsTask, metadataTask, settleTask].forEach { $0?.cancel() }
        (card, cache, isEjected, isRepeating, isScanning, isThumbnailPending) = (nil, nil, false, false, false, false)
        (state, dates, burstByID, banners) = (CullState(shots: []), [:], [:], [])
        (image, imageID, failureText, isFullImage) = (nil, nil, nil, false)
        zoom.close()
        compare.close()
        review.close()
        info.clear()
    }

    // MARK: - Metadata and bursts

    private func loadMetadata(_ shots: [Shot], from index: Int, token: Int) {
        metadataTask = Task.detached(priority: .utility) { [weak self] in
            var batch: [Shot.ID: Date] = [:]
            for i in MetadataLoader.order(count: shots.count, from: index) {
                while !Task.isCancelled, await self?.isDisplayPending() == true {
                    try? await Task.sleep(for: metadataYieldPoll)
                }
                if Task.isCancelled { return }
                guard let date = MetadataLoader.load(shots[i].primary).captureDate else { continue }
                batch[shots[i].id] = date
                if batch.count >= burstRecomputeBatch {
                    await self?.addDates(batch, token: token)
                    batch = [:]
                }
            }
            await self?.addDates(batch, token: token)
        }
    }

    func addDates(_ batch: [Shot.ID: Date], token: Int) {
        guard token == generation else { return }
        dates.merge(batch) { _, new in new }
        let bursts = BurstGrouper.group(state.shots.map { ($0.id, dates[$0.id]) }, maxGap: BurstGrouper.defaultMaxGap)
        burstByID = Dictionary(bursts.flatMap { burst in burst.shotIDs.map { ($0, burst) } },
                               uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Keyboard and navigation

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            // Settings and panels (alerts, open panels) keep their keys: typing a look's name must not cull.
            guard event.window?.identifier?.rawValue != settingsWindowID, !(event.window is NSPanel) else { return event }
            if MainActor.assumeIsolated({ Self.isPaste(event) && self?.pasteIntoLibrary() == true }) { return nil }
            guard let input = KeyInput(event) else { return event }
            let isHandled = MainActor.assumeIsolated { self?.handle(input) ?? false }
            return isHandled ? nil : event
        }
    }

    /// ⌘V outside a text field (those keep normal paste).
    private static func isPaste(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.charactersIgnoringModifiers == "v"
            && event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command
            && !(event.window?.firstResponder is NSText)
    }

    /// The library clones hues from a pasted image; elsewhere ⌘V does nothing here.
    private func pasteIntoLibrary() -> Bool {
        library.isActive && library.isConfigured && !library.render.isBusy && library.pasteReference()
    }

    func handle(_ input: KeyInput) -> Bool {
        guard input.isDown else {
            if input.key == .left || input.key == .right { settle() }
            if KeyMap.command(for: input.key, on: screen) == .showOriginal { library.showOriginal(false) }
            return false
        }
        if library.isActive { return handleLibrary(input) }
        let command = KeyMap.command(for: input.key, on: screen)
        if screen == .home { return handleHome(command, isRepeat: input.isRepeat) }
        if command == .goHome, !review.isBusy {
            if !input.isRepeat { flips.cancel(); goHome() }
            return true
        }
        if command == .openLibrary, !review.isBusy {     // before the eject guard: the SSD is often what replaced the card
            if !input.isRepeat { flips.cancel(); library.open() }
            return true
        }
        guard !isEjected, !review.isBusy, let command else { return false }
        let before = state.current?.id
        if !input.isRepeat { meter.pressed(index: state.index) }
        perform(command, isRepeat: input.isRepeat)
        if let id = state.current?.id, id != before, screen == .viewer { flips.begin(id) }   // viewer flips only
        return true
    }

    private func perform(_ command: Command, isRepeat: Bool) {
        if compare.isActive { return performCompare(command, isRepeat: isRepeat) }
        if review.isActive { return performReview(command, isRepeat: isRepeat) }
        switch command {
        case .previous: navigate(.backward, isRepeat: isRepeat)
        case .next: navigate(.forward, isRepeat: isRepeat)
        case .toggleReject: apply(state.togglingReject(), direction: .forward)
        case .undo:
            let undone = state.undone()
            apply(undone, direction: undone.index < state.index ? .backward : .forward)
        case .toggleZoom: if !isRepeat { zoom.toggle(state.current) }
        case .toggleInfo: if !isRepeat { info.toggle(state.current) }
        case .toggleStats: if !isRepeat { meter.toggleVisible() }
        case .close: zoom.close()
        case .openCompare: if !isRepeat { flips.cancel(); openCompare() }   // viewer hidden: no flip to measure
        case .openReview: if !isRepeat { flips.cancel(); openReview() }   // viewer hidden: no flip to measure
        case .keepOnlySelection, .showOriginal: break     // not bound on the viewer or zoom
        case .openLibrary, .goHome: break                 // handled in handle(), before the eject guard
        case .openCull: break                             // home only
        }
    }

    /// At either end of the card the photo nudges once per press, or once when a held key reaches it.
    private func navigate(_ direction: Direction, isRepeat: Bool) {
        isRepeating = isRepeat
        let next = state.moved(direction)
        if next == state {
            if !isRepeat || !isAtEdge { meter.bump(direction) }
            isAtEdge = true
        } else {
            (isAtEdge, isLanding) = (false, true)
            apply(next, direction: direction)
            isLanding = false
        }
        if isRepeat { scheduleSettle() }
    }

    func apply(_ next: CullState, direction: Direction) {
        guard next != state else { return }
        state = next
        self.direction = direction
        transfer.update(state)
        save()
        show()
    }

    private func scheduleSettle() {
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: repeatSettleDelay)
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    private func settle() {
        settleTask?.cancel()
        guard isRepeating else { return }
        isRepeating = false
        show()
    }

    private func save() {
        guard let card, !isSaveDisabled else { return }
        let (store, state, dates, previous) = (store, state, dates, saveTask)
        saveTask = Task.detached(priority: .utility) {
            await previous?.value
            do { try store.save(state, volumeUUID: card.id, dates: dates) }
            catch { log.error("session save failed: \(error, privacy: .public)") }
        }
    }
}
