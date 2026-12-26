import AppKit
import Media

/// A mark can travel between projects without any source pixels, file
/// locations, clip times or project identifiers.
struct CopiedMark: Codable {
    static let type = NSPasteboard.PasteboardType("com.tillstriegel.screen2gif.mark")
    private let size: CGSize
    private let kind: Annotation.Kind
    private let from: CGPoint
    private let to: CGPoint
    private let color: Annotation.Color
    private let text: String
    private let dimmed: Bool

    init(_ mark: Annotation, size: CGSize) {
        self.size = size
        kind = mark.kind
        from = mark.from
        to = mark.to
        color = mark.color
        text = kind == .caption || kind == .step ? mark.text : ""
        dimmed = mark.dimsBackground
    }

    /// Keep a mark over the same part of the original recording, independent
    /// of any crop. A numbered step must stay round on a different screen.
    func place(in destination: CGSize) throws -> Annotation {
        let invalid = MediaError("Cannot paste this mark. Copy it again in screen2gif.")
        var mark = Annotation(kind: kind, from: from, to: to, color: color, text: text)
        mark.dimsBackground = dimmed
        guard Project.validSize(size), Project.validSize(destination),
              mark.isValid, mark.fits(in: size) else { throw invalid }
        if size == destination { return mark }

        func map(_ point: CGPoint) -> CGPoint {
            // Divide last. Covers round outwards, so even a tiny rounding
            // error at a whole pixel can obscure the next column of text.
            CGPoint(x: min(destination.width, point.x * destination.width / size.width),
                    y: min(destination.height, point.y * destination.height / size.height))
        }
        mark.from = map(from)
        mark.to = map(to)
        if kind == .step {
            let frame = mark.bounds
            let radius = min(frame.width, frame.height) / 2
            mark.from = CGPoint(x: max(0, frame.midX - radius), y: max(0, frame.midY - radius))
            mark.to = CGPoint(x: min(destination.width, frame.midX + radius),
                              y: min(destination.height, frame.midY + radius))
        }
        guard mark.isValid, mark.fits(in: destination) else { throw invalid }
        return mark
    }

    @MainActor func write(to board: NSPasteboard) throws {
        let item = NSPasteboardItem()
        let data = try JSONEncoder().encode(self)
        let failure = MediaError("Cannot copy this mark to the clipboard.")
        guard item.setData(data, forType: Self.type) else { throw failure }
        if kind == .caption { item.setString(text, forType: .string) }
        board.clearContents()
        guard board.writeObjects([item]) else { throw failure }
    }
}

extension Studio {
    var canCopyMark: Bool { canPasteMedia && selectedMark != nil }

    func copyMark(_ item: Annotation? = nil, to board: NSPasteboard, cut: Bool = false) {
        guard canPasteMedia, let current, let mark = item ?? selectedMark,
              current.timeline.annotations.contains(mark) else { return }
        do {
            try CopiedMark(mark, size: current.size).write(to: board)
            if cut { deleteMark(mark) }
        } catch { report(error) }
    }

    func pasteMark(_ data: Data) throws {
        guard let project = current else { throw MediaError("Open a project before pasting a mark.") }
        guard let transfer = try? JSONDecoder().decode(CopiedMark.self, from: data) else {
            throw MediaError("Cannot read this mark. Copy it again in screen2gif.")
        }
        let mark = try transfer.place(in: project.size)
        if let crop = project.timeline.crop, !crop.intersects(mark.bounds.insetBy(dx: -0.5, dy: -0.5)) {
            throw MediaError("The mark is outside the current crop. Adjust the crop and paste again.")
        }
        playback.pause()
        saveMark(mark, during: playback.selection)
    }
}
