import SwiftUI
import Media

@MainActor
final class Studio: ObservableObject {
    @Published var projects: [Project] = []
    @Published var selected: UUID?
    struct EditState {
        let timeline: Timeline
        let position: Double
        let selection: Range<Double>
        let selectionOnly: Bool
        let width: Int
        let selectedMark: UUID?
        let window: TimelineWindow
    }
    @Published private(set) var undoStack: [EditState] = []
    @Published private(set) var redoStack: [EditState] = []
    private struct EditingSession {
        let position: EditorPosition
        let undo: [EditState]
        let redo: [EditState]
    }
    private var sessions: [UUID: EditingSession] = [:]
    @Published var error: String?
    @Published var busy: MediaProgress?
    @Published var exportNotice: ExportNotice?
    @Published var cropping = false
    @Published var cropFit: CropFit?
    @Published var cropRect = CGRect.zero {
        didSet { if cropFit != nil { cropFit = nil } }
    }
    @Published var cropAspect = FrameAspect.free {
        didSet { if cropFit != nil { cropFit = nil } }
    }
    @Published var markup: MarkupSession?
    @Published var captionDraft: CaptionDraft?
    @Published var timeTool: TimeTool?
    @Published var pauseReview: PauseReview?
    @Published var preview: PreviewFile? {
        didSet {
            // AppKit can retain the sheet after dismissal. Discard its draft now.
            if oldValue?.url != preview?.url { oldValue?.draft?.discard() }
        }
    }
    @Published var importReport: ImportReport?
    @Published var exportingProjects = false
    @Published var combination: CombinedProject?
    @Published var selectionOnly = false
    @Published var preferBuiltIn = UserDefaults.standard.bool(forKey: "preferBuiltIn") {
        didSet { UserDefaults.standard.set(preferBuiltIn, forKey: "preferBuiltIn") }
    }
    var mediaEngine: MediaEngine { preferBuiltIn ? .builtIn : .preferred }
    @Published var showLibrary = true
    @Published var focusLibrarySearch = false
    @Published var settingsOpen = false
    @Published var pendingRemoval: ProjectRemoval?
    @Published var recoveryOpen = false {
        didSet { if !recoveryOpen { recordingProblem = nil } }
    }
    @Published private(set) var recordingProblem: String?
    @Published private(set) var recordings: [RecordingDraft] = []
    @Published private(set) var unavailableProjects: [UnavailableProject] = []
    var recoveryCount: Int { recordings.count + unavailableProjects.count }
    @Published var imageFPS = UserDefaults.standard.integer(forKey: "imageFPS") {
        didSet { UserDefaults.standard.set(imageFPS, forKey: "imageFPS") }
    }
    private let shortcuts = Shortcuts()
    @Published private(set) var globalKeys = false
    @Published private(set) var bindings = ShortcutBindings.load()
    @Published var shortcutIssue: String?

    func setGlobalKeys(_ enabled: Bool) { setShortcuts(bindings, enabled: enabled) }

    func setShortcuts(_ proposed: ShortcutBindings, enabled: Bool) {
        do {
            let active = try proposed.active()
            guard !enabled || !active.isEmpty else { throw MediaError("Choose at least one shortcut first.") }
            let data = try JSONEncoder().encode(proposed)
            if enabled { try shortcuts.enable(for: capture, bindings: proposed) }
            else { shortcuts.disable() }
            bindings = proposed
            globalKeys = enabled
            shortcutIssue = nil
            UserDefaults.standard.set(data, forKey: "captureShortcuts")
        } catch {
            if settingsOpen { shortcutIssue = error.localizedDescription }
            else { report(error) }
        }
        UserDefaults.standard.set(globalKeys, forKey: "globalKeys")
    }

    let playback = Playback()
    let presets = ExportPresets()
    let capture = CaptureSession()
    weak var window: NSWindow?
    var work: Task<Void, Never>?
    var current: Project? {
        guard let selected else { return nil }
        return projects.first { $0.id == selected }
    }
    var available: Bool {
        busy == nil && preview == nil && captionDraft == nil && capture.phase == .idle &&
            pauseReview == nil && importReport == nil && !exportingProjects && combination == nil &&
            timeTool == nil && !settingsOpen && pendingRemoval == nil && !recoveryOpen
    }

    init() {
        if !ExportPresets.imageRates.contains(imageFPS) { imageFPS = 10 }
        capture.studio = self
        if UserDefaults.standard.bool(forKey: "globalKeys") { setGlobalKeys(true) }
        do {
            let library = try ProjectLibrary()
            projects = library.projects
            unavailableProjects = library.unavailable
            let last = UserDefaults.standard.string(forKey: "lastProject")
            select(projects.first { $0.id.uuidString == last } ?? projects.first)
            recordings = try RecordingDraft.unfinished()
        } catch { report(error) }
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func report(_ problem: Error) { error = problem.localizedDescription }

    private var editorPosition: EditorPosition {
        EditorPosition(playhead: playback.position, selection: playback.selection,
                       selectionOnly: selectionOnly, window: playback.timelineWindow)
    }

    func rememberPosition() {
        guard let current else { return }
        // A missing bookmark must never prevent a switch or a quit.
        try? editorPosition.save(for: current)
    }

    func select(_ project: Project?) {
        guard selected != project?.id else { return }
        playback.pause()
        rememberPosition()
        if project == nil {
            sessions.removeAll()
        } else if let current {
            sessions[current.id] = EditingSession(position: editorPosition, undo: undoStack, redo: redoStack)
        }
        selected = project?.id
        exportNotice = nil
        UserDefaults.standard.set(selected?.uuidString, forKey: "lastProject")
        let session = selected.flatMap { sessions.removeValue(forKey: $0) }
        let position = session?.position ?? current.flatMap(EditorPosition.load)
        selectionOnly = position?.selectionOnly ?? false
        undoStack = session?.undo ?? []
        redoStack = session?.redo ?? []
        cropping = false
        markup = nil
        playback.load(current, at: position?.playhead ?? 0, window: position?.window, failed: report)
        if let position { playback.selection = position.selection }
    }

    @discardableResult
    func update(id: UUID? = nil, _ change: (inout Project) -> Void) -> Bool {
        guard let id = id ?? selected, let index = projects.firstIndex(where: { $0.id == id }) else { return false }
        var project = projects[index]
        change(&project)
        guard project != projects[index] else { return false }
        let changedPicture = project.timeline != projects[index].timeline ||
            project.settings.backdrop != projects[index].settings.backdrop ||
            project.settings.direction != projects[index].settings.direction
        if changedPicture { project.exportInfo = nil }
        do {
            try project.save(backupEdits: changedPicture || project.title != projects[index].title)
            projects[index] = project
            return true
        } catch {
            report(error)
            return false
        }
    }

    private var editState: EditState? {
        guard let project = current else { return nil }
        return EditState(timeline: project.timeline, position: playback.position, selection: playback.selection,
                         selectionOnly: selectionOnly, width: project.settings.width, selectedMark: markup?.selected,
                         window: playback.timelineWindow)
    }

    func split() {
        guard var timeline = current?.timeline else { return }
        playback.pause()
        let point = playback.position
        timeline.split(at: point)
        replace(timeline, at: point, selection: timeline.clipRange(at: point))
    }

    func moveClip(_ index: Int, before boundary: Int) {
        guard available, !cropping, var timeline = current?.timeline,
              let range = timeline.moveClip(at: index, before: boundary) else { return }
        replace(timeline, at: range.lowerBound, selection: range)
    }

    func edit(_ action: Timeline.Edit) {
        guard var timeline = current?.timeline else { return }
        let range = timeline.apply(action, to: playback.selection)
        replace(timeline, at: range?.lowerBound ?? playback.selection.lowerBound, selection: range)
    }

    func holdFrame(adding seconds: Double) {
        guard canExportFrame, var timeline = current?.timeline else { return }
        guard let frame = playback.currentFrame,
              let held = timeline.holdFrame(frame, at: playback.position, adding: seconds) else {
            error = "This frame is too short to hold. Try another frame."
            return
        }
        replace(timeline, at: held.lowerBound, selection: held)
    }

    func replace(_ timeline: Timeline, at time: Double = 0, selection: Range<Double>? = nil,
                 extendingLastEdit: Bool = false) {
        guard let old = editState, old.timeline != timeline else { return }
        let state = EditState(timeline: timeline, position: time, selection: selection ?? 0..<timeline.duration,
                              selectionOnly: selection != nil && selectionOnly, width: old.width,
                              selectedMark: old.selectedMark,
                              window: old.window.afterEdit(duration: timeline.duration, playhead: time))
        guard restore(state) else { return }
        if !extendingLastEdit || undoStack.isEmpty { undoStack.append(old) }
        redoStack.removeAll()
    }

    private func restore(_ state: EditState) -> Bool {
        let old = current?.timeline
        let saved = update { project in
            if project.timeline.crop != state.timeline.crop {
                let source = state.timeline.crop?.size ?? project.size
                project.settings.width = min(state.width, Int(project.settings.originalSize(for: source).width))
            }
            project.timeline = state.timeline
        }
        guard saved else { return false }
        cropping = false
        if old?.clips == state.timeline.clips && old?.crop == state.timeline.crop {
            // A markup change does not replace the movie under the playhead.
            playback.pause()
            playback.show(state.window)
            if playback.position != state.position { playback.seek(state.position, reveal: false) }
        } else {
            playback.load(current, at: state.position, window: state.window, failed: report)
        }
        if markup != nil {
            let selected = state.timeline.annotations.first { $0.id == state.selectedMark }
            markup = MarkupSession(tool: nil, color: selected?.color ?? .black, selected: selected?.id)
        }
        playback.selection = state.selection
        selectionOnly = state.selectionOnly
        return true
    }

    func undo() {
        guard let old = editState, let last = undoStack.last, restore(last) else { return }
        undoStack.removeLast()
        redoStack.append(old)
    }

    func redo() {
        guard let old = editState, let next = redoStack.last, restore(next) else { return }
        redoStack.removeLast()
        undoStack.append(old)
    }

    func beginCrop() {
        guard let project = current else { return }
        markup = nil
        playback.pause()
        cropAspect = .free
        cropRect = project.timeline.crop ?? CGRect(origin: .zero, size: project.size)
        cropping = true
    }

    func positionCrop(_ rect: CGRect) {
        guard let project = current else { return }
        cropRect = Area.clampedCrop(rect, in: project.size)
    }

    func crop(_ rect: CGRect?) {
        guard var timeline = current?.timeline else { return }
        let full = current.map { CGRect(origin: .zero, size: $0.size) }
        timeline.crop = rect == full ? nil : rect
        cropping = false
        replace(timeline, at: playback.position, selection: playback.selection)
    }

    func findProject() {
        guard available, current != nil else { return }
        playback.pause()
        showLibrary = true
        focusLibrarySearch = true
    }

    func trash(_ request: ProjectRemoval, move: (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }) {
        let project = request.project
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        do {
            try move(project.directory)
            projects.remove(at: index)
            sessions.removeValue(forKey: project.id)
            if selected == project.id {
                let neighbor = projects.first { $0.id == request.next }
                select(neighbor ?? projects.dropFirst(index).first ?? projects.last)
            }
        } catch { report(error) }
    }

    func togglePin(_ project: Project) {
        guard available else { return }
        if update(id: project.id, { $0.pinned = !$0.isPinned }) { projects.sort(by: Project.libraryOrder) }
    }

    func unusedTitle(_ base: String) -> String {
        var title = base
        var number = 2
        while projects.contains(where: { $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame }) {
            title = "\(base) \(number)"
            number += 1
        }
        return title
    }

    func duplicateProject(_ project: Project) {
        guard available, !cropping else { return }
        playback.pause()
        busy = MediaProgress("Duplicating project")
        let title = unusedTitle(project.title + " copy")
        work = Task.detached {
            do {
                let copy = try project.duplicate(title: title)
                await self.insert(copy)
                await self.complete()
            } catch { await self.complete(error) }
        }
    }

    func insert(_ project: Project) {
        projects.append(project)
        projects.sort(by: Project.libraryOrder)
        select(project)
    }

    func offerRecovery(_ draft: RecordingDraft, after problem: Error) {
        guard draft.details != nil else { report(problem); return }
        if !recordings.contains(where: { $0.id == draft.id }) { recordings.insert(draft, at: 0) }
        let error = problem as NSError
        recordingProblem = [error.localizedDescription, error.localizedRecoverySuggestion]
            .compactMap { $0 }.joined(separator: "\n")
        recoveryOpen = true
    }

    func addRecording(_ draft: RecordingDraft, recovered: Bool = false) async throws {
        busy = MediaProgress("Preparing preview")
        defer { busy = nil }
        let project = try await draft.makeProject(recovered: recovered, presets: presets)
        insert(project)
        recordings.removeAll { $0.id == draft.id }
        recoveryOpen = false
    }

    func trashRecording(_ draft: RecordingDraft) throws {
        try draft.moveToTrash()
        recordings.removeAll { $0.id == draft.id }
        if recoveryCount == 0 { recoveryOpen = false }
    }

    func restoreProject(_ item: UnavailableProject) async throws {
        guard busy == nil else { return }
        busy = MediaProgress("Restoring project")
        defer { busy = nil }
        let project = try await item.restore()
        unavailableProjects.removeAll { $0.id == item.id }
        insert(project)
        recoveryOpen = false
    }

    /// Keep only the most recent update. A fast encoder can report more
    /// frames than the UI can draw, particularly on a long still screen.
    func withProgress<T>(_ perform: (@escaping @Sendable (MediaProgress) -> Void) async throws -> T) async rethrows -> T {
        let updates = AsyncStream<MediaProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let display = Task {
            for await status in updates.stream {
                guard !Task.isCancelled, work?.isCancelled == false else { return }
                busy = status
            }
        }
        defer {
            updates.continuation.finish()
            display.cancel()
        }
        return try await perform { updates.continuation.yield($0) }
    }

    func cancel() {
        guard let work else { return }
        work.cancel()
        busy = MediaProgress("Cancelling…")
    }

    func complete(_ problem: Error? = nil) {
        busy = nil
        work = nil
        if let problem, !(problem is CancellationError) { report(problem) }
    }
}

func copyFile(_ url: URL) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects([url as NSURL])
}

func reveal(_ url: URL) {
    NSWorkspace.shared.activateFileViewerSelecting([url])
}
