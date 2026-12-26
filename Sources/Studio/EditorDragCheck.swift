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
    let crop = CropOverlay(rect: binding, size: size, viewport: CGRect(origin: .zero, size: size))
    try dragSurface(crop, size: CGSize(width: size.width / 2, height: size.height / 2)) { surface in
        drag(surface, from: CGPoint(x: 2, y: 60), to: CGPoint(x: 50, y: 20))
        precondition(studio.cropRect == CGRect(x: 100, y: 0, width: size.width - 100, height: size.height))
        studio.cropRect = CGRect(origin: .zero, size: size)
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
    let viewport = CGRect(x: 70, y: 30, width: 140, height: 100)
    let zoomed = CropOverlay(rect: binding, size: size, viewport: viewport)
    studio.cropRect = CGRect(origin: .zero, size: size)
    try dragSurface(zoomed, size: CGSize(width: 280, height: 200)) { surface in
        drag(surface, from: CGPoint(x: 20, y: 40), to: CGPoint(x: 220, y: 140))
        precondition(studio.cropRect == CGRect(x: 80, y: 50, width: 100, height: 50))
    }
    let locked = CropOverlay(rect: binding, size: size, viewport: viewport, ratio: 2)
    try dragSurface(locked, size: CGSize(width: 280, height: 200)) { surface in
        drag(surface, from: CGPoint(x: 218, y: 90), to: CGPoint(x: 180, y: 190))
        precondition(studio.cropRect == CGRect(x: 80, y: 55, width: 80, height: 40))
    }
    studio.cropping = false
    print("Crop draw, move, resize and pixel bounds passed at half and double scale")
}

@MainActor
func checkMotionCrop(_ studio: Studio) async throws {
    let before = studio.current!
    let range = studio.playback.selection
    let original = CGRect(origin: .zero, size: before.size).insetBy(dx: 4, dy: 4)
    studio.beginCrop()
    studio.positionCrop(original)
    studio.fitCropToMotion()
    studio.cancel()
    await studio.work?.value
    precondition(studio.available && studio.error == nil && studio.cropRect == original && studio.cropFit == nil)
    studio.fitCropToMotion()
    await studio.work?.value
    guard case let .fitted(previous) = studio.cropFit else { throw MediaError("No motion crop for the moving circle.") }
    let fit = studio.cropRect
    precondition(previous == original && original.contains(fit) && fit.height < original.height * 0.7)
    precondition(fit.minX < original.width * 0.1 && fit.maxX > original.width * 0.85)
    precondition(studio.current == before && studio.cropping && studio.playback.selection == range)
    studio.cropRect = previous
    precondition(studio.cropFit == nil && studio.current == before)
    studio.crop(fit)
    precondition(studio.current?.timeline.crop == fit && !studio.cropping)
    studio.undo()
    precondition(studio.current?.timeline == before.timeline && studio.playback.selection == range)
    print("Motion crop, cancellation, draft restoration, apply and undo passed")
}

@MainActor
func checkClipSurface(_ studio: Studio) throws {
    var timeline = Timeline(duration: 3)
    timeline.split(at: 1)
    timeline.split(at: 2)
    studio.replace(timeline)
    let view = ClipStrip(studio: studio, timeline: timeline, selection: studio.playback.selection,
                         window: studio.playback.timelineWindow)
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
    // A subpixel clip still has exact time boundaries when the filmstrip is dense.
    var dense = Timeline(duration: 3)
    for i in 1..<512 { dense.split(at: 3 * Double(i) / 512) }
    let strip = ClipStrip(studio: studio, timeline: dense, selection: 0..<3, window: TimelineWindow(duration: 3))
    try dragSurface(strip, size: CGSize(width: 384, height: 22)) { surface in
        let point = CGPoint(x: 192.25, y: 10)
        drag(surface, from: point, to: point)
        precondition(studio.playback.selection == dense.clipRanges[256])
    }
    print("Clip selection at normal and high density, reorder, no-op drop and undo passed")
}

@MainActor
func checkMarkupSurface(_ studio: Studio) throws {
    let crop = CGRect(x: 40, y: 20, width: 360, height: 220)
    var timeline = Timeline(duration: 3)
    timeline.crop = crop
    studio.replace(timeline, at: 0.65, selection: 0.4..<1.7)
    studio.toggleMarkup()
    func draw(_ from: CGPoint, _ to: CGPoint) throws {
        let overlay = MarkupOverlay(studio: studio, project: studio.current!, viewport: crop,
                                    position: studio.playback.position)
        try dragSurface(overlay, size: CGSize(width: 180, height: 110)) { surface in
            drag(surface, from: from, to: to)
        }
        precondition(studio.markup?.drawing == false)
    }

    let history = studio.undoStack.count
    try draw(CGPoint(x: 20, y: 22), CGPoint(x: 100, y: 48))
    guard let cover = studio.selectedMark else { throw MediaError("The cover was not saved.") }
    precondition(cover.kind == .cover && cover.ranges == [0..<3])
    precondition(cover.bounds == CGRect(x: 80, y: 64, width: 160, height: 52))
    precondition(studio.undoStack.count == history + 1)
    try draw(CGPoint(x: 50, y: 35), CGPoint(x: 60, y: 40))
    precondition(studio.selectedMark?.bounds == cover.bounds.offsetBy(dx: 20, dy: 10))
    try draw(CGPoint(x: 110, y: 53), CGPoint(x: 152, y: 70))
    precondition(studio.selectedMark?.bounds == CGRect(x: 100, y: 74, width: 244, height: 86))
    precondition(studio.undoStack.count == history + 3)
    studio.undo()
    precondition(studio.selectedMark?.bounds == cover.bounds.offsetBy(dx: 20, dy: 10))
    studio.redo()
    studio.nudgeMark(x: 1, y: -10)
    precondition(studio.selectedMark?.bounds.origin == CGPoint(x: 101, y: 64))
    let afterTap = studio.undoStack.count
    studio.nudgeMark(x: 1, y: 0)
    for _ in 0..<12 { studio.nudgeMark(x: 1, y: 0, repeating: true) }
    precondition(studio.undoStack.count == afterTap + 1 && studio.selectedMark?.bounds.minX == 114)
    studio.undo()
    precondition(studio.selectedMark?.bounds.minX == 101)
    studio.redo()
    precondition(studio.selectedMark?.bounds.minX == 114)
    studio.undo()
    // A repeat arriving after Undo must not extend the earlier tap.
    studio.nudgeMark(x: 1, y: 0, repeating: true)
    precondition(studio.undoStack.count == afterTap + 1 && studio.redoStack.isEmpty)
    studio.undo()
    precondition(studio.selectedMark?.bounds.minX == 101)

    studio.chooseTool(.arrow)
    try draw(CGPoint(x: 164, y: 82), CGPoint(x: 120, y: 82))
    precondition(studio.selectedMark?.ranges == [0.4..<1.7])
    precondition(studio.selectedMark?.from == CGPoint(x: 368, y: 184))
    try draw(CGPoint(x: 120, y: 82), CGPoint(x: 86, y: 90))
    precondition(studio.selectedMark?.to == CGPoint(x: 212, y: 200))
    studio.chooseTool(.caption)
    try draw(CGPoint(x: 88, y: 20), CGPoint(x: 88, y: 20))
    guard let draft = studio.captionDraft else { throw MediaError("No caption editor.") }
    precondition(!studio.canExport && studio.current!.timeline.annotations.count == 2)
    studio.captionDraft = nil
    var mark = draft.mark
    mark.text = "Review and save"
    studio.saveMark(mark, during: draft.range)
    studio.duplicateMark()
    precondition(studio.selectedMark?.id != mark.id && studio.selectedMark?.ranges == [0.4..<1.7])
    studio.deleteMark()
    precondition(studio.selectedMark == nil && studio.current!.timeline.annotations.count == 3)
    studio.selectMark(studio.current!.timeline.annotations.last)
    let active = studio.selectedMark!
    let track = MarkupTrack(studio: studio, mark: active, window: studio.playback.timelineWindow)
    let historyBeforeDrag = studio.undoStack.count
    try dragSurface(track, size: CGSize(width: 600, height: 22)) { surface in
        drag(surface, from: CGPoint(x: 200, y: 10), to: CGPoint(x: 300, y: 10))
    }
    precondition(studio.selectedMark?.ranges == [0.9..<2.2])
    precondition(studio.playback.selection == 0.4..<1.7)
    precondition(studio.undoStack.count == historyBeforeDrag + 1)
    studio.undo()
    precondition(studio.selectedMark == active)
    studio.playback.zoom(by: 2)
    let zoom = studio.playback.timelineWindow
    let closer = MarkupTrack(studio: studio, mark: active, window: zoom)
    try dragSurface(closer, size: CGSize(width: 600, height: 22)) { surface in
        let x = zoom.x(0.9, width: surface.bounds.width)
        drag(surface, from: CGPoint(x: x, y: 10), to: CGPoint(x: x + 120, y: 10))
    }
    precondition(studio.selectedMark?.ranges == [(0.4 + 0.3)..<2])
    studio.undo()
    precondition(studio.selectedMark == active && studio.playback.timelineWindow == zoom)
    studio.playback.fitTimeline()
    studio.chooseTool(.step)
    try draw(CGPoint(x: 76, y: 35), CGPoint(x: 76, y: 35))
    guard let step = studio.selectedMark else { throw MediaError("The first step was not saved.") }
    precondition(step.stepNumber == 1 && step.ranges == [0.4..<1.7])
    studio.duplicateMark()
    guard let next = studio.selectedMark else { throw MediaError("The second step was not saved.") }
    precondition(next.stepNumber == 2 && next.ranges == step.ranges)
    studio.moveMark(next.id, to: 0)
    precondition(studio.current!.timeline.annotations.first == next && studio.selectedMark == next)
    studio.undo()
    precondition(studio.current!.timeline.annotations.last == next)
    studio.redo()
    precondition(studio.current!.timeline.annotations.first == next)
    studio.chooseTool(.highlight)
    studio.markup?.dimsBackground = true
    try draw(CGPoint(x: 38, y: 20), CGPoint(x: 89, y: 55))
    guard let focus = studio.selectedMark, focus.dimsBackground else { throw MediaError("The highlight lost its dimming.") }
    studio.duplicateMark()
    precondition(studio.selectedMark?.dimsBackground == true && studio.selectedMark?.id != focus.id)
    studio.undo()
    precondition(studio.selectedMark == focus)
    studio.playback.seek(timeline.duration)
    studio.selectMark(studio.current!.timeline.annotations.first { $0.id == cover.id })
    guard studio.playback.position == timeline.duration else {
        throw MediaError("Selecting a cover on the final picture moved the playhead.")
    }
    studio.toggleMarkup()
    let ruler = TimelineRuler(playback: studio.playback)
    try dragSurface(ruler, size: CGSize(width: 600, height: 22)) { surface in
        let selection = studio.playback.selection
        drag(surface, from: CGPoint(x: 100, y: 10), to: CGPoint(x: 450, y: 10))
        precondition(studio.playback.position == 2.25 && studio.playback.selection == selection)
        drag(surface, from: CGPoint(x: 200, y: 10), to: CGPoint(x: -10, y: 10))
        precondition(studio.playback.position == 0 && studio.playback.selection == selection)
    }
    let saved = try Project.loadAll()
    precondition(saved.first?.timeline == studio.current?.timeline)
    print("Markup draw, move, resize, nudge, undo, timing, captions, steps, spotlight, layer order, ruler and reload passed")
}

@MainActor
func checkCopiedMarks(_ studio: Studio) throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let projects = studio.projects.filter { $0.timeline.crop == nil }
    guard let source = projects.first, let target = projects.first(where: { $0.size != source.size }) else {
        throw MediaError("The markup check needs two picture sizes.")
    }

    studio.select(source)
    let corner = CGPoint(x: source.size.width / 2, y: source.size.height / 2)
    var mark = Annotation(kind: .highlight, from: .zero, to: corner, color: .yellow)
    mark.dimsBackground = true
    studio.saveMark(mark)
    studio.copyMark(to: board)
    studio.select(target)
    let range = (target.timeline.duration / 2)..<target.timeline.duration
    studio.playback.selection = range
    studio.playback.seek(0)
    studio.pasteMedia(from: board)
    guard let pasted = studio.selectedMark else { throw MediaError("The copied mark did not appear.") }
    precondition(pasted.id != mark.id && pasted.dimsBackground && pasted.ranges == [range])
    precondition(pasted.to == CGPoint(x: target.size.width / 2, y: target.size.height / 2))
    precondition(studio.playback.position == range.lowerBound && studio.current!.validEdits)
    studio.copyMark(to: board, cut: true)
    precondition(studio.current!.timeline == target.timeline)
    studio.undo()
    precondition(studio.selectedMark == pasted)
    studio.undo()
    precondition(studio.current!.timeline == target.timeline)

    studio.beginCrop()
    studio.pasteMedia(from: board)
    precondition(studio.current!.timeline == target.timeline && studio.cropping)
    studio.cropping = false
    board.clearContents()
    board.setData(Data([0]), forType: CopiedMark.type)
    studio.pasteMedia(from: board)
    precondition(studio.error != nil && studio.current!.timeline == target.timeline && studio.work == nil)
    studio.error = nil
    studio.select(source)
    studio.undo()
    precondition(studio.current!.timeline == source.timeline)
    print("Private mark copy, placement, timing, cut and independent undo passed")
}

@MainActor
func checkTimelineZoom(_ studio: Studio) throws {
    let playback = studio.playback
    var timeline = Timeline(duration: 3)
    timeline.split(at: 1)
    timeline.split(at: 2)
    studio.replace(timeline, at: 1.5, selection: 1.2..<1.8)
    studio.selectionOnly = true
    playback.zoom(by: 2)
    precondition(playback.timelineWindow.range == 0.75..<2.25)
    let strip = Filmstrip(playback: playback, timeline: timeline, sourceSize: studio.current!.size)
    try dragSurface(strip, size: CGSize(width: 612, height: 60)) { surface in
        drag(surface, from: CGPoint(x: 100, y: 30), to: CGPoint(x: 300, y: 30))
    }
    precondition(playback.position == 1.5 && playback.selection == 1..<1.5)
    try dragSurface(TimelineOverview(playback: playback), size: CGSize(width: 750, height: 20)) { surface in
        let middle = CGPoint(x: surface.bounds.midX, y: 10)
        drag(surface, from: middle, to: CGPoint(x: middle.x * 1.5, y: 10))
    }
    precondition(playback.timelineWindow.range == 1.5..<3)
    precondition(playback.position == 1.5 && playback.selection == 1..<1.5 && studio.selectionOnly)
    let clips = ClipStrip(studio: studio, timeline: timeline, selection: playback.selection,
                          window: playback.timelineWindow)
    try dragSurface(clips, size: CGSize(width: 600, height: 22)) { surface in
        let click = CGPoint(x: 60, y: 10)
        drag(surface, from: click, to: click)
    }
    precondition(playback.selection == 1..<2 && playback.position == 1)
    precondition(playback.timelineWindow.shows(1))
    let window = playback.timelineWindow
    studio.edit(.trim)
    precondition(!playback.timelineWindow.zoomed)
    studio.undo()
    precondition(playback.timelineWindow == window && playback.selection == 1..<2)
    playback.toggleZoom()
    precondition(!playback.timelineWindow.zoomed && studio.selectionOnly)
    print("Zoomed filmstrip, overview pan, partial clip selection, markup timing and undo passed")
}
#endif
