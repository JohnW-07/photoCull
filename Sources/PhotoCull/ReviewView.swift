import PhotoCullCore
import SwiftUI

/// Review: header with count, size and the Delete button above a grid of rejected shots (click = un-reject).
/// One sheet, up while `ReviewModel.isBusy`, switches confirm → progress → result, so no second presentation can race
/// the first one's dismissal. Driven by `ReviewModel` through `Binding(get:set:)`.
struct ReviewView: View {
    let model: AppModel

    private static let tileMinWidth: CGFloat = 180
    private static let spacing: CGFloat = 8

    var body: some View {
        let shots = model.state.rejectedShots
        VStack(spacing: 0) {
            ReviewHeader(model: model, count: shots.count, size: ReviewModel.sizeText(shots))
            Divider()
            if shots.isEmpty {
                Text("No rejects").font(.title2).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                grid(shots)
            }
        }
        .sheet(isPresented: sheetBinding) { DeleteSheet(model: model) }
    }

    private func grid(_ shots: [Shot]) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tileMinWidth), spacing: Self.spacing)],
                      spacing: Self.spacing) {
                ForEach(shots) { shot in
                    ReviewTile(image: model.review.images[shot.id],
                               isUnavailable: model.review.unavailable.contains(shot.id),
                               filename: shot.primary.lastPathComponent)
                        .onTapGesture { model.unrejectInReview(shot.id) }
                        .onAppear { model.review.request(shot) }
                        .onDisappear { model.review.release(shot.id) }
                }
            }
            .padding(Self.spacing)
        }
    }

    /// Closing the sheet (Esc, Cancel, Close) never deletes: it ends the confirm or clears the result so `isBusy` ends.
    private var sheetBinding: Binding<Bool> {
        Binding(get: { model.review.isBusy }, set: { isPresented in
            guard !isPresented else { return }
            if model.review.isConfirming { model.cancelDelete() }
            if model.review.result != nil { model.dismissDeleteResult() }
        })
    }
}

/// The delete sheet's content for the current step. The progress step cannot be dismissed.
struct DeleteSheet: View {
    let model: AppModel

    var body: some View {
        if let result = model.review.result {
            DeleteResultView(result: result, onClose: model.dismissDeleteResult)
        } else if model.review.isDeleting {
            let review = model.review
            VStack(alignment: .leading, spacing: 10) {
                Text(review.progressText).font(.headline).monospacedDigit()
                ProgressView(value: Double(review.deletedCount), total: Double(max(review.deleteTotal, 1)))
            }
            .padding(20)
            .frame(width: DeleteConfirmView.width)
            .interactiveDismissDisabled()
        } else {
            DeleteConfirmView(model: model)
        }
    }
}

/// "Permanently delete N photos …?" Cancel is the Esc button; Delete has NO keyboard shortcut, so Return never deletes.
struct DeleteConfirmView: View {
    let model: AppModel

    static let width: CGFloat = 420

    var body: some View {
        let shots = model.review.pendingShots
        VStack(alignment: .leading, spacing: 12) {
            Text("Permanently delete \(shots.count) photos from \(model.card?.name ?? "")? This cannot be undone.")
                .font(.headline).fixedSize(horizontal: false, vertical: true)
            Text("\(shots.count) photos · \(ReviewModel.sizeText(shots))").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", action: model.cancelDelete).keyboardShortcut(.cancelAction)
                Button("Delete", role: .destructive, action: model.confirmDelete)
                    .buttonStyle(.borderedProminent).tint(.red)
            }
        }
        .padding(20)
        .frame(width: Self.width)
    }
}

/// "N rejected · X GB", the locked-card text, delete progress and the "Delete N photos (X GB)" button.
struct ReviewHeader: View {
    let model: AppModel
    let count: Int
    let size: String

    var body: some View {
        HStack(spacing: 12) {
            Text("\(count) rejected · \(size)").font(.headline)
            if model.card?.isReadOnly == true { Text(lockedCardText).font(.callout).foregroundStyle(.orange) }
            Spacer()
            if model.review.isDeleting {
                ProgressView(value: Double(model.review.deletedCount), total: Double(max(model.review.deleteTotal, 1)))
                    .frame(width: 120)
                Text(model.review.progressText).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            Button("Delete \(count) photos (\(size))", role: .destructive) { model.requestDelete() }   // click only
                .buttonStyle(.borderedProminent).tint(.red)
                .disabled(!model.canDelete || model.review.isBusy)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

/// One rejected shot: embedded preview fitted in a 3:2 box with the filename underneath.
struct ReviewTile: View {
    let image: CGImage?
    let isUnavailable: Bool
    let filename: String

    private static let aspectRatio: CGFloat = 3 / 2
    private static let cornerRadius: CGFloat = 4

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Color(white: 0.12)
                if let image {
                    Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                } else if isUnavailable {
                    Text("No preview").font(.caption).foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .aspectRatio(Self.aspectRatio, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
            Text(filename).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .contentShape(Rectangle())
    }
}

/// After a delete: how many photos were removed and, per failed file, its name and the reason. Esc or Close dismisses.
struct DeleteResultView: View {
    let result: DeleteResult
    let onClose: () -> Void

    private static let width: CGFloat = 460
    private static let listMaxHeight: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Deleted \(result.deleted.count) photos (\(ReviewModel.sizeText(result.deleted)))").font(.headline)
            if !result.failures.isEmpty {
                Text("\(result.failures.count) files could not be deleted:").foregroundStyle(.red)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(result.failures, id: \.url) { failure in
                            Text(failure.url.lastPathComponent).font(.callout.monospaced())
                            Text(failure.reason).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: Self.listMaxHeight)
            }
            HStack {
                Spacer()
                Button("Close", action: onClose).keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: Self.width)
    }
}
