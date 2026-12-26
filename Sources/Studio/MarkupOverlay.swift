import SwiftUI
import Media

struct MarkupLayer: View, Equatable {
    let marks: [Annotation]
    let viewport: CGRect

    var body: some View {
        if !marks.isEmpty {
            Canvas { graphics, size in
                graphics.withCGContext { context in
                    AnnotationRenderer.draw(marks, crop: viewport, size: size, in: context)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

struct MarkupOverlay: View {
    @ObservedObject var studio: Studio
    let project: Project
    let viewport: CGRect
    let position: Double
    @State private var gesture: MarkupDrag?
    @State private var draft: Annotation?

    private var visible: [Annotation] {
        let time = min(position, project.timeline.duration.nextDown)
        return project.timeline.annotations.filter { $0.isVisible(at: time) }
    }

    private var displayed: [Annotation] {
        var marks = visible
        if let draft, draft.isValid {
            if let index = marks.firstIndex(where: { $0.id == draft.id }) { marks[index] = draft }
            else { marks.append(draft) }
        }
        return marks
    }

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / viewport.width
            let marks = displayed
            MarkupLayer(marks: marks, viewport: viewport).equatable()
            if let session = studio.markup, scale > 0 {
                if let mark = draft ?? marks.first(where: { $0.id == session.selected }) {
                    handles(for: mark, scale: scale)
                }
                DragSurface(cursor: session.tool == nil ? .arrow : .crosshair, changed: { drag in
                    if gesture == nil {
                        studio.playback.pause()
                        let start = sourcePoint(drag.startLocation, scale: scale)
                        guard let action = MarkupDrag(session: session, marks: visible, point: start,
                                                      viewport: viewport, sourceSize: project.size, scale: scale)
                        else { studio.selectMark(nil); return }
                        gesture = action
                        if !action.adding { studio.selectMark(action.original) }
                        studio.markup?.drawing = true
                    }
                    draft = gesture?.update(at: sourcePoint(drag.location, scale: scale))
                }, ended: { _ in
                    defer {
                        gesture = nil
                        draft = nil
                        studio.markup?.drawing = false
                    }
                    guard let gesture, let draft, draft.isValid else { return }
                    if gesture.adding { studio.placeMark(draft) }
                    else if draft != gesture.original { studio.saveMark(draft) }
                })
            }
        }
    }

    private func sourcePoint(_ point: CGPoint, scale: CGFloat) -> CGPoint {
        CGPoint(x: min(viewport.maxX, max(viewport.minX, (point.x / scale + viewport.minX).rounded())),
                y: min(viewport.maxY, max(viewport.minY, (point.y / scale + viewport.minY).rounded())))
    }

    @ViewBuilder private func handles(for mark: Annotation, scale: CGFloat) -> some View {
        let rect = mark.bounds
        if mark.kind != .arrow {
            Rectangle().stroke(.white, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .frame(width: rect.width * scale, height: rect.height * scale)
                .shadow(color: .black, radius: 1)
                .position(x: (rect.midX - viewport.minX) * scale, y: (rect.midY - viewport.minY) * scale)
        }
        let points = mark.handles
        ForEach(points.indices, id: \.self) { i in
            Circle().fill(Color.studio).stroke(.white, lineWidth: 2)
                .frame(width: 10, height: 10)
                .shadow(color: .black.opacity(0.5), radius: 1, y: 1)
                .position(x: (points[i].x - viewport.minX) * scale, y: (points[i].y - viewport.minY) * scale)
        }
    }
}
