import AppKit
import os
import PhotoCullCore
import SwiftUI

/// The current photo (fitted, or 100 % while zoomed) with its rejected look, failure placeholder and EXIF overlay.
struct PhotoView: View {
    let model: AppModel

    private static let borderWidth: CGFloat = 6
    private static let tagPadding: CGFloat = 12

    var body: some View {
        photo
            .overlay(alignment: .topLeading) {
                if model.info.isVisible, let metadata = model.info.metadata(for: model.state.current?.id) {
                    InfoOverlay(metadata: metadata).padding(Self.tagPadding + Self.borderWidth)
                }
            }
            .overlay(alignment: .topTrailing) {
                if model.state.isCurrentRejected { rejectedTag }
            }
            .overlay {
                if model.state.isCurrentRejected { Rectangle().strokeBorder(.red, lineWidth: Self.borderWidth) }
            }
            .overlay(alignment: .bottomLeading) {
                if model.meter.isVisible, !model.zoom.isActive {
                    StatsOverlay(model: model).padding(Self.tagPadding + Self.borderWidth)
                }
            }
    }

    @ViewBuilder private var photo: some View {
        if model.zoom.isActive {
            ZoomView(image: model.zoom.image, cursor: model.zoom.cursor)
                .overlay {
                    if let failure = model.zoom.failureText { failureLabel(failure) }
                    else if model.zoom.image == nil { ProgressView().controlSize(.large) }
                }
        } else {
            ViewerView(image: model.image, imageID: model.imageID, bump: model.meter.edge, onDisplay: model.didDisplay)
                .overlay { if let failure = model.failureText { failureLabel(failure) } }
        }
    }

    private func failureLabel(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }

    private var rejectedTag: some View {
        Text("REJECTED")
            .font(.headline.monospaced())
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.red, in: RoundedRectangle(cornerRadius: 4))
            .padding(Self.tagPadding + Self.borderWidth)
    }
}

/// Layer-backed image view: `layer.contents` is set directly, scaled aspect-fit on black.
/// A new `bump` nudges the photo toward the travel direction and back.
struct ViewerView: NSViewRepresentable {
    let image: CGImage?
    let imageID: Shot.ID?
    let bump: EdgeBump?
    let onDisplay: (Shot.ID) -> Void
    var pipeline: any RenderPipeline = IdentityPipeline()

    private static let bumpDistance: CGFloat = 24
    private static let bumpDuration: CFTimeInterval = 0.25

    final class Coordinator { var shown: CGImage?; var bumpID: Int? }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        view.layer?.contentsGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if let bump, bump.id != context.coordinator.bumpID {
            context.coordinator.bumpID = bump.id
            let offset = bump.direction == .forward ? -Self.bumpDistance : Self.bumpDistance
            let nudge = CAKeyframeAnimation(keyPath: "transform.translation.x")
            (nudge.values, nudge.keyTimes, nudge.duration) = ([0, offset, 0], [0, 0.35, 1], Self.bumpDuration)
            nudge.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
            view.layer?.add(nudge, forKey: "edgeBump")
        }
        guard image !== context.coordinator.shown else { return }
        context.coordinator.shown = image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.layer?.contents = image.map(pipeline.render)?.layerContents
        CATransaction.commit()
        if image != nil, let imageID { onDisplay(imageID) }
    }
}

extension CGImage {
    /// A throwaway image over the same data provider, for `layer.contents`: CoreAnimation caches a render copy on the
    /// CGImage it is given, so that copy goes with the layer's contents instead of living as long as the cached image.
    /// Used by ViewerView and ZoomLayerView (ZoomView.swift), the only places that set `layer.contents`.
    var layerContents: CGImage {
        guard let colorSpace, let dataProvider else { return self }
        return CGImage(width: width, height: height, bitsPerComponent: bitsPerComponent, bitsPerPixel: bitsPerPixel,
                       bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo, provider: dataProvider,
                       decode: decode, shouldInterpolate: shouldInterpolate, intent: renderingIntent) ?? self
    }
}

/// Signpost interval "flip": keyDown that changed the current shot → `layer.contents` set.
@MainActor final class FlipSignpost {
    private static let signposter = OSSignposter(subsystem: "io.github.johnw-07.photocull", category: .pointsOfInterest)
    private var open: (id: Shot.ID, interval: OSSignpostIntervalState)?
    /// Called at every end point, interval open or not (`--bench` measures to the same points).
    var onEnd: ((Shot.ID) -> Void)?

    /// Starts an interval for `id`; an interval still open is ended as superseded.
    func begin(_ id: Shot.ID) {
        if let open { Self.signposter.endInterval("flip", open.interval, "superseded") }
        open = (id, Self.signposter.beginInterval("flip"))
    }

    /// Ends the open interval if it belongs to `id`.
    func end(_ id: Shot.ID) {
        onEnd?(id)
        guard let open, open.id == id else { return }
        Self.signposter.endInterval("flip", open.interval)
        self.open = nil
    }

    /// Ends the open interval, if any, as cancelled (the flip will never reach the viewer).
    func cancel() {
        if let open { Self.signposter.endInterval("flip", open.interval, "cancelled") }
        open = nil
    }
}
