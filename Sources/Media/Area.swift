import CoreGraphics

public enum Area {
    public enum Handle { case corner, leftOrRight, topOrBottom }

    /// Use source pixels for crops and display points for capture. Both start at the top left.
    public static func handle(at point: CGPoint, of rect: CGRect, radius: CGFloat = 10) -> Handle? {
        guard !rect.isEmpty else { return nil }
        let x = abs(rect.midX - point.x) - rect.width / 2
        let y = abs(rect.midY - point.y) - rect.height / 2
        let nearX = abs(x) < min(radius, rect.width / 3)
        let nearY = abs(y) < min(radius, rect.height / 3)
        if nearX && nearY { return .corner }
        if nearX && y <= 0 { return .leftOrRight }
        if nearY && x <= 0 { return .topOrBottom }
        return nil
    }

    /// Keep a typed or nudged crop inside the source without changing its size on an edge.
    public static func clampedCrop(_ rect: CGRect, in size: CGSize) -> CGRect {
        let width = min(size.width, max(2, rect.size.width.rounded()))
        let height = min(size.height, max(2, rect.size.height.rounded()))
        return CGRect(x: min(size.width - width, max(0, rect.origin.x.rounded())),
                      y: min(size.height - height, max(0, rect.origin.y.rounded())),
                      width: width, height: height)
    }

    /// Round the dimensions once. Rounding the edges outwards on each
    /// resize would make a locked selection wider or taller over time.
    public static func size(fitting ratio: CGFloat, in bounds: CGSize) -> CGSize {
        let width = min(bounds.width, bounds.height * ratio)
        return CGSize(width: width.rounded(), height: (width / ratio).rounded())
    }

    public static func drag(previous: CGRect, from start: CGPoint, to point: CGPoint,
                            in bounds: CGRect, ratio: CGFloat? = nil, radius: CGFloat = 10) -> CGRect {
        let handle = handle(at: start, of: previous, radius: radius)
        if handle == nil && previous.contains(start) {
            let x = previous.minX + point.x - start.x
            let y = previous.minY + point.y - start.y
            return CGRect(x: min(max(bounds.minX, x), bounds.maxX - previous.width).rounded(),
                          y: min(max(bounds.minY, y), bounds.maxY - previous.height).rounded(),
                          width: previous.width, height: previous.height)
        }
        var origin = start
        if handle != nil {
            origin.x = start.x < previous.midX ? previous.maxX : previous.minX
            origin.y = start.y < previous.midY ? previous.maxY : previous.minY
        }
        if ratio != nil {
            origin.x = origin.x.rounded()
            origin.y = origin.y.rounded()
        }
        var dx = min(max(bounds.minX, point.x), bounds.maxX) - origin.x
        var dy = min(max(bounds.minY, point.y), bounds.maxY) - origin.y
        // A side drag sets one dimension. With a fixed ratio, let the
        // other dimension grow around its center, up to the frame edges.
        if handle == .topOrBottom { dx = ratio == nil ? previous.width : bounds.width }
        if handle == .leftOrRight { dy = ratio == nil ? previous.height : bounds.height }
        if let ratio {
            let size = size(fitting: ratio, in: CGSize(width: abs(dx), height: abs(dy)))
            dx = dx < 0 ? -size.width : size.width
            dy = dy < 0 ? -size.height : size.height
        }
        if handle == .topOrBottom {
            origin.x = min(bounds.maxX - dx, max(bounds.minX, (previous.midX - dx / 2).rounded()))
        }
        if handle == .leftOrRight {
            origin.y = min(bounds.maxY - dy, max(bounds.minY, (previous.midY - dy / 2).rounded()))
        }
        let result = CGRect(origin: origin, size: CGSize(width: dx, height: dy)).standardized.integral.intersection(bounds)
        return result.isNull ? .zero : result
    }
}
