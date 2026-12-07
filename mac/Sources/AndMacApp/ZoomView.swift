import AppKit

/// An image fitted to the view that can be zoomed: pinch or two-finger double tap, double-click, ⌘-scroll,
/// ⌘+ / ⌘− / ⌘0 in the popup. Scroll or drag to move around once zoomed.
final class ZoomView: NSScrollView {
    private let canvas = Canvas()
    /// Where the picture goes.
    var imageLayer: CALayer? { canvas.layer }
    private static let step: CGFloat = 1.5

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        allowsMagnification = true
        minMagnification = 1
        maxMagnification = 8
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        canvas.wantsLayer = true
        canvas.layerContentsRedrawPolicy = .never      // the contents are set directly
        canvas.layer?.contentsGravity = .resizeAspect
        documentView = canvas
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// A new size starts again from "fit".
    override func tile() {
        super.tile()
        guard canvas.frame.size != frame.size else { return }
        magnification = 1
        canvas.frame = NSRect(origin: .zero, size: frame.size)
    }

    func zoomIn() { zoom(to: magnification * Self.step) }
    func zoomOut() { zoom(to: magnification / Self.step) }
    func zoomToFit() { zoom(to: 1) }

    /// `point` is in the canvas; the middle of what is showing if nil.
    private func zoom(to value: CGFloat, at point: NSPoint? = nil) {
        let visible = documentVisibleRect
        setMagnification(min(max(value, minMagnification), maxMagnification),
                         centeredAt: point ?? NSPoint(x: visible.midX, y: visible.midY))
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.command) else { return super.scrollWheel(with: event) }
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)
        zoom(to: magnification * exp(delta), at: canvas.convert(event.locationInWindow, from: nil))
    }

    private final class Canvas: NSView {
        override func mouseDown(with event: NSEvent) {
            guard event.clickCount == 2, let zoom = enclosingScrollView as? ZoomView else { return }
            zoom.zoom(to: zoom.magnification > 1 ? 1 : 2.5, at: convert(event.locationInWindow, from: nil))
        }

        override func mouseDragged(with event: NSEvent) {
            guard let zoom = enclosingScrollView as? ZoomView, zoom.magnification > 1 else { return }
            let clip = zoom.contentView
            var origin = clip.bounds.origin
            // Mouse deltas are screen points with y downwards; the canvas is magnified and not flipped.
            origin.x -= event.deltaX / zoom.magnification
            origin.y += event.deltaY / zoom.magnification
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
            zoom.reflectScrolledClipView(clip)
        }
    }
}
