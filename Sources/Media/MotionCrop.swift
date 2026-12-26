import Foundation

/// Suggest an editable crop. Use only the part of the recording the user
/// has framed, and never expand it to bring back pixels outside the crop.
public enum MotionCrop {
    public static func suggest(in source: URL, timeline: Timeline, ratio: CGFloat? = nil,
                               progress: (MediaProgress) -> Void = { _ in }) async throws -> CGRect? {
        let scan = try await ScreenScan(source: source, timeline: timeline, purpose: .motion)
        var first: [UInt8] = []
        var changes = CGRect.null
        let full = CGRect(x: 0, y: 0, width: scan.width, height: scan.height)
        try await scan.read("Finding motion", progress: progress) { _, pixels in
            if first.isEmpty {
                swap(&first, &pixels)
            } else if pixels != first {
                // A slow fade may change by only one level between frames.
                changes = changes.union(differences(pixels, from: first, width: scan.width, height: scan.height))
            }
            return changes != full
        }
        try Task.checkCancellation()
        guard !changes.isNull else { return nil }

        // Measurements are in the decoder's orientation. Marks and crop
        // controls use the upright picture, measured from its top left.
        let source = changes.applying(CGAffineTransform(scaleX: scan.rect.width / full.width,
                                                       y: scan.rect.height / full.height))
            .offsetBy(dx: scan.rect.minX, dy: scan.rect.minY)
        var area = scan.movie.displayRect(for: source)
        for mark in timeline.annotations {
            // Include the arrowhead even on horizontal and vertical arrows.
            let extra: CGFloat = mark.kind == .arrow ? 36 : 2
            let visible = mark.bounds.insetBy(dx: -extra, dy: -extra).intersection(scan.crop)
            if !visible.isEmpty { area = area.union(visible) }
        }
        let margin = min(64, max(12, min(scan.crop.width, scan.crop.height) * 0.06))
        let padded = area.insetBy(dx: -margin, dy: -margin).integral.intersection(scan.crop)
        return enclosing(padded, within: scan.crop, ratio: ratio)
    }

    private static func differences(_ pixels: [UInt8], from first: [UInt8], width: Int, height: Int) -> CGRect {
        func change(at i: Int) -> Int {
            let blue = Int(pixels[i]) - Int(first[i])
            let green = Int(pixels[i + 1]) - Int(first[i + 1])
            let red = Int(pixels[i + 2]) - Int(first[i + 2])
            // Strong changes in one channel can reveal a colored badge
            // even when its brightness stays the same.
            let light = (red + 2 * green + blue) / 4
            let high = max(blue, green, red)
            let low = min(blue, green, red)
            let color = abs(high) > abs(low) ? high / 2 : low / 2
            return abs(color) > abs(light) ? color : light
        }

        var left = width, right = 0, top = height, bottom = 0
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let delta = change(at: i)
                guard abs(delta) > 10 else { continue }
                // A pointer can move for just one picture. For fainter
                // changes, require a 2 × 2 block moving in the same
                // direction to ignore compression noise around text.
                let sharp = abs(delta) > 45
                if !sharp {
                    let sign = delta < 0 ? -1 : 1
                    let above = i - width * 4
                    guard x > 0, y > 0, change(at: i - 4) * sign > 10,
                          change(at: above) * sign > 10,
                          change(at: above - 4) * sign > 10 else { continue }
                }
                let extra = sharp ? 0 : 1
                left = min(left, x - extra)
                top = min(top, y - extra)
                right = max(right, x + 1)
                bottom = max(bottom, y + 1)
            }
        }
        guard left < right else { return .null }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    static func enclosing(_ rect: CGRect, within limit: CGRect, ratio: CGFloat?) -> CGRect {
        guard let ratio, ratio > 0, ratio.isFinite else { return rect }
        let width = max(rect.width, (rect.height * ratio).rounded())
        let height = max(rect.height, (rect.width / ratio).rounded())
        guard width <= limit.width, height <= limit.height else { return limit }
        let x = min(limit.maxX - width, max(limit.minX, (rect.midX - width / 2).rounded()))
        let y = min(limit.maxY - height, max(limit.minY, (rect.midY - height / 2).rounded()))
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
