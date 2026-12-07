import PhotoCullCore
import SwiftUI

/// Library palette: the splash's darkroom amber on black, mono for counts and names.
enum LibraryStyle {
    static let amber = SplashView.amber
    static let base = Color.black
    static let surface = Color(white: 0.08)
    static let raised = Color(white: 0.12)
    static let red = Color(red: 0.88, green: 0.35, blue: 0.30)
    static let mono = Font.system(.caption, design: .monospaced)
}

/// Library: look sidebar beside a toolbar and the grid of every photo under the root, newest folder first.
/// The large view covers the grid; the render sheet is one presentation switching steps, like delete.
struct LibraryView: View {
    let model: LibraryModel

    static let sidebarWidth: CGFloat = 220

    var body: some View {
        Group {
            if !model.isConfigured {
                rootPrompt
            } else {
                HStack(spacing: 0) {
                    LookSidebar(model: model).frame(width: Self.sidebarWidth)
                    Divider()
                    // The grid stays mounted under the large view so its scroll position and tiles survive.
                    let isOpen = model.openedID != nil
                    ZStack {
                        VStack(spacing: 0) {
                            LibraryToolbar(model: model)
                            Divider()
                            LibraryGrid(model: model)
                        }
                        .opacity(isOpen ? 0 : 1).disabled(isOpen).accessibilityHidden(isOpen)
                        if isOpen { LibraryPhotoView(model: model) }
                    }
                }
            }
        }
        .background(LibraryStyle.base)
        .modifier(SplashOverlay(progress: model.loading, onRetry: model.rescan, onBack: model.close))
        .sheet(isPresented: renderBinding) { RenderSheet(model: model) }
        .background { Color.clear.sheet(isPresented: sendBinding) { SendSheet(model: model) } }
    }

    private var rootPrompt: some View {
        VStack(spacing: 12) {
            Text("Choose your library folder").font(.title2)
            Text("The folder on the SSD that holds your dated photo folders").foregroundStyle(.secondary)
            Button("Choose Folder…", action: model.chooseRoot).controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Closing the send sheet stops a send in progress (Esc); a Photos import already handed off finishes anyway.
    private var sendBinding: Binding<Bool> {
        Binding(get: { model.send.isBusy }, set: { isPresented in
            guard !isPresented else { return }
            if case .result = model.send { model.dismissSendResult() } else { model.cancelSend() }
        })
    }

    /// Closing the sheet never renders: it ends the confirm or clears the result. The progress step can't close.
    private var renderBinding: Binding<Bool> {
        Binding(get: { model.render.isBusy }, set: { isPresented in
            guard !isPresented else { return }
            switch model.render {
            case .confirming: model.cancelRender()
            case .result: model.dismissRenderResult()
            default: break
            }
        })
    }
}

/// Counts, Select All, the Look and Send menus for the selection and Render N.
struct LibraryToolbar: View {
    let model: LibraryModel

    var body: some View {
        let (selected, pending) = (model.selection.count, model.pendingShots.count)
        HStack(spacing: 12) {
            Text(summary(selected: selected)).font(LibraryStyle.mono).foregroundStyle(.secondary)
            Spacer()
            Button("Select All", action: model.selectAll).keyboardShortcut("a")
            LookMenu(model: model, title: "Look") { model.assignToSelection($0) }
                .fixedSize().disabled(selected == 0)
            SendMenu(model: model).fixedSize().disabled(selected == 0 || model.send.isBusy)
            Button("Render \(pending)", action: model.requestRender)
                .buttonStyle(.borderedProminent).tint(LibraryStyle.amber)
                .disabled(pending == 0 || model.render.isBusy)
                .help("Copies every photo whose look changed into its folder’s -photoCullEdit sibling")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func summary(selected: Int) -> String {
        let loose = model.looseCount > 0 ? " · \(model.looseCount) loose in root not shown" : ""
        return "\(model.photoCount) photos · \(model.sections.count) folders · \(selected) selected\(loose)"
    }
}

/// "None" plus every look; picking one calls `onPick` (nil = None). With `marksCurrent`, a check marks `current`.
struct LookMenu: View {
    let model: LibraryModel
    let title: String
    var current: UUID?
    var marksCurrent = false
    let onPick: (UUID?) -> Void

    var body: some View {
        Menu(title) {
            Button { onPick(nil) } label: { label("None", isCurrent: marksCurrent && current == nil) }
            if !model.looks.looks.isEmpty { Divider() }
            ForEach(model.looks.sortedLooks) { look in
                Button { onPick(look.id) } label: { label(look.name, isCurrent: marksCurrent && current == look.id) }
            }
        }
    }

    @ViewBuilder private func label(_ text: String, isCurrent: Bool) -> some View {
        if isCurrent { Label(text, systemImage: "checkmark") } else { Text(text) }
    }
}

/// Sections per dated folder with pinned headers. Empty space: drag a marquee (⌘ adds), click clears.
struct LibraryGrid: View {
    let model: LibraryModel

    nonisolated static let space = "libraryGrid"
    private static let tileMinWidth: CGFloat = 160
    private static let spacing: CGFloat = 6
    private static let marqueeMinDrag: CGFloat = 4

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tileMinWidth), spacing: Self.spacing)],
                          spacing: Self.spacing, pinnedViews: [.sectionHeaders]) {
                    ForEach(model.sections) { section in
                        Section { tiles(section) } header: { header(section) }
                    }
                }
                .padding(.horizontal, Self.spacing).padding(.bottom, Self.spacing)
                .frame(minHeight: viewport.size.height, alignment: .top)
                .background { emptySpace }
                .overlay(alignment: .topLeading) { marquee }
                .coordinateSpace(.named(Self.space))
            }
        }
    }

    private func tiles(_ section: LibrarySection) -> some View {
        ForEach(section.shots) { shot in
            LibraryTile(model: model, shot: shot)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: {
                    model.tileFrames[shot.id] = $0
                }
                .onTapGesture { model.click(shot.id) }
                .simultaneousGesture(TapGesture(count: 2).onEnded { model.openPhoto(shot.id) })
                .draggable(model.dragPayload(for: shot.id))
                .contextMenu {
                    let ids = model.selection.contains(shot.id) ? Array(model.selection) : [shot.id]
                    LookMenu(model: model, title: ids.count > 1 ? "Look for \(ids.count) photos" : "Look",
                             current: model.look(for: shot.id)?.id, marksCurrent: ids.count == 1) { model.assign($0, to: ids) }
                    Button("Open") { model.openPhoto(shot.id) }
                }
                .onAppear { model.request(shot) }
                .onDisappear { model.release(shot.id) }
        }
    }

    private func header(_ section: LibrarySection) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(section.id).font(.system(.headline, design: .monospaced))
            Text("\(section.shots.count)").font(LibraryStyle.mono).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 4).padding(.vertical, 8)
        .background(LibraryStyle.base.opacity(0.92))
    }

    private var emptySpace: some View {
        LibraryStyle.base
            .contentShape(Rectangle())
            .onTapGesture { model.clearSelection() }
            .gesture(DragGesture(minimumDistance: Self.marqueeMinDrag, coordinateSpace: .named(Self.space))
                .onChanged { model.dragMarquee(from: $0.startLocation, to: $0.location) }
                .onEnded { _ in model.endMarquee() })
    }

    @ViewBuilder private var marquee: some View {
        if let rect = model.marquee {
            Rectangle()
                .fill(LibraryStyle.amber.opacity(0.08))
                .strokeBorder(LibraryStyle.amber, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .allowsHitTesting(false)
        }
    }
}

/// One photo: its image with the look applied, an amber ring when selected, and the look's name as a chip.
/// A dot on the chip means the look isn't rendered yet.
struct LibraryTile: View {
    let model: LibraryModel
    let shot: Shot

    private static let aspectRatio: CGFloat = 3 / 2
    private static let cornerRadius: CGFloat = 3
    private static let ringWidth: CGFloat = 2.5

    var body: some View {
        let (isSelected, look) = (model.selection.contains(shot.id), model.look(for: shot.id))
        VStack(spacing: 3) {
            ZStack(alignment: .bottomLeading) {
                ZStack {
                    LibraryStyle.raised
                    if let image = model.tiles[shot.id] {
                        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                    } else if model.unavailable.contains(shot.id) {
                        Text("No preview").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                if let look { chip(look) }
            }
            .aspectRatio(Self.aspectRatio, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Self.cornerRadius)
                    .strokeBorder(isSelected ? LibraryStyle.amber : .clear, lineWidth: Self.ringWidth)
            }
            Text(shot.primary.lastPathComponent).font(LibraryStyle.mono).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(isSelected ? LibraryStyle.amber : .secondary)
        }
        .contentShape(Rectangle())
    }

    private func chip(_ look: Look) -> some View {
        let isPending = model.key(shot.id).map { !model.looks.pending(keys: [$0]).isEmpty } ?? false
        return HStack(spacing: 4) {
            if isPending { Circle().fill(LibraryStyle.amber).frame(width: 5, height: 5) }
            Text(look.name).lineLimit(1)
        }
        .font(LibraryStyle.mono)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(.black.opacity(0.7), in: Capsule())
        .padding(5)
    }
}
