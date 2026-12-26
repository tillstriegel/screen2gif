import SwiftUI
import Media

/// Store only encoding settings. A new project keeps its own crop and export range.
@MainActor
final class ExportPresets: ObservableObject {
    private let defaults: UserDefaults
    private let key = "exportPresets"
    @Published private(set) var values: [String: ExportSettings] = [:] {
        didSet { defaults.set(try? JSONEncoder().encode(values), forKey: key) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([String: ExportSettings].self, from: data) {
            values = saved
        }
    }

    func canSave(_ name: String) -> Bool {
        !name.isEmpty && !values.keys.contains { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    func save(_ settings: ExportSettings, as name: String) {
        guard canSave(name) else { return }
        values[name] = settings
    }

    func remove(_ name: String) { values.removeValue(forKey: name) }
}

extension Studio {
    func applyPreset(_ settings: ExportSettings) {
        update { project in
            project.settings = settings
            let width = Int(project.timeline.crop?.width ?? project.size.width)
            project.settings.width = min(width, settings.width)
        }
    }
}

struct PresetMenu: View {
    let studio: Studio
    let project: Project
    @StateObject private var presets = ExportPresets()
    @State private var name = ""
    @State private var saving = false
    @State private var removing = false

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let names = presets.values.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        Menu("Presets") {
            Button("Small · 640 px, 10 fps") { preset(640, 10, 64, .none) }
            Button("Balanced · 960 px, 15 fps") { preset(960, 15, 128, .bayer) }
            Button("Detailed · Original, 25 fps") { preset(Int(project.size.width), 25, 256, .sierra2_4a) }
            if !names.isEmpty {
                Section("My presets") {
                    ForEach(names, id: \.self) { name in
                        Button(name) {
                            if let settings = presets.values[name] { studio.applyPreset(settings) }
                        }
                    }
                }
            }
            Divider()
            Button("Save current settings…") { name = ""; saving = true }
                .disabled(!studio.canExport)
            if !names.isEmpty {
                Menu("Remove preset") {
                    ForEach(names, id: \.self) { key in
                        Button(key) { name = key; removing = true }
                    }
                }
            }
        }.fixedSize()
            .alert("Save export preset", isPresented: $saving) {
                TextField("Preset name", text: $name)
                Button("Save") { presets.save(project.settings, as: trimmed) }
                    .disabled(!presets.canSave(trimmed))
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Choose a unique name. You can reuse these export settings in any project.")
            }
            .alert("Remove “\(name)”?", isPresented: $removing) {
                Button("Remove", role: .destructive) { presets.remove(name) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Existing projects keep their settings.")
            }
    }

    private func preset(_ width: Int, _ fps: Int, _ colors: Int, _ dither: Dither) {
        var settings = project.settings
        settings.width = width
        settings.fps = fps
        settings.colors = colors
        settings.dither = dither
        studio.applyPreset(settings)
    }
}
