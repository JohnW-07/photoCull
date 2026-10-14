import PhotoCullCore
import SwiftUI

/// Shown when several cards are mounted: click one to open it.
struct CardPickerView: View {
    let cards: [CardVolume]
    let onPick: (CardVolume) -> Void

    private static let width: CGFloat = 360

    var body: some View {
        VStack(spacing: 12) {
            Text("Choose a card").font(.title2)
            ForEach(cards) { card in
                Button { onPick(card) } label: {
                    HStack {
                        Image(systemName: "sdcard")
                        Text(card.name)
                        Spacer()
                        if card.isReadOnly { Image(systemName: "lock").foregroundStyle(.secondary) }
                    }
                    .frame(width: Self.width)
                }
                .controlSize(.large)
            }
        }
    }
}
