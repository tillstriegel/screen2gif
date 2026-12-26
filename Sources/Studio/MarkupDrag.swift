import CoreGraphics
import Foundation
import Media

extension Annotation {
    var handles: [CGPoint] {
        if kind == .arrow { return [from, to] }
        let rect = bounds
        return [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
    }

    func moved(dx: CGFloat, dy: CGFloat, in size: CGSize) -> Annotation {
        let x = min(size.width - bounds.maxX, max(-bounds.minX, dx))
        let y = min(size.height - bounds.maxY, max(-bounds.minY, dy))
        var mark = self
        mark.from = CGPoint(x: from.x + x, y: from.y + y)
        mark.to = CGPoint(x: to.x + x, y: to.y + y)
        return mark
    }

    func contains(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        guard kind == .arrow else { return bounds.contains(point) }
        let dx = to.x - from.x, dy = to.y - from.y
        let distance = dx * dx + dy * dy
        guard distance > 0 else { return false }
        let projection = ((point.x - from.x) * dx + (point.y - from.y) * dy) / distance
        let t = min(1, max(0, projection))
        return hypot(point.x - from.x - t * dx, point.y - from.y - t * dy) <= tolerance
    }
}

/// Keep the original geometry for the full drag. The project is saved once,
/// when the mouse is released.
struct MarkupDrag {
    enum Action {
        case add, move, resize(opposite: CGPoint), arrowStart, arrowEnd
    }

    let original: Annotation
    let action: Action
    let start: CGPoint
    let viewport: CGRect
    let sourceSize: CGSize
    let tolerance: CGFloat

    var adding: Bool {
        if case .add = action { return true }
        return false
    }

    init?(session: MarkupSession, marks: [Annotation], point: CGPoint, viewport: CGRect,
          sourceSize: CGSize, scale: CGFloat) {
        start = point
        self.viewport = viewport
        self.sourceSize = sourceSize
        let radius = 9 / scale
        tolerance = radius
        if let tool = session.tool {
            original = Annotation(kind: tool, from: point, to: point, color: session.color,
                                  text: tool == .caption ? "Caption" : "")
            action = .add
            return
        }
        if let mark = marks.first(where: { $0.id == session.selected }),
           let corner = mark.handles.firstIndex(where: { hypot($0.x - point.x, $0.y - point.y) <= radius }) {
            original = mark
            if mark.kind == .arrow {
                action = corner == 0 ? .arrowStart : .arrowEnd
            } else {
                action = .resize(opposite: mark.handles[(corner + 2) % 4])
            }
            return
        }
        guard let mark = marks.last(where: { $0.contains(point, tolerance: radius) }) else { return nil }
        original = mark
        action = .move
    }

    func update(at point: CGPoint) -> Annotation {
        if !adding && point == start { return original }
        var mark = original
        let end = CGPoint(x: min(viewport.maxX, max(viewport.minX, point.x.rounded())),
                          y: min(viewport.maxY, max(viewport.minY, point.y.rounded())))
        let dx = point.x - start.x, dy = point.y - start.y
        switch action {
        case .add:
            if hypot(dx, dy) < tolerance * 0.5 {
                // A click places a useful initial shape. A drag sets its exact size.
                let width = viewport.width * (mark.kind == .caption ? 0.4 : 0.25)
                let height = viewport.height * (mark.kind == .arrow ? 0.25 : 0.12)
                let x = min(viewport.maxX - width, max(viewport.minX, start.x - width / 2))
                let y = min(viewport.maxY - height, max(viewport.minY, start.y - height / 2))
                let up = mark.kind == .arrow
                mark.from = CGPoint(x: x, y: up ? y + height : y)
                mark.to = CGPoint(x: x + width, y: up ? y : y + height)
            } else {
                mark.to = end
            }
        case .move:
            return original.moved(dx: dx.rounded(), dy: dy.rounded(), in: sourceSize)
        case .resize(let opposite):
            mark.from = opposite
            mark.to = end
        case .arrowStart:
            mark.from = end
        case .arrowEnd:
            mark.to = end
        }
        return mark.isValid ? mark : original
    }
}
