import AppKit
import Media
import UniformTypeIdentifiers

struct PreviewFile: Identifiable {
    let url: URL
    let name: String
    let draft: EncodedMedia?
    var id: URL { url }

    init(draft: EncodedMedia, name: String) {
        self.draft = draft
        self.name = name
        url = draft.url
    }

    init(saved url: URL) {
        self.url = url
        name = url.lastPathComponent
        draft = nil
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
        preview = PreviewFile(saved: url)
    }

    enum ExportAction { case previewGIF, copyGIF, gif, mp4 }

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
        let video = action == .mp4
        let suffix = selectionOnly ? " – Selection" : ""
        let name = project.title + suffix + (video ? ".mp4" : ".gif")
        let destination: URL?
        if action == .previewGIF || action == .copyGIF {
            destination = nil
        } else {
            guard let url = chooseDestination(name: name, type: video ? .mpeg4Movie : .gif) else { return }
            destination = url
        }
        let engine = mediaEngine
        exportNotice = nil
        busy = MediaProgress(action == .previewGIF ? "Preparing GIF preview" : "Preparing export")
        work = Task {
            do {
                let file = try await withProgress { progress in
                    try await Export.prepare(source: project.movie, size: project.size, timeline: timeline,
                                             settings: project.settings, video: video, engine: engine, progress: progress)
                }
                try Task.checkCancellation()
                if let destination {
                    // The save replaces a file atomically. Stop offering
                    // cancellation once this final step has started.
                    work = nil
                    busy = MediaProgress(video ? "Saving MP4" : "Saving GIF")
                    try await Task.detached { try file.save(to: destination) }.value
                    didExport(file.result, url: destination)
                } else if action == .copyGIF {
                    try PreviewFile(draft: file, name: name).copyGIF(to: pasteboard ?? .general)
                    let size = ByteCountFormatter.string(fromByteCount: Int64(file.result.bytes), countStyle: .file)
                    exportNotice = "GIF copied · \(size)"
                    complete()
                } else {
                    preview = PreviewFile(draft: file, name: name)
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

    func saveFrame() {
        guard canExportFrame, let project = current else { return }
        playback.pause()
        let stamp = timecode(playback.position).replacingOccurrences(of: ":", with: "-")
        let name = "\(project.title) – Frame \(stamp).png"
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
        guard let draft = preview?.draft else { return }
        busy = MediaProgress("Saving GIF")
        do {
            try await Task.detached { try draft.save(to: url) }.value
        } catch {
            busy = nil
            throw error
        }
        self.preview = nil
        didExport(draft.result, url: url)
    }

    private func didExport(_ result: ExportResult, url: URL) {
        update { $0.recordExport(url, bytes: result.bytes, size: result.size, selectionOnly: selectionOnly) }
        complete()
    }
}
