import PhotoCullCore

/// Boot and home: checks on launch, then Cull or Recolor.
extension AppModel {
    /// Each row is a real check; none can halt the launch. `--card` goes straight on into Cull.
    func boot() async {
        loading = .boot()
        let looks = library.looks.looks
        let favorites = looks.filter(\.isFavorite).count
        loading = loading?.updating("looks", .ok, detail: "\(looks.count) saved" + (favorites > 0 ? " · \(favorites) ★" : ""))
        loading = loading?.updating("cards", .ok, detail: cards.isEmpty ? "none inserted" : cards.map(\.name).joined(separator: ", "))
        let host = TransferModel.target().host
        let isOnline = await HostProbe.ssh(host: host)
        isPCOnline = isOnline
        loading = loading?.updating("pc", isOnline ? .ok : .skip, detail: isOnline ? host : "offline — recolor needs it")
        loading = loading?.updating("home", .ok)
        loading = nil
        if pinnedVolume != nil { enterCull() }
    }

    func handleHome(_ command: Command?, isRepeat: Bool) -> Bool {
        guard let command else { return false }
        guard !isRepeat, loading == nil else { return true }   // keys wait for the boot splash
        switch command {
        case .openCull: enterCull()
        case .openLibrary: library.open()
        default: return false
        }
        return true
    }
}
