import SwiftUI
import Media

struct GIFPreview: View {
    @ObservedObject var studio: Studio
    let file: PreviewFile
    @Environment(\.dismiss) private var dismiss
    @State private var frames: GIFFrames?
    @State private var saving = false
    @State private var copied = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "photo.on.rectangle.angled").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(file.name).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(file.draft == nil ? "Done" : "Back to editor") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }.padding()
            Divider()
            if let frames {
                GIFPlayback(frames: frames, error: $error)
                Divider()
                HStack(spacing: 12) {
                    let bytes = ByteCountFormatter.string(fromByteCount: Int64(frames.bytes), countStyle: .file)
                    Text(bytes).font(.headline)
                    Text("\(Int(frames.size.width)) × \(Int(frames.size.height)) px  ·  \(frames.delays.count) frames  ·  \(timecode(frames.delays.reduce(0, +)))")
                        .foregroundStyle(.secondary).font(.callout.monospacedDigit())
                    Spacer()
                    if file.draft != nil {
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
                    frames = try await GIFFrames(url: file.url)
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
            try file.copyGIF(to: .general)
            copied = true
        } catch { self.error = error.localizedDescription }
    }
}

private struct GIFPlayback: View {
    let frames: GIFFrames
    @Binding var error: String?
    @Environment(\.displayScale) private var displayScale
    @State private var actualSize = false
    @State private var image: CGImage?
    @State private var index = 0
    @State private var playing = true
    @State private var revision = 0
    @State private var loops = 0

    private var last: Int { frames.delays.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.stage
                if let image {
                    if actualSize {
                        ScrollView([.horizontal, .vertical]) {
                            Image(decorative: image, scale: displayScale).interpolation(.none)
                        }.defaultScrollAnchor(.center)
                    } else {
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                    }
                }
            }.clipped()
            HStack(spacing: 14) {
                controls.disabled(last == 0)
                Text("Frame \(index + 1) of \(last + 1)").font(.callout.monospacedDigit())
                Picker("Zoom", selection: $actualSize) {
                    Text("Fit").tag(false)
                    Text("100%").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    .help("At 100%, each GIF pixel uses one screen pixel.")
            }.buttonStyle(.borderless).padding(.horizontal, 18).frame(height: 44)
        }
        .task(id: revision) { await displayFrames() }
    }

    @ViewBuilder private var controls: some View {
        Button { seek(0, play: true) } label: { Image(systemName: "arrow.counterclockwise") }
            .help("Replay from the start").accessibilityLabel("Replay")
        Button { seek(index - 1) } label: { Image(systemName: "backward.frame.fill") }
            .accessibilityLabel("Previous frame").help("Previous frame (←)")
            .keyboardShortcut(.leftArrow, modifiers: []).disabled(index == 0)
        Button {
            if !playing && index == last { seek(0, play: true) }
            else { playing.toggle(); revision += 1 }
        } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 18)
        }.help("Play or pause (Space)").keyboardShortcut(.space, modifiers: [])
        Button { seek(index + 1) } label: { Image(systemName: "forward.frame.fill") }
            .accessibilityLabel("Next frame").help("Next frame (→)")
            .keyboardShortcut(.rightArrow, modifiers: []).disabled(index == last)
        Slider(value: Binding(get: { Double(index) }, set: { seek(Int($0.rounded())) }),
               in: 0...Double(max(1, last)))
            .accessibilityLabel("GIF frame")
    }

    private func seek(_ frame: Int, play: Bool = false) {
        index = min(last, max(0, frame))
        playing = play
        loops = 0
        revision += 1
    }

    /// Keep a single decode in flight. A slow frame must still reach the screen.
    private func displayFrames() async {
        var next = ContinuousClock.now
        do {
            while !Task.isCancelled {
                let frame = try await frames.image(at: index)
                try Task.checkCancellation()
                image = frame
                guard playing, last > 0 else { return }
                next += .seconds(frames.delays[index])
                try await Task.sleep(until: next, clock: .continuous)
                try Task.checkCancellation()
                if index == last {
                    if frames.playCount != 0 && loops + 1 >= frames.playCount { playing = false; return }
                    loops += 1
                    index = 0
                } else { index += 1 }
                // Do not race through missed frames after the Mac wakes from sleep.
                if next < .now - .seconds(1) { next = .now }
            }
        } catch {
            if !Task.isCancelled { playing = false; self.error = error.localizedDescription }
        }
    }
}
