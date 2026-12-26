import SwiftUI
import Media

struct CombineSheet: View {
    @ObservedObject var studio: Studio
    @State var plan: CombinedProject
    @State private var query = ""
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            if let progress = studio.busy {
                WorkProgress(studio: studio, status: progress)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Combine Projects").font(.title2.bold())
                        Spacer()
                        Text("Name").foregroundStyle(.secondary)
                        TextField("New project name", text: $plan.title)
                            .textFieldStyle(.roundedBorder).frame(width: 240)
                    }
                    Text("Each full timeline becomes a clip with its edits applied. Your original projects stay editable.")
                        .foregroundStyle(.secondary)
                }.padding(20)
                Divider()
                HStack(spacing: 0) {
                    library.frame(width: 294)
                    Divider()
                    sequence
                }
                Divider()
                settings.padding(16)
                Divider()
                HStack {
                    if plan.projects.count < 2 {
                        Text("Choose at least two projects.").foregroundStyle(.secondary)
                    } else {
                        Text("\(Int(plan.size.width)) × \(Int(plan.size.height)) px   ·   \(timecode(plan.duration))")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Cancel") { studio.combination = nil }.keyboardShortcut(.cancelAction)
                    Button("Create Project") {
                        studio.combine(plan) { error = $0 }
                    }.keyboardShortcut(.defaultAction)
                        .disabled(plan.projects.count < 2 || plan.name.isEmpty)
                }.padding(16)
            }
        }
        .frame(width: 736, height: 506)
        .background(Color(nsColor: .windowBackgroundColor))
        .interactiveDismissDisabled(studio.busy != nil)
        .alert("Cannot combine projects", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private var library: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = studio.projects.filter { $0.matches(term) }
        let included = Set(plan.projects.map(\.id))
        return VStack(spacing: 0) {
            TextField("Search projects and captions", text: $query)
                .textFieldStyle(.roundedBorder).padding(.horizontal, 12).frame(height: 44)
            List(matches) { project in
                let added = included.contains(project.id)
                Button {
                    if added { plan.projects.removeAll { $0.id == project.id } }
                    else { plan.projects.append(project) }
                } label: {
                    HStack(spacing: 10) {
                        details(project)
                        Spacer(minLength: 0)
                        Image(systemName: added ? "checkmark.circle.fill" : "plus.circle")
                            .font(.title3).foregroundStyle(added ? Color.studio : .secondary)
                    }.padding(.vertical, 4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(added ? "Remove \(project.title)" : "Add \(project.title)")
                .accessibilityAddTraits(added ? .isSelected : [])
            }.listStyle(.plain)
                .overlay { if matches.isEmpty { Text("No matching projects").foregroundStyle(.secondary) } }
        }
    }

    private var sequence: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Clip order").font(.headline)
                Spacer()
                Text("\(plan.projects.count) selected").foregroundStyle(.secondary)
            }.padding(.horizontal, 16).frame(height: 44)
            List {
                ForEach(Array(plan.projects.enumerated()), id: \.element.id) { index, project in
                    HStack(spacing: 10) {
                        Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 18)
                        details(project)
                        Spacer(minLength: 0)
                        Button { plan.move(project, by: -1) } label: { Image(systemName: "chevron.up") }
                            .disabled(index == 0).help("Move earlier")
                            .accessibilityLabel("Move \(project.title) earlier")
                        Button { plan.move(project, by: 1) } label: { Image(systemName: "chevron.down") }
                            .disabled(index == plan.projects.count - 1).help("Move later")
                            .accessibilityLabel("Move \(project.title) later")
                        Button { plan.projects.removeAll { $0.id == project.id } } label: {
                            Image(systemName: "minus.circle")
                        }.help("Remove from the sequence").accessibilityLabel("Remove \(project.title) from the sequence")
                    }
                    .buttonStyle(.borderless).padding(.vertical, 4)
                }
                .onMove { plan.projects.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.plain)
            .overlay {
                if plan.projects.isEmpty { Text("Add projects from the library.").foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private func details(_ project: Project) -> some View {
        ProjectPoster(project: project)
            .frame(width: 64, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 4))
        VStack(alignment: .leading, spacing: 3) {
            Text(project.title).lineLimit(1).truncationMode(.middle)
            Text(timecode(project.timeline.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var settings: some View {
        HStack(spacing: 18) {
            Picker("Canvas", selection: $plan.canvas) {
                ForEach(CombinedProject.Canvas.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.help("Fit every clip without cropping. The first project option uses its proportions up to 4K.")
            Picker("Frame rate", selection: $plan.fps) {
                ForEach([15, 24, 25, 30, 50, 60], id: \.self) { Text("\($0) fps").tag($0) }
            }.fixedSize()
            Picker("Margins", selection: $plan.whiteMargins) {
                Text("Black").tag(false)
                Text("White").tag(true)
            }.fixedSize().help("Fill any space beside a narrower or shorter clip.")
        }
    }
}
