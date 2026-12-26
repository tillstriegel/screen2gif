import AppKit
import Media

struct MarkupSession {
    var tool: Annotation.Kind?
    var color: Annotation.Color = .black
    var selected: UUID?
    var selectionOnly = false
    var drawing = false
    var stepNumber = 1
    var dimsBackground = false
    var nudging = false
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
        case .step: "Step"
        }
    }

    var symbol: String {
        switch self {
        case .cover: "rectangle.fill"
        case .highlight: "rectangle"
        case .arrow: "arrow.up.right"
        case .caption: "textformat"
        case .step: "number.circle"
        }
    }

    var defaultColor: Annotation.Color {
        switch self {
        case .cover, .caption: .black
        case .highlight, .arrow: .red
        case .step: .blue
        }
    }
}

extension Annotation {
    var title: String {
        if let number = stepNumber { return "Step \(number)" }
        if dimsBackground { return "Spotlight" }
        return kind.title
    }
}

extension Timeline {
    var nextStepNumber: Int {
        let used = annotations.compactMap(\.stepNumber)
        let next = (used.max() ?? 0) + 1
        if Annotation.stepNumbers.contains(next) { return next }
        let taken = Set(used)
        return Annotation.stepNumbers.first { !taken.contains($0) } ?? 1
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
        if tool == .step {
            markup?.stepNumber = project.timeline.nextStepNumber
            if let last = project.timeline.annotations.last(where: { $0.kind == .step }) {
                markup?.color = last.color
            }
        }
        if markup?.selectionOnly == true && !playback.selection.contains(playback.position) {
            playback.seek(playback.selection.lowerBound)
        }
    }

    func selectMark(_ mark: Annotation?) {
        playback.pause()
        markup = MarkupSession(tool: nil, color: mark?.color ?? .black, selected: mark?.id)
        if let mark, let first = mark.ranges.first, let timeline = current?.timeline,
           !timeline.visibleAnnotations(at: playback.position).contains(where: { $0.id == mark.id }) {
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

    func saveMark(_ mark: Annotation, during range: Range<Double>? = nil, continuingNudge: Bool = false) {
        guard var timeline = current?.timeline, mark.isValid else { return }
        timeline.setAnnotation(mark, during: range)
        replace(timeline, at: playback.position, selection: playback.selection, extendingLastEdit: continuingNudge)
        if let saved = current?.timeline.annotations.first(where: { $0.id == mark.id }) { selectMark(saved) }
    }

    func deleteMark(_ item: Annotation? = nil) {
        guard let mark = item ?? selectedMark, var timeline = current?.timeline else { return }
        timeline.removeAnnotation(mark.id)
        replace(timeline, at: playback.position, selection: playback.selection)
    }

    func moveMark(_ id: UUID, to index: Int) {
        guard var timeline = current?.timeline else { return }
        timeline.moveAnnotation(id, to: index)
        guard timeline != current?.timeline else { return }
        replace(timeline, at: playback.position, selection: playback.selection)
        if let mark = current?.timeline.annotations.first(where: { $0.id == id }) { selectMark(mark) }
    }

    func nudgeMark(x: CGFloat, y: CGFloat, repeating: Bool = false) {
        guard let mark = selectedMark, let size = current?.size else { return }
        let moved = mark.moved(dx: x, dy: y, in: size)
        guard moved != mark else { return }
        // A new selection, undo or other edit starts a fresh markup session.
        // Group only the key repeats that follow a successful nudge.
        saveMark(moved, continuingNudge: repeating && markup?.nudging == true)
        let saved = selectedMark == moved
        markup?.nudging = saved
    }

    func duplicateMark() {
        guard let mark = selectedMark, let size = current?.size, var timeline = current?.timeline else { return }
        let dx: CGFloat = mark.bounds.maxX + 16 <= size.width ? 16 : -16
        let dy: CGFloat = mark.bounds.maxY + 16 <= size.height ? 16 : -16
        let moved = mark.moved(dx: dx, dy: dy, in: size)
        let text = mark.kind == .step ? String(timeline.nextStepNumber) : mark.text
        var copy = Annotation(kind: mark.kind, from: moved.from, to: moved.to, color: mark.color, text: text)
        copy.dimsBackground = mark.dimsBackground
        timeline.duplicateAnnotation(mark.id, as: copy)
        replace(timeline, at: playback.position, selection: playback.selection)
        if let saved = current?.timeline.annotations.last, saved.id == copy.id { selectMark(saved) }
    }
}
