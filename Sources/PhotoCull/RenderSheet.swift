import PhotoCullCore
import SwiftUI

/// Render: confirm → progress → result in one sheet. Rendering only adds copies; originals are never touched.
struct RenderSheet: View {
    let model: LibraryModel

    private static let width: CGFloat = 440
    private static let listMaxHeight: CGFloat = 240

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.render {
            case .idle: EmptyView()
            case .confirming(let count, let folders, let overwrites): confirm(count, folders, overwrites)
            case .rendering(let done, let total): progress(done, total)
            case .result(let rendered, let failures): result(rendered, failures)
            }
        }
        .padding(20)
        .frame(width: Self.width, alignment: .leading)
    }

    @ViewBuilder private func confirm(_ count: Int, _ folders: [String], _ overwrites: Int) -> some View {
        Text("Render \(count) photos with their looks?").font(.headline)
        Text("New JPEG copies go into:").foregroundStyle(.secondary)
        Self.list(folders.map { Text($0).font(.callout.monospaced()) })
        if overwrites > 0 {
            Text("\(overwrites) earlier copies will be replaced.").foregroundStyle(LibraryStyle.amber)
        }
        HStack {
            Spacer()
            Button("Cancel", action: model.cancelRender).keyboardShortcut(.cancelAction)
            Button("Render", action: model.confirmRender).keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent).tint(LibraryStyle.amber)
        }
    }

    @ViewBuilder private func progress(_ done: Int, _ total: Int) -> some View {
        Text("Rendering \(done) of \(total)…").font(.headline).monospacedDigit()
        ProgressView(value: Double(done), total: Double(max(total, 1))).tint(LibraryStyle.amber)
        HStack {
            Spacer()
            Button("Stop", action: model.cancelRender)
        }
        .interactiveDismissDisabled()
    }

    @ViewBuilder private func result(_ rendered: Int, _ failures: [RenderFailure]) -> some View {
        Text("Rendered \(rendered) photos").font(.headline)
        if !failures.isEmpty {
            Text("\(failures.count) photos could not be rendered:").foregroundStyle(LibraryStyle.red)
            Self.failureList(failures)
        }
        HStack {
            Spacer()
            Button("Close", action: model.dismissRenderResult).keyboardShortcut(.cancelAction)
        }
    }

    /// Each failed photo with its reason (also used by the send sheet).
    static func failureList(_ failures: [RenderFailure]) -> some View {
        list(failures.map { failure in
            VStack(alignment: .leading, spacing: 2) {
                Text(failure.shotID).font(.callout.monospaced())
                Text(failure.reason).font(.caption).foregroundStyle(.secondary)
            }
        })
    }

    private static func list<Row: View>(_ rows: [Row]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows.indices, id: \.self) { rows[$0] }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: Self.listMaxHeight)
        .fixedSize(horizontal: false, vertical: true)
    }
}
