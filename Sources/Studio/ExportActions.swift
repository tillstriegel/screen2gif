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

struct ExportNotice: Equatable {
    let message: String
    var icon = "checkmark.circle.fill"
    var folder: URL?

    static let clipboardChanged = Self(message: "Clipboard changed · Frame not copied", icon: "info.circle")
}

/// A video can take minutes to encode. Check the version before writing
/// so we can detect a newer copy without reading the clipboard contents.
@MainActor
struct ClipboardRequest {
    private let pasteboard: NSPasteboard
    private let version: Int

    static var general: Self { Self(.general) }

    init(_ pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
        version = pasteboard.changeCount
    }

    func writeGIF(_ data: Data) throws -> Bool {
        try write(data, type: NSPasteboard.PasteboardType(UTType.gif.identifier))
    }

    func write(_ data: Data, type: NSPasteboard.PasteboardType) throws -> Bool {
        guard pasteboard.changeCount == version else { return false }
        pasteboard.clearContents()
        guard pasteboard.setData(data, forType: type) else {
            throw MediaError("Cannot copy this image to the clipboard.")
        }
        return true
    }
}

struct PreviewFile: Identifiable {
    let url: URL
    let name: String
    let draft: EncodedMedia?
    let source: PreviewSource?
    var clipboardChanged = false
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

    func frames() async throws -> GIFFrames {
        if let draft { return try await GIFFrames(preview: draft) }
        return try await GIFFrames(url: url, matching: source?.gifSHA256)
    }
}

extension MediaEngine {
    /// Keep a retry local to the current export. Do not retry source errors,
    /// cancellations, or formats that require a specific encoder.
    @MainActor
    func encode<T>(_ format: ExportFormat, retry: (String) -> Bool,
                   using encode: (MediaEngine) async throws -> T) async throws -> T {
        do {
            return try await encode(self)
        } catch let error as FFmpeg.Failure where self == .ffmpeg && (format == .gif || format == .mp4) {
            try Task.checkCancellation()
            guard retry(error.localizedDescription) else { throw CancellationError() }
            try Task.checkCancellation()
            return try await encode(.builtIn)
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
        guard let project = current, project.exportForSharing == url else {
            error = "The exported file changed. Export again to preview it."
            return
        }
        playback.pause()
        preview = PreviewFile(saved: url, source: project.exportInfo?.preview)
    }

    enum ExportAction { case previewGIF, copyGIF(ClipboardRequest), save(ExportFormat) }

    func exportTimeline(for project: Project) -> Timeline? {
        guard selectionOnly else { return project.timeline }
        guard let excerpt = project.timeline.excerpt(playback.selection) else {
            error = "Select a longer range on the timeline."
            return nil
        }
        return excerpt
    }

    func export(_ action: ExportAction) {
        guard canExport, let project = current else { return }
        playback.pause()
        guard let timeline = exportTimeline(for: project) else { return }
        let start = selectionOnly ? playback.selection.lowerBound : 0
        let selectionEnd = selectionOnly ? playback.selection.upperBound : nil
        let suffix = selectionOnly ? " – Selection" : ""
        let format: ExportFormat = if case .save(let choice) = action { choice } else { .gif }
        let name = BatchExport.filename(project.title) + suffix + "." + format.rawValue
        let destination: ExportDestination?
        if case .save = action {
            guard let url = chooseDestination(name: name, type: format.contentType) else { return }
            destination = ExportDestination(url)
        } else {
            destination = nil
        }
        let engine = mediaEngine
        exportNotice = nil
        let title = if case .previewGIF = action { "Preparing GIF preview" } else { "Preparing export" }
        busy = MediaProgress(title)
        work = Task {
            do {
                let file = try await engine.encode(format, retry: { reason in
                    confirmBuiltInRetry(format, reason: reason)
                }) { selected in
                    try await withProgress { progress in
                        try await Export.prepare(source: project.movie, size: project.size, timeline: timeline,
                                                 settings: project.settings, format: format, engine: selected, progress: progress)
                    }
                }
                try Task.checkCancellation()
                let source = PreviewSource.forExport(file.result, timeline: timeline, start: start, selectionEnd: selectionEnd)
                if let destination {
                    // The save replaces a file atomically. Stop offering
                    // cancellation once this final step has started.
                    work = nil
                    busy = MediaProgress("Saving \(format.title)")
                    let saved = await destination.save(.media(file)) { url, error in
                        retrySave(url, type: format.contentType, after: error)
                    }
                    if let saved { didExport(file.result, url: saved, source: source) }
                    else { complete() }
                } else {
                    var gif = PreviewFile(draft: file, name: name, source: source)
                    if case .copyGIF(let request) = action,
                       try request.writeGIF(Data(contentsOf: file.url, options: .mappedIfSafe)) {
                        let size = ByteCountFormatter.string(fromByteCount: Int64(file.result.bytes), countStyle: .file)
                        exportNotice = ExportNotice(message: "GIF copied · \(size)")
                    } else {
                        if case .copyGIF = action { gif.clipboardChanged = true }
                        preview = gif
                    }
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

    private func confirmBuiltInRetry(_ format: ExportFormat, reason: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "FFmpeg couldn’t export the \(format.title)"
        var help = "Use the built-in encoder for this export? Your settings will stay the same."
        if format == .gif { help += " The built-in encoder chooses GIF colors and dithering automatically." }
        alert.informativeText = "\(help)\n\n\(reason)"
        alert.addButton(withTitle: "Retry with macOS")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func retrySave(_ url: URL, type: UTType, after error: Error) -> URL? {
        let alert = NSAlert()
        alert.messageText = "Couldn’t save “\(url.lastPathComponent)”"
        alert.informativeText = "\(error.localizedDescription)\n\nYour export is ready. Choose another location to save it without exporting again."
        alert.addButton(withTitle: "Save As…")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return chooseDestination(name: url.lastPathComponent, type: type)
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
        let destination = ProjectDocument.Destination(url)
        exportNotice = nil
        busy = MediaProgress("Saving project copy")
        work = Task {
            do {
                try await withProgress { progress in
                    try await destination.save(project, progress: progress)
                }
                exportNotice = ExportNotice(message: "Project copy saved")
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
        exportFrame(to: .file(ExportDestination(url)))
    }

    enum FrameDestination {
        case clipboard(ClipboardRequest)
        case file(ExportDestination)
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
                case .clipboard(let request):
                    let copied = try request.write(png, type: .png)
                    exportNotice = copied ? ExportNotice(message: "Frame copied as PNG") : .clipboardChanged
                case .file(let destination):
                    busy = MediaProgress("Saving PNG")
                    let saved = await destination.save(.frame(png)) { url, error in
                        retrySave(url, type: .png, after: error)
                    }
                    if saved != nil { exportNotice = ExportNotice(message: "Frame saved as PNG") }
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
            try await ExportDestination(url).write(.media(draft))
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
