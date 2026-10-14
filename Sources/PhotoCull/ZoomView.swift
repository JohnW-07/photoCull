import AppKit
import PhotoCullCore
import SwiftUI

/// The full image at 100 %: one image pixel per backing pixel, panned by mouse drag.
struct ZoomView: NSViewRepresentable {
    let image: CGImage?
    let cursor: CGPoint?
    var pipeline: any RenderPipeline = IdentityPipeline()

    func makeNSView(context: Context) -> ZoomLayerView { ZoomLayerView(cursor: cursor) }

    func updateNSView(_ view: ZoomLayerView, context: Context) { view.show(image, through: pipeline) }
}

/// Layer-backed view whose image sublayer is sized to the image's pixels divided by the backing scale.
/// The pan position is the image point at the view center, in unit coordinates (origin bottom-left);
/// it survives image swaps, so navigating while zoomed keeps the same region in view.
final class ZoomLayerView: NSView {
    private static let unitMiddle = CGPoint(x: 0.5, y: 0.5)

    private let imageLayer = CALayer()
    private let cursor: CGPoint?
    private var source: CGImage?
    private var center: CGPoint?
    private var drag: (start: CGPoint, center: CGPoint)?

    init(cursor: CGPoint?) {
        self.cursor = cursor
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ image: CGImage?, through pipeline: any RenderPipeline) {
        guard image !== source else { return }
        source = image
        withoutAnimation { imageLayer.contents = image.map(pipeline.render)?.layerContents }
        place()
    }

    override func layout() {
        super.layout()
        place()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        place()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        guard let center else { return }
        drag = (convert(event.locationInWindow, from: nil), center)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag, let size = imageSize else { return }
        let point = convert(event.locationInWindow, from: nil)
        center = CGPoint(x: drag.center.x - (point.x - drag.start.x) / size.width,
                         y: drag.center.y - (point.y - drag.start.y) / size.height)
        place()
    }

    override func mouseUp(with event: NSEvent) { drag = nil }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1 }

    /// Image size in points at 1:1 backing pixels.
    private var imageSize: CGSize? {
        source.map { CGSize(width: CGFloat($0.width) / scale, height: CGFloat($0.height) / scale) }
    }

    /// Positions the image so `center` sits at the view center, clamped to the image edges, on the pixel grid.
    private func place() {
        guard let size = imageSize, window != nil, !bounds.isEmpty else { return }
        let unit = center ?? cursorUnitPoint(fitting: size)
        let origin = CGPoint(x: Self.clamp(bounds.midX - unit.x * size.width, size: size.width, extent: bounds.width),
                             y: Self.clamp(bounds.midY - unit.y * size.height, size: size.height, extent: bounds.height))
        center = CGPoint(x: (bounds.midX - origin.x) / size.width, y: (bounds.midY - origin.y) / size.height)
        let frame = backingAlignedRect(CGRect(origin: origin, size: size), options: .alignAllEdgesNearest)
        withoutAnimation {
            imageLayer.contentsScale = scale
            imageLayer.frame = frame
        }
    }

    /// The cursor captured when zoom opened, mapped through the aspect-fit rect into unit image coordinates;
    /// the image center if the cursor was outside the view.
    private func cursorUnitPoint(fitting size: CGSize) -> CGPoint {
        guard let cursor, let window else { return Self.unitMiddle }
        let point = convert(window.convertPoint(fromScreen: cursor), from: nil)
        guard bounds.contains(point) else { return Self.unitMiddle }
        let fit = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * fit, height: size.height * fit)
        let x = (point.x - (bounds.midX - fitted.width / 2)) / fitted.width
        let y = (point.y - (bounds.midY - fitted.height / 2)) / fitted.height
        return CGPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }

    /// Image origin on one axis: centered if the image is smaller than the view, else no gap at either edge.
    private static func clamp(_ origin: CGFloat, size: CGFloat, extent: CGFloat) -> CGFloat {
        size <= extent ? (extent - size) / 2 : min(max(origin, extent - size), 0)
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
