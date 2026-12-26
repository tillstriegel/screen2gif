import AppKit
import Media
import UniformTypeIdentifiers

extension ExportFormat {
    var contentType: UTType {
        switch self {
        case .gif: .gif
        case .mp4: .mpeg4Movie
        case .png: .png
        case .webp: .webP
        }
    }
}

/// Map the picture on screen back to its time in the edited project.
/// The end pause changes the last delay, not the source position.
struct PreviewSource: Codable, Equatable {
    let start: Double
    let samples: Int
    let fps: Int
    let direction: ExportDirection
    var gifSHA256: Data?
    var selectionEnd: Double?

    static func forExport(_ result: ExportResult, timeline: Timeline, start: Double, selectionEnd: Double? = nil) -> Self? {
        guard let checksum = result.gifSHA256 else { return nil }
        let settings = result.settings
        return Self(start: start, samples: timeline.frameCount(fps: settings.fps), fps: settings.fps,
                    direction: settings.direction, gifSHA256: checksum, selectionEnd: selectionEnd)
    }

    func time(for frame: Int, count: Int) -> Double? {
        guard let index = sample(for: frame, count: count) else { return nil }
        return start + Double(index) / Double(fps)
    }

    func sample(for frame: Int, count: Int) -> Int? {
        guard start.isFinite, start >= 0, (1...50).contains(fps), samples > 0, samples <= count,
              samples <= Int.max / 2, count == direction.frameCount(for: samples),
              (0..<count).contains(frame) else { return nil }
        switch direction {
        case .forward: return frame
        case .reverse: return samples - 1 - frame
        case .bounce: return frame < samples ? frame : count - frame
        }
    }
}

struct PreviewFile: Identifiable {
    let url: URL
    let name: String
    let draft: EncodedMedia?
    let source: PreviewSource?
    var id: URL { url }

    init(draft: EncodedMedia, name: String, source: PreviewSource? = nil) {
        self.draft = draft
        self.name = name
        self.source = source
        url = draft.url
    }

    init(saved url: URL, source: PreviewSource? = nil) {
        self.url = url
        name = url.lastPathComponent
        draft = nil
        self.source = source
    }

    @MainActor
    func copyGIF(to pasteboard: NSPasteboard) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        pasteboard.clearContents()
        guard pasteboard.setData(data, forType: NSPasteboard.PasteboardType(UTType.gif.identifier)) else {
            throw MediaError("Cannot copy this GIF to the clipboard.")
        }
    }
}

extension Studio {
    func editPreviewFrame(_ frame: Int, count: Int) {
        guard let time = preview?.source?.time(for: frame, count: count) else { return }
        preview = nil
        playback.seek(time)
    }

    var canExportFrame: Bool {
        available && !cropping && markup?.drawing != true && current != nil
    }

    var canExport: Bool {
        guard canExportFrame, let project = current else { return false }
        return project.settings.width >= 2 && project.settings.width <= project.originalWidth
    }

    func previewLastExport(_ url: URL) {
        guard available else { return }
        playback.pause()
        let source = current?.exportForSharing == url ? current?.exportInfo?.preview : nil
        preview = PreviewFile(saved: url, source: source)
    }

    enum ExportAction: Equatable { case previewGIF, copyGIF, save(ExportFormat) }

    func export(_ action: ExportAction, pasteboard: NSPasteboard? = nil) {
        guard canExport, let project = current else { return }
        playback.pause()
        let timeline: Timeline
        if selectionOnly {
            guard let excerpt = project.timeline.excerpt(playback.selection) else {
                error = "Select a longer range on the timeline."
                return
            }
            timeline = excerpt
        } else {
            timeline = project.timeline
        }
        let start = selectionOnly ? playback.selection.lowerBound : 0
        let selectionEnd = selectionOnly ? playback.selection.upperBound : nil
        let suffix = selectionOnly ? " – Selection" : ""
        let format: ExportFormat = if case .save(let choice) = action { choice } else { .gif }
        let name = BatchExport.filename(project.title) + suffix + "." + format.rawValue
        let destination: URL?
        if case .save = action {
            guard let url = chooseDestination(name: name, type: format.contentType) else { return }
            destination = url
        } else {
            destination = nil
        }
        let engine = mediaEngine
        exportNotice = nil
        busy = MediaProgress(action == .previewGIF ? "Preparing GIF preview" : "Preparing export")
        work = Task {
            do {
                let file = try await withProgress { progress in
                    try await Export.prepare(source: project.movie, size: project.size, timeline: timeline,
                                             settings: project.settings, format: format, engine: engine, progress: progress)
                }
                try Task.checkCancellation()
                let source = PreviewSource.forExport(file.result, timeline: timeline, start: start, selectionEnd: selectionEnd)
                if let destination {
                    // The save replaces a file atomically. Stop offering
                    // cancellation once this final step has started.
                    work = nil
                    busy = MediaProgress("Saving \(format.title)")
                    try await Task.detached { try file.save(to: destination) }.value
                    didExport(file.result, url: destination, source: source)
                } else if action == .copyGIF {
                    try PreviewFile(draft: file, name: name).copyGIF(to: pasteboard ?? .general)
                    let size = ByteCountFormatter.string(fromByteCount: Int64(file.result.bytes), countStyle: .file)
                    exportNotice = "GIF copied · \(size)"
                    complete()
                } else {
                    preview = PreviewFile(draft: file, name: name, source: source)
                    complete()
                }
            } catch { complete(error) }
        }
    }

    private func chooseDestination(name: String, type: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    func saveProjectCopy(_ project: Project) {
        guard available, !cropping, markup?.drawing != true else { return }
        playback.pause()
        let panel = NSSavePanel()
        panel.title = "Save Project Copy"
        panel.message = ProjectDocument.privacyNotice
        panel.allowedContentTypes = [ProjectDocument.type]
        panel.nameFieldStringValue = BatchExport.filename(project.title) + "." + ProjectDocument.fileExtension
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        saveProjectCopy(project, to: url)
    }

    func saveProjectCopy(_ project: Project, to url: URL) {
        guard available, !cropping, markup?.drawing != true else { return }
        exportNotice = nil
        busy = MediaProgress("Saving project copy")
        work = Task {
            do {
                try await withProgress { progress in
                    try await ProjectDocument.save(project, to: url, progress: progress)
                }
                exportNotice = "Project copy saved"
                complete()
            } catch { complete(error) }
        }
    }

    func saveFrame() {
        guard canExportFrame, let project = current else { return }
        playback.pause()
        let stamp = timecode(playback.position).replacingOccurrences(of: ":", with: "-")
        let name = "\(BatchExport.filename(project.title)) – Frame \(stamp).png"
        guard let url = chooseDestination(name: name, type: .png) else { return }
        exportFrame(to: .file(url))
    }

    enum FrameDestination {
        case clipboard(NSPasteboard)
        case file(URL)
    }

    func exportFrame(to destination: FrameDestination) {
        guard canExportFrame, let project = current else { return }
        playback.pause()
        let position = playback.position
        exportNotice = nil
        busy = MediaProgress("Preparing current frame")
        work = Task {
            do {
                let png = try await Export.png(source: project.movie, timeline: project.timeline,
                                               at: position, backdrop: project.settings.backdrop)
                try Task.checkCancellation()
                work = nil
                switch destination {
                case .clipboard(let pasteboard):
                    pasteboard.clearContents()
                    guard pasteboard.setData(png, forType: .png) else {
                        throw MediaError("Cannot copy this frame to the clipboard.")
                    }
                    exportNotice = "Frame copied as PNG"
                case .file(let url):
                    busy = MediaProgress("Saving PNG")
                    try await Task.detached { try png.write(to: url, options: .atomic) }.value
                    exportNotice = "Frame saved as PNG"
                }
                complete()
            } catch { complete(error) }
        }
    }

    func savePreview() async throws {
        guard let preview, let url = chooseDestination(name: preview.name, type: .gif) else { return }
        try await savePreview(to: url)
    }

    func savePreview(to url: URL) async throws {
        guard let preview, let draft = preview.draft else { return }
        busy = MediaProgress("Saving GIF")
        do {
            try await Task.detached { try draft.save(to: url) }.value
        } catch {
            busy = nil
            throw error
        }
        self.preview = nil
        didExport(draft.result, url: url, source: preview.source)
    }

    private func didExport(_ result: ExportResult, url: URL, source: PreviewSource?) {
        update {
            $0.recordExport(url, bytes: result.bytes, size: result.size, selectionOnly: selectionOnly, preview: source)
        }
        complete()
    }
}
