import CoreGraphics

/// A display-only window on the source. A scale of one means one screen
/// pixel per source pixel, including on a Retina display.
struct PreviewZoom: Equatable {
    var scale: CGFloat?
    var center = CGPoint.zero
    var hand = false

    func viewport(in source: CGRect, available: CGSize, displayScale: CGFloat) -> CGRect {
        guard let scale else { return source }
        let width = min(source.width, max(1, floor(available.width * displayScale / scale)))
        let height = min(source.height, max(1, floor(available.height * displayScale / scale)))
        let x = min(source.maxX - width, max(source.minX, (center.x - width / 2).rounded()))
        let y = min(source.maxY - height, max(source.minY, (center.y - height / 2).rounded()))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    mutating func pan(from start: CGPoint, by delta: CGSize, in source: CGRect,
                      visible: CGSize, pointsPerPixel: CGFloat) {
        guard pointsPerPixel > 0 else { return }
        func moved(_ position: CGFloat, _ distance: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            let origin = min(high, max(low, position))
            return min(high, max(low, origin - distance / pointsPerPixel))
        }
        center.x = moved(start.x, delta.width, source.minX + visible.width / 2, source.maxX - visible.width / 2)
        center.y = moved(start.y, delta.height, source.minY + visible.height / 2, source.maxY - visible.height / 2)
    }

    /// Keep the pixel under the pointer in place during a pinch.
    mutating func magnify(by factor: CGFloat, at point: CGPoint, in visible: CGRect,
                          pointsPerPixel: CGFloat, displayScale: CGFloat, fit: CGFloat) {
        guard pointsPerPixel > 0, fit > 0, factor != 1 else { return }
        let current = pointsPerPixel * displayScale
        let next = min(max(8, fit * 2), current * factor)
        if factor < 1 && (scale == nil || (current >= fit && next <= fit)) {
            self = PreviewZoom()
            return
        }
        let newScale = max(min(0.25, fit), next)
        let ratio = current / newScale
        let pixel = CGPoint(x: visible.minX + point.x / pointsPerPixel, y: visible.minY + point.y / pointsPerPixel)
        center.x = pixel.x + (visible.midX - pixel.x) * ratio
        center.y = pixel.y + (visible.midY - pixel.y) * ratio
        scale = newScale
    }
}
