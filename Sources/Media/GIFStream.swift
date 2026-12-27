import Foundation
import ImageIO
import UniformTypeIdentifiers

/// ImageIO chooses the palette for each rectangle. Its animation writer
/// clears transparent frames, so we supply the placement and delay records
/// to keep the previous pixels between frames.
final class GIFStream {
    struct UnsupportedLayout: Error {}

    private let file: FileHandle
    private let loop: Int
    private var first = true
    private(set) var bytesWritten = 0

    init(url: URL, loop: Int) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw MediaError("Cannot create the GIF. Check the available disk space.")
        }
        file = try FileHandle(forWritingTo: url)
        self.loop = loop
    }

    func append(_ update: AnimationChanges.Update, delay: Int) throws {
        let bytes = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(bytes, UTType.gif.identifier as CFString, 1, nil) else {
            throw MediaError("Cannot start the GIF encoder.")
        }
        let timing = [kCGImagePropertyGIFDelayTime: Double(delay) / 100]
        CGImageDestinationAddImage(encoder, update.image, [kCGImagePropertyGIFDictionary: timing] as CFDictionary)
        guard CGImageDestinationFinalize(encoder) else { throw MediaError("Cannot encode a GIF frame.") }
        let frame = bytes as Data

        // This is a single image made above, never data from an imported file.
        // Validate its layout before reusing the palette and compressed image.
        let invalid = UnsupportedLayout()
        guard frame.count > 13, frame.starts(with: "GIF".utf8), frame[10] & 0x80 != 0,
              frame.last == 0x3b else { throw invalid }
        let paletteEnd = 13 + (6 << (frame[10] & 7))
        let descriptor = paletteEnd + 8
        guard frame.count > descriptor + 10, frame[paletteEnd..<paletteEnd + 3].elementsEqual([0x21, 0xf9, 4]),
              frame[descriptor] == 0x2c, frame[descriptor + 9] & 0x80 == 0 else { throw invalid }

        var packet = Data()
        if first {
            packet.append(contentsOf: "GIF89a".utf8)
            packet.append(frame[6..<paletteEnd])
            if loop >= 0 {
                packet.append(contentsOf: [0x21, 0xff, 11])
                packet.append(contentsOf: "NETSCAPE2.0".utf8)
                packet.append(contentsOf: [3, 1])
                try packet.appendGIFWord(loop)
                packet.append(0)
            }
        }
        // Disposal 1 retains the previous frame. Keep ImageIO's transparency index.
        let transparency = update.fullFrame ? 0 : frame[paletteEnd + 3] & 1
        packet.append(contentsOf: [0x21, 0xf9, 4, 4 | transparency])
        try packet.appendGIFWord(delay)
        packet.append(contentsOf: [frame[paletteEnd + 6], 0, 0x2c])
        try packet.appendGIFWord(Int(update.rect.minX))
        try packet.appendGIFWord(Int(update.rect.minY))
        try packet.appendGIFWord(Int(update.rect.width))
        try packet.appendGIFWord(Int(update.rect.height))
        if first {
            packet.append(frame[descriptor + 9])
            first = false
        } else {
            // The first table is global. All subsequent tables belong to one image.
            packet.append(frame[descriptor + 9] | 0x80 | (frame[10] & 7))
            packet.append(frame[13..<paletteEnd])
        }
        if update.positions.isEmpty {
            packet.append(frame[descriptor + 10..<frame.count - 1])
        } else {
            // Only a non-interlaced image has the same order as the packed samples.
            guard frame[descriptor + 9] & 0x40 == 0 else { throw invalid }
            do {
                var output = try GIFOutput(data: frame)
                guard let packed = try output.next(), let transparent = packed.transparent,
                      packed.width == update.image.width, packed.height == update.image.height else { throw invalid }
                let count = Int(update.rect.width * update.rect.height)
                packet.append(UInt8(packed.indices.minimum))
                packet.append(try packed.indices.expanded(at: update.positions, to: count, transparent: transparent))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw invalid
            }
        }
        try file.write(contentsOf: packet)
        bytesWritten += packet.count
    }

    func finish() throws {
        try file.write(contentsOf: Data([0x3b]))
        bytesWritten += 1
        try file.close()
    }
}

private extension Data {
    mutating func appendGIFWord(_ value: Int) throws {
        guard let word = UInt16(exactly: value) else { throw MediaError("The GIF dimensions or delay are too large.") }
        append(UInt8(truncatingIfNeeded: word))
        append(UInt8(word >> 8))
    }
}
