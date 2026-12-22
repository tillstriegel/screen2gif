import SwiftUI
import Media

struct Inspector: View {
    @ObservedObject var studio: Studio
    let project: Project
    @State private var previewing = false
    private var settings: ExportSettings { project.settings }
    private var source: CGSize { project.timeline.crop?.size ?? project.size }
    private var output: CGSize { settings.outputSize(for: source) }

    private func binding<Value>(_ key: WritableKeyPath<ExportSettings, Value>) -> Binding<Value> {
        Binding(get: { settings[keyPath: key] }, set: { value in
            studio.update { $0.settings[keyPath: key] = value }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("GIF export").font(.headline)
                Spacer()
                Menu("Presets") {
                    Button("Small · 640 px, 10 fps") { preset(640, 10, 64, .none) }
                    Button("Balanced · 960 px, 15 fps") { preset(960, 15, 128, .bayer) }
                    Button("Detailed · Original, 25 fps") { preset(Int(source.width), 25, 256, .sierra2_4a) }
                }.fixedSize()
            }.padding(.horizontal, 16).frame(height: 48)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    section("Dimensions")
                    HStack {
                        TextField("Width", value: binding(\.width), format: .number.grouping(.never))
                            .monospacedDigit().frame(width: 66)
                        Text("× \(Int(output.height)) px").monospacedDigit()
                        Spacer()
                        Button("1:1") { studio.update { $0.settings.width = Int(source.width) } }
                            .help("Use original size")
                    }
                    Slider(value: Binding(get: { output.width }, set: { value in
                        studio.update { $0.settings.width = Int(value) }
                    }), in: min(2, source.width - 1)...source.width)
                    Divider()
                    section("Compression")
                    Picker("Frame rate", selection: binding(\.fps)) {
                        ForEach([5, 8, 10, 12, 15, 20, 24, 25, 30, 50], id: \.self) { Text("\($0) fps").tag($0) }
                    }
                    Picker("Colors", selection: binding(\.colors)) {
                        ForEach([8, 16, 32, 64, 96, 128, 192, 256], id: \.self) { Text("\($0)").tag($0) }
                    }
                    Picker("Dithering", selection: binding(\.dither)) {
                        ForEach(Dither.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    HStack {
                        Toggle("Size limit", isOn: Binding(get: { settings.targetMB > 0 }, set: { enabled in
                            studio.update { $0.settings.targetMB = enabled ? 5 : 0 }
                        }))
                        Spacer()
                        if settings.targetMB > 0 {
                            TextField("MB", value: binding(\.targetMB), format: .number).frame(width: 54)
                            Text("MB")
                        }
                    }
                    if settings.targetMB > 0 {
                        Text("Reduces width as needed to fit the limit.").font(.caption).foregroundStyle(.secondary)
                    }
                    Divider()
                    section("Playback")
                    Picker("Repeat", selection: binding(\.loop)) {
                        Text("Forever").tag(0)
                        Text("Play once").tag(-1)
                        ForEach([1, 2, 3, 5, 10], id: \.self) { Text("\($0) more").tag($0) }
                    }
                    Picker("End pause", selection: binding(\.endPause)) {
                        Text("None").tag(0.0)
                        ForEach([0.25, 0.5, 1, 1.5, 2, 3, 5], id: \.self) { Text("\($0.formatted()) s").tag($0) }
                    }
                }.padding(16)
            }
            Divider()
            VStack(spacing: 10) {
                if let url = project.lastExport, FileManager.default.fileExists(atPath: url.path) {
                    if let result = studio.exported {
                        Text("\(ByteCountFormatter.string(fromByteCount: Int64(result.bytes), countStyle: .file)) · \(Int(result.size.width)) × \(Int(result.size.height))")
                            .font(.headline).foregroundStyle(.primary)
                    }
                    if url.pathExtension.lowercased() == "gif" {
                        Button { previewing = true } label: {
                            Label("Preview exported GIF", systemImage: "play.rectangle")
                        }.buttonStyle(.borderless)
                            .sheet(isPresented: $previewing) { GIFPreview(url: url) }
                    }
                    HStack {
                        Button { reveal(url) } label: { Label("Last export", systemImage: "folder") }
                        Spacer()
                        Button { copyFile(url) } label: { Image(systemName: "doc.on.doc") }.help("Copy exported file")
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                    }.buttonStyle(.borderless).draggable(url)
                }
                Button { studio.export() } label: {
                    Label("Export GIF…", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }.controlSize(.large).buttonStyle(.borderedProminent).tint(.studio)
                    .disabled(studio.cropping || settings.width < 2 || settings.width > Int(source.width))
                Button("Export MP4…") { studio.export(video: true) }.buttonStyle(.borderless)
                    .disabled(studio.cropping).help("Uses the selected dimensions and frame rate")
            }.padding(16)
        }.frame(width: 242)
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
    }

    private func preset(_ width: Int, _ fps: Int, _ colors: Int, _ dither: Dither) {
        studio.update {
            $0.settings.width = min(width, Int(source.width))
            $0.settings.fps = fps
            $0.settings.colors = colors
            $0.settings.dither = dither
        }
    }
}
