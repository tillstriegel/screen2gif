import CoreGraphics
import Foundation

/// Video frames are opaque. In an update rectangle, a transparent pixel means
/// that the previous color is still on screen. Compare with the last color
/// sent to the encoder so small changes can accumulate into a visible fade.
final class GIFChanges {
    struct Update {
        let image: CGImage
        let origin: CGPoint
        let fullFrame: Bool
    }

    private var previous: CGContext
    private var current: CGContext
    private let refreshFrames: Set<Int>
    private var index = 0

    init(size: CGSize, refreshFrames: Set<Int> = []) throws {
        func buffer() throws -> CGContext {
            guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                          bitsPerComponent: 8, bytesPerRow: Int(size.width) * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue |
                                              CGBitmapInfo.byteOrder32Little.rawValue) else {
                throw MediaError("Cannot allocate the GIF frame. Try a smaller width.")
            }
            return context
        }
        previous = try buffer()
        current = try buffer()
        self.refreshFrames = refreshFrames
    }

    func next(_ image: CGImage) throws -> Update {
        let width = current.width, height = current.height
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        current.setFillColor(gray: 0, alpha: 1)
        current.fill(canvas)
        current.draw(image, in: canvas)
        let failure = MediaError("Cannot prepare the next GIF frame.")
        // A periodic opaque frame limits the work needed for a backwards seek.
        defer { index += 1 }
        if index.isMultiple(of: 60) || refreshFrames.contains(index) {
            guard let frame = current.makeImage() else { throw failure }
            swap(&previous, &current)
            return Update(image: frame, origin: .zero, fullFrame: true)
        }

        guard let old = previous.data?.assumingMemoryBound(to: UInt32.self),
              let new = current.data?.assumingMemoryBound(to: UInt32.self) else { throw failure }
        var left = width, top = height, right = -1, bottom = -1
        for y in 0..<height {
            let from = old + y * width, to = new + y * width
            if memcmp(from, to, width * 4) == 0 {
                memset(to, 0, width * 4)
                continue
            }
            for x in 0..<width {
                let a = from[x], b = to[x]
                // Ignore small variations from the recording's video compression.
                if a == b || isNoise(a, b) {
                    to[x] = 0
                } else {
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
        guard let frame = current.makeImage()?.cropping(to: rect) else { throw failure }
        return Update(image: frame, origin: rect.origin, fullFrame: false)
    }

    private func isNoise(_ a: UInt32, _ b: UInt32) -> Bool {
        // BGRA bytes on a little-endian Mac. Both input pixels are opaque.
        abs(Int(a & 255) - Int(b & 255)) <= 4 &&
        abs(Int((a >> 8) & 255) - Int((b >> 8) & 255)) <= 4 &&
        abs(Int((a >> 16) & 255) - Int((b >> 16) & 255)) <= 4
    }
}
