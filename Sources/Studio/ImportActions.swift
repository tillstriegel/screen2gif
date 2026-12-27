import SwiftUI
import UniformTypeIdentifiers
import Media

enum ImportPlan {
    case files([URL], combineImages: Bool)
    case retry([[URL]])
    case image(Data)

    /// Read only on Paste. A copied file can also supply a small preview.
    /// Prefer the file, then the original animation, then a still image.
    @MainActor static func paste(from board: NSPasteboard) throws -> Self {
        let items = board.pasteboardItems ?? []
        if !items.isEmpty, items.allSatisfy({ $0.types.contains(.fileURL) }) {
            let files = items.compactMap { $0.string(forType: .fileURL) }.compactMap(URL.init(string:))
            guard files.count == items.count, files.allSatisfy({ url in
                url.isFileURL && url.path.hasPrefix("/") && ["", "localhost"].contains(url.host ?? "")
            }) else {
                throw MediaError("Copy the files in Finder and try again.")
            }
            return .files(files, combineImages: true)
        }
        if items.count > 1 { throw MediaError("Paste one image at a time, or copy several files in Finder.") }
        let formats: [UTType] = [.gif, .webP, .png, .heic, .heif, .tiff, .jpeg, .bmp]
        if let item = items.first {
            for format in formats {
                let type = NSPasteboard.PasteboardType(format.identifier)
                if item.types.contains(type), let data = item.data(forType: type), !data.isEmpty {
                    return .image(data)
                }
            }
        }
        throw MediaError("Copy a mark, screenshot, image or media file, then paste it here.")
    }
}

struct ImportReport: Identifiable {
    struct Failure: Identifiable {
        let id = UUID()
        let files: [URL]
        let reason: String
    }

    let id = UUID()
    private(set) var projects: [Project] = []
    private(set) var failures: [Failure] = []

    static func pastedImage(_ data: Data, presets: ExportPresets, progress: (MediaProgress) -> Void) async throws -> Self {
        let movie = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try await ImportMedia.convertImage(data, to: movie, progress: progress)
        try Task.checkCancellation()
        let project = try await Project.create(from: movie, title: "Pasted image", presets: presets)
        return Self(projects: [project])
    }

    /// Finish each project independently. A failed or cancelled import must
    /// leave the completed projects available in the library.
    static func run(_ groups: [[URL]], fps: Int, engine: MediaEngine, presets: ExportPresets? = nil,
                    progress: (MediaProgress) -> Void) async -> Self {
        var report = Self()
        for (index, group) in groups.enumerated() {
            if Task.isCancelled { break }
            guard let first = group.first else { continue }
            let name: String
            if group.count > 1 { name = "Image sequence" }
            else if ImportMedia.isFolder(first) && !ProjectDocument.recognizes(first) { name = first.lastPathComponent }
            else { name = first.deletingPathExtension().lastPathComponent }
            func update(_ stage: MediaProgress) {
                guard groups.count > 1 else { progress(stage); return }
                let fraction = (Double(index) + (stage.fraction ?? 0)) / Double(groups.count)
                let detail = [name, stage.detail].compactMap { $0 }.joined(separator: " · ")
                progress(MediaProgress("Importing \(index + 1) of \(groups.count)", detail: detail, fraction: fraction))
            }
            update(MediaProgress("Importing media", detail: groups.count == 1 ? name : nil))
            let movie = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
            defer { try? FileManager.default.removeItem(at: movie) }
            do {
                let project: Project
                if group.count == 1, ProjectDocument.recognizes(first) {
                    project = try await ProjectDocument.open(first, copyingTo: movie, progress: update)
                } else {
                    try await ImportMedia.convert(group, to: movie, imageFPS: fps, engine: engine, progress: update)
                    try Task.checkCancellation()
                    project = try await Project.create(from: movie, title: name, presets: presets)
                }
                report.projects.append(project)
            } catch {
                if Task.isCancelled { break }
                report.failures.append(Failure(files: group, reason: error.localizedDescription))
            }
        }
        return report
    }
}

extension Studio {
    func browse() {
        guard available else { return }
        show()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.movie, .image, .folder, .mpeg4Movie, .quickTimeMovie, ProjectDocument.type]
        if let apng = UTType(filenameExtension: "apng") { panel.allowedContentTypes.append(apng) }
        if mediaEngine == .ffmpeg {
            panel.allowedContentTypes += ["mkv", "webm", "avi"].compactMap { UTType(filenameExtension: $0) }
        }
        panel.allowsMultipleSelection = true
        panel.message = "Choose videos, images or screen2gif projects. Each image folder opens as one sequence."
        let combine = NSButton(checkboxWithTitle: "Combine selected stills into one sequence", target: nil, action: nil)
        combine.state = .on
        let speed = NSPopUpButton(frame: .zero, pullsDown: false)
        speed.setAccessibilityLabel("Image sequence speed")
        for fps in ExportPresets.imageRates {
            speed.addItem(withTitle: "\(fps) fps")
            speed.lastItem?.tag = fps
        }
        speed.selectItem(withTag: imageFPS)
        let row = NSStackView(views: [NSTextField(labelWithString: "Image sequence speed"), speed])
        let options = NSStackView(views: [combine, row])
        options.orientation = .vertical
        options.alignment = .leading
        options.setFrameSize(options.fittingSize)
        panel.accessoryView = options
        panel.isAccessoryViewDisclosed = true
        guard panel.runModal() == .OK else { return }
        imageFPS = speed.selectedTag()
        importFiles(panel.urls, combineImages: combine.state == .on)
    }

    func importFiles(_ files: [URL], combineImages: Bool = true) {
        guard available, !files.isEmpty, files.allSatisfy(\.isFileURL) else { return }
        beginImport(.files(files, combineImages: combineImages))
    }

    var canPasteMedia: Bool { available && !cropping && markup?.drawing != true }

    func pasteMedia(from board: NSPasteboard) {
        guard canPasteMedia else { return }
        do {
            if let data = board.data(forType: CopiedMark.type) {
                try pasteMark(data)
            } else {
                beginImport(try .paste(from: board))
            }
        } catch { report(error) }
    }

    func retryImports() {
        guard let report = importReport else { return }
        importReport = nil
        beginImport(.retry(report.failures.map(\.files)))
    }

    private func beginImport(_ plan: ImportPlan) {
        if window != nil { show() }
        playback.pause()
        busy = MediaProgress("Preparing import")
        let fps = imageFPS
        let engine = mediaEngine
        let presets = self.presets
        work = Task {
            do {
                let result = try await withProgress { progress in
                    let groups: [[URL]]
                    switch plan {
                    case .files(let files, let combine):
                        groups = try await ImportMedia.groups(files, combineImages: combine)
                    case .retry(let failed):
                        groups = failed
                    case .image(let data):
                        return try await ImportReport.pastedImage(data, presets: presets, progress: progress)
                    }
                    return await ImportReport.run(groups, fps: fps, engine: engine, presets: presets, progress: progress)
                }
                // Load the player and filmstrip once, even for a large batch.
                if let last = result.projects.last {
                    projects.append(contentsOf: result.projects)
                    projects.sort(by: Project.libraryOrder)
                    select(last)
                }
                if !result.failures.isEmpty { importReport = result }
                complete()
            } catch { complete(error) }
        }
    }
}

struct ImportSummary: View {
    @ObservedObject var studio: Studio
    let report: ImportReport

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(report.projects.isEmpty ? "Import failed" : "Some files could not be imported")
                .font(.title2.bold())
            if !report.projects.isEmpty {
                Text("The other projects are in your library. Retry only the files listed below.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(report.failures) { failure in
                        HStack {
                            Text(failure.files.count == 1 ? failure.files[0].lastPathComponent :
                                 "Image sequence (\(failure.files.count) files)")
                                .font(.headline).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(failure.files) }
                                .buttonStyle(.link)
                        }
                        Text(failure.reason).foregroundStyle(.secondary).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Divider()
                    }
                }
            }.frame(maxHeight: 224)
            HStack {
                Spacer()
                Button("Close") { studio.importReport = nil }.keyboardShortcut(.cancelAction)
                Button("Retry Failed") { studio.retryImports() }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 460)
    }
}
