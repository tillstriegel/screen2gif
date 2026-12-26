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
    var canExport: Bool {
        guard available, !cropping, markup?.drawing != true, let project = current else { return false }
        let width = Int(project.timeline.crop?.width ?? project.size.width)
        return project.settings.width >= 2 && project.settings.width <= width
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
            guard let url = chooseDestination(name: name, video: video) else { return }
            destination = url
        }
        let engine = mediaEngine
        copyNotice = nil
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
                    copyNotice = "GIF copied · \(size)"
                    complete()
                } else {
                    preview = PreviewFile(draft: file, name: name)
                    complete()
                }
            } catch { complete(error) }
        }
    }

    private func chooseDestination(name: String, video: Bool) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [video ? .mpeg4Movie : .gif]
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    func savePreview() async throws {
        guard let preview, let url = chooseDestination(name: preview.name, video: false) else { return }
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
