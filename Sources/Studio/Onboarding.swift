import SwiftUI
import CoreGraphics

/// Every capture entry point shares this guide. Granting access never starts a recording.
@MainActor
final class RecordingOnboarding: NSObject, ObservableObject, NSWindowDelegate {
    enum Step { case welcome, permission }
    @Published private(set) var step: Step = .welcome
    @Published private(set) var allowed = false
    @Published private(set) var settingsFailed = false
    private let checkAccess: () -> Bool
    private var panel: NSPanel?
    private let guide = ScreenAccessGuide()
    private var activation: NSObjectProtocol?
    private var sample: (() -> Void)?

    init(checkAccess: @escaping () -> Bool = CGPreflightScreenCaptureAccess) {
        self.checkAccess = checkAccess
        super.init()
    }

    static func shouldWelcome(seen: Bool, allowed: Bool, hasProjects: Bool, openingFiles: Bool) -> Bool {
        !seen && !allowed && !hasProjects && !openingFiles
    }

    func refresh() { allowed = checkAccess() }
    func advance() { step = .permission; refresh() }

    func show(_ step: Step, sample: @escaping () -> Void) {
        self.step = step
        self.sample = sample
        settingsFailed = false
        refresh()
        let panel = self.panel ?? NSPanel(contentRect: NSRect(x: 0, y: 0, width: 470, height: 390),
            styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Get started with screen2gif"
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = true
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: RecordingOnboardingCard(model: self))
        panel.center()
        self.panel = panel
        if activation == nil {
            activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { dismiss() }

    func trySample() {
        let action = sample
        dismiss()
        action?()
    }

    func openSettings() {
        settingsFailed = !guide.start { [weak self] in
            guard let self else { return }
            self.refresh()
            NSApp.activate(ignoringOtherApps: true)
            self.panel?.makeKeyAndOrderFront(nil)
        }
    }

    func dismiss() {
        guide.stop()
        panel?.orderOut(nil)
        panel = nil
        sample = nil
        if let activation { NotificationCenter.default.removeObserver(activation) }
        activation = nil
    }
}

private struct RecordingOnboardingCard: View {
    @ObservedObject var model: RecordingOnboarding
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.step == .welcome ? "Make a GIF in three steps" : "Allow screen recording")
                        .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(model.step == .welcome ? "Try it before sharing your screen." : "Only needed to record your screen.")
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            if model.step == .welcome {
                row("Record or import", "viewfinder", "Choose an area, window or display, or open existing media.")
                row("Edit your clip", "scissors", "Trim the timeline, add captions and highlight important steps.")
                row("Preview and export", "play.rectangle", "Check the resulting GIF and copy or save it.")
                Spacer()
                HStack {
                    Button("Not now", action: model.dismiss).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Set up recording", action: model.advance)
                    Button("Try sample project", action: model.trySample).buttonStyle(.borderedProminent).tint(.studio)
                }
            } else {
                Text("Screen & System Audio Recording lets macOS capture the area, window or display you select. screen2gif records without audio. Importing, editing and the sample project work without this permission.")
                    .fixedSize(horizontal: false, vertical: true)
                Label(model.allowed ? "Screen recording access granted" : "Screen recording access not yet granted",
                      systemImage: model.allowed ? "checkmark.circle.fill" : "lock.circle")
                    .foregroundStyle(model.allowed ? Color.green : Color.secondary).font(.headline)
                if !model.allowed {
                    Text("Open System Settings → Privacy & Security → Screen & System Audio Recording. Drag screen2gif into the list or use + to select the app, then turn on its switch. Quit & Reopen if macOS asks.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    if model.settingsFailed { Text("Open the pane manually and add screen2gif from Applications.").foregroundStyle(.secondary).font(.callout) }
                }
                Spacer()
                HStack {
                    Button(model.allowed ? "Done" : "Not now", action: model.dismiss).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Check again", action: model.refresh)
                    if !model.allowed {
                        Button("Open System Settings", action: model.openSettings).buttonStyle(.borderedProminent).tint(.studio)
                    }
                }
            }
        }
        .padding(22).frame(width: 470, height: 390)
    }

    private func row(_ title: String, _ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: symbol).foregroundStyle(Color.studio).frame(width: 25).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
