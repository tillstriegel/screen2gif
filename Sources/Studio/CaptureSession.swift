import SwiftUI
import Combine
import ScreenCaptureKit
import Media

@MainActor
final class CaptureSession: ObservableObject {
    enum Phase { case idle, selecting, countdown, starting, recording, paused, finishing }
    struct DiscardRequest {
        let restart: Bool
        let wasRecording: Bool
    }

    @Published var phase = Phase.idle
    @Published var seconds = 0.0
    @Published private(set) var storage: RecordingStorage?
    @Published private(set) var splitCount = 0
    @Published private(set) var pausedForSleep = false
    @Published private(set) var discardRequest: DiscardRequest?
    @Published var countdown = 0
    @Published var options = CaptureOptions() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(options), forKey: "capture") }
    }
    weak var studio: Studio?
    private let panels = SelectionPanels()
    private var lastTarget: (CaptureTarget, SCShareableContent)?
    private var recorder: Recorder?
    private var control: NSPanel?
    private var draft: RecordingDraft?
    private var startupTask: Task<Void, Never>?
    private var sleepObserver: AnyCancellable?
    var active: Bool { phase == .recording || phase == .paused }
    var canCancelStart: Bool { phase == .selecting || phase == .countdown }

    init(notifications: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        if let data = UserDefaults.standard.data(forKey: "capture"),
           let saved = try? JSONDecoder().decode(CaptureOptions.self, from: data) {
            options = saved
        }
        sleepObserver = notifications.publisher(for: NSWorkspace.screensDidSleepNotification)
            .merge(with: notifications.publisher(for: NSWorkspace.willSleepNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.pauseForSleep() }
    }

    /// A sleeping display can keep sending idle events. Do not record a
    /// frozen image or restart automatically when someone wakes the Mac.
    private func pauseForSleep() {
        // Do not start another take if the screen sleeps while saving.
        if phase == .finishing { lastTarget = nil; return }
        if discardRequest != nil {
            discardRequest = nil
            pausedForSleep = true
            return
        }
        if canCancelStart { stop(); return }
        guard phase == .starting || phase == .recording else { return }
        pausedForSleep = true
        recorder?.setPaused(true)
        if phase == .recording { phase = .paused }
    }

    func select(_ mode: CaptureMode) {
        guard let studio, studio.available, studio.window?.attachedSheet == nil else { return }
        studio.playback.pause()
        phase = .selecting
        studio.window?.orderOut(nil)
        if mode == .window { loadContent() }
        else { showSelection(mode, content: nil) }
    }

    private func showSelection(_ mode: CaptureMode, content: SCShareableContent?) {
        NSApp.activate(ignoringOtherApps: true)
        panels.show(content, mode: mode, options: options, requestWindows: { [weak self] settings in
            guard let self, self.phase == .selecting else { return }
            self.panels.close()
            self.options = settings
            self.loadContent()
        }) { [weak self] target, settings in
            guard let self, self.phase == .selecting else { return }
            self.panels.close()
            guard let target else { self.restore(); return }
            self.options = settings
            if let content { self.start(target, content: content) }
            else { self.loadContent(for: target) }
        }
    }

    // Area selection uses only display geometry. Request screen access when recording
    // starts, or when window snapping needs a list of other applications' windows.
    private func loadContent(for target: CaptureTarget? = nil) {
        startupTask = Task {
            guard !Task.isCancelled else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                // An older request may finish after a new selection has opened.
                guard !Task.isCancelled, phase == .selecting else { return }
                if let target { start(target, content: content) }
                else { showSelection(.window, content: content) }
            } catch {
                guard !Task.isCancelled, phase == .selecting else { return }
                restore()
                if !CGPreflightScreenCaptureAccess() {
                    let alert = NSAlert()
                    alert.messageText = "Allow screen recording"
                    alert.informativeText = "Enable screen2gif under Privacy & Security → Screen & System Audio Recording. Reopen the app if macOS asks."
                    alert.addButton(withTitle: "Open System Settings")
                    alert.addButton(withTitle: "Cancel")
                    if alert.runModal() == .alertFirstButtonReturn,
                       let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                } else { studio?.report(error) }
            }
        }
    }

    private func start(_ target: CaptureTarget, content: SCShareableContent) {
        lastTarget = (target, content)
        seconds = 0
        storage = nil
        splitCount = 0
        countdown = options.countdown
        phase = .countdown
        showControls()
        startupTask = Task {
            do {
                while countdown > 0 {
                    try await Task.sleep(for: .seconds(1))
                    countdown -= 1
                }
                try Task.checkCancellation()
                phase = .starting
                let draft = try RecordingDraft.start()
                self.draft = draft
                let capture = try Recorder(target: target, content: content, options: options, url: draft.movie)
                recorder = capture
                storage = capture.initialStorage
                capture.onStorage = { [weak self, weak capture] reading in
                    guard let self, self.recorder === capture, self.active else { return }
                    self.storage = reading
                }
                let limit = Double(options.duration)
                var startFailure: Error?
                capture.onTime = { [weak self, weak capture] time in
                    guard let self, self.recorder === capture, self.active else { return }
                    self.seconds = time
                    if limit > 0 && time >= limit { self.stop() }
                }
                capture.onError = { [weak self, weak capture] error in
                    guard let self, self.recorder === capture else { return }
                    if self.phase == .starting { startFailure = error }
                    else { self.stop(problem: error) }
                }
                try await capture.begin()
                phase = pausedForSleep ? .paused : .recording
                if let startFailure { stop(problem: startFailure) }
            } catch {
                guard !Task.isCancelled else { return }
                try? draft?.discard()
                restore()
                studio?.report(error)
            }
        }
    }

    private func showControls() {
        let panel = OverlayPanel(contentRect: NSRect(origin: .zero, size: RecordingControls.size),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: RecordingControls(session: self))
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - panel.frame.width / 2, y: screen.visibleFrame.maxY - 68))
        }
        control = panel
        panel.orderFrontRegardless()
    }

    func splitClip() {
        guard active, discardRequest == nil, let draft, let recorder else { return }
        draft.split(at: recorder.recordedDuration)
        splitCount = draft.splits.count
    }

    func undoSplit() {
        guard active, let draft else { return }
        draft.undoSplit()
        splitCount = draft.splits.count
    }

    func pause() {
        guard active, discardRequest == nil else { return }
        let pause = phase == .recording
        pausedForSleep = false
        recorder?.setPaused(pause)
        phase = pause ? .paused : .recording
    }

    func askToDiscard(restart: Bool) {
        guard active, discardRequest == nil else { return }
        let request = DiscardRequest(restart: restart, wasRecording: phase == .recording)
        if request.wasRecording { pause() }
        discardRequest = request
    }

    func keepTake() {
        guard let request = discardRequest else { return }
        discardRequest = nil
        if request.wasRecording && phase == .paused && !pausedForSleep { pause() }
    }

    func discardTake() {
        guard let request = discardRequest else { return }
        finish(discard: true, then: request.restart ? .recordAgain : .edit)
    }

    func saveAndRecordAgain() {
        guard discardRequest == nil else { return }
        finish(discard: false, then: .recordAgain)
    }

    func stopAndPreview() {
        guard discardRequest == nil else { return }
        finish(discard: false, then: .export(.previewGIF))
    }

    func stopAndCopy(to pasteboard: NSPasteboard = .general) {
        guard active, discardRequest == nil else { return }
        let request = ClipboardRequest(pasteboard)
        finish(discard: false, then: .export(.copyGIF(request)))
    }

    func stop(problem: Error? = nil) {
        if canCancelStart {
            startupTask?.cancel()
            restore()
            return
        }
        finish(discard: false, then: .edit, problem: problem)
    }

    private enum Next { case edit, recordAgain, export(Studio.ExportAction) }

    private func finish(discard: Bool, then next: Next, problem: Error? = nil) {
        guard active, let recorder, let draft else { return }
        discardRequest = nil
        phase = .finishing
        pausedForSleep = false
        Task {
            do {
                if discard {
                    try? await recorder.finish()
                    try draft.discard()
                } else {
                    try await recorder.finish()
                    try await studio?.addRecording(draft)
                }
                if case .recordAgain = next, let (target, content) = lastTarget {
                    control?.orderOut(nil)
                    self.recorder = nil
                    self.draft = nil
                    start(target, content: content)
                    return
                }
                restore()
                if let problem { studio?.report(problem) }
                else if case .export(let action) = next { studio?.export(action) }
            } catch {
                restore()
                studio?.offerRecovery(draft, after: error)
            }
        }
    }

    private func restore() {
        panels.close()
        control?.orderOut(nil)
        control = nil
        recorder = nil
        lastTarget = nil
        draft = nil
        startupTask = nil
        storage = nil
        pausedForSleep = false
        phase = .idle
        studio?.show()
    }
}
