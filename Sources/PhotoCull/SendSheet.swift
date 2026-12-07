import PhotoCullCore
import SwiftUI

/// Send: preparing → sending → result in one sheet. Library files are only read.
struct SendSheet: View {
    let model: LibraryModel

    private static let width: CGFloat = 440

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.send {
            case .idle: EmptyView()
            case .preparing(let done, let total, let destination): preparing(done, total, destination)
            case .sending(let count, let destination): sending(count, destination)
            case .result(let sent, let destination, let failures, let error): result(sent, destination, failures, error)
            }
        }
        .padding(20)
        .frame(width: Self.width, alignment: .leading)
    }

    @ViewBuilder private func preparing(_ done: Int, _ total: Int, _ destination: SendDestination) -> some View {
        Text("Preparing \(done) of \(total) for \(destination.label)…").font(.headline).monospacedDigit()
        ProgressView(value: Double(done), total: Double(max(total, 1))).tint(LibraryStyle.amber)
        stopRow
    }

    @ViewBuilder private func sending(_ count: Int, _ destination: SendDestination) -> some View {
        Text(destination == .photos ? "Adding \(count) photos to Photos…" : "Sending \(count) photos to \(destination.label)…")
            .font(.headline)
        ProgressView().progressViewStyle(.linear).tint(LibraryStyle.amber)
        if destination != .photos { stopRow }        // a Photos import can't be stopped once it has started
    }

    private var stopRow: some View {
        HStack {
            Spacer()
            Button("Stop", action: model.cancelSend)
        }
        .interactiveDismissDisabled()
    }

    @ViewBuilder private func result(_ sent: Int, _ destination: SendDestination, _ failures: [RenderFailure],
                                     _ error: String?) -> some View {
        if let error {
            Text("Couldn’t send to \(destination.label)").font(.headline)
            Text(error).font(.callout).foregroundStyle(LibraryStyle.red).textSelection(.enabled)
        } else {
            Text(destination == .photos ? "Added \(sent) photos to Photos" : "Sent \(sent) photos to \(destination.label)")
                .font(.headline)
            if case .device = destination, sent > 0 {
                Text("On an iPhone they’re in Files › Tailscale").foregroundStyle(.secondary)
            }
        }
        if !failures.isEmpty {
            Text("\(failures.count) photos could not be prepared:").foregroundStyle(LibraryStyle.red)
            RenderSheet.failureList(failures)
        }
        HStack {
            Spacer()
            Button("Close", action: model.dismissSendResult).keyboardShortcut(.cancelAction)
        }
    }
}

/// Send ▾: Photos on this Mac, then every Taildrop target (offline ones disabled), re-read every 10 s (~25 ms each).
struct SendMenu: View {
    let model: LibraryModel

    private static let refreshInterval = Duration.seconds(10)

    var body: some View {
        Menu("Send") {
            Button("To Photos on this Mac") { model.send(to: .photos) }
            Divider()
            if let error = model.devicesError { Text("Tailscale: \(error)") } else if model.devices.isEmpty { Text("No Tailscale devices") }
            ForEach(model.devices) { device in
                Button(device.status.map { "To \(device.name) — \($0)" } ?? "To \(device.name)") {
                    model.send(to: .device(device.name))
                }
                .disabled(!device.isOnline)
            }
            Divider()
            Button("Refresh Devices", action: model.refreshDevices)
        }
        .task {                                       // a phone that comes online shows up within one interval
            while !Task.isCancelled {
                await model.loadDevices()
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
    }
}
