import SwiftUI

/// A transparent AppKit surface keeps mouse tracking active outside the view during a drag.
struct DragSurface: NSViewRepresentable {
    struct Drag {
        let startLocation: CGPoint
        let location: CGPoint
        var translation: CGSize {
            CGSize(width: location.x - startLocation.x, height: location.y - startLocation.y)
        }
    }
    var cursor: NSCursor = .crosshair
    var changed: (Drag) -> Void
    var ended: (Drag) -> Void = { _ in }
    var moved: ((CGPoint) -> Void)?

    func makeNSView(context: Context) -> Surface { Surface(frame: .zero) }
    func updateNSView(_ view: Surface, context: Context) {
        let previous = view.actions?.cursor
        view.actions = context.environment.isEnabled ? self : nil
        if previous != view.actions?.cursor { view.window?.invalidateCursorRects(for: view) }
    }

    final class Surface: NSView {
        var actions: DragSurface?
        private var start = CGPoint.zero
        private var tracking: NSTrackingArea?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: actions?.cursor ?? .crosshair)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }

        private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
        override func mouseMoved(with event: NSEvent) { actions?.moved?(point(event)) }
        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(nil)
            start = point(event)
            actions?.changed(Drag(startLocation: start, location: start))
        }
        override func mouseDragged(with event: NSEvent) {
            actions?.changed(Drag(startLocation: start, location: point(event)))
        }
        override func mouseUp(with event: NSEvent) {
            let drag = Drag(startLocation: start, location: point(event))
            actions?.changed(drag)
            actions?.ended(drag)
        }
    }
}
