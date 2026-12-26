import SwiftUI
import Media

/// Accept a decimal point or comma, including when a limit is pasted.
/// A leading zero is incomplete input. Only the toggle turns the limit off.
struct SizeLimitFormat: ParseableFormatStyle, ParseStrategy {
    var locale = Locale.autoupdatingCurrent
    var parseStrategy: Self { self }

    private var number: FloatingPointFormatStyle<Double> {
        .number.locale(locale).grouping(.never).precision(.fractionLength(0...6))
    }

    func format(_ value: Double) -> String { number.format(value) }

    func parse(_ value: String) throws -> Double {
        let separator = locale.decimalSeparator ?? "."
        let input = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: separator)
            .replacingOccurrences(of: ".", with: separator)
        // Foundation can accept a numeric prefix and ignore the rest.
        let parts = input.components(separatedBy: separator)
        guard parts.count <= 2, parts.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              parts.count == 1 || parts[1].count <= 6,
              let amount = try? number.parseStrategy.parse(input),
              amount >= 0.000001, amount * 1_000_000 < Double(Int.max) else {
            throw MediaError("Enter a positive size in MB.")
        }
        return amount
    }
}

struct Inspector: View {
    @ObservedObject var studio: Studio
    let project: Project
    @State private var fitting = false
    private var settings: ExportSettings { project.settings }
    private var output: CGSize { settings.outputSize(for: project.contentSize) }

    private func binding<Value>(_ key: WritableKeyPath<ExportSettings, Value>) -> Binding<Value> {
        Binding(get: { settings[keyPath: key] }, set: { value in
            studio.update { $0.settings[keyPath: key] = value }
        })
    }

    private func option<Value: Hashable, Choices: View>(
        _ title: String, _ key: WritableKeyPath<ExportSettings, Value>, @ViewBuilder choices: () -> Choices
    ) -> some View {
        HStack {
            Text(title)
            Spacer()
            Picker(title, selection: binding(key), content: choices)
                .labelsHidden().frame(width: 114, alignment: .trailing)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Export").font(.headline)
                Spacer()
                PresetMenu(studio: studio, project: project, presets: studio.presets)
            }.padding(.horizontal, 16).frame(height: 48)
            Divider()
            GeometryReader { proxy in settingsForm(height: proxy.size.height) }
            Divider()
            VStack(spacing: 8) {
                if let file = project.fileForSharing {
                    let url = file.url
                    let result = file.info
                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(result.bytes), countStyle: .file)) · \(Int(result.size.width)) × \(Int(result.size.height))")
                        .font(.headline).foregroundStyle(.primary)
                    HStack {
                        Button { reveal(url) } label: { Label(result.selectionOnly ? "Selection" : "Last export", systemImage: "folder") }
                        Spacer()
                        if url.pathExtension.lowercased() == "gif" {
                            Button { studio.previewLastExport(url) } label: { Image(systemName: "play.rectangle") }
                                .help("Preview last exported GIF").accessibilityLabel("Preview last exported GIF")
                        }
                        Button {
                            if let file = project.exportForSharing { copyFile(file) }
                            else { studio.error = "The exported file changed. Export again to copy it." }
                        } label: { Image(systemName: "doc.on.doc") }
                            .help("Copy exported file").accessibilityLabel("Copy exported file")
                        ShareLink(item: file, preview: SharePreview(url.lastPathComponent)) {
                            Image(systemName: "square.and.arrow.up")
                        }.accessibilityLabel("Share exported file")
                    }.buttonStyle(.borderless).onDrag { project.dragExport() }
                } else if let url = project.previousExport {
                    Button { reveal(url) } label: { Label("Show previous export", systemImage: "folder") }
                        .buttonStyle(.borderless).help("Reveal the earlier file in Finder. Export again to share this edit.")
                }
                GIFQuickActions(studio: studio, project: project)
                Button { studio.export(.save(.gif)) } label: {
                    Label("Export GIF…", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }.controlSize(.large).buttonStyle(.borderedProminent).tint(.studio)
                    .disabled(!studio.canExport)
                HStack(spacing: 10) {
                    Button("MP4…") { studio.export(.save(.mp4)) }
                        .accessibilityLabel("Export MP4")
                        .help("Save a silent video with the selected range, dimensions, frame rate and direction")
                    Divider().frame(height: 13)
                    Button(studio.mediaEngine == .ffmpeg ? "APNG…" : "Animated PNG…") { studio.export(.save(.png)) }
                        .accessibilityLabel("Export animated PNG")
                        .help("Export the animation in full color with lossless compression")
                    if studio.mediaEngine == .ffmpeg {
                        Divider().frame(height: 13)
                        Button("WebP…") { studio.export(.save(.webp)) }
                            .accessibilityLabel("Export animated WebP")
                            .help("Export a lossless WebP animation with FFmpeg")
                    }
                }.buttonStyle(.borderless).disabled(!studio.canExport)
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }.frame(width: 242)
    }

    private func settingsForm(height: CGFloat) -> some View {
        let compact = height < (settings.backdrop == nil ? 470 : 620)
        let tight = height < 440 && settings.backdrop != nil
        let spacing: CGFloat = tight ? 4 : (compact ? 7 : 12)
        return ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                HStack {
                    section("Dimensions")
                    Spacer()
                    Button("Fit to Size…") { fitting = true }
                        .buttonStyle(.borderless)
                        .help("Set a maximum width, height, or both")
                        .popover(isPresented: $fitting) {
                            ExportSize(project: project) { width in
                                studio.update(id: project.id) { $0.settings.width = width }
                            }
                        }
                }
                HStack {
                    TextField("Width", value: binding(\.width), format: .number.grouping(.never))
                        .monospacedDigit().frame(width: 66)
                    Text("× \(Int(output.height)) px").monospacedDigit()
                    Spacer()
                    Button("Original") { studio.update { $0.settings.width = project.originalWidth } }
                        .help("Keep the picture at its original resolution, including any padding around it")
                }
                if settings.width < 2 || settings.width > project.originalWidth {
                    Text("Choose a width from 2 to \(project.originalWidth) px.")
                        .font(.caption).foregroundStyle(.red)
                }
                Slider(value: Binding(get: { output.width }, set: { value in
                    studio.update { $0.settings.width = Int(value) }
                }), in: 2...max(3, CGFloat(project.originalWidth)))
                    .disabled(project.originalWidth <= 2).accessibilityLabel("Output width")
                BackdropControls(style: Binding(get: { settings.backdrop }, set: { style in
                    if studio.selected == project.id { studio.setBackdrop(style) }
                })).id(project.id)
                Divider()
                section("Compression")
                option("Frame rate", \.fps) {
                    ForEach(ExportPresets.frameRates, id: \.self) { Text("\($0) fps").tag($0) }
                }
                if studio.mediaEngine == .ffmpeg {
                    option("GIF colors", \.colors) {
                        ForEach([8, 16, 32, 64, 96, 128, 192, 256], id: \.self) { Text("\($0)").tag($0) }
                    }
                    option("Dithering", \.dither) {
                        ForEach(Dither.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } else {
                    HStack {
                        Text("GIF palette")
                        Spacer()
                        Text("Automatic").foregroundStyle(.secondary)
                    }
                        .help("The built-in encoder chooses the colors for each frame. FFmpeg adds manual color and dithering controls.")
                }
                HStack {
                    Toggle("Size limit", isOn: Binding(get: { settings.targetMB > 0 }, set: { enabled in
                        studio.update { $0.settings.targetMB = enabled ? 5 : 0 }
                    }))
                    Spacer()
                    if settings.targetMB > 0 {
                        TextField("MB", value: binding(\.targetMB), format: SizeLimitFormat())
                            .frame(width: 64)
                            .help("For a 500 KB limit, enter 0.5. Turn off Size limit to remove it.")
                        Text("MB")
                    }
                }
                if settings.targetMB > 0 && !compact {
                    Text("Reduces the animation width to fit.").font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                section("Playback")
                option("Direction", \.direction) {
                    Text("Forward").tag(ExportDirection.forward)
                    Text("Reverse").tag(ExportDirection.reverse)
                    Text("Bounce").tag(ExportDirection.bounce)
                }.help("Bounce plays forward and back without repeating the end frames. Applies to all formats.")
                option("Repeat", \.loop) {
                    Text("Forever").tag(0)
                    Text("Play once").tag(-1)
                    ForEach([1, 2, 3, 5, 10], id: \.self) { Text("\($0) more").tag($0) }
                }
                option("End pause", \.endPause) {
                    Text("None").tag(0.0)
                    ForEach([0.25, 0.5, 1, 1.5, 2, 3, 5], id: \.self) { Text("\($0.formatted()) s").tag($0) }
                }
            }.controlSize(compact ? .small : .regular)
                .padding(.horizontal, 16).padding(.vertical, compact ? 10 : 16)
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
    }
}

struct GIFQuickActions: View {
    @ObservedObject var studio: Studio
    let project: Project

    var body: some View {
        ExportRange(playback: studio.playback, selectionOnly: $studio.selectionOnly,
                    duration: project.timeline.duration, settings: project.settings)
        HStack(spacing: 6) {
            Button { studio.export(.previewGIF) } label: {
                Label("Preview…", systemImage: "play.rectangle").frame(maxWidth: .infinity)
            }
            .accessibilityLabel("Preview GIF")
            .help("Check the encoded GIF before saving (⌘P)")
            Button { studio.export(.copyGIF(.general)) } label: {
                Label("Copy GIF", systemImage: "doc.on.clipboard").frame(maxWidth: .infinity)
            }
            .help("Copy the animated GIF without saving a file (⇧⌘C)")
        }
        .disabled(!studio.canExport)
    }
}

private struct ExportRange: View {
    @ObservedObject var playback: Playback
    @Binding var selectionOnly: Bool
    let duration: Double
    let settings: ExportSettings

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Export range").font(.subheadline.weight(.semibold))
                Spacer()
                let range = playback.selection
                let seconds = selectionOnly ? range.upperBound - range.lowerBound : duration
                Text("GIF \(timecode(settings.outputDuration(for: seconds)))")
                    .monospacedDigit().foregroundStyle(.secondary)
                    .help("Length of one GIF play, including any return trip and end pause.")
            }
            Picker("Export range", selection: $selectionOnly) {
                Text("Timeline").tag(false)
                Text("Selection").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
                .help("Export the full timeline or just the highlighted range without trimming.")
        }
    }
}
