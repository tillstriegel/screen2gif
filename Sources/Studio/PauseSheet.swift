import SwiftUI
import Media

struct PauseSheet: View {
    @ObservedObject var studio: Studio
    let review: PauseReview
    @State private var minimum = PauseFinder.minimum
    @State private var keep = 1.0
    @State private var skipped = Set<Range<Double>>()
    @State private var selected: Range<Double>?

    var body: some View {
        let pauses = review.pauses.filter { $0.upperBound - $0.lowerBound >= minimum - 0.000001 }
        let included = pauses.filter { !skipped.contains($0) }
        let edits = PauseEdits(pauses: included, keeping: keep)
        VStack(alignment: .leading, spacing: 16) {
            Text("Shorten pauses").font(.title2.bold())
            if review.pauses.isEmpty {
                Text("The picture keeps changing. No pauses of two seconds or more were found in this selection.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Close") { studio.pauseReview = nil }.keyboardShortcut(.defaultAction)
                }
            } else {
                Text("Review the parts where the picture stays still. Uncheck any pause you want to keep in full.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 22) {
                    Picker("Find pauses of at least", selection: $minimum) {
                        ForEach([2.0, 3, 5, 10], id: \.self) { Text("\($0.formatted()) s") }
                    }.fixedSize()
                    Picker("Shorten each to", selection: $keep) {
                        ForEach([0.25, 0.5, 1, 1.5], id: \.self) { Text("\($0.formatted()) s") }
                    }.fixedSize()
                }
                HStack(alignment: .top, spacing: 18) {
                    pauseList(pauses, count: included.count)
                    if let active = selected.flatMap({ pauses.contains($0) ? $0 : nil }) ?? pauses.first {
                        PausePreview(project: review.project, pause: active, edits: edits)
                    } else {
                        ContentUnavailableView("No matching pauses", systemImage: "timer",
                                               description: Text("Try a shorter minimum."))
                    }
                }.frame(height: 252)
                Divider()
                HStack {
                    Text("\(timecode(review.project.timeline.duration)) → \(timecode(review.project.timeline.duration - edits.saved))")
                        .monospacedDigit().help("Total duration before and after the edit")
                    Spacer()
                    Button("Cancel") { studio.pauseReview = nil }.keyboardShortcut(.cancelAction)
                    Button("Shorten Pauses") { studio.shortenPauses(edits) }
                        .keyboardShortcut(.defaultAction).disabled(included.isEmpty)
                }
            }
        }
        .padding(22).frame(width: review.pauses.isEmpty ? 390 : 700)
    }

    private func pauseList(_ pauses: [Range<Double>], count: Int) -> some View {
        VStack(spacing: 9) {
            HStack {
                Text("\(count) of \(pauses.count)").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("All") { skipped.subtract(pauses) }.disabled(count == pauses.count)
                Button("None") { skipped.formUnion(pauses) }.disabled(count == 0)
            }.controlSize(.small)
            List(pauses, id: \.self, selection: $selected) { pause in
                HStack {
                    Toggle("Shorten pause at \(timecode(pause.lowerBound))", isOn: Binding(
                        get: { !skipped.contains(pause) },
                        set: { include in
                            if include { skipped.remove(pause) } else { skipped.insert(pause) }
                            selected = pause
                        }
                    )).labelsHidden()
                    Button { selected = pause } label: {
                        HStack {
                            Text(timecode(pause.lowerBound))
                            Spacer()
                            let duration = pause.upperBound - pause.lowerBound
                            Text("\(duration.formatted(.number.precision(.fractionLength(0...2)))) s")
                                .foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Preview this pause")
                }.monospacedDigit()
            }
            .listStyle(.bordered)
            .onChange(of: pauses, initial: true) {
                if selected.map({ pauses.contains($0) }) != true { selected = pauses.first }
            }
        }.frame(width: 236)
    }
}

private struct PausePreview: View {
    private struct Preview: Equatable {
        let pause: Range<Double>
        let edits: PauseEdits
    }

    let project: Project
    let pause: Range<Double>
    let edits: PauseEdits
    @State private var after = false
    @StateObject private var playback = Playback()
    @State private var problem: String?
    @State private var sample: Project?

    var body: some View {
        let applied = after ? edits : PauseEdits(pauses: [], keeping: 0)
        VStack(spacing: 9) {
            HStack {
                Picker("Preview", selection: $after) {
                    Text("Before").tag(false)
                    Text("After").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Text(timecode(playback.position)).monospacedDigit().foregroundStyle(.secondary)
                Button {
                    playback.toggle()
                } label: {
                    Image(systemName: playback.playing ? "pause.fill" : "play.fill").frame(width: 16)
                }.keyboardShortcut(.space, modifiers: []).disabled(sample == nil)
                .accessibilityLabel(playback.playing ? "Pause" : "Play preview")
            }.controlSize(.small)
            ZStack {
                Color.stage
                if let problem {
                    Text(problem).foregroundStyle(.white).padding(16)
                } else if let sample {
                    let viewport = sample.timeline.crop ?? CGRect(origin: .zero, size: sample.size)
                    let time = min(playback.position, sample.timeline.duration.nextDown)
                    let marks = sample.timeline.annotations.filter { $0.isVisible(at: time) }
                    FramedPreview(source: viewport.size, settings: sample.settings) { radius in
                        MovieSurface(player: playback.player, size: sample.size, crop: sample.timeline.crop,
                                     cornerRadius: radius)
                            .overlay { MarkupLayer(marks: marks, viewport: viewport).equatable() }
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .onChange(of: Preview(pause: pause, edits: applied), initial: true) { load(applied) }
        .onDisappear { playback.load(nil) { _ in } }
    }

    private func load(_ edits: PauseEdits) {
        sample = edits.preview(project, around: pause)
        problem = sample == nil ? "Cannot preview this pause." : nil
        playback.load(sample, thumbnails: false) { problem = $0.localizedDescription }
    }
}
