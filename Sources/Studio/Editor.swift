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
    @State private var zoom = PreviewZoom()
    var viewport: CGRect {
        let full = CGRect(origin: .zero, size: project.size)
        return studio.cropping ? full : project.timeline.crop ?? full
    }

    private var focus: CGPoint {
        let target = studio.cropping ? studio.cropRect : studio.selectedMark?.bounds ?? viewport
        return CGPoint(x: target.midX, y: target.midY)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(project.title).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(Int(viewport.width)) × \(Int(viewport.height))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .fixedSize()
                PreviewScaleMenu(zoom: $zoom, focus: focus, editing: studio.cropping || studio.markup != nil)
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
            PreviewStage(studio: studio, project: project, source: viewport, position: playback.position, zoom: $zoom)
            HStack(spacing: 14) {
                Button { playback.step(-1) } label: { Image(systemName: "backward.frame.fill") }
                    .accessibilityLabel("Previous frame").help("Previous frame (←)")
                Button { playback.toggle() } label: {
                    Image(systemName: playback.playing ? "pause.fill" : "play.fill").font(.title3).frame(width: 22)
                }.help("Play or pause (Space)")
                Button { playback.step(1) } label: { Image(systemName: "forward.frame.fill") }
                    .accessibilityLabel("Next frame").help("Next frame (→)")
                HStack(spacing: 6) {
                    let current = timecode(playback.position, milliseconds: true)
                    Button(current) { studio.openTime(.playhead) }
                        .fontWeight(.medium).buttonStyle(.link)
                        .accessibilityLabel("Go to time").accessibilityValue(current)
                        .help("Go to time (⌘G)")
                    Text("/  " + timecode(project.timeline.duration, milliseconds: true)).foregroundStyle(.secondary)
                }.fixedSize()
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
                Menu {
                    Button("Select Current Frame") { playback.selectFrame() }
                        .disabled(!playback.canSelectFrame)
                    Button("Hold Current Frame…") { studio.openTime(.hold) }
                        .disabled(!playback.canSelectFrame)
                    Divider()
                    Button("Copy Current Frame") { studio.exportFrame(to: .clipboard(.general)) }
                    Button("Save Current Frame…") { studio.saveFrame() }
                    Divider()
                    Button("Export PNG Sequence…") { studio.exportPNGSequence() }.disabled(!studio.canExport)
                } label: {
                    Image(systemName: "camera")
                }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("Current frame")
                .help("Select or hold a frame, copy or save a PNG, or export a PNG sequence")
                .disabled(!studio.canExportFrame)
                Button { playback.toggleZoom() } label: {
                    Image(systemName: playback.timelineWindow.zoomed ? "arrow.down.right.and.arrow.up.left" : "plus.magnifyingglass")
                }
                .disabled(!playback.timelineWindow.zoomed && !playback.timelineWindow.canZoomIn)
                .help(playback.timelineWindow.zoomed ? "Fit timeline (Z)" : "Zoom into the selection or playhead (Z)")
                .accessibilityLabel(playback.timelineWindow.zoomed ? "Fit timeline" : "Zoom timeline")
                Button { studio.beginCrop() } label: { Label("Crop", systemImage: "crop") }
                    .fixedSize().disabled(studio.cropping)
            }.monospacedDigit().buttonStyle(.borderless).padding(.horizontal, 18).frame(height: 48)
            Divider()
            VStack(spacing: 12) {
                if studio.markup != nil {
                    MarkupTools(studio: studio).frame(height: 24)
                } else if !studio.cropping {
                    GeometryReader { proxy in
                        editBar(compact: proxy.size.width < 635)
                            .controlSize(proxy.size.width < 570 ? .small : .regular)
                    }.frame(height: 24)
                }
                VStack(spacing: 7) {
                    if let mark = studio.selectedMark {
                        MarkupTrack(studio: studio, mark: mark, window: playback.timelineWindow)
                            .id(mark.id).padding(.horizontal, 6)
                    } else if project.timeline.clips.count > 1 && !studio.cropping && studio.markup == nil {
                        ClipStrip(studio: studio, timeline: project.timeline, selection: playback.selection,
                                  window: playback.timelineWindow)
                            .padding(.horizontal, 6)
                    } else {
                        TimelineRuler(playback: playback)
                            .padding(.horizontal, 6)
                    }
                    Filmstrip(playback: playback, timeline: project.timeline, sourceSize: project.size)
                    if playback.timelineWindow.zoomed {
                        TimelineOverview(playback: playback)
                    }
                }
                HStack {
                    endpoint(start: true)
                    Spacer(minLength: 0)
                    if project.timeline.clips.count > 1 {
                        Button("Select clip") {
                            playback.pause()
                            playback.selection = project.timeline.clipRange(at: playback.position)
                        }
                            .buttonStyle(.link).fixedSize().help("Select the clip under the playhead")
                    }
                    Button("Select all") { playback.selection = 0..<project.timeline.duration }
                        .buttonStyle(.link).fixedSize().disabled(full)
                    let seconds = playback.selection.upperBound - playback.selection.lowerBound
                    let duration = timecode(seconds, milliseconds: true)
                    Button { studio.openTime(.selection) } label: {
                        ViewThatFits(in: .horizontal) {
                            Text(duration + " selected").fixedSize()
                            Text(duration).fixedSize()
                        }
                    }
                    .buttonStyle(.link).foregroundStyle(.tint).help("Select range (⌘R)")
                    .accessibilityLabel("Select range").accessibilityValue("\(duration) selected")
                    Spacer(minLength: 0)
                    endpoint(start: false)
                }.monospacedDigit().font(.caption).foregroundStyle(.secondary)
            }.padding(18)
        }
    }

    private func endpoint(start: Bool) -> some View {
        HStack(spacing: 5) {
            Button(start ? "In" : "Out") { playback.mark(start: start) }
                .controlSize(.small).fixedSize()
                .help(start ? "Set start at playhead (I)" : "Set end at playhead (O)")
            TextField("Seconds", value: Binding(get: {
                start ? playback.selection.lowerBound : playback.selection.upperBound
            }, set: { playback.mark($0, start: start) }),
                      format: .number.precision(.fractionLength(3)).grouping(.never))
                .frame(width: project.timeline.duration >= 1000 ? 76 : 60)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(start ? "Start in seconds" : "End in seconds")
                .help(start ? "Start in seconds" : "End in seconds")
            Text("s")
        }.fixedSize()
    }

    var full: Bool { playback.selection == 0..<project.timeline.duration }

    private func editBar(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Button { studio.split() } label: { Image(systemName: "rectangle.split.2x1") }
                .accessibilityLabel("Split at playhead").help("Split at playhead (⌘B)")
                .disabled(playback.position <= 0 || playback.position >= project.timeline.duration)
            Button { studio.edit(.cut) } label: { Label("Cut", systemImage: "scissors") }
                .fixedSize().disabled(full).help("Remove the selection (Delete)")
            Button { studio.edit(.trim) } label: { Label("Trim", systemImage: "timeline.selection") }
                .fixedSize().disabled(full).help("Keep only the selection")
            Button { studio.edit(.duplicate) } label: { Image(systemName: "plus.square.on.square") }
                .accessibilityLabel("Duplicate selection").help("Duplicate selection")
            Menu {
                Button("Move to start") { studio.edit(.moveToStart) }
                Button("Move to end") { studio.edit(.moveToEnd) }
                Button("Move to playhead") {
                    playback.pause()
                    studio.edit(.move(to: playback.position))
                }
                    .disabled(playback.selection.contains(playback.position))
            } label: { Label("Move", systemImage: "arrow.left.arrow.right") }
                .fixedSize().disabled(full)
            Button { studio.findPauses() } label: {
                if compact { Image(systemName: "timer") }
                else { Label("Pauses…", systemImage: "timer") }
            }
            .accessibilityLabel("Shorten pauses").disabled(!studio.canFindPauses)
            .help("Review pauses in a selection of at least two seconds (⇧⌘P)")
            Spacer()
            Menu {
                ForEach(Clip.speedOptions, id: \.self) { rate in
                    Button("\(rate.formatted())×") { studio.edit(.speed(rate)) }
                }
            } label: { Label(speedLabel, systemImage: "speedometer") }.fixedSize()
                .help("Set playback speed for the selection")
        }
    }

    private var speedLabel: String {
        let rates = Set(project.timeline.slice(playback.selection).map(\.rate))
        guard rates.count == 1, let rate = rates.first else { return "Speed  Mixed" }
        return Clip.speedOptions.contains(rate) ? "Speed  \(rate.formatted())×" : "Speed  Custom"
    }

}
