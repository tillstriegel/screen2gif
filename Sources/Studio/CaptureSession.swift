import SwiftUI
import Combine
import ScreenCaptureKit
import Media

@MainActor
final class CaptureSession: ObservableObject {
    enum Phase { case idle, selecting, countdown, starting, recording, paused, finishing }
    @Published var phase = Phase.idle
    @Published var seconds = 0.0
    @Published private(set) var splitCount = 0
    @Published private(set) var pausedForSleep = false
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
    private var countdownTask: Task<Void, Never>?
    private var sleepObserver: AnyCancellable?
    var active: Bool { phase == .recording || phase == .paused }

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
        if phase == .countdown { stop(); return }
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
            guard let self else { return }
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
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard phase == .selecting else { return }
                if let target { start(target, content: content) }
                else { showSelection(.window, content: content) }
            } catch {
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
        splitCount = 0
        countdown = options.countdown
        phase = .countdown
        showControls()
        countdownTask = Task {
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
        guard active, let draft, let recorder else { return }
        draft.split(at: recorder.recordedDuration)
        splitCount = draft.splits.count
    }

    func undoSplit() {
        guard active, let draft else { return }
        draft.undoSplit()
        splitCount = draft.splits.count
    }

    func pause() {
        guard active else { return }
        let pause = phase == .recording
        pausedForSleep = false
        recorder?.setPaused(pause)
        phase = pause ? .paused : .recording
    }

    func stop(problem: Error? = nil, discard: Bool = false, restart: Bool = false) {
        if phase == .countdown {
            countdownTask?.cancel()
            restore()
            return
        }
        guard active, let recorder, let draft else { return }
        phase = .finishing
        pausedForSleep = false
        Task {
            do {
                if discard || restart {
                    try? await recorder.finish()
                    try draft.discard()
                } else {
                    try await recorder.finish()
                    try await studio?.addRecording(draft)
                }
                if restart, let (target, content) = lastTarget {
                    control?.orderOut(nil)
                    self.recorder = nil
                    self.draft = nil
                    start(target, content: content)
                    return
                }
                restore()
                if let problem { studio?.report(problem) }
            } catch {
                studio?.keepForRecovery(draft)
                restore()
                studio?.report(error)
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
        countdownTask = nil
        pausedForSleep = false
        phase = .idle
        studio?.show()
    }
}

struct RecordingControls: View {
    static let size = CGSize(width: 276, height: 48)
    @ObservedObject var session: CaptureSession
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "circle.fill").foregroundStyle(session.phase == .paused ? .orange : .red)
                .accessibilityHidden(true)
            if session.phase == .countdown {
                Text("Starting in \(session.countdown)").fontWeight(.medium)
                Button("Cancel") { session.stop() }
            } else if session.active {
                VStack(spacing: 1) {
                    if session.phase == .paused {
                        Text(session.pausedForSleep ? "Paused for sleep" : "Paused · Clip \(session.splitCount + 1)")
                            .font(.caption2.weight(.medium)).foregroundStyle(.orange)
                    } else {
                        Text("Clip \(session.splitCount + 1)").font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    Text(timecode(session.seconds)).monospacedDigit().fontWeight(.medium)
                }.lineLimit(1).minimumScaleFactor(0.85).frame(width: 90)
                Button { session.splitClip() } label: { icon("scissors") }
                    .accessibilityLabel("Split clip here").help("Start a new clip in the same recording")
                Button { session.pause() } label: {
                    icon(session.phase == .paused ? "play.fill" : "pause.fill")
                }.accessibilityLabel(session.phase == .paused ? "Resume" : "Pause").help("Pause or resume")
                Button { session.stop() } label: { icon("stop.fill") }
                    .accessibilityLabel("Stop and edit").help("Stop and edit")
                Menu {
                    Button("Undo Last Split") { session.undoSplit() }.disabled(session.splitCount == 0)
                    Divider()
                    Button("Discard and restart", role: .destructive) { session.stop(restart: true) }
                    Button("Discard recording", role: .destructive) { session.stop(discard: true) }
                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("Recording options")
            } else { Text(session.phase == .starting ? "Starting…" : "Saving…") }
        }.buttonStyle(.plain).padding(.horizontal, 12).frame(width: Self.size.width, height: Self.size.height)
            .background(.ultraThickMaterial, in: Capsule()).environment(\.colorScheme, .dark)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).frame(width: 25, height: 32).contentShape(Rectangle())
    }
}
