import AppKit
import Media

struct MarkupSession {
    var tool: Annotation.Kind?
    var color: Annotation.Color = .black
    var selected: UUID?
    var selectionOnly = false
    var drawing = false
}

struct CaptionDraft: Identifiable {
    let mark: Annotation
    let range: Range<Double>?
    var id: UUID { mark.id }
}

extension Annotation.Kind {
    var title: String {
        switch self {
        case .cover: "Cover"
        case .highlight: "Highlight"
        case .arrow: "Arrow"
        case .caption: "Caption"
        }
    }

    var symbol: String {
        switch self {
        case .cover: "rectangle.fill"
        case .highlight: "rectangle"
        case .arrow: "arrow.up.right"
        case .caption: "textformat"
        }
    }

    var defaultColor: Annotation.Color {
        switch self {
        case .cover, .caption: .black
        case .highlight, .arrow: .red
        }
    }
}

extension Studio {
    var selectedMark: Annotation? {
        guard let id = markup?.selected else { return nil }
        return current?.timeline.annotations.first { $0.id == id }
    }

    func toggleMarkup() {
        guard available, !cropping, let project = current else { return }
        playback.pause()
        if markup != nil {
            markup = nil
        } else {
            markup = MarkupSession(tool: project.timeline.annotations.isEmpty ? .cover : nil)
        }
    }

    func chooseTool(_ tool: Annotation.Kind?) {
        guard let project = current else { return }
        playback.pause()
        let partial = playback.selection != 0..<project.timeline.duration
        markup = MarkupSession(tool: tool, color: tool?.defaultColor ?? .black,
                               selectionOnly: tool != nil && tool != .cover && partial)
        if markup?.selectionOnly == true && !playback.selection.contains(playback.position) {
            playback.seek(playback.selection.lowerBound)
        }
    }

    func selectMark(_ mark: Annotation?) {
        playback.pause()
        markup = MarkupSession(tool: nil, color: mark?.color ?? .black, selected: mark?.id)
        if let mark, !mark.isVisible(at: playback.position), let first = mark.ranges.first {
            playback.seek(first.lowerBound)
        }
    }

    func placeMark(_ mark: Annotation) {
        let range = markup?.selectionOnly == true ? playback.selection : nil
        if mark.kind == .caption {
            captionDraft = CaptionDraft(mark: mark, range: range)
        } else {
            saveMark(mark, during: range)
        }
    }

    func saveMark(_ mark: Annotation, during range: Range<Double>? = nil) {
        guard var timeline = current?.timeline, mark.isValid else { return }
        timeline.setAnnotation(mark, during: range)
        replace(timeline, at: playback.position, selection: playback.selection)
        if let saved = current?.timeline.annotations.first(where: { $0.id == mark.id }) { selectMark(saved) }
    }

    func deleteMark() {
        guard let mark = selectedMark, var timeline = current?.timeline else { return }
        timeline.removeAnnotation(mark.id)
        replace(timeline, at: playback.position, selection: playback.selection)
    }

    func nudgeMark(x: CGFloat, y: CGFloat) {
        guard let mark = selectedMark, let size = current?.size else { return }
        let moved = mark.moved(dx: x, dy: y, in: size)
        if moved != mark { saveMark(moved) }
    }

    func duplicateMark() {
        guard let mark = selectedMark, let size = current?.size, var timeline = current?.timeline else { return }
        let dx: CGFloat = mark.bounds.maxX + 16 <= size.width ? 16 : -16
        let dy: CGFloat = mark.bounds.maxY + 16 <= size.height ? 16 : -16
        let moved = mark.moved(dx: dx, dy: dy, in: size)
        let copy = Annotation(kind: mark.kind, from: moved.from, to: moved.to, color: mark.color, text: mark.text)
        timeline.duplicateAnnotation(mark.id, as: copy)
        replace(timeline, at: playback.position, selection: playback.selection)
        if let saved = current?.timeline.annotations.last, saved.id == copy.id { selectMark(saved) }
    }
}
