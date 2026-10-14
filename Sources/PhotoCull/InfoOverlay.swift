import Foundation
import Observation
import PhotoCullCore
import SwiftUI

/// EXIF overlay visibility (persists while navigating) and the current shot's metadata, read on demand.
@MainActor @Observable
final class InfoModel {
    private(set) var isVisible = false
    private var loaded: (id: Shot.ID, metadata: ShotMetadata)?
    @ObservationIgnored private var requestedID: Shot.ID?

    func toggle(_ shot: Shot?) {
        isVisible.toggle()
        follow(shot)
    }

    /// While visible, reads the header of a shot whose metadata is not loaded; stale results are dropped.
    func follow(_ shot: Shot?) {
        guard isVisible, let shot, shot.id != requestedID else { return }
        requestedID = shot.id
        Task { [weak self] in
            let metadata = await Task.detached(priority: .userInitiated) { MetadataLoader.load(shot.primary) }.value
            guard let self, self.requestedID == shot.id else { return }
            self.loaded = (shot.id, metadata)
        }
    }

    func metadata(for id: Shot.ID?) -> ShotMetadata? { loaded?.id == id ? loaded?.metadata : nil }

    func clear() { (loaded, requestedID) = (nil, nil) }
}

/// Top-left translucent box: exposure line, then capture time and pixel size. Missing fields are omitted.
struct InfoOverlay: View {
    let metadata: ShotMetadata

    private static let padding: CGFloat = 8
    private static let cornerRadius: CGFloat = 6
    private static let backgroundOpacity = 0.55
    private static let fieldSeparator = "   "
    private static let lineSpacing: CGFloat = 2

    var body: some View {
        let lines = Self.lines(for: metadata)
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: Self.lineSpacing) {
                ForEach(lines, id: \.self) { Text($0) }
            }
            .font(.callout.monospacedDigit())
            .foregroundStyle(.white)
            .padding(Self.padding)
            .background(.black.opacity(Self.backgroundOpacity), in: RoundedRectangle(cornerRadius: Self.cornerRadius))
            .allowsHitTesting(false)
        }
    }

    static func lines(for metadata: ShotMetadata) -> [String] {
        let exposure = [
            metadata.shutter,
            metadata.aperture.map { "ƒ/\(decimal($0))" },
            metadata.iso.map { "ISO \($0)" },
            metadata.focalLength.map { "\(decimal($0)) mm" },
        ]
        let capture = [
            metadata.captureDate.map(timeFormatter.string(from:)),
            metadata.pixelSize.map { "\(Int($0.width)) × \(Int($0.height))" },
        ]
        return [exposure, capture]
            .map { $0.compactMap { $0 }.joined(separator: fieldSeparator) }
            .filter { !$0.isEmpty }
    }

    /// One decimal, trailing ".0" dropped: 2.8 → "2.8", 8.0 → "8".
    private static func decimal(_ value: Double) -> String {
        let text = String(format: "%.1f", value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}
