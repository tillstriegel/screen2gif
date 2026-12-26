#if DEBUG
import SwiftUI
import Media

/// Send events directly to an offscreen editor surface. No system input is posted.
@MainActor
private func dragSurface<V: View>(_ view: V, size: CGSize,
                                  test: (DragSurface.Surface) throws -> Void) throws {
    let frame = CGRect(origin: .zero, size: size)
    let host = NSHostingView(rootView: view)
    host.sizingOptions = []
    host.frame = frame
    let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
    panel.contentView = host
    host.layoutSubtreeIfNeeded()
    let center = CGPoint(x: frame.midX, y: frame.midY)
    guard let surface = host.hitTest(center) as? DragSurface.Surface else {
        throw MediaError("The drag surface cannot receive events.")
    }
    try test(surface)
}

@MainActor
private func drag(_ view: NSView, from start: CGPoint, to end: CGPoint) {
    func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
                           timestamp: 0, windowNumber: view.window!.windowNumber, context: nil,
                           eventNumber: 1, clickCount: 1, pressure: 1)!
    }
    view.mouseDown(with: event(.leftMouseDown, start))
    view.mouseDragged(with: event(.leftMouseDragged, end))
    view.mouseUp(with: event(.leftMouseUp, end))
}

@MainActor
func checkCropSurface(_ studio: Studio) throws {
    studio.beginCrop()
    let size = studio.current!.size
    let binding = Binding(get: { studio.cropRect }, set: { studio.cropRect = $0 })
    let crop = CropOverlay(rect: binding, size: size)
    try dragSurface(crop, size: CGSize(width: size.width / 2, height: size.height / 2)) { surface in
        drag(surface, from: CGPoint(x: 130, y: 80), to: CGPoint(x: 30, y: 20))
        precondition(studio.cropRect == CGRect(x: 60, y: 40, width: 200, height: 120))
        drag(surface, from: CGPoint(x: 80, y: 50), to: CGPoint(x: 100, y: 60))
        precondition(studio.cropRect == CGRect(x: 100, y: 60, width: 200, height: 120))
        drag(surface, from: CGPoint(x: 149, y: 89), to: CGPoint(x: 180, y: 120))
        precondition(studio.cropRect == CGRect(x: 100, y: 60, width: 260, height: 180))
        studio.positionCrop(CGRect(x: -1, y: 10, width: 99, height: 9999))
        precondition(studio.cropRect == CGRect(x: 0, y: 0, width: 99, height: size.height))
        precondition(!studio.canExport)
    }
    studio.cropping = false
    print("Crop draw, move, resize and pixel bounds passed at half scale")
}

@MainActor
func checkClipSurface(_ studio: Studio) throws {
    var timeline = Timeline(duration: 3)
    timeline.split(at: 1)
    timeline.split(at: 2)
    studio.replace(timeline)
    let view = ClipStrip(studio: studio, timeline: timeline, selection: studio.playback.selection)
    try dragSurface(view, size: CGSize(width: 600, height: 22)) { surface in
        let first = CGPoint(x: 100, y: 10)
        drag(surface, from: first, to: first)
        precondition(studio.playback.selection == 0..<1)
        let history = studio.undoStack.count
        drag(surface, from: first, to: CGPoint(x: 240, y: 10))
        precondition(studio.undoStack.count == history)
        drag(surface, from: first, to: CGPoint(x: 608, y: 10))
        precondition(studio.current!.timeline.clips.map(\.start) == [1, 2, 0])
        precondition(studio.playback.selection == 2..<3 && studio.playback.position == 2)
        studio.undo()
        precondition(studio.current!.timeline == timeline && studio.playback.selection == 0..<1)
        drag(surface, from: CGPoint(x: 550, y: 10), to: CGPoint(x: 160, y: 10))
        precondition(studio.current!.timeline.clips.map(\.start) == [0, 2, 1])
        precondition(studio.playback.selection == 1..<2)
    }
    print("Clip click, reorder in both directions, no-op drop and undo passed")
}
#endif
