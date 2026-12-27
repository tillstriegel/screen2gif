import Foundation

/// FFmpeg's animation encoder can merge still frames and drop the final hold.
/// Wrap each lossless image in its own timed frame, including on a still clip.
enum WebPOutput {
    static func write(frames: URL, to output: URL, size: CGSize, count: Int, settings: ExportSettings) throws {
        let source = try FileHandle(forReadingFrom: frames)
        defer { try? source.close() }
        let bytes = try source.seekToEnd()
        try source.seek(toOffset: 0)

        // Replace each 12-byte RIFF header with a 24-byte ANMF header.
        let total = bytes + UInt64(count) * 12 + 44
        guard total <= UInt32.max else {
            throw MediaError("The WebP is larger than 4 GB. Trim the clip or reduce the width.")
        }
        var dimensions = Data()
        dimensions.appendLittleEndian(Int(size.width) - 1, bytes: 3)
        dimensions.appendLittleEndian(Int(size.height) - 1, bytes: 3)
        var header = Data("RIFF".utf8)
        header.appendLittleEndian(Int(total) - 8, bytes: 4)
        header.append(contentsOf: "WEBPVP8X".utf8)
        header.append(contentsOf: [10, 0, 0, 0, 0x12, 0, 0, 0]) // Animation with alpha
        header.append(dimensions)
        header.append(contentsOf: "ANIM".utf8)
        header.append(contentsOf: [6, 0, 0, 0, 255, 255, 255, 255])
        header.appendLittleEndian(settings.playCount, bytes: 2)
        try header.write(to: output)

        let file = try FileHandle(forWritingTo: output)
        try file.seekToEnd()
        let invalid = MediaError("FFmpeg did not return all the lossless WebP frames.")
        for index in 0..<count {
            try Task.checkCancellation()
            guard let chunk = try source.read(upToCount: 12), chunk.count == 12,
                  chunk.starts(with: "RIFF".utf8), chunk.suffix(4).elementsEqual("WEBP".utf8) else { throw invalid }
            let length = Int(chunk.withUnsafeBytes {
                UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
            }) - 4
            guard length >= 8, try source.offset() + UInt64(length) <= bytes,
                  let image = try source.read(upToCount: length), image.count == length,
                  image.starts(with: "VP8L".utf8) else { throw invalid }
            var control = Data("ANMF".utf8)
            control.appendLittleEndian(length + 16, bytes: 4)
            control.append(Data(count: 6)) // Top left
            control.append(dimensions)
            control.appendLittleEndian(settings.delay(at: index, count: count, scale: 1000), bytes: 3)
            control.append(0) // Blend changed pixels over the previous frame.
            try file.write(contentsOf: control)
            try file.write(contentsOf: image)
        }
        try file.close()
        guard try source.offset() == bytes else { throw invalid }
    }
}

private extension Data {
    mutating func appendLittleEndian(_ value: Int, bytes: Int) {
        for index in 0..<bytes { append(UInt8(truncatingIfNeeded: value >> (index * 8))) }
    }
}
