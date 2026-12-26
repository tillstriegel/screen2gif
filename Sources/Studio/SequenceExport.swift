import AppKit
import Media

extension Studio {
    func exportPNGSequence(to destination: URL? = nil) {
        guard canExport, let project = current else { return }
        playback.pause()
        guard let timeline = exportTimeline(for: project) else { return }
        let sequence: PNGSequence
        do {
            sequence = try PNGSequence(source: project.movie, size: project.size, timeline: timeline,
                                       settings: project.settings)
        } catch { report(error); return }

        let scope = selectionOnly ? "Selection" : "Timeline"
        let name = project.title + (selectionOnly ? " – Selection Frames" : " – Frames")
        let folder: URL
        if let destination {
            folder = destination
        } else {
            let panel = NSOpenPanel()
            panel.title = "Export PNG Sequence"
            panel.prompt = "Export"
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            let dimensions = "\(Int(sequence.size.width)) × \(Int(sequence.size.height)) px"
            let noun = sequence.count == 1 ? "PNG" : "PNGs"
            panel.message = "\(scope) · \(dimensions) · \(project.settings.fps) fps\n" +
                "Save \(sequence.count.formatted()) numbered \(noun) in a new folder."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            folder = url
        }

        exportNotice = nil
        busy = MediaProgress("Preparing PNG sequence")
        work = Task {
            do {
                let saved = try await withProgress { progress in
                    try await BatchExport.saveNew(name, in: folder) { output in
                        try await sequence.write(to: output, progress: progress)
                    }
                }
                let message = sequence.count == 1 ? "1 PNG saved" : "\(sequence.count.formatted()) PNGs saved"
                exportNotice = ExportNotice(message: message, folder: saved)
                complete()
            } catch { complete(error) }
        }
    }
}
