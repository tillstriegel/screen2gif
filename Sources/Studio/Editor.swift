import SwiftUI
import Media

extension Color {
    static let studio = Color(red: 0.0, green: 0.49, blue: 0.44)
    static let selectionMint = Color(red: 0.29, green: 0.92, blue: 0.78)
    static let stage = Color(red: 0.085, green: 0.095, blue: 0.115)
}

struct Editor: View {
    @ObservedObject var studio: Studio
    @ObservedObject var playback: Playback
    let project: Project
    var viewport: CGRect {
        let full = CGRect(origin: .zero, size: project.size)
        return studio.cropping ? full : project.timeline.crop ?? full
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(project.title).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(Int(viewport.width)) × \(Int(viewport.height))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button { studio.toggleMarkup() } label: {
                    Label("Markup", systemImage: "pencil.tip.crop.circle").fixedSize()
                }
                .buttonStyle(.bordered).tint(studio.markup == nil ? nil : Color.studio)
                .disabled(studio.cropping).help("Show or hide markup tools (⇧⌘A)")
                .accessibilityAddTraits(studio.markup == nil ? [] : .isSelected)
                Divider().frame(height: 15)
                Button { studio.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(studio.cropping || studio.undoStack.isEmpty).help("Undo edit (⌘Z)")
                Button { studio.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(studio.cropping || studio.redoStack.isEmpty).help("Redo edit (⇧⌘Z)")
            }.padding(.horizontal, 18).frame(height: 48).buttonStyle(.borderless)
            ZStack {
                Color.stage
                MovieSurface(player: playback.player, size: project.size, crop: studio.cropping ? nil : project.timeline.crop)
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                    .overlay {
                        MarkupOverlay(studio: studio, project: project, viewport: viewport, position: playback.position)
                            .id(studio.markup != nil)
                        if studio.cropping { CropOverlay(rect: $studio.cropRect, size: project.size) }
                    }
                    .aspectRatio(viewport.size, contentMode: .fit).padding(18)
            }.clipped()
            HStack(spacing: 14) {
                Button { step(-1) } label: { Image(systemName: "backward.frame.fill") }
                    .accessibilityLabel("Previous frame").help("Previous frame (←)")
                Button { playback.toggle() } label: {
                    Image(systemName: playback.playing ? "pause.fill" : "play.fill").font(.title3).frame(width: 22)
                }.help("Play or pause (Space)")
                Button { step(1) } label: { Image(systemName: "forward.frame.fill") }
                    .accessibilityLabel("Next frame").help("Next frame (→)")
                Text(timecode(playback.position)).fontWeight(.medium)
                Text("/  " + timecode(project.timeline.duration)).foregroundStyle(.secondary)
                Spacer()
                Button { playback.toggle(selectionOnly: true) } label: {
                    let title = playback.playingSelection ? "Pause selection" : "Play selection"
                    let symbol = playback.playingSelection ? "pause.rectangle.fill" : "play.rectangle"
                    ViewThatFits(in: .horizontal) {
                        Label(title, systemImage: symbol).fixedSize()
                        Image(systemName: symbol).accessibilityLabel(title)
                    }
                }.help("Play selection (⇧Space)").disabled(full)
                Toggle(isOn: $playback.loop) { Image(systemName: "repeat") }
                    .toggleStyle(.button).help("Loop preview")
                Button { studio.beginCrop() } label: { Label("Crop", systemImage: "crop") }
                    .disabled(studio.cropping)
            }.monospacedDigit().buttonStyle(.borderless).padding(.horizontal, 18).frame(height: 48)
            Divider()
            VStack(spacing: 12) {
                if studio.cropping {
                    CropControls(studio: studio)
                } else if studio.markup != nil {
                    MarkupTools(studio: studio).frame(height: 24)
                } else {
                    GeometryReader { proxy in
                        editBar.controlSize(proxy.size.width < 570 ? .small : .regular)
                    }.frame(height: 24)
                }
                VStack(spacing: 7) {
                    if let mark = studio.selectedMark {
                        MarkupTrack(studio: studio, mark: mark, duration: project.timeline.duration)
                            .id(mark.id).padding(.horizontal, 6)
                    } else if project.timeline.clips.count > 1 && !studio.cropping && studio.markup == nil {
                        ClipStrip(studio: studio, timeline: project.timeline, selection: playback.selection)
                            .padding(.horizontal, 6)
                    } else if !studio.cropping {
                        TimelineRuler(playback: playback, duration: project.timeline.duration)
                            .padding(.horizontal, 6)
                    }
                    Filmstrip(playback: playback, timeline: project.timeline, sourceSize: project.size)
                }
                HStack {
                    endpoint(start: true)
                    Spacer()
                    if project.timeline.clips.count > 1 {
                        Button("Select clip") { playback.selection = project.timeline.clipRange(at: playback.position) }
                            .buttonStyle(.link).help("Select the clip under the playhead")
                    }
                    Button("Select all") { playback.selection = 0..<project.timeline.duration }
                        .buttonStyle(.link).disabled(full)
                    let duration = timecode(playback.selection.upperBound - playback.selection.lowerBound)
                    ViewThatFits(in: .horizontal) {
                        Text(duration + " selected").fixedSize()
                        Text(duration).help("Selected duration")
                    }
                    Spacer()
                    endpoint(start: false)
                }.monospacedDigit().font(.caption).foregroundStyle(.secondary)
            }.padding(18)
        }
    }

    private func endpoint(start: Bool) -> some View {
        HStack(spacing: 5) {
            Button(start ? "In" : "Out") { playback.mark(playback.position, start: start) }
                .controlSize(.small).fixedSize()
                .help(start ? "Set start at playhead (I)" : "Set end at playhead (O)")
            TextField("Seconds", value: Binding(get: {
                start ? playback.selection.lowerBound : playback.selection.upperBound
            }, set: { playback.mark($0, start: start) }),
                      format: .number.precision(.fractionLength(2)).grouping(.never))
                .frame(width: 56).multilineTextAlignment(.trailing)
                .help(start ? "Start in seconds" : "End in seconds")
            Text("s")
        }
    }

    var full: Bool { playback.selection == 0..<project.timeline.duration }

    var editBar: some View {
        HStack(spacing: 8) {
            Button { studio.split() } label: { Image(systemName: "rectangle.split.2x1") }
                .accessibilityLabel("Split at playhead").help("Split at playhead (⌘B)")
                .disabled(playback.position <= 0 || playback.position >= project.timeline.duration)
            Button { studio.edit(.cut) } label: { Label("Cut", systemImage: "scissors") }
                .disabled(full).help("Remove the selection (Delete)")
            Button { studio.edit(.trim) } label: { Label("Trim", systemImage: "timeline.selection") }
                .disabled(full).help("Keep only the selection")
            Button { studio.edit(.duplicate) } label: { Image(systemName: "plus.square.on.square") }
                .accessibilityLabel("Duplicate selection").help("Duplicate selection")
            Menu {
                Button("Move to start") { studio.edit(.moveToStart) }
                Button("Move to end") { studio.edit(.moveToEnd) }
                Button("Move to playhead") { studio.edit(.move(to: playback.position)) }
                    .disabled(playback.selection.contains(playback.position))
            } label: { Label("Move", systemImage: "arrow.left.arrow.right") }
                .fixedSize().disabled(full)
            Spacer()
            Menu {
                ForEach([0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4, 6, 8, 12, 16], id: \.self) { rate in
                    Button("\(rate.formatted())×") { studio.edit(.speed(rate)) }
                }
            } label: { Label(speedLabel, systemImage: "speedometer") }.fixedSize()
                .help("Set playback speed for the selection")
        }
    }

    private var speedLabel: String {
        let rates = Set(project.timeline.slice(playback.selection).map(\.rate))
        return rates.count == 1 ? "Speed  \(rates.first!.formatted())×" : "Speed  Mixed"
    }

    private func step(_ direction: Double) {
        playback.pause()
        playback.seek(playback.position + direction / 30)
    }
}

struct Filmstrip: View {
    @ObservedObject var playback: Playback
    let timeline: Timeline
    let sourceSize: CGSize
    enum DragMode { case start, end, range }
    @State private var mode: DragMode?
    private var seconds: Double { timeline.duration }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let left = width * playback.selection.lowerBound / seconds
            let right = width * playback.selection.upperBound / seconds
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(0..<14, id: \.self) { i in
                        ZStack {
                            Color.stage
                            if i < playback.frames.count {
                                let frame = playback.frames[i]
                                EditedThumbnail(image: frame.image, time: frame.time, timeline: timeline,
                                                sourceSize: sourceSize, mode: .fill)
                            }
                        }.frame(width: width / 14, height: 60).clipped()
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 7))
                Color.black.opacity(0.65).frame(width: left)
                Color.black.opacity(0.65).frame(width: max(0, width - right)).offset(x: right)
                let ranges = timeline.clipRanges
                ForEach(ranges.indices.dropFirst(), id: \.self) { i in
                    Rectangle().fill(.orange).frame(width: 2).offset(x: ranges[i].lowerBound / seconds * width)
                }
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.selectionMint, lineWidth: 3)
                    .frame(width: max(0, right - left)).offset(x: left)
                Rectangle().fill(.white).frame(width: 2, height: 68)
                    .overlay(alignment: .top) { Circle().fill(.white).frame(width: 9).offset(y: -2) }
                    .shadow(radius: 2).offset(x: playback.position / seconds * width - 1)
                handle.offset(x: left - 7)
                handle.offset(x: right - 7)
            }.frame(width: width, height: 60)
                .overlay {
                    DragSurface(cursor: .pointingHand, changed: { drag in
                        let x = drag.startLocation.x
                        if mode == nil {
                            let a = abs(x - left), b = abs(x - right)
                            mode = min(a, b) <= 10 ? (a < b ? .start : .end) : .range
                        }
                        let time = min(seconds, max(0, drag.location.x / width * seconds))
                        if mode == .range {
                            playback.pause()
                            playback.seek(time)
                            let anchor = min(seconds, max(0, x / width * seconds))
                            if abs(drag.translation.width) > 3, abs(time - anchor) > 0.00001 {
                                playback.selection = min(time, anchor)..<max(time, anchor)
                            }
                        } else {
                            playback.mark(time, start: mode == .start)
                        }
                    }, ended: { _ in mode = nil })
                }
        }.frame(height: 60).padding(.horizontal, 6)
            .help("Click to seek. Drag across frames or move the green handles to select a range.")
    }

    private var handle: some View {
        RoundedRectangle(cornerRadius: 5).fill(Color.selectionMint).frame(width: 14, height: 60)
            .overlay { Capsule().fill(Color.stage).frame(width: 2, height: 18) }
    }
}
