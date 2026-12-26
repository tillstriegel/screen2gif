import SwiftUI
import Media

/// Store only encoding settings. A new project keeps its own crop and export range.
@MainActor
final class ExportPresets: ObservableObject {
    static let frameRates = [5, 8, 10, 12, 15, 20, 24, 25, 30, 50]
    static let imageRates = [1, 2] + frameRates

    enum Choice: Codable, Hashable {
        case small, balanced, detailed, saved(String)

        static let builtIn: [Self] = [.small, .balanced, .detailed]

        var title: String {
            switch self {
            case .small: return "Small · 640 px, 10 fps"
            case .balanced: return "Balanced · 960 px, 15 fps"
            case .detailed: return "Detailed · Original, 25 fps"
            case .saved(let name): return name
            }
        }
    }

    private let defaults: UserDefaults
    private let key = "exportPresets"
    private let defaultKey = "defaultExportPreset"
    @Published private(set) var values: [String: ExportSettings] = [:] {
        didSet { defaults.set(try? JSONEncoder().encode(values), forKey: key) }
    }
    @Published var preferred = Choice.balanced {
        didSet { defaults.set(try? JSONEncoder().encode(preferred), forKey: defaultKey) }
    }

    var names: [String] {
        values.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([String: ExportSettings].self, from: data) {
            values = saved
        }
        if let data = defaults.data(forKey: defaultKey),
           let choice = try? JSONDecoder().decode(Choice.self, from: data) {
            if case .saved(let name) = choice, values[name] == nil { return }
            preferred = choice
        }
    }

    /// Built-in presets change quality only. A saved preset includes
    /// the user's background, loop, end pause and size limit.
    func settings(_ choice: Choice, for size: CGSize, startingWith base: ExportSettings = ExportSettings()) -> ExportSettings {
        var settings = base
        switch choice {
        case .small:
            settings.width = 640
            settings.fps = 10
            settings.colors = 64
            settings.dither = .none
        case .balanced:
            settings.width = 960
            settings.fps = 15
            settings.colors = 128
            settings.dither = .bayer
        case .detailed:
            settings.width = Int(settings.originalSize(for: size).width)
            settings.fps = 25
            settings.colors = 256
            settings.dither = .sierra2_4a
        case .saved(let name):
            settings = values[name] ?? base
        }
        settings.width = min(settings.width, Int(settings.originalSize(for: size).width))
        return settings
    }

    func initialSettings(for size: CGSize) -> ExportSettings {
        settings(preferred, for: size)
    }

    func canSave(_ name: String) -> Bool {
        !name.isEmpty && !values.keys.contains { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    func save(_ settings: ExportSettings, as name: String) {
        guard canSave(name) else { return }
        values[name] = settings
    }

    func remove(_ name: String) {
        if preferred == .saved(name) { preferred = .balanced }
        values.removeValue(forKey: name)
    }
}

extension Studio {
    func applyPreset(_ settings: ExportSettings) {
        update { project in
            project.settings = settings
            project.settings.width = min(project.originalWidth, settings.width)
        }
    }
}

struct PresetMenu: View {
    let studio: Studio
    let project: Project
    @ObservedObject var presets: ExportPresets
    @State private var name = ""
    @State private var saving = false
    @State private var removing = false

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let names = presets.names
        Menu("Presets") {
            ForEach(ExportPresets.Choice.builtIn, id: \.self) { choice in
                Button(choice.title) {
                    studio.applyPreset(presets.settings(choice, for: project.contentSize, startingWith: project.settings))
                }
            }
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
                Text(presets.preferred == .saved(name) ?
                     "New projects will use Balanced. Existing projects keep their settings." :
                     "Existing projects keep their settings.")
            }
    }
}
