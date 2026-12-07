import PhotoCullCore
import SwiftUI

/// Home: after the boot splash, choose Cull (C) or Recolor (R). Each tile shows its live state.
struct HomeView: View {
    let model: AppModel

    private static let tileSize = CGSize(width: 300, height: 210)
    private static let mono = Font.system(.body, design: .monospaced)

    var body: some View {
        VStack(spacing: 28) {
            Text("photoCull").font(.system(size: 24, weight: .medium, design: .monospaced)).tracking(-0.5)
                .foregroundStyle(Theme.text)
            HStack(spacing: 20) {
                tile(key: "C", title: "cull", subtitle: "keep or reject from the card, send keepers to the pc",
                     rows: cullRows, action: model.enterCull)
                tile(key: "R", title: "recolor", subtitle: "clone hues and grades onto your library",
                     rows: recolorRows, action: model.library.open)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.base)
    }

    private var cullRows: [(StepStatus, String)] {
        if let card = model.card {
            return [(.ok, "\(card.name) open"), (.ok, "\(model.state.shots.count) photos · \(model.state.rejects.count) rejected")]
        }
        return model.cards.isEmpty ? [(.wait, "insert an SD card")] : model.cards.map { (.ok, $0.name) }
    }

    private var recolorRows: [(StepStatus, String)] {
        let looks = model.library.looks.looks
        let favorites = looks.filter(\.isFavorite).count
        let pc: (StepStatus, String) = switch model.isPCOnline {
        case true: (.ok, "pc online")
        case false: (.skip, "pc offline")
        case nil: (.run, "pc checking")
        }
        return [(.ok, "\(looks.count) looks" + (favorites > 0 ? " · \(favorites) ★" : "")),
                LibraryModel.isOnPC ? pc : (.ok, "library on this mac")]
    }

    private func tile(key: String, title: String, subtitle: String, rows: [(StepStatus, String)],
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.system(size: 22, weight: .medium, design: .monospaced)).foregroundStyle(Theme.text)
                    Spacer()
                    Text(key).font(Self.mono.weight(.semibold)).foregroundStyle(Theme.amber)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.amber.opacity(0.6)))
                }
                Text(subtitle).font(.callout).foregroundStyle(Theme.mute).fixedSize(horizontal: false, vertical: true)
                Spacer()
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 10) {
                            Text(Self.glyph(row.0)).foregroundStyle(row.0 == .ok || row.0 == .run ? Theme.amber : Theme.mute)
                            Text(row.1).foregroundStyle(row.0 == .ok ? Theme.text : Theme.mute).lineLimit(1)
                        }
                    }
                }
                .font(Self.mono)
            }
            .padding(18)
            .frame(width: Self.tileSize.width, height: Self.tileSize.height, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(TileStyle())
    }

    private static func glyph(_ status: StepStatus) -> String {
        switch status {
        case .ok: "✓"
        case .run: "◌"
        case .skip: "–"
        case .fail: "✕"
        case .wait: "·"
        }
    }
}

/// A hairline tile that warms to amber while pressed.
private struct TileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Theme.amber.opacity(0.08) : Theme.line.opacity(0.35),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(configuration.isPressed ? Theme.amber : Theme.line, lineWidth: 1))
    }
}
