import Compression
import CoreGraphics
import Foundation

/// Resolve the changed rectangles in a freshly encoded preview. Keep one
/// working picture and a bounded set of places to resume a backwards seek.
final class GIFCanvas {
    private let width: Int
    private let height: Int
    private let frames: [GIFOutput.Frame]
    private var pixels: [UInt32]
    private var position = -1
    private var checkpoints = Checkpoints()

    init(data: Data, size: CGSize, count: Int) throws {
        var input = try GIFOutput(data: data)
        guard size == CGSize(width: input.width, height: input.height) else { throw GIFOutput.invalid }
        width = input.width
        height = input.height
        var updates = [GIFOutput.Frame]()
        while let frame = try input.next() {
            guard frame.canComposite else { throw GIFOutput.invalid }
            updates.append(frame)
        }
        guard updates.count == count, let first = updates.first,
              first.width == width, first.height == height else { throw GIFOutput.invalid }
        frames = updates
        pixels = Array(repeating: 0, count: width * height)
    }

    func image(at index: Int) throws -> CGImage {
        guard frames.indices.contains(index) else { throw GIFOutput.invalid }
        if index != position && index != position + 1 {
            let first = frames[...index].lastIndex { frame in
                frame.width == width && frame.height == height && frame.transparent == nil
            } ?? 0
            if position > index || position < first - 1 { position = first - 1 }
            if let restored = try checkpoints.restore(after: position, through: index, into: &pixels) {
                position = restored
            }
        }
        if position < 0, frames[0].transparent != nil {
            pixels = Array(repeating: 0, count: width * height)
        }
        while position < index {
            let next = position + 1
            // A cancellation can leave a partly drawn picture. Never use
            // that picture as the starting point for the next seek.
            position = -1
            try Task.checkCancellation()
            try frames[next].draw(in: &pixels, stride: width)
            position = next
            checkpoints.save(pixels, at: next)
        }
        try Task.checkCancellation()
        // The view can keep displaying this picture while the next decodes.
        let data = pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        let format = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: format), provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw GIFOutput.invalid
        }
        return image
    }
}

private extension GIFOutput.Frame {
    func draw(in pixels: inout [UInt32], stride: Int) throws {
        var colors = [UInt32]()
        for i in Swift.stride(from: palette.startIndex, to: palette.endIndex, by: 3) {
            colors.append(0xff000000 | UInt32(palette[i]) << 16 | UInt32(palette[i + 1]) << 8 | UInt32(palette[i + 2]))
        }
        let codes = try indices.decoded()
        for row in 0..<height {
            if row.isMultiple(of: 128) { try Task.checkCancellation() }
            let output = (y + row) * stride + x
            let input = row * width
            for column in 0..<width {
                let color = Int(codes[input + column])
                if color != transparent {
                    guard color < colors.count else { throw GIFOutput.invalid }
                    pixels[output + column] = colors[color]
                }
            }
        }
    }
}

private struct Checkpoints {
    private static let budget = 32 * 1024 * 1024
    private var saved = [(index: Int, bytes: [UInt8])]()
    private var used = 0

    mutating func save(_ pixels: [UInt32], at index: Int) {
        guard index.isMultiple(of: 6), !saved.contains(where: { $0.index == index }) else { return }
        // Skip pictures that are expensive to retain. The GIF itself is
        // always available as the source for an exact seek.
        var buffer = [UInt8](repeating: 0, count: min(pixels.count * 4, Self.budget / 8))
        let count = pixels.withUnsafeBytes { source in
            guard let input = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_encode_buffer(&buffer, buffer.count, input, source.count, nil, COMPRESSION_LZ4_RAW)
        }
        guard count > 0 else { return }
        while used + count > Self.budget || saved.count >= 128 {
            used -= saved.removeFirst().bytes.count
        }
        saved.append((index, Array(buffer.prefix(count))))
        used += count
    }

    func restore(after start: Int, through end: Int, into pixels: inout [UInt32]) throws -> Int? {
        let candidates = saved.lazy.filter { $0.index > start && $0.index <= end }
        guard let best = candidates.max(by: { $0.index < $1.index }) else { return nil }
        let count = pixels.withUnsafeMutableBytes { destination in
            guard let output = destination.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_decode_buffer(output, destination.count, best.bytes, best.bytes.count, nil, COMPRESSION_LZ4_RAW)
        }
        guard count == pixels.count * 4 else { throw GIFOutput.invalid }
        return best.index
    }
}
