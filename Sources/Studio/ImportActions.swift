import SwiftUI
import UniformTypeIdentifiers
import Media

struct ImportReport: Identifiable {
    struct Failure: Identifiable {
        let id = UUID()
        let files: [URL]
        let reason: String
    }

    let id = UUID()
    private(set) var projects: [Project] = []
    private(set) var failures: [Failure] = []

    /// Finish each project independently. A failed or cancelled import must
    /// leave the completed projects available in the library.
    static func run(_ groups: [[URL]], fps: Int, engine: MediaEngine, presets: ExportPresets? = nil,
                    progress: (MediaProgress) -> Void) async -> Self {
        var report = Self()
        for (index, group) in groups.enumerated() {
            if Task.isCancelled { break }
            guard let first = group.first else { continue }
            let name = group.count > 1 ? "Image sequence" : first.deletingPathExtension().lastPathComponent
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
                try await ImportMedia.convert(group, to: movie, imageFPS: fps, engine: engine, progress: update)
                try Task.checkCancellation()
                let project = try await Project.create(from: movie, title: name, presets: presets)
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
        panel.allowedContentTypes = [.movie, .image, .mpeg4Movie, .quickTimeMovie]
        if let apng = UTType(filenameExtension: "apng") { panel.allowedContentTypes.append(apng) }
        if mediaEngine == .ffmpeg {
            panel.allowedContentTypes += ["mkv", "webm", "avi"].compactMap { UTType(filenameExtension: $0) }
        }
        panel.allowsMultipleSelection = true
        panel.message = "Choose videos, animated images or still images."
        let combine = NSButton(checkboxWithTitle: "Combine still images into one sequence", target: nil, action: nil)
        combine.state = .on
        combine.sizeToFit()
        panel.accessoryView = combine
        panel.isAccessoryViewDisclosed = true
        if panel.runModal() == .OK { importFiles(panel.urls, combineImages: combine.state == .on) }
    }

    func importFiles(_ files: [URL], combineImages: Bool = true) {
        guard available, !files.isEmpty, files.allSatisfy(\.isFileURL) else { return }
        beginImport { try await ImportMedia.groups(files, combineImages: combineImages) }
    }

    func retryImports() {
        guard let report = importReport else { return }
        importReport = nil
        beginImport { report.failures.map(\.files) }
    }

    private func beginImport(_ plan: @escaping () async throws -> [[URL]]) {
        if window != nil { show() }
        playback.pause()
        busy = MediaProgress("Preparing import")
        let fps = imageFPS
        let engine = mediaEngine
        let presets = self.presets
        work = Task {
            do {
                let groups = try await plan()
                let result = await withProgress { progress in
                    await ImportReport.run(groups, fps: fps, engine: engine, presets: presets, progress: progress)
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
