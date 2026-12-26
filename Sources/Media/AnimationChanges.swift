import CoreGraphics
import Foundation

/// Video frames are opaque. In an update rectangle, a transparent pixel means
/// that the previous color is still on screen. Compare with the last color
/// sent to the encoder so small changes can accumulate into a visible fade.
final class AnimationChanges {
    enum Mode { case gif, lossless }

    struct Update {
        let image: CGImage
        let rect: CGRect
        let fullFrame: Bool
        var positions: [Int] = []
    }

    private var previous: CGContext
    private var current: CGContext
    private let mode: Mode
    private let refreshFrames: Set<Int>
    private var index = 0

    init(size: CGSize, mode: Mode, refreshFrames: Set<Int> = []) throws {
        func buffer() throws -> CGContext {
            guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                          bitsPerComponent: 8, bytesPerRow: Int(size.width) * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue |
                                              CGBitmapInfo.byteOrder32Little.rawValue) else {
                throw MediaError("Cannot allocate the animation frame. Try a smaller width.")
            }
            return context
        }
        previous = try buffer()
        current = try buffer()
        self.mode = mode
        self.refreshFrames = refreshFrames
    }

    func next(_ image: CGImage) throws -> Update {
        let width = current.width, height = current.height
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        current.setFillColor(gray: 0, alpha: 1)
        current.fill(canvas)
        current.draw(image, in: canvas)
        let failure = MediaError("Cannot prepare the next animation frame.")
        // Periodic opaque frames limit the work needed for backwards seeks in GIF previews.
        defer { index += 1 }
        if index == 0 || (mode == .gif && index.isMultiple(of: 60)) || refreshFrames.contains(index) {
            guard let frame = current.makeImage() else { throw failure }
            swap(&previous, &current)
            return Update(image: frame, rect: canvas, fullFrame: true)
        }

        guard let old = previous.data?.assumingMemoryBound(to: UInt32.self),
              let new = current.data?.assumingMemoryBound(to: UInt32.self) else { throw failure }
        var visible = 0, left = width, top = height, right = -1, bottom = -1
        for y in 0..<height {
            if y.isMultiple(of: 128) { try Task.checkCancellation() }
            let from = old + y * width, to = new + y * width
            if memcmp(from, to, width * 4) == 0 {
                memset(to, 0, width * 4)
                continue
            }
            for x in 0..<width {
                let a = from[x], b = to[x]
                // GIF can ignore small variations from video compression.
                if a == b || (mode == .gif && isNoise(a, b)) {
                    to[x] = 0
                } else {
                    visible += 1
                    from[x] = b
                    top = min(top, y)
                    bottom = y
                    left = min(left, x)
                    right = max(right, x)
                }
            }
        }
        // A one-pixel transparent hold preserves frame stepping and all delays.
        let rect = right < 0 ? CGRect(x: 0, y: 0, width: 1, height: 1)
            : CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        if mode == .gif, let small = try compactUpdate(new, in: rect, count: visible) { return small }
        guard let frame = current.makeImage()?.cropping(to: rect) else { throw failure }
        return Update(image: frame, rect: rect, fullFrame: false)
    }

    /// The bounding box of a few distant edits can cover most of a 4K screen.
    /// ImageIO only needs the changed pixels and one transparent sample to
    /// choose a palette. Keep each sample's position in the original rectangle.
    private func compactUpdate(_ pixels: UnsafePointer<UInt32>, in rect: CGRect, count: Int) throws -> Update? {
        let w = Int(rect.width), h = Int(rect.height)
        // Skip small or dense updates. Bound the position list to 8 MiB.
        guard count > 0, count <= 1_048_576, w * h >= 131_072, count * 5 < w * h else { return nil }
        let columns = min(512, count + 1)
        let rows = (count + columns) / columns
        guard let space = current.colorSpace,
              let packed = CGContext(data: nil, width: columns, height: rows, bitsPerComponent: 8,
                                     bytesPerRow: columns * 4, space: space, bitmapInfo: current.bitmapInfo.rawValue),
              let samples = packed.data?.assumingMemoryBound(to: UInt32.self) else { return nil }
        samples.update(repeating: 0, count: columns * rows)
        var positions = [Int]()
        positions.reserveCapacity(count)
        for y in 0..<h {
            if y.isMultiple(of: 128) { try Task.checkCancellation() }
            let row = pixels + (Int(rect.minY) + y) * current.width + Int(rect.minX)
            for x in 0..<w where row[x] != 0 {
                guard positions.count < count else { return nil }
                positions.append(y * w + x)
                samples[positions.count] = row[x]
            }
        }
        guard positions.count == count, let image = packed.makeImage() else { return nil }
        return Update(image: image, rect: rect, fullFrame: false, positions: positions)
    }

    private func isNoise(_ a: UInt32, _ b: UInt32) -> Bool {
        // BGRA bytes on a little-endian Mac. Both input pixels are opaque.
        abs(Int(a & 255) - Int(b & 255)) <= 4 &&
        abs(Int((a >> 8) & 255) - Int((b >> 8) & 255)) <= 4 &&
        abs(Int((a >> 16) & 255) - Int((b >> 16) & 255)) <= 4
    }
}
