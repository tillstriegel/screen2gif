import Foundation
import Media

/// A batch always uses whole, edited timelines. Keep the original order and
/// skip completed files when the user retries in the same or another folder.
struct BatchExport {
    enum Format: Hashable {
        case media(ExportFormat)
        case project

        var title: String {
            switch self {
            case .media(let format): format.title
            case .project: "Editable Project"
            }
        }
    }

    let projects: [Project]
    let format: Format
    var saved: [UUID: URL] = [:]
    var failures: [UUID: String] = [:]

    var remaining: [Project] { projects.filter { saved[$0.id] == nil } }

    func export(_ project: Project, to folder: URL, engine: MediaEngine,
                progress: (MediaProgress) -> Void) async throws -> (URL, ExportResult?) {
        guard FileManager.default.isReadableFile(atPath: project.movie.path) else {
            throw MediaError("Cannot read Source.mov. Restore it in the project folder, then retry.")
        }
        guard project.settings.width >= 2, project.settings.width <= project.originalWidth else {
            throw MediaError("Choose a width from 2 to \(project.originalWidth) px in the editor.")
        }
        guard case .media(let type) = format else {
            let url = try await Self.saveNew(project.title, extension: ProjectDocument.fileExtension, in: folder) { package in
                try ProjectDocument.writeNew(project, to: package, progress: progress)
            }
            return (url, nil)
        }
        let file = try await Export.prepare(source: project.movie, size: project.size, timeline: project.timeline,
                                            settings: project.settings, format: type,
                                            engine: engine, progress: progress)
        try Task.checkCancellation()
        let url = try await Self.save(file.url, named: project.title, in: folder)
        return (url, file.result)
    }

    static func save(_ source: URL, named title: String, in folder: URL) async throws -> URL {
        try await saveNew(title, extension: source.pathExtension, in: folder) { copy in
            try FileManager.default.copyItem(at: source, to: copy)
        }
    }

    /// Stage a complete file or folder on the destination volume. An exclusive rename
    /// protects an existing file even if another export picks the same name.
    static func saveNew(_ title: String, extension suffix: String? = nil, in folder: URL,
                        write: (URL) async throws -> Void) async throws -> URL {
        try Task.checkCancellation()
        let files = FileManager.default
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                    appropriateFor: folder, create: true)
        defer { try? files.removeItem(at: staging) }
        let copy = staging.appendingPathComponent("output")
        try await write(copy)
        let base = filename(title)
        var number = 1
        while true {
            try Task.checkCancellation()
            let name = number == 1 ? base : "\(base) \(number)"
            var url = folder.appendingPathComponent(name, isDirectory: suffix == nil)
            if let suffix { url.appendPathExtension(suffix) }
            if renamex_np(copy.path, url.path, UInt32(RENAME_EXCL)) == 0 { return url }
            let code = errno
            if code == ENOTSUP {
                // Some external volumes do not implement exclusive rename.
                do {
                    try files.moveItem(at: copy, to: url)
                    return url
                } catch CocoaError.fileWriteFileExists {}
            } else if code != EEXIST {
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
            number += 1
        }
    }

    static func filename(_ title: String) -> String {
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:"))
        let cleaned = title.components(separatedBy: invalid).joined(separator: "-")
        var name = ""
        // macOS can decompose accented letters when it creates a file
        // for a drop. Leave room for the selection label and extension.
        for character in cleaned.decomposedStringWithCanonicalMapping {
            guard name.utf8.count + character.utf8.count <= 200 else { break }
            name.append(character)
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return name.isEmpty ? "Recording" : name
    }
}

extension Studio {
    func chooseProjectsForExport() {
        guard available, !cropping, !projects.isEmpty else { return }
        playback.pause()
        exportingProjects = true
    }

    func exportProjects(_ batch: BatchExport, to folder: URL, finished: @escaping (BatchExport) -> Void) {
        let pending = batch.remaining
        guard exportingProjects, busy == nil, !pending.isEmpty else { return }
        let engine = mediaEngine
        busy = MediaProgress("Preparing export")
        work = Task {
            var result = batch
            for (index, project) in pending.enumerated() {
                if Task.isCancelled { break }
                do {
                    let (url, info) = try await withProgress { progress in
                        try await batch.export(project, to: folder, engine: engine) { stage in
                            let fraction = (Double(index) + (stage.fraction ?? 0)) / Double(pending.count)
                            progress(MediaProgress("Exporting \(index + 1) of \(pending.count)",
                                                   detail: "\(project.title) · \(stage.title)", fraction: fraction))
                        }
                    }
                    // The file is complete. Remember it even if the user
                    // cancelled while the final rename was in progress.
                    result.saved[project.id] = url
                    result.failures[project.id] = nil
                    // A project copy contains the original footage. It must
                    // never replace the GIF or MP4 offered for quick sharing.
                    if let info {
                        let source = PreviewSource.forExport(info, timeline: project.timeline, start: 0)
                        update(id: project.id) {
                            $0.recordExport(url, bytes: info.bytes, size: info.size, selectionOnly: false, preview: source)
                        }
                    }
                } catch {
                    if Task.isCancelled { break }
                    result.failures[project.id] = error.localizedDescription
                }
            }
            complete()
            finished(result)
        }
    }
}
