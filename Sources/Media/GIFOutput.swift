import Foundation

/// Read only fresh encoder output and verified copies of those same bytes.
/// Other GIFs can have different layouts, so they use the system reader.
struct GIFOutput {
    static let invalid = MediaError("Cannot read the encoded GIF. Try a smaller width.")

    struct Frame {
        let x, y, width, height: Int
        let palette: Data
        let transparent: Int?
        let canComposite: Bool
        let indices: GIFLZW
    }

    private let data: Data
    private var offset = 13
    private var globalPalette = Data()
    let width: Int
    let height: Int

    init(data: Data) throws {
        self.data = data
        guard data.starts(with: "GIF".utf8), data.count >= 13 else { throw Self.invalid }
        width = Int(data[6]) | Int(data[7]) << 8
        height = Int(data[8]) | Int(data[9]) << 8
        globalPalette = try palette(data[10])
    }

    mutating func next() throws -> Frame? {
        var transparent: Int?
        var keepPrevious = true
        while true {
            try Task.checkCancellation()
            switch try byte() {
            case 0x3b: return nil  // Trailer
            case 0x21:             // Extension
                guard try byte() == 0xf9 else { try skipBlocks(); continue }
                guard try byte() == 4 else { throw Self.invalid }
                let control = try byte()
                keepPrevious = (control >> 2) & 7 <= 1
                offset += 2 // The system reader supplies the frame delays.
                let color = try byte()
                transparent = control & 1 == 1 ? color : nil
                guard try byte() == 0 else { throw Self.invalid }
            case 0x2c:             // Image descriptor
                let x = try word(), y = try word(), w = try word(), h = try word()
                guard w > 0, h > 0, x + w <= width, y + h <= height else { throw Self.invalid }
                let flags = UInt8(try byte())
                let local = try palette(flags)
                let minimum = try byte()
                guard (2...8).contains(minimum) else { throw Self.invalid }
                let start = offset
                try skipBlocks()
                let indices = GIFLZW(blocks: data[start..<offset], minimum: minimum, count: w * h)
                return Frame(x: x, y: y, width: w, height: h, palette: local.isEmpty ? globalPalette : local,
                             transparent: transparent, canComposite: keepPrevious && flags & 0x40 == 0,
                             indices: indices)
            default: throw Self.invalid
            }
        }
    }

    private mutating func byte() throws -> Int {
        guard offset < data.count else { throw Self.invalid }
        defer { offset += 1 }
        return Int(data[offset])
    }

    private mutating func word() throws -> Int { try byte() | byte() << 8 }

    private mutating func palette(_ flags: UInt8) throws -> Data {
        guard flags & 0x80 != 0 else { return Data() }
        let start = offset
        offset += 6 << (flags & 7)
        guard offset <= data.count else { throw Self.invalid }
        return data[start..<offset]
    }

    private mutating func skipBlocks() throws {
        while true {
            let count = try byte()
            if count == 0 { return }
            offset += count
        }
    }
}

extension GIFOutput {
    /// ImageIO can reject a large, nearly solid GIF frame, even one that
    /// ImageIO wrote itself. Keep every color index and timing record. Use
    /// shorter LZW dictionaries only for these unusually compact frames.
    static func finish(_ url: URL, size: CGSize) throws {
        guard size.width * size.height >= 3_000_000 else { return }
        var gif = try GIFOutput(data: Data(contentsOf: url, options: .mappedIfSafe))
        try gif.writeChanges(to: url)
    }

    private mutating func nextFlatFrame() throws -> GIFLZW? {
        while let frame = try next() {
            let indices = frame.indices
            if indices.count > indices.blocks.count * 1024 { return indices }
        }
        return nil
    }

    private mutating func writeChanges(to url: URL) throws {
        var next = try nextFlatFrame()
        guard next != nil else { return }

        let copy = url.appendingPathExtension("tmp")
        try Data().write(to: copy)
        let file = try FileHandle(forWritingTo: copy)
        var copied = 0
        while let frame = next {
            try file.write(contentsOf: data[copied..<frame.blocks.startIndex])
            try file.write(contentsOf: frame.repacked())
            copied = offset
            next = try nextFlatFrame()
        }
        try file.write(contentsOf: data[copied...])
        try file.close()
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: copy, to: url)
    }
}
