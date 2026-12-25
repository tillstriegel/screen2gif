import CoreGraphics

public enum Area {
    /// Use source pixels for crops and display points for capture. Both start at the top left.
    public static func nearCorner(_ point: CGPoint, of rect: CGRect, radius: CGFloat) -> Bool {
        !rect.isEmpty &&
        abs(abs(rect.midX - point.x) - rect.width / 2) < min(radius, rect.width / 3) &&
        abs(abs(rect.midY - point.y) - rect.height / 2) < min(radius, rect.height / 3)
    }

    /// Keep a typed or nudged crop inside the source without changing its size on an edge.
    public static func clampedCrop(_ rect: CGRect, in size: CGSize) -> CGRect {
        let width = min(size.width, max(2, rect.size.width.rounded()))
        let height = min(size.height, max(2, rect.size.height.rounded()))
        return CGRect(x: min(size.width - width, max(0, rect.origin.x.rounded())),
                      y: min(size.height - height, max(0, rect.origin.y.rounded())),
                      width: width, height: height)
    }

    public static func drag(previous: CGRect, from start: CGPoint, to point: CGPoint,
                            in bounds: CGRect, locked: Bool, square: Bool, cornerRadius: CGFloat = 14) -> CGRect {
        let resizing = nearCorner(start, of: previous, radius: cornerRadius)
        if !resizing && previous.contains(start) {
            let x = previous.minX + point.x - start.x
            let y = previous.minY + point.y - start.y
            return CGRect(x: min(max(0, x), bounds.width - previous.width).rounded(),
                          y: min(max(0, y), bounds.height - previous.height).rounded(),
                          width: previous.width, height: previous.height)
        }
        var origin = start
        if resizing {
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
