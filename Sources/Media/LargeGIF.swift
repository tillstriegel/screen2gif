import Foundation

/// ImageIO can reject a large, nearly solid GIF frame, even one that
/// ImageIO wrote itself. Keep every color index and timing record. Use
/// shorter LZW dictionaries only for these unusually compact frames.
///
/// This reads the two encoders' fresh scratch files, never imported GIFs.
struct LargeGIF {
    private static let invalid = MediaError("Cannot read the encoded GIF. Try a smaller width.")
    private let data: Data
    private var offset = 0

    static func finish(_ url: URL, size: CGSize) throws {
        // Smaller frames cannot reach the affected compression ratio.
        guard size.width * size.height >= 3_000_000 else { return }
        var gif = try LargeGIF(data: Data(contentsOf: url, options: .mappedIfSafe))
        try gif.writeChanges(to: url)
    }

    private mutating func writeChanges(to url: URL) throws {
        guard data.starts(with: "GIF".utf8), data.count >= 13 else { throw Self.invalid }
        offset = 13
        skipPalette(data[10])
        var next = try nextFlatFrame()
        guard next != nil else { return }

        let copy = url.appendingPathExtension("tmp")
        try Data().write(to: copy)
        let file = try FileHandle(forWritingTo: copy)
        var copied = 0
        while let frame = next {
            try file.write(contentsOf: data[copied..<frame.start])
            try file.write(contentsOf: frame.repacked())
            copied = offset
            next = try nextFlatFrame()
        }
        try file.write(contentsOf: data[copied...])
        try file.close()
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: copy, to: url)
    }

    private mutating func byte() throws -> Int {
        guard offset < data.count else { throw Self.invalid }
        defer { offset += 1 }
        return Int(data[offset])
    }

    private mutating func word() throws -> Int { try byte() | byte() << 8 }

    private mutating func skipPalette(_ flags: UInt8) {
        if flags & 0x80 != 0 { offset += 6 << (flags & 7) }
    }

    private mutating func skipBlocks() throws {
        while true {
            let count = try byte()
            if count == 0 { return }
            offset += count
        }
    }

    private mutating func nextFlatFrame() throws -> Frame? {
        while true {
            try Task.checkCancellation()
            switch try byte() {
            case 0x3b: return nil  // Trailer
            case 0x21:             // Extension
                offset += 1
                try skipBlocks()
            case 0x2c:             // Image descriptor
                offset += 4
                let pixels = try word() * word()
                skipPalette(UInt8(try byte()))
                let minimum = try byte()
                let start = offset
                try skipBlocks()
                // Only revisit frames with over 1,024 pixels per compressed byte.
                guard pixels > (offset - start) * 1024 else { continue }
                guard (2...8).contains(minimum) else { throw Self.invalid }
                return Frame(blocks: data[start..<offset], minimum: minimum, count: pixels)
            default: throw Self.invalid
            }
        }
    }

    private struct Frame {
        let blocks: Data
        let minimum: Int
        let count: Int
        var start: Int { blocks.startIndex }
        var clear: Int { 1 << minimum }

        func repacked() throws -> Data {
            var compressed = [UInt8]()
            var offset = start
            while blocks[offset] != 0 {
                let length = Int(blocks[offset])
                offset += 1
                compressed.append(contentsOf: blocks[offset..<(offset + length)])
                offset += length
            }

            // The input dictionary uses up to 12 bits. Pass each decoded
            // phrase straight to the writer instead of allocating a raster.
            let initial = (0..<clear).map { [UInt8($0)] } + [[], []]
            var table = initial
            var previous = [UInt8]()
            var width = minimum + 1
            var bits = 0, pending = 0, pixels = 0
            var writer = Writer(clear: clear, width: width)
            for byte in compressed {
                pending |= Int(byte) << bits
                bits += 8
                while bits >= width {
                    let code = pending & ((1 << width) - 1)
                    pending >>= width
                    bits -= width
                    if code == clear {
                        table = initial
                        previous = []
                        width = minimum + 1
                        continue
                    }
                    if code == clear + 1 {
                        guard pixels == count else { throw LargeGIF.invalid }
                        return writer.finish()
                    }
                    // A phrase can refer to the entry being built right now.
                    let phrase: [UInt8]
                    if code < table.count { phrase = table[code] }
                    else if code == table.count, let first = previous.first { phrase = previous + [first] }
                    else { throw LargeGIF.invalid }
                    guard let first = phrase.first else { throw LargeGIF.invalid }
                    if !previous.isEmpty, table.count < 4096 {
                        table.append(previous + [first])
                        if table.count == 1 << width, width < 12 { width += 1 }
                    }
                    pixels += phrase.count
                    guard pixels <= count else { throw LargeGIF.invalid }
                    if pixels % 65536 < phrase.count { try Task.checkCancellation() }
                    writer.append(phrase)
                    previous = phrase
                }
            }
            throw LargeGIF.invalid
        }
    }

    private struct Writer {
        // Reset before the table grows to 12-bit entries. A direct
        // lookup by (phrase, color) takes at most 1 MiB.
        static let limit = 2048
        let clear: Int
        let initialWidth: Int
        var width: Int
        var next: Int
        var pairs: [UInt16]
        var prefix: Int?
        var bytes = [UInt8]()
        var pending = 0, bits = 0

        init(clear: Int, width: Int) {
            self.clear = clear
            pairs = Array(repeating: 0, count: Self.limit * clear)
            initialWidth = width
            self.width = width
            next = clear + 2
            emit(clear)
        }

        mutating func emit(_ code: Int) {
            pending |= code << bits
            bits += width
            while bits >= 8 {
                bytes.append(UInt8(truncatingIfNeeded: pending))
                pending >>= 8
                bits -= 8
            }
        }

        mutating func append(_ phrase: [UInt8]) {
            for color in phrase {
                let value = Int(color)
                guard let code = prefix else { prefix = value; continue }
                let pair = code * clear + value
                if pairs[pair] != 0 {
                    prefix = Int(pairs[pair])
                    continue
                }
                emit(code)
                if next == 1 << width { width += 1 }
                if next < Self.limit {
                    pairs[pair] = UInt16(next)
                    next += 1
                } else {
                    emit(clear)
                    pairs = Array(repeating: 0, count: Self.limit * clear)
                    width = initialWidth
                    next = clear + 2
                }
                prefix = value
            }
        }

        mutating func finish() -> Data {
            if let prefix { emit(prefix) }
            if next == 1 << width { width += 1 }
            emit(clear + 1)
            if bits > 0 { bytes.append(UInt8(truncatingIfNeeded: pending)) }
            var blocks = Data()
            for start in stride(from: 0, to: bytes.count, by: 255) {
                let end = min(start + 255, bytes.count)
                blocks.append(UInt8(end - start))
                blocks.append(contentsOf: bytes[start..<end])
            }
            blocks.append(0)
            return blocks
        }
    }
}
