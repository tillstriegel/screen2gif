import Foundation

/// Color indices in one frame from either GIF encoder. Sub-blocks include
/// their length bytes and a zero terminator, checked by GIFOutput.
struct GIFLZW {
    let blocks: Data
    let minimum: Int
    let count: Int
    private var clear: Int { 1 << minimum }

    func decoded() throws -> [UInt8] {
        var compressed = [UInt8]()
        compressed.reserveCapacity(blocks.count)
        var offset = blocks.startIndex
        while blocks[offset] != 0 {
            let length = Int(blocks[offset])
            offset += 1
            compressed.append(contentsOf: blocks[offset..<(offset + length)])
            offset += length
        }

        // Every dictionary entry is an earlier phrase plus the first
        // color of the following phrase. Both already lie in the output.
        var colors = [UInt8](repeating: 0, count: count)
        var written = 0
        var table = Array(repeating: 0..<0, count: 4096)
        var next = clear + 2
        var previous: Int?
        var width = minimum + 1
        var bits = 0, pending = 0
        var nextCheck = 0
        for byte in compressed {
            pending |= Int(byte) << bits
            bits += 8
            while bits >= width {
                let code = pending & ((1 << width) - 1)
                pending >>= width
                bits -= width
                if code == clear {
                    next = clear + 2
                    previous = nil
                    width = minimum + 1
                    continue
                }
                if code == clear + 1 {
                    guard written == count else { throw GIFOutput.invalid }
                    return colors
                }
                let start = written
                guard start < count else { throw GIFOutput.invalid }
                if start >= nextCheck {
                    try Task.checkCancellation()
                    nextCheck = start + 65536
                }
                if code < clear {
                    colors[start] = UInt8(code)
                    written += 1
                } else {
                    let range: Range<Int>
                    if code < next { range = table[code] }
                    else if code == next, let previous { range = previous..<start }
                    else { throw GIFOutput.invalid }
                    guard start + range.count <= count else { throw GIFOutput.invalid }
                    for i in range {
                        colors[written] = colors[i]
                        written += 1
                    }
                    // A code can refer to the entry being built right now.
                    if code == next {
                        guard written < count else { throw GIFOutput.invalid }
                        colors[written] = colors[range.lowerBound]
                        written += 1
                    }
                }

                if let previous, next < table.count {
                    table[next] = previous..<(start + 1)
                    next += 1
                    if next == 1 << width, width < 12 { width += 1 }
                }
                previous = start
            }
        }
        throw GIFOutput.invalid
    }

    func repacked() throws -> Data {
        var writer = Writer(clear: clear, width: minimum + 1)
        try writer.append(decoded())
        return writer.finish()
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

        mutating func append(_ colors: [UInt8]) throws {
            for (index, color) in colors.enumerated() {
                if index.isMultiple(of: 65536) { try Task.checkCancellation() }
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
