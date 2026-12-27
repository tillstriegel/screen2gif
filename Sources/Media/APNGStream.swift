import Accelerate
import CoreGraphics
import Foundation
import zlib

extension MovieComposition {
    func writeAPNG(to url: URL, crop: CGRect, size: CGSize, settings: ExportSettings,
                   progress: (MediaProgress) -> Void) async throws {
        let count = frameCount(fps: settings.fps)
        let total = settings.direction.frameCount(for: count)
        let changes = try AnimationChanges(size: size, mode: .lossless)
        let writer = try APNGStream(url: url, size: size, count: total, plays: settings.playCount)
        try await videoFrames(crop: crop, size: size, fps: settings.fps, count: count,
                              backdrop: settings.backdrop, direction: settings.direction) { index, image in
            if index % max(1, settings.fps / 3) == 0 || index == total - 1 {
                progress(.frame("Encoding animated PNG", index: index, count: total))
            }
            try autoreleasepool {
                let pause = index == total - 1 ? settings.endPause : 0
                try writer.append(changes.next(image), fps: settings.fps, pause: pause)
                try settings.checkAnimationSize(writer.bytesWritten)
            }
        }
        try writer.finish()
    }
}

/// Write one changed rectangle at a time so memory stays bounded as the
/// animation grows. APNG shares the PNG header across all its frames.
final class APNGStream {
    private let file: FileHandle
    private var sequence: UInt32 = 0
    private(set) var bytesWritten = 0

    init(url: URL, size: CGSize, count: Int, plays: Int) throws {
        guard count > 0, count <= Int(UInt32.max) / 2 else { throw MediaError("Check the PNG frame count.") }
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw MediaError("Cannot create the PNG. Check the available disk space.")
        }
        file = try FileHandle(forWritingTo: url)
        let signature = Data([137, 80, 78, 71, 13, 10, 26, 10])
        try file.write(contentsOf: signature)
        bytesWritten = signature.count
        var header = Data()
        header.appendBigEndian(UInt32(size.width))
        header.appendBigEndian(UInt32(size.height))
        header.append(contentsOf: [8, 6, 0, 0, 0]) // RGBA, 8 bits per channel, no interlace
        try write("IHDR", header)
        try write("sRGB", Data([0]))
        var animation = Data()
        animation.appendBigEndian(UInt32(count))
        animation.appendBigEndian(UInt32(plays))
        try write("acTL", animation)
    }

    func append(_ update: AnimationChanges.Update, fps: Int, pause: Double) throws {
        let first = sequence == 0
        let image = update.image
        var control = Data()
        control.appendBigEndian(sequence)
        sequence += 1
        control.appendBigEndian(UInt32(image.width))
        control.appendBigEndian(UInt32(image.height))
        control.appendBigEndian(UInt32(update.rect.minX))
        control.appendBigEndian(UInt32(update.rect.minY))
        // Store 1/fps exactly. The last frame also holds the end pause.
        let ticks = 1 + pause * Double(fps)
        let units = pause == 0 ? 1 : min(1000, Int(Double(UInt16.max) / ticks))
        control.appendBigEndian(UInt16((ticks * Double(units)).rounded()))
        control.appendBigEndian(UInt16(fps * units))
        // Keep the frame on screen and blend subsequent updates over it.
        control.append(contentsOf: [0, first ? 0 : 1])
        try write("fcTL", control)

        var payload = Data()
        if !first {
            payload.appendBigEndian(sequence)
            sequence += 1
        }
        try compress(image, into: &payload)
        try write(first ? "IDAT" : "fdAT", payload)
    }

    private func compress(_ image: CGImage, into payload: inout Data) throws {
        let width = image.width, height = image.height
        let error = MediaError("Cannot encode a PNG frame. Try a smaller output size.")
        guard image.bitsPerPixel == 32, image.alphaInfo == .premultipliedFirst,
              image.bitmapInfo.contains(.byteOrder32Little),
              let data = image.dataProvider?.data, let pixels = CFDataGetBytePtr(data),
              CFDataGetLength(data) >= (height - 1) * image.bytesPerRow + width * 4 else { throw error }
        // The input is BGRA, either opaque or fully transparent. PNG stores
        // RGBA and a filter byte at the start of each row. Zero means no filter.
        let stride = width * 4 + 1
        var rows = [UInt8](repeating: 0, count: stride * height)
        var source = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: pixels),
                                   height: vImagePixelCount(height), width: vImagePixelCount(width),
                                   rowBytes: image.bytesPerRow)
        let result = rows.withUnsafeMutableBytes { bytes in
            var output = vImage_Buffer(data: bytes.baseAddress! + 1, height: source.height,
                                       width: source.width, rowBytes: stride)
            return vImagePermuteChannels_ARGB8888(&source, &output, [2, 1, 0, 3], vImage_Flags(kvImageDoNotTile))
        }
        withExtendedLifetime(data) {}
        guard result == kvImageNoError else { throw error }
        try Task.checkCancellation()
        let offset = payload.count
        var length = compressBound(uLong(rows.count))
        payload.count = offset + Int(length)
        let status = payload.withUnsafeMutableBytes { bytes in
            compress2(bytes.bindMemory(to: UInt8.self).baseAddress! + offset, &length, rows, uLong(rows.count), 4)
        }
        guard status == Z_OK else { throw error }
        payload.count = offset + Int(length)
    }

    func finish() throws {
        try write("IEND", Data())
        try file.close()
    }

    private func write(_ type: String, _ payload: Data) throws {
        var chunk = Data()
        chunk.appendBigEndian(UInt32(payload.count))
        chunk.append(contentsOf: type.utf8)
        chunk.append(payload)
        let checksum = chunk.withUnsafeBytes { bytes in
            crc32(0, bytes.bindMemory(to: UInt8.self).baseAddress! + 4, uInt(bytes.count - 4))
        }
        chunk.appendBigEndian(UInt32(checksum))
        try file.write(contentsOf: chunk)
        bytesWritten += chunk.count
    }
}

private extension Data {
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}
