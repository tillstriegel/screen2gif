import SwiftUI
import Media
import UniformTypeIdentifiers

struct GIFTransfer: Transferable {
    let name: String
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .gif) { $0.data }
            .suggestedFileName { $0.name }
    }
}

struct GIFPreview: View {
    @ObservedObject var studio: Studio
    let file: PreviewFile
    @Environment(\.dismiss) private var dismiss
    @State private var frames: GIFFrames?
    @State private var displayed: Int?
    @State private var reference: GIFReference?
    @State private var comparing = false
    @State private var saving = false
    @State private var copied = false
    @State private var error: String?

    private var transfer: GIFTransfer? {
        guard file.draft != nil, let data = frames?.previewData else { return nil }
        return GIFTransfer(name: file.name, data: data)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                let title = Label(file.name, systemImage: "photo.on.rectangle.angled")
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                if let transfer {
                    title.contentShape(Rectangle()).draggable(transfer)
                        .help("Drag the GIF to another app")
                } else { title }
                Spacer()
                if let frames, let displayed, file.source?.time(for: displayed, count: frames.delays.count) != nil {
                    if reference != nil {
                        Toggle(isOn: $comparing) { Label("Compare", systemImage: "rectangle.split.2x1") }
                            .toggleStyle(.button).tint(.studio)
                            .help("Pause and drag across the frame to check GIF compression")
                    }
                    Button("Edit This Frame") {
                        studio.editPreviewFrame(displayed, count: frames.delays.count)
                    }
                    .help("Close the preview and move the playhead to this picture")
                }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }.padding()
            Divider()
            if file.clipboardChanged && !copied {
                Label("The clipboard changed during export. Choose Copy GIF to replace it.", systemImage: "info.circle")
                    .padding(.top, 10)
            }
            if let frames {
                GIFPlayback(frames: frames, reference: reference, comparing: $comparing,
                            displayed: $displayed, error: $error)
                Divider()
                HStack(spacing: 12) {
                    let bytes = ByteCountFormatter.string(fromByteCount: Int64(frames.bytes), countStyle: .file)
                    Text(bytes).font(.headline)
                    Text("\(Int(frames.size.width)) × \(Int(frames.size.height)) px")
                        .foregroundStyle(.secondary)
                    if let displayed {
                        let delay = Int((frames.delays[displayed] * 1000).rounded())
                        Text("Frame \(displayed + 1) of \(frames.delays.count)  ·  \(delay) ms")
                            .foregroundStyle(.secondary).font(.callout.monospacedDigit())
                    }
                    Spacer()
                    if let transfer {
                        ShareLink(item: transfer, preview: SharePreview(file.name)) {
                            Label("Share GIF", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
                        }.help("Share this GIF without saving it first")
                        Button { copyGIF() } label: {
                            Label(copied ? "Copied" : "Copy GIF", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }.keyboardShortcut("c")
                        Button("Save GIF…") { save() }.keyboardShortcut(.defaultAction)
                            .buttonStyle(.borderedProminent).tint(.studio)
                    } else {
                        Button("Show in Finder") { reveal(file.url) }
                        Button("Copy file") { copyFile(file.url) }
                        ShareLink(item: file.url) { Image(systemName: "square.and.arrow.up") }
                    }
                }.padding()
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(width: 756, height: 562)
            .background(Color(nsColor: .windowBackgroundColor))
            .disabled(saving).interactiveDismissDisabled(saving)
            .task {
                do {
                    if let draft = file.draft { frames = try await GIFFrames(preview: draft) }
                    else { frames = try await GIFFrames(url: file.url, matching: file.source?.gifSHA256) }
                    if let frames, let project = studio.current, let source = file.source {
                        let selectionOnly = file.draft == nil ? project.exportInfo?.selectionOnly == true : studio.selectionOnly
                        reference = GIFReference(project: project, source: source, selectionOnly: selectionOnly, frames: frames)
                    }
                } catch { self.error = error.localizedDescription }
            }
            .alert("GIF preview", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { if frames == nil { dismiss() } }
            } message: { Text(error ?? "") }
    }

    private func save() {
        saving = true
        Task {
            defer { saving = false }
            do { try await studio.savePreview() }
            catch { self.error = error.localizedDescription }
        }
    }

    private func copyGIF() {
        do {
            copied = try file.copyGIF(to: .general)
            if !copied { error = "The clipboard changed. Choose Copy GIF again to replace it." }
        } catch { self.error = error.localizedDescription }
    }
}

/// Keep one step back for quick comparisons. A full-size 4K picture
/// already uses about 32 MiB, so only retain a small previous frame.
struct PreviewPictures {
    private var current: (index: Int, image: CGImage)?
    private var previous: (index: Int, image: CGImage)?

    subscript(index: Int) -> CGImage? {
        if current?.index == index { return current?.image }
        return previous?.index == index ? previous?.image : nil
    }

    mutating func show(_ image: CGImage, at index: Int) {
        guard current?.index != index else { return }
        previous = nil
        if let current, current.image.bytesPerRow * current.image.height <= 8 * 1024 * 1024 {
            previous = current
        }
        current = (index, image)
    }
}

private struct GIFPlayback: View {
    let frames: GIFFrames
    let reference: GIFReference?
    @Binding var comparing: Bool
    @Binding var displayed: Int?
    @Binding var error: String?
    @State private var zoom = PreviewZoom()
    @State private var pictures = PreviewPictures()
    @State private var position = 0.0
    @State private var started: ContinuousClock.Instant?
    @State private var playing = true
    @State private var speed = 1.0
    @State private var revision = 0
    @State private var loops = 0

    private var last: Int { frames.delays.count - 1 }
    private var index: Int { frames.frameIndex(at: position) }
    private var source: CGRect { CGRect(origin: .zero, size: frames.size) }

    var body: some View {
        VStack(spacing: 0) {
            PreviewCanvas(source: source, settings: nil, editing: comparing, zoom: $zoom) { visible, _ in
                if let displayed, let image = pictures[displayed] {
                    let picture = visible == source ? image : image.cropping(to: visible) ?? image
                    let interpolation: Image.Interpolation = zoom.scale == nil ? .high : .none
                    Image(decorative: picture, scale: 1).resizable()
                        .interpolation(interpolation)
                    if comparing, let reference {
                        GIFComparison(reference: reference, frame: displayed, visible: visible,
                                      interpolation: interpolation, comparing: $comparing, error: $error)
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            HStack(spacing: 14) {
                controls.disabled(last == 0)
                PreviewScaleMenu(zoom: $zoom, focus: CGPoint(x: source.midX, y: source.midY), editing: comparing)
            }
            .buttonStyle(.borderless).padding(.horizontal, 18).frame(height: 44)
        }
        .onChange(of: comparing) {
            zoom.hand = false
            if comparing, let displayed { seek(frames.starts[displayed], restart: false) }
        }
        .task(id: revision) { await displayFrames() }
    }

    @ViewBuilder private var controls: some View {
        Button { seek(0, play: true) } label: { Image(systemName: "arrow.counterclockwise") }
            .help("Replay from the start").accessibilityLabel("Replay")
        Button { step(-1) } label: { Image(systemName: "backward.frame.fill") }
            .accessibilityLabel("Previous frame").help("Previous frame (←)")
            .keyboardShortcut(.leftArrow, modifiers: []).disabled(index == 0)
        Button {
            if position >= frames.duration { seek(0, play: true) }
            else { seek(currentTime(), play: !playing, restart: false) }
        } label: {
            Image(systemName: playing && last > 0 ? "pause.fill" : "play.fill").frame(width: 18)
        }
        .accessibilityLabel(playing && last > 0 ? "Pause" : "Play")
        .help("Play or pause (Space)").keyboardShortcut(.space, modifiers: [])
        Button { step(1) } label: { Image(systemName: "forward.frame.fill") }
            .accessibilityLabel("Next frame").help("Next frame (→)")
            .keyboardShortcut(.rightArrow, modifiers: []).disabled(index == last)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: started == nil)) { _ in
            let time = currentTime()
            HStack(spacing: 12) {
                Slider(value: Binding(get: { time }, set: { seek($0) }), in: 0...frames.duration)
                    .accessibilityLabel("GIF time")
                    .accessibilityValue("\(timecode(time)) of \(timecode(frames.duration))")
                Text("\(timecode(time)) / \(timecode(frames.duration))")
                    .font(.callout.monospacedDigit()).fixedSize()
            }
        }
        Menu {
            ForEach([0.25, 0.5, 1, 2], id: \.self) { rate in
                Button("\(rate.formatted())×") {
                    let time = currentTime()
                    speed = rate
                    seek(time, play: playing, restart: false)
                }
            }
        } label: {
            Text("\(speed.formatted())×").monospacedDigit()
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Preview speed").accessibilityValue("\(speed.formatted())×")
        .help("Change preview speed without changing the GIF")
    }

    private func step(_ delta: Int) {
        seek(frames.starts[min(last, max(0, index + delta))])
    }

    private func seek(_ time: Double, play: Bool = false, restart: Bool = true) {
        if play { comparing = false }
        started = nil
        position = min(frames.duration, max(0, time))
        playing = play
        if restart { loops = 0 }
        revision += 1
    }

    private func end(of frame: Int) -> Double {
        frame == last ? frames.duration : frames.starts[frame + 1]
    }

    /// Keep a pause or speed change inside the picture that is on screen.
    private func currentTime() -> Double {
        guard let started else { return position }
        let delta = started.duration(to: .now).components
        let elapsed = Double(delta.seconds) + Double(delta.attoseconds) / 1e18
        return min(end(of: index).nextDown, position + max(0, elapsed) * speed)
    }

    /// Decode one picture ahead while the current picture is on screen.
    /// Keep the same clock through short delays, but reset after a long stall.
    private func displayFrames() async {
        let request = revision
        var next = index
        var time = position
        var completed = loops
        var deadline: ContinuousClock.Instant?
        do {
            while !Task.isCancelled {
                let frame: CGImage
                if let image = pictures[next] { frame = image }
                else { frame = try await frames.image(at: next) }
                if let deadline { try await Task.sleep(until: deadline, clock: .continuous) }
                guard !Task.isCancelled, request == revision else { return }
                pictures.show(frame, at: next)
                displayed = next
                position = time
                loops = completed
                guard playing, last > 0 else { return }

                let now = ContinuousClock.now
                var start = deadline ?? now
                if start < now - .seconds(1) { start = now }
                started = start
                let finish = start + .seconds((end(of: next) - time) / speed)
                if next == last {
                    completed += 1
                    if frames.playCount != 0 && completed >= frames.playCount {
                        try await Task.sleep(until: finish, clock: .continuous)
                        guard !Task.isCancelled, request == revision else { return }
                        started = nil
                        position = frames.duration
                        playing = false
                        return
                    }
                    next = 0
                } else { next += 1 }
                time = frames.starts[next]
                deadline = finish
            }
        } catch {
            if !Task.isCancelled, request == revision {
                started = nil
                playing = false
                self.error = error.localizedDescription
            }
        }
    }
}
