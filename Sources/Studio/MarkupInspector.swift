import SwiftUI
import Media

struct MarkupTools: View {
    @ObservedObject var studio: Studio

    var body: some View {
        HStack(spacing: 4) {
            tool(nil)
            Divider().frame(height: 17)
            ForEach(Annotation.Kind.allCases, id: \.self) { kind in tool(kind) }
            Spacer(minLength: 0)
        }.buttonStyle(.plain)
    }

    private func tool(_ kind: Annotation.Kind?) -> some View {
        let active = studio.markup?.tool == kind
        let title = kind?.title ?? "Select"
        return Button { studio.chooseTool(kind) } label: {
            HStack(spacing: 5) {
                Image(systemName: kind?.symbol ?? "cursorarrow").accessibilityHidden(true)
                if kind != nil { Text(title).fixedSize() }
            }
            .font(.callout.weight(.medium)).padding(.horizontal, 9).frame(height: 26)
            .foregroundStyle(active ? Color.white : Color.primary)
            .background(active ? Color.studio : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }.help(title).accessibilityLabel(title)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct MarkupInspector: View {
    @ObservedObject var studio: Studio
    @ObservedObject var playback: Playback
    let project: Project
    @State private var atPlayhead = false

    private var whole: Range<Double> { 0..<project.timeline.duration }
    private var selected: Annotation? { studio.selectedMark }
    private var tool: Annotation.Kind? { studio.markup?.tool }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Markup").font(.headline)
                Spacer()
                Button("Done") { studio.toggleMarkup() }
                    .buttonStyle(.borderedProminent).tint(.studio).help("Return to export settings (Esc)")
            }.padding(.horizontal, 16).frame(height: 48)
            Divider()
            controls
            Divider().padding(.horizontal, 16)
            marks
            Divider()
            VStack(spacing: 8) {
                GIFQuickActions(studio: studio, project: project)
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }.frame(width: 242)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let mark = selected {
                HStack {
                    Label(mark.kind.title, systemImage: mark.kind.symbol).font(.headline)
                    Spacer()
                    Menu { arrange(mark) } label: { Image(systemName: "square.3.layers.3d") }
                        .menuStyle(.borderlessButton).fixedSize()
                        .accessibilityLabel("Arrange mark").help("Arrange mark")
                        .disabled(project.timeline.annotations.count < 2)
                    Button { studio.duplicateMark() } label: { Image(systemName: "plus.square.on.square") }
                        .accessibilityLabel("Duplicate mark").help("Duplicate mark (⌘D)")
                    Button(role: .destructive) { studio.deleteMark() } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Delete mark").help("Delete mark")
                }.buttonStyle(.borderless)
                if mark.kind == .caption {
                    Button("Edit caption…") { studio.captionDraft = CaptionDraft(mark: mark, range: nil) }
                }
                if let number = mark.stepNumber {
                    stepNumber(number, for: mark)
                }
                colors
                if mark.kind == .highlight { dimOutside }
                timing(mark)
            } else if let tool {
                Label(tool.title, systemImage: tool.symbol).font(.headline)
                Text(instructions(for: tool))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                colors
                if tool == .highlight { dimOutside }
                newTiming
            } else {
                Text("Choose a tool below the video or select a mark to edit it.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if (selected?.kind ?? tool) == .cover {
                Text("Covers hide pixels in exports. The original stays in your library.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
    }

    private var marks: some View {
        let all = project.timeline.annotations
        let shown = atPlayhead ? project.timeline.visibleAnnotations(at: playback.position) : all
        let selection = studio.markup?.selected
        let index = shown.firstIndex { $0.id == selection }
        return VStack(spacing: 10) {
            HStack {
                Text("Marks").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if !all.isEmpty {
                    Picker("Show marks", selection: $atPlayhead) {
                        Text("All").tag(false)
                        Text("At playhead").tag(true)
                    }.pickerStyle(.segmented).controlSize(.small).labelsHidden().frame(width: 164)
                }
            }.padding(.horizontal, 16)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if shown.isEmpty {
                            Text(all.isEmpty ? "No marks yet" : "No marks at the playhead").foregroundStyle(.secondary)
                        }
                        ForEach(shown.reversed()) { mark in row(mark) }
                    }.padding(.horizontal, 16).padding(.bottom, 12)
                }
                .onChange(of: index, initial: true) {
                    if let selection, index != nil { reader.scrollTo(selection, anchor: .center) }
                }
            }
        }.padding(.top, 12)
    }

    private func instructions(for tool: Annotation.Kind) -> String {
        switch tool {
        case .arrow: "Drag from the tail to the tip of the arrow."
        case .step: "Click to place step \(studio.markup?.stepNumber ?? 1), or drag to set its size."
        default: "Drag on the video to draw, or click to place a \(tool.title.lowercased())."
        }
    }

    private func stepNumber(_ number: Int, for mark: Annotation) -> some View {
        let value = Binding<Int>(get: { number }, set: { newValue in
            guard newValue != number, Annotation.stepNumbers.contains(newValue) else { return }
            var updated = mark
            updated.text = String(newValue)
            studio.saveMark(updated)
        })
        return StepNumberEditor(number: value).id(mark.id)
    }

    @ViewBuilder private func arrange(_ mark: Annotation) -> some View {
        let marks = project.timeline.annotations
        if let index = marks.firstIndex(where: { $0.id == mark.id }) {
            let front = marks.count - 1
            Button("Bring to Front") { studio.moveMark(mark.id, to: front) }.disabled(index == front)
            Button("Bring Forward") { studio.moveMark(mark.id, to: index + 1) }.disabled(index == front)
            Button("Send Backward") { studio.moveMark(mark.id, to: index - 1) }.disabled(index == 0)
            Button("Send to Back") { studio.moveMark(mark.id, to: 0) }.disabled(index == 0)
        }
    }

    private var dimOutside: some View {
        Toggle("Dim outside", isOn: Binding(get: {
            selected?.dimsBackground ?? studio.markup?.dimsBackground ?? false
        }, set: { enabled in
            if var mark = selected {
                mark.dimsBackground = enabled
                studio.saveMark(mark)
            } else { studio.markup?.dimsBackground = enabled }
        }))
        .help("Darken the recording outside the highlighted area. Use Cover to hide sensitive details.")
    }

    private var colors: some View {
        HStack(spacing: 8) {
            ForEach(Annotation.Color.allCases, id: \.self) { color in
                let active = (selected?.color ?? studio.markup?.color) == color
                Button {
                    if var mark = selected {
                        mark.color = color
                        studio.saveMark(mark)
                    } else { studio.markup?.color = color }
                } label: {
                    Circle().fill(Color(cgColor: color.cgColor))
                        .overlay { Circle().strokeBorder(.primary.opacity(0.17), lineWidth: 1) }
                        .frame(width: 25, height: 25)
                        .overlay {
                            if active {
                                Image(systemName: "checkmark").font(.caption.bold())
                                    .foregroundStyle(Color(cgColor: color.contrast))
                            }
                        }
                }.buttonStyle(.plain).help(color.rawValue.capitalized)
                    .accessibilityLabel(color.rawValue.capitalized)
                    .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var newTiming: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Show during").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Picker("Show during", selection: Binding(get: { studio.markup?.selectionOnly == true },
                set: { value in
                    studio.markup?.selectionOnly = value
                    if value && !playback.selection.contains(playback.position) { playback.seek(playback.selection.lowerBound) }
                })) {
                Text("Timeline").tag(false)
                Text("Selection").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            if studio.markup?.selectionOnly == true {
                Text(rangeLabel(playback.selection)).font(.caption.monospacedDigit())
            }
        }
    }

    private func timing(_ mark: Annotation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Show during").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Text(timingLabel(mark)).font(.callout.monospacedDigit())
            if mark.ranges == [whole] && playback.selection == whole {
                Text("Drag the ends of the bar above the filmstrip to change the timing.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 8) {
                    Button("Use selection") { studio.saveMark(mark, during: playback.selection) }
                        .disabled(mark.ranges == [playback.selection])
                    Button("Entire timeline") { studio.saveMark(mark, during: whole) }
                        .disabled(mark.ranges == [whole])
                }.controlSize(.small)
            }
            if mark.ranges.count > 1 {
                Menu("Select range") {
                    ForEach(mark.ranges, id: \.self) { range in
                        Button(rangeLabel(range)) { selectRange(range) }
                    }
                }
            } else if let range = mark.ranges.first, range != playback.selection {
                Button("Select on timeline") { selectRange(range) }.buttonStyle(.link)
            }
        }
    }

    private func selectRange(_ range: Range<Double>) {
        playback.pause()
        playback.selection = range
        playback.seek(range.lowerBound)
    }

    private func row(_ mark: Annotation) -> some View {
        let active = studio.markup?.selected == mark.id
        return Button { studio.selectMark(mark) } label: {
            HStack(spacing: 9) {
                Circle().fill(Color(cgColor: mark.color.cgColor)).frame(width: 11, height: 11)
                    .overlay { Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 1) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(mark.kind == .caption ? mark.text : mark.title).lineLimit(1)
                    Text(timingLabel(mark)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: mark.kind.symbol).foregroundStyle(.secondary).accessibilityHidden(true)
            }.padding(9).contentShape(Rectangle())
                .background(active ? Color.studio.opacity(0.14) : Color.secondary.opacity(0.065),
                            in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            .contextMenu {
                Button("Cut Mark") { studio.copyMark(mark, to: .general, cut: true) }
                Button("Copy Mark") { studio.copyMark(mark, to: .general) }
                Divider()
                arrange(mark)
            }
    }

    private func timingLabel(_ mark: Annotation) -> String {
        if mark.ranges == [whole] { return "Entire timeline" }
        if mark.ranges.count == 1 { return rangeLabel(mark.ranges[0]) }
        return "\(mark.ranges.count) ranges"
    }

    private func rangeLabel(_ range: Range<Double>) -> String {
        "\(timecode(range.lowerBound)) – \(timecode(range.upperBound))"
    }
}

private struct StepNumberEditor: View {
    @Binding var number: Int
    @State private var draft: String?
    @FocusState private var editing: Bool

    var body: some View {
        HStack {
            Text("Number")
            Spacer()
            TextField("Step number", text: Binding(get: { draft ?? String(number) }, set: { draft = $0 }))
                .frame(width: 50).multilineTextAlignment(.trailing)
                .focused($editing).help("Enter a whole number from 1 to 999")
                .onSubmit { commit() }
                .onChange(of: editing) { if !editing { commit() } }
            Stepper("Step number", value: $number, in: Annotation.stepNumbers).labelsHidden()
                .onChange(of: number) { draft = nil }
        }
    }

    // Typing several digits is a single undoable change.
    private func commit() {
        guard let draft else { return }
        self.draft = nil
        if let value = Int(draft), Annotation.stepNumbers.contains(value) {
            number = value
        }
    }
}

struct CaptionEditor: View {
    @ObservedObject var studio: Studio
    let draft: CaptionDraft
    @State private var text = ""
    @FocusState private var focused: Bool
    private var adding: Bool { draft.mark.ranges.isEmpty }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(adding ? "Add caption" : "Edit caption").font(.headline)
            TextField("Caption text", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...5).focused($focused)
            Text("Text scales to fit the box.").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { studio.captionDraft = nil }.keyboardShortcut(.cancelAction)
                Button(adding ? "Add caption" : "Save") {
                    var mark = draft.mark
                    mark.text = trimmed
                    studio.captionDraft = nil
                    studio.saveMark(mark, during: draft.range)
                }.keyboardShortcut(.defaultAction).disabled(trimmed.isEmpty)
            }
        }.padding(20).frame(width: 360)
            .background(Color(nsColor: .windowBackgroundColor))
            .onAppear { text = adding ? "" : draft.mark.text; focused = true }
    }
}
