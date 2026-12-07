import PhotoCullCore
import SwiftUI

/// One library photo with its look; hold `\` for the original. The bar under it names the file and holds the
/// photo's Look menu. ← → move through the grid, Esc goes back to it.
struct LibraryPhotoView: View {
    let model: LibraryModel

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                LibraryStyle.base
                if let failure = model.photoFailure {
                    Text(failure).multilineTextAlignment(.center).foregroundStyle(LibraryStyle.red)
                } else if let image = model.isShowingOriginal ? model.original ?? model.photo : model.photo {
                    Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                } else {
                    ProgressView()
                }
            }
            .overlay(alignment: .topLeading) {
                if model.isShowingOriginal { badge("ORIGINAL") }
            }
            if let id = model.openedID, let shot = model.shot(id) { bar(shot) }
        }
    }

    private func bar(_ shot: Shot) -> some View {
        let look = model.look(for: shot.id)
        return HStack(spacing: 12) {
            Text(shot.id).font(LibraryStyle.mono).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer()
            LookMenu(model: model, title: look?.name ?? "None", current: look?.id, marksCurrent: true) { model.assign($0, to: [shot.id]) }
                .fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(LibraryStyle.surface)
    }

    private func badge(_ text: String) -> some View {
        Text(text).font(LibraryStyle.mono).foregroundStyle(.black)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(LibraryStyle.amber, in: Capsule())
            .padding(12)
    }
}
