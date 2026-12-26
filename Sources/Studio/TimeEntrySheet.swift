import SwiftUI

enum TimeTool: String, Identifiable {
    case playhead, selection, hold
    var id: String { rawValue }
}

extension Studio {
    func openTime(_ tool: TimeTool) {
        guard available, current != nil else { return }
        if tool == .hold && (!canExportFrame || !playback.canSelectFrame) { return }
        playback.pause()
        timeTool = tool
    }
}

struct HoldFrameSheet: View {
    let studio: Studio
    @State private var extra = TimeEntry(1)
    @FocusState private var focused: Bool

    private var seconds: Double? {
        guard let value = extra.seconds(upTo: 60), value >= 0.01 else { return nil }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Hold Current Frame").font(.headline)
                Spacer()
                Text(timecode(studio.playback.position, milliseconds: true)).foregroundStyle(.secondary)
            }
            Text("Keep this picture and its visible marks on screen longer.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Add")
                TextField("Time", text: $extra.text).focused($focused)
                    .accessibilityLabel("Extra time in seconds").textFieldStyle(.roundedBorder)
                ForEach([0.5, 1, 2, 5], id: \.self) { value in
                    Button("\(value.formatted()) s") { extra = TimeEntry(value) }
                }
            }
            HStack {
                if let seconds {
                    let total = studio.playback.timelineWindow.duration + seconds
                    Text("New length  \(timecode(total, milliseconds: true))")
                } else {
                    Text("Enter 0.01 to 60 seconds.").foregroundStyle(.red)
                }
                Spacer()
                Button("Cancel") { studio.timeTool = nil }.keyboardShortcut(.cancelAction)
                Button("Hold Frame") {
                    guard let seconds else { return }
                    studio.timeTool = nil
                    studio.holdFrame(adding: seconds)
                }
                .keyboardShortcut(.defaultAction).disabled(seconds == nil)
            }
        }
        .monospacedDigit()
        .padding(20).frame(width: 410)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { focused = true }
    }
}

struct TimeEntrySheet: View {
    let studio: Studio
    let tool: TimeTool
    @State private var first: TimeEntry
    @State private var end: TimeEntry
    @FocusState private var focused: Bool

    init(studio: Studio, tool: TimeTool) {
        self.studio = studio
        self.tool = tool
        let playback = studio.playback
        let start = tool == .selection ? playback.selection.lowerBound : playback.position
        _first = State(initialValue: TimeEntry(start))
        _end = State(initialValue: TimeEntry(playback.selection.upperBound))
    }

    private var duration: Double { studio.playback.timelineWindow.duration }
    private var position: Double { studio.playback.position }
    private var jump: Double? { first.seconds(upTo: duration, relativeTo: position) }
    private var range: Range<Double>? { first.range(to: end, duration: duration) }
    private var valid: Bool { tool == .selection ? range != nil : jump != nil }
    private var problem: String {
        guard tool == .selection else { return "Enter a time in the video." }
        guard let start = first.seconds(upTo: duration) else { return "Check the start time." }
        guard end.seconds(upTo: duration, relativeTo: start) != nil else { return "Check the end time." }
        return "End must follow start."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(tool == .selection ? "Select Range" : "Go to Time").font(.headline)
                Spacer()
                Text("Total  \(timecode(duration, milliseconds: true))")
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            if tool == .selection {
                Grid(alignment: .leading, verticalSpacing: 10) {
                    GridRow {
                        Text("Start")
                        field("Start", entry: $first).focused($focused)
                        Button("Use playhead") { first = TimeEntry(position) }
                            .accessibilityLabel("Set start to playhead")
                    }
                    GridRow {
                        Text("End")
                        field("End", entry: $end)
                        Button("Use playhead") { end = TimeEntry(position) }
                            .accessibilityLabel("Set end to playhead")
                    }
                }
                Text("Enter a time or seconds. For a 5-second selection, enter +5 in End.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                field("Time", entry: $first).focused($focused)
                Text("Enter a time or seconds, such as 1:02.5 or 62.5. Use +5 or −5 to move from the playhead.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if tool == .selection, let range {
                    Text("Length  \(timecode(range.upperBound - range.lowerBound, milliseconds: true))")
                } else if tool == .playhead, let jump {
                    Text("Go to  \(timecode(jump, milliseconds: true))")
                } else {
                    Text(problem).foregroundStyle(.red)
                }
                Spacer()
                Button("Cancel") { studio.timeTool = nil }.keyboardShortcut(.cancelAction)
                Button(tool == .selection ? "Select" : "Go", action: apply)
                    .keyboardShortcut(.defaultAction).disabled(!valid)
            }.monospacedDigit()
        }
        .padding(20).frame(width: 380)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { focused = true }
    }

    private func field(_ label: String, entry: Binding<TimeEntry>) -> some View {
        TextField(label, text: entry.text)
            .accessibilityLabel(label)
            .textFieldStyle(.roundedBorder)
            .font(.body.monospacedDigit())
    }

    private func apply() {
        if tool == .selection, let range {
            studio.playback.selection = range
            studio.playback.seek(range.lowerBound)
        } else if tool == .playhead, let jump {
            studio.playback.seek(jump)
        } else { return }
        studio.timeTool = nil
    }
}
