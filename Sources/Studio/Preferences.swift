import SwiftUI
import Media

struct Preferences: View {
    @ObservedObject var studio: Studio
    @ObservedObject var session: CaptureSession
    enum Pane: String, CaseIterable {
        case recording = "Recording", shortcuts = "Shortcuts", media = "Media"
    }
    @State var pane = Pane.recording

    var body: some View {
        VStack(spacing: 0) {
            Picker("Settings", selection: $pane) {
                ForEach(Pane.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize().padding(.top, 16)

            Form {
                switch pane {
                case .recording: recording
                case .shortcuts: ShortcutPreferences(studio: studio)
                case .media: media
                }
            }.formStyle(.grouped)

            HStack {
                Spacer()
                Button("Done") { studio.settingsOpen = false }.keyboardShortcut(.defaultAction)
            }.padding([.horizontal, .bottom], 16)
        }
        .frame(width: 510, height: 490)
        .onDisappear { studio.shortcutIssue = nil }
    }

    private var recording: some View {
        Section("Recording") {
            Picker("Frame rate", selection: $session.options.fps) {
                ForEach([10, 15, 20, 24, 25, 30, 50, 60], id: \.self) { Text("\($0) fps").tag($0) }
            }
            Picker("Countdown", selection: $session.options.countdown) {
                Text("Off").tag(0)
                ForEach([1, 3, 5, 10], id: \.self) { Text("\($0) seconds").tag($0) }
            }
            Picker("Stop after", selection: $session.options.duration) {
                Text("Manual stop").tag(0)
                ForEach([5, 10, 15, 30, 60, 120, 300], id: \.self) { Text("\($0) seconds").tag($0) }
            }
            Toggle("Show pointer", isOn: $session.options.cursor)
            Toggle("Highlight mouse clicks", isOn: $session.options.clicks)
            Toggle("Use Retina resolution (up to 4096 px)", isOn: $session.options.retina)
            Toggle("Include window shadows in window mode", isOn: $session.options.shadows)
            Toggle("Hide Finder windows and desktop icons in area and display mode", isOn: $session.options.hideDesktop)
        }
    }

    @ViewBuilder private var media: some View {
        NewProjectPreferences(presets: studio.presets)
        Section("Import and export") {
            Picker("Image sequence speed", selection: $studio.imageFPS) {
                ForEach([1, 2, 5, 10, 15, 20, 25, 30], id: \.self) { Text("\($0) fps").tag($0) }
            }
            if let ffmpeg = FFmpeg.executable {
                Picker("Media processing", selection: $studio.preferBuiltIn) {
                    Text("FFmpeg").tag(false)
                    Text("Built into macOS").tag(true)
                }.help(ffmpeg.path)
            } else {
                LabeledContent("Media processing", value: "Built into macOS")
            }
            Text("FFmpeg adds WebP export, GIF palette controls and support for more import formats.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section {
            Button("Show Library in Finder") { NSWorkspace.shared.open(Project.root) }
        }
    }
}

private struct NewProjectPreferences: View {
    @ObservedObject var presets: ExportPresets

    var body: some View {
        Section("New projects") {
            Picker("Export preset", selection: $presets.preferred) {
                ForEach(ExportPresets.Choice.builtIn, id: \.self) { choice in
                    Text(choice.title).tag(choice)
                }
                if !presets.names.isEmpty {
                    Divider()
                    ForEach(presets.names, id: \.self) { name in
                        Text(name).tag(ExportPresets.Choice.saved(name))
                    }
                }
            }
            Text("Applies to new recordings and imports. Existing projects keep their settings.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
