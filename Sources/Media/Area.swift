import CoreGraphics

public enum Area {
    /// Selection coordinates are display-local points with the origin at the top left.
    public static func drag(previous: CGRect, from start: CGPoint, to point: CGPoint,
                            in bounds: CGRect, locked: Bool, square: Bool) -> CGRect {
        let nearCorner = !previous.isEmpty &&
            abs(abs(previous.midX - start.x) - previous.width / 2) < 14 &&
            abs(abs(previous.midY - start.y) - previous.height / 2) < 14
        if !nearCorner && previous.contains(start) {
            let x = previous.minX + point.x - start.x
            let y = previous.minY + point.y - start.y
            return CGRect(x: min(max(0, x), bounds.width - previous.width).rounded(),
                          y: min(max(0, y), bounds.height - previous.height).rounded(),
                          width: previous.width, height: previous.height)
        }
        var origin = start
        if nearCorner {
            origin.x = start.x < previous.midX ? previous.maxX : previous.minX
            origin.y = start.y < previous.midY ? previous.maxY : previous.minY
        }
        var dx = min(max(0, point.x), bounds.width) - origin.x
        var dy = min(max(0, point.y), bounds.height) - origin.y
        if locked || square {
            let ratio = locked && !previous.isEmpty ? previous.width / previous.height : 1
            let w = min(abs(dx), abs(dy) * ratio)
            dx = dx < 0 ? -w : w
            dy = dy < 0 ? -w / ratio : w / ratio
        }
        let result = CGRect(origin: origin, size: CGSize(width: dx, height: dy)).standardized.integral.intersection(bounds)
        return result.isNull ? .zero : result
    }
}
