import AppKit
import Observation
import os
import PhotoCullCore
import UniformTypeIdentifiers

private let log = Logger(subsystem: "io.github.johnw-07.photocull", category: "library")
private let libraryRootKey = "libraryRoot"            // a folder on this Mac
private let libraryOnPCKey = "libraryOnPC"            // default true: the library lives on the PC
private let libraryPCFolderKey = "libraryPCFolder"    // empty: Settings › PC's folder
private let lookThumbnailPixel = 160
let referenceStatsPixel = 512
private let pcHelpers = 8                             // 6 tile workers, the large view and its prefetch
private let tileCacheBytes: Int64 = 1 << 30
private let missingRootHint = "Plug in the SSD, or choose another library folder in Settings"
private let pcHint = "Is the PC on? Settings › PC › Test checks the connection"

/// Library: a grid of every photo under the SSD root, multi-select, looks assigned by drag or menu,
/// and the render to `-photoCullEdit`. Images: LibraryModel+Images; render: LibraryModel+Render.
@MainActor @Observable
final class LibraryModel {
    private(set) var isActive = false
    var loading: LoadProgress?
    private(set) var rootPath: String? = UserDefaults.standard.string(forKey: libraryRootKey)
    private(set) var files: (any LibraryFiles)?
    private(set) var sections: [LibrarySection] = []
    private(set) var looseCount = 0
    private(set) var looks = LookLibrary()
    var selection: Set<Shot.ID> = []
    var marquee: CGRect?
    var dropTarget: String?                 // sidebar row under a drag: look id, "none", "palette" or "grade"
    var editingPaletteID: UUID?             // the look whose palette editor is open (LibraryModel+Looks)
    var paletteDraft: [PaletteSwatch] = []
    var isShowingPresets = false
    var tiles: [Shot.ID: CGImage] = [:]     // grid images, looked when the photo has a look (LibraryModel+Images)
    var unavailable: Set<Shot.ID> = []
    var openedID: Shot.ID?                  // the large view's photo
    var photo: CGImage?                     // large view, looked
    var original: CGImage?                  // large view, as shot
    var photoFailure: String?
    var isShowingOriginal = false
    var render = RenderStep.idle            // LibraryModel+Render
    var isCheckingRender = false
    var send = SendStep.idle                // LibraryModel+Send
    var devices: [TaildropTarget] = []      // Send ▾ targets
    var devicesError: String?

    @ObservationIgnored let store: LookStore
    @ObservationIgnored private(set) var shots: [Shot] = []     // grid order
    @ObservationIgnored private(set) var position: [Shot.ID: Int] = [:]
    @ObservationIgnored private var anchor: Shot.ID?
    @ObservationIgnored var tileFrames: [Shot.ID: CGRect] = [:]
    @ObservationIgnored private var marqueeBase: Set<Shot.ID> = []
    @ObservationIgnored var raw: [Shot.ID: (image: CGImage, colors: PhotoColors)] = [:]
    @ObservationIgnored var queue: [Shot] = []
    @ObservationIgnored var visible: Set<Shot.ID> = []
    @ObservationIgnored var inFlight = 0
    @ObservationIgnored var generation = 0
    @ObservationIgnored var renderTask: Task<RenderReport, Never>?
    @ObservationIgnored var sendTask: Task<Void, Never>?
    @ObservationIgnored private(set) var sectionOf: [Shot.ID: String] = [:]
    @ObservationIgnored var previews: [Shot.ID: CGImage] = [:]     // large view: screen-size images around the open photo
    @ObservationIgnored var previewTasks: [Shot.ID: Task<Result<CGImage, Error>, Never>] = [:]   // in flight
    @ObservationIgnored var previewDirection = Direction.forward

    init(directory: URL) {
        store = LookStore(directory: directory)
        looks = store.load()
    }

    var root: URL? { rootPath.map { URL(fileURLWithPath: $0, isDirectory: true) } }

    static var isOnPC: Bool { UserDefaults.standard.object(forKey: libraryOnPCKey) as? Bool ?? true }

    /// The PC folder: Settings › Library's, else Settings › PC's (where Send to PC puts the photos).
    static var pcFolder: String {
        UserDefaults.standard.string(forKey: libraryPCFolderKey).flatMap { $0.isEmpty ? nil : $0 }
            ?? TransferModel.target().root
    }

    /// nil: on this Mac with no folder chosen.
    var isConfigured: Bool { Self.isOnPC || root != nil }

    private func makeFiles() -> (any LibraryFiles)? {
        guard Self.isOnPC else { return root.map(LocalLibrary.init(root:)) }
        let host = TransferModel.target().host
        let cache = TileCache(directory: URL.cachesDirectory.appendingPathComponent("photoCull/library-tiles", isDirectory: true))
        Task.detached(priority: .utility) { cache.trim(toBytes: tileCacheBytes) }
        return RemoteLibrary(root: Self.pcFolder, pool: LibraryAgentPool(size: pcHelpers) { LibraryAgent.ssh(host: host) },
                             cache: cache)
    }
    var photoCount: Int { shots.count }
    func shot(_ id: Shot.ID) -> Shot? { position[id].map { shots[$0] } }

    // MARK: - Open / close

    func open() {
        isActive = true
        rescan()
    }

    func rescan() {
        closeFiles()
        guard let files = makeFiles() else { loading = nil; return }
        self.files = files
        generation += 1
        (queue, inFlight, previews, previewTasks) = ([], 0, [:], [:])   // loads of the old generation return without decrementing
        let token = generation
        loading = .library(path: files.location)
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<LibraryScan, Error> in
                do { return .success(try await files.scan()) } catch { return .failure(error) }
            }.value
            guard token == generation else { return }
            switch result {
            case .success(let scan): show(scan)
            case .failure(let error): failed(error, location: files.location)
            }
        }
    }

    private func failed(_ error: Error, location: String) {
        log.error("library scan failed: \(error, privacy: .public)")
        let detail: String, hint: String
        if let error = error as? LibraryAgentError {
            (detail, hint) = (error.description, pcHint)
        } else {
            let isMissing = !FileManager.default.fileExists(atPath: location)
            (detail, hint) = (isMissing ? "not found: \(location)" : error.localizedDescription, missingRootHint)
        }
        loading = LoadProgress.library(path: location).failing("folder", detail: detail, hint: hint)
    }

    private func closeFiles() {
        guard let files else { return }
        self.files = nil
        Task { await files.close() }
    }

    /// Settings › Library changed where the library is.
    func locationChanged() {
        (sections, shots, position, selection, sectionOf, tiles, raw, unavailable) = ([], [], [:], [], [:], [:], [:], [])
        if isActive { rescan() } else { closeFiles() }
    }

    private func show(_ scan: LibraryScan) {
        (sections, looseCount) = (scan.sections, scan.looseCount)
        shots = scan.sections.flatMap(\.shots)
        position = Dictionary(uniqueKeysWithValues: shots.enumerated().map { ($1.id, $0) })
        sectionOf = Dictionary(uniqueKeysWithValues: scan.sections.flatMap { section in section.shots.map { ($0.id, section.id) } })
        selection = selection.filter { position[$0] != nil }
        for id in visible where tiles[id] == nil { if let shot = shot(id) { request(shot) } }   // dropped by the rescan
        loading = loading?.updating("scan", .ok, detail: "\(shots.count) photos")
        loading = nil
    }

    /// Esc: the large view back to the grid, or the grid back to the card.
    func close() {
        if openedID != nil { return closePhoto() }
        generation += 1
        renderTask?.cancel()
        closeFiles()
        (isActive, loading, marquee, dropTarget) = (false, nil, nil, nil)
        (tiles, unavailable, raw, queue, visible, inFlight) = ([:], [], [:], [], [], 0)
    }

    func chooseRoot() {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.prompt) = (true, false, "Use as Library")
        panel.message = "Choose the folder that holds your dated photo folders"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.path, forKey: libraryRootKey)
        rootPath = url.path
        locationChanged()
    }

    // MARK: - Selection

    /// Click: select only; ⌘ toggles; ⇧ selects the range from the last plain or ⌘ click.
    func click(_ id: Shot.ID) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), let anchor, let from = position[anchor], let to = position[id] {
            selection = Set(shots[min(from, to)...max(from, to)].map(\.id))
            return
        }
        anchor = id
        if flags.contains(.command) { selection.formSymmetricDifference([id]) } else { selection = [id] }
    }

    func selectAll() { selection = Set(shots.map(\.id)) }
    func clearSelection() { selection = [] }

    /// Marquee drag on empty grid space; ⌘ adds to the selection the drag started with.
    func dragMarquee(from start: CGPoint, to end: CGPoint) {
        if marquee == nil { marqueeBase = NSEvent.modifierFlags.contains(.command) ? selection : [] }
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x),
                          height: abs(end.y - start.y))
        marquee = rect
        selection = marqueeBase.union(tileFrames.filter { $0.value.intersects(rect) }.map(\.key))
    }

    func endMarquee() { marquee = nil }

    /// What dragging `id` carries: the whole selection when `id` is in it.
    func dragPayload(for id: Shot.ID) -> String {
        selection.contains(id) ? shots.map(\.id).filter(selection.contains).joined(separator: "\n") : id
    }

    // MARK: - Looks

    func key(_ id: Shot.ID) -> String? { shot(id).map(LibraryScanner.key) }
    func look(for id: Shot.ID) -> Look? { key(id).flatMap(looks.look(for:)) }

    func assign(_ lookID: UUID?, to ids: [Shot.ID]) {
        update(looks.assigning(lookID, to: ids.compactMap(key)))
        refreshLooks(ids)
    }

    func assignToSelection(_ lookID: UUID?) {
        guard !selection.isEmpty else { return NSSound.beep() }
        assign(lookID, to: Array(selection))
    }

    /// The look every selected photo shares (`.some(nil)` = all None); nil when nothing is selected or they differ.
    var selectionLookID: UUID?? {
        guard let first = selection.first else { return nil }
        let id = look(for: first)?.id
        return selection.allSatisfy { look(for: $0)?.id == id } ? .some(id) : nil
    }

    /// Shot ids dropped on a sidebar row (newline-separated payloads).
    func drop(_ payloads: [String], on lookID: UUID?) -> Bool {
        let ids = payloads.flatMap { $0.split(separator: "\n").map(String.init) }.filter { position[$0] != nil }
        guard !ids.isEmpty else { return false }
        assign(lookID, to: ids)
        return true
    }

    func chooseReference(_ kind: LookKind, relearning id: UUID? = nil) {
        let panel = NSOpenPanel()
        (panel.allowedContentTypes, panel.allowsMultipleSelection) = ([.image], id == nil)
        panel.message = kind == .palette ? "Choose a photo whose colors you want" : "Choose a photo whose look you want"
        guard panel.runModal() == .OK else { return }
        if let id, let url = panel.url { learn(kind, from: url, relearning: id) } else { panel.urls.forEach { learn(kind, from: $0) } }
    }

    /// Learns a grade or clones a palette from a reference image: new, or a new version of `relearning`.
    func learn(_ kind: LookKind, from url: URL, relearning id: UUID? = nil) {
        learn(kind, name: url.deletingPathExtension().lastPathComponent, relearning: id) {
            try ImageLoader().display(url, maxPixel: referenceStatsPixel)
        }
    }

    /// `learn` for any image source: `load` runs off the main actor; `name` titles a new look and the error.
    func learn(_ kind: LookKind, name: String, relearning id: UUID? = nil, load: @escaping @Sendable () throws -> CGImage) {
        Task {
            let learned = await Task.detached(priority: .userInitiated) { () -> (LookRecipe, Data)? in
                guard let image = try? load() else { return nil }
                let recipe: LookRecipe = switch kind {
                case .grade: .grade(LookStats.measure(image))
                case .palette: .palette(PaletteExtractor.extract(image).map { PaletteSwatch(lab: $0.lab, weight: $0.weight) })
                }
                return (recipe, Self.jpeg(image, maxPixel: lookThumbnailPixel))
            }.value
            guard let (recipe, thumbnail) = learned else { return Self.alert("Can't read \(name) as an image") }
            if let id {
                update(looks.relearning(id, recipe: recipe, thumbnail: thumbnail))
                refreshLooks(shots.map(\.id).filter { look(for: $0)?.id == id })
            } else {
                update(looks.adding(Look(name: name, recipe: recipe, thumbnail: thumbnail)))
            }
        }
    }

    func rename(_ id: UUID) {
        guard let current = looks.look(id: id) else { return }
        let alert = NSAlert()
        (alert.messageText, alert.informativeText) = ("Rename look", "")
        let field = NSTextField(string: current.name)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let newName = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !newName.isEmpty, newName != current.name else { return }
        update(looks.renaming(id, to: newName))
    }

    func delete(_ id: UUID) {
        guard let look = looks.look(id: id) else { return }
        let count = looks.count(of: id)
        let alert = NSAlert()
        alert.messageText = "Delete the look “\(look.name)”?"
        alert.informativeText = count > 0 ? "\(count) photos using it go back to None. Rendered copies stay." : ""
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let affected = shots.map(\.id).filter { self.look(for: $0)?.id == id }
        update(looks.deleting(id))
        refreshLooks(affected)
    }

    func update(_ next: LookLibrary) {
        looks = next
        do { try store.save(next) } catch {
            log.error("looks save failed: \(error, privacy: .public)")
            Self.alert("Couldn't save looks: \(error.localizedDescription)")
        }
    }

    static func alert(_ text: String) {
        let alert = NSAlert()
        alert.messageText = text
        alert.runModal()
    }

    nonisolated static func jpeg(_ image: CGImage, maxPixel: Int) -> Data {
        let scale = min(1, Double(maxPixel) / Double(max(image.width, image.height)))
        let (width, height) = (max(1, Int(Double(image.width) * scale)), max(1, Int(Double(image.height) * scale)))
        let data = NSMutableData()
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return Data() }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let small = ctx.makeImage() else { return Data() }
        CGImageDestinationAddImage(destination, small, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}
