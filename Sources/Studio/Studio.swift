import SwiftUI
import Media
import UniformTypeIdentifiers

@MainActor
final class Studio: ObservableObject {
    @Published var projects: [Project] = []
    @Published var selected: UUID?
    @Published var undoStack: [Timeline] = []
    @Published var redoStack: [Timeline] = []
    @Published var error: String?
    @Published var busy: String?
    @Published var cropping = false
    @Published var cropRect = CGRect.zero
    @Published var exported: ExportResult?
    @Published var showLibrary = true
    @Published var settingsOpen = false
    @Published var confirmTrash = false
    @Published var imageFPS = UserDefaults.standard.integer(forKey: "imageFPS") {
        didSet { UserDefaults.standard.set(imageFPS, forKey: "imageFPS") }
    }
    private let shortcuts = Shortcuts()
    @Published private(set) var globalKeys = false
    func setGlobalKeys(_ enabled: Bool) {
        do {
            if enabled { try shortcuts.enable(for: capture) }
            else { shortcuts.disable() }
            globalKeys = enabled
        } catch {
            globalKeys = false
            report(error)
        }
        UserDefaults.standard.set(globalKeys, forKey: "globalKeys")
    }

    let playback = Playback()
    let capture = CaptureSession()
    weak var window: NSWindow?
    private var work: Task<Void, Never>?
    var current: Project? { projects.first { $0.id == selected } }
    var available: Bool { busy == nil && capture.phase == .idle && !settingsOpen && !confirmTrash }

    init() {
        if imageFPS == 0 { imageFPS = 10 }
        capture.studio = self
        if UserDefaults.standard.bool(forKey: "globalKeys") { setGlobalKeys(true) }
        do {
            projects = try Project.loadAll()
            select(projects.first)
        } catch { report(error) }
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func report(_ problem: Error) { error = problem.localizedDescription }

    func select(_ project: Project?) {
        selected = project?.id
        undoStack = []
        redoStack = []
        cropping = false
        exported = nil
        playback.load(project, failed: report)
    }

    func update(_ change: (inout Project) -> Void) {
        guard let index = projects.firstIndex(where: { $0.id == selected }) else { return }
        var project = projects[index]
        change(&project)
        guard project != projects[index] else { return }
        do {
            try project.save()
            projects[index] = project
            exported = nil
        } catch { report(error) }
    }

    func split() {
        guard var timeline = current?.timeline else { return }
        let point = playback.position
        timeline.split(at: point)
        replace(timeline, at: point)
        playback.selection = timeline.clipRange(at: point)
    }

    func edit(_ action: Timeline.Edit) {
        guard var timeline = current?.timeline else { return }
        timeline.apply(action, to: playback.selection)
        replace(timeline, at: action.isTrim ? 0 : playback.selection.lowerBound)
    }

    func replace(_ timeline: Timeline, at time: Double = 0, history: Bool = true) {
        guard let old = current?.timeline, old != timeline else { return }
        if history { undoStack.append(old); redoStack.removeAll() }
        update {
            $0.timeline = timeline
            $0.settings.width = min($0.settings.width, Int(timeline.crop?.width ?? $0.size.width))
        }
        cropping = false
        playback.load(current, at: time, failed: report)
    }

    func undo() {
        guard let timeline = current?.timeline, let last = undoStack.popLast() else { return }
        redoStack.append(timeline)
        replace(last, history: false)
    }

    func redo() {
        guard let timeline = current?.timeline, let next = redoStack.popLast() else { return }
        undoStack.append(timeline)
        replace(next, history: false)
    }

    func beginCrop() {
        guard let project = current else { return }
        playback.pause()
        cropRect = project.timeline.crop ?? CGRect(origin: .zero, size: project.size)
        cropping = true
    }

    func crop(_ rect: CGRect?) {
        guard var timeline = current?.timeline else { return }
        timeline.crop = rect
        cropping = false
        replace(timeline, at: playback.position)
    }

    func trash() {
        guard let project = current else { return }
        do {
            try FileManager.default.trashItem(at: project.directory, resultingItemURL: nil)
            projects.removeAll { $0.id == project.id }
            select(projects.first)
        } catch { report(error) }
    }

    func browse() {
        guard available else { return }
        show()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .image, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = true
        panel.message = "Choose videos, GIFs or a sequence of still images."
        if panel.runModal() == .OK { importFiles(panel.urls) }
    }

    func importFiles(_ files: [URL]) {
        guard available, let first = files.first else { return }
        show()
        playback.pause()
        busy = "Importing media"
        let fps = imageFPS
        let videos = files.allSatisfy { url in
            UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true ||
                url.pathExtension.lowercased() == "gif"
        }
        let groups = videos ? files.map { [$0] } : [files]
        work = Task.detached {
            do {
                for (index, group) in groups.enumerated() {
                    try Task.checkCancellation()
                    let url = await Self.tempMovie()
                    defer { try? FileManager.default.removeItem(at: url) }
                    if groups.count > 1 {
                        await self.importProgress(index + 1, total: groups.count)
                    }
                    try ImportMedia.convert(group, to: url, imageFPS: fps)
                    try Task.checkCancellation()
                    let title = group.count > 1 ? "Image sequence" :
                        (group.first ?? first).deletingPathExtension().lastPathComponent
                    let project = try await Project.create(from: url, title: title)
                    await self.insert(project)
                }
                await self.complete()
            } catch { await self.complete(error) }
        }
    }

    private func importProgress(_ index: Int, total: Int) {
        busy = "Importing movie \(index) of \(total)"
    }

    private func insert(_ project: Project) {
        projects.insert(project, at: 0)
        select(project)
    }

    static func tempMovie() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
    }

    func addMovie(_ url: URL, title: String) async {
        busy = "Preparing preview"
        do {
            let project = try await Project.create(from: url, title: title)
            insert(project)
            complete()
        } catch {
            complete()
            self.error = "\(error.localizedDescription)\nSource file: \(url.path)"
        }
    }

    func export(video: Bool = false) {
        guard available, let project = current else { return }
        playback.pause()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [video ? .mpeg4Movie : .gif]
        panel.nameFieldStringValue = project.title + (video ? ".mp4" : ".gif")
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        render(project, to: destination)
    }

    func render(_ project: Project, to url: URL) {
        busy = "Preparing export"
        work = Task.detached {
            do {
                let result = try Export.render(source: project.movie, size: project.size, timeline: project.timeline,
                                               settings: project.settings, destination: url) { status in
                    Task { @MainActor in if self.busy != nil { self.busy = status } }
                }
                await self.didExport(result, url: url)
            } catch { await self.complete(error) }
        }
    }

    private func didExport(_ result: ExportResult, url: URL) {
        update { $0.lastExport = url }
        exported = result
        complete()
    }

    func cancel() { work?.cancel() }

    private func complete(_ problem: Error? = nil) {
        busy = nil
        work = nil
        if let problem, !(problem is CancellationError) { report(problem) }
    }
}

private extension Timeline.Edit {
    var isTrim: Bool {
        if case .trim = self { return true }
        return false
    }
}

func copyFile(_ url: URL) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects([url as NSURL])
}

func reveal(_ url: URL) {
    NSWorkspace.shared.activateFileViewerSelecting([url])
}
