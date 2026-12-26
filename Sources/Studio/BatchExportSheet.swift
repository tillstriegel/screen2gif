import SwiftUI
import Media

struct BatchExportSheet: View {
    @ObservedObject var studio: Studio
    @State private var selected = Set<UUID>()
    @State private var query = ""
    @State private var format = BatchExport.Format.media(.gif)
    @State private var report: BatchExport?

    var body: some View {
        VStack(spacing: 0) {
            if let progress = studio.busy {
                WorkProgress(studio: studio, status: progress)
            } else if let report {
                results(report)
            } else {
                selection
            }
        }
        .frame(width: 600, height: 510)
        .background(Color(nsColor: .windowBackgroundColor))
        .interactiveDismissDisabled(studio.busy != nil)
        .onAppear { if let id = studio.selected { selected.insert(id) } }
    }

    private var selection: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = studio.projects.filter { $0.matches(term) }
        return VStack(spacing: 0) {
            HStack {
                Text("Export Projects").font(.title2.bold()).fixedSize()
                Spacer()
                Picker("Format", selection: $format) {
                    ForEach(ExportFormat.available(using: studio.mediaEngine), id: \.self) { type in
                        Text(type == .png ? "PNG" : type.title).tag(BatchExport.Format.media(type))
                            .accessibilityLabel(type.title)
                    }
                    Text("Project").tag(BatchExport.Format.project)
                }.labelsHidden().pickerStyle(.segmented).controlSize(.small).fixedSize()
            }.padding([.horizontal, .top], 20)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if format == .project {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(ProjectDocument.privacyNotice)
                } else {
                    Text("Each file uses the full edited timeline and the project’s export settings. " +
                         "If a name is taken, the app adds a number.").foregroundStyle(.secondary)
                }
            }.fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 6)
            HStack {
                TextField("Search projects and captions", text: $query).textFieldStyle(.roundedBorder)
                Button(term.isEmpty ? "Select All" : "Select Matches") { selected.formUnion(matches.map(\.id)) }
                    .disabled(matches.isEmpty)
                Button("Clear") { selected.removeAll() }.disabled(selected.isEmpty)
            }.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            List(matches) { project in
                Toggle(isOn: Binding {
                    selected.contains(project.id)
                } set: { include in
                    if include { selected.insert(project.id) } else { selected.remove(project.id) }
                }) {
                    HStack(spacing: 12) {
                        poster(project)
                        Text(project.title).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if case .media(let type) = format {
                            let seconds = project.settings.outputDuration(for: project.timeline.duration, format: type)
                            Text("\(timecode(seconds))  ·  \(project.settings.fps) fps")
                                .foregroundStyle(.secondary).monospacedDigit()
                        } else {
                            Text("Source \(timecode(project.seconds))").foregroundStyle(.secondary).monospacedDigit()
                        }
                    }.padding(.vertical, 3).contentShape(Rectangle())
                }.toggleStyle(.checkbox)
            }
            .overlay {
                if matches.isEmpty { Text("No matching projects").foregroundStyle(.secondary) }
            }
            Divider()
            HStack {
                Text("\(selected.count) of \(studio.projects.count) selected").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { studio.exportingProjects = false }.keyboardShortcut(.cancelAction)
                Button("Choose Folder…") {
                    let projects = studio.projects.filter { selected.contains($0.id) }
                    chooseFolder(for: BatchExport(projects: projects, format: format))
                }.keyboardShortcut(.defaultAction).disabled(selected.isEmpty)
            }.padding(16)
        }
    }

    private func poster(_ project: Project) -> some View {
        ProjectPoster(project: project).frame(width: 76, height: 44).clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func results(_ batch: BatchExport) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Exported \(batch.saved.count) of \(batch.projects.count) projects").font(.title2.bold())
                Spacer()
                Text(batch.format.title).foregroundStyle(.secondary)
            }.padding(20)
            Divider()
            List(batch.projects) { project in
                HStack(spacing: 12) {
                    poster(project)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(project.title).lineLimit(1).truncationMode(.middle)
                        if let url = batch.saved[project.id] {
                            Label(url.lastPathComponent, systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Color.studio).lineLimit(1).truncationMode(.middle)
                        } else {
                            Label(batch.failures[project.id] ?? "Cancelled", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                    if let url = batch.saved[project.id] {
                        Button("Show in Finder") { reveal(url) }
                    } else if batch.failures[project.id] != nil {
                        Button("Project Folder") { NSWorkspace.shared.open(project.directory) }
                    }
                }.padding(.vertical, 4)
            }
            Divider()
            HStack {
                if !batch.saved.isEmpty {
                    Button("Show All in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(Array(batch.saved.values))
                    }
                }
                Spacer()
                if !batch.remaining.isEmpty {
                    Button("Retry Unfinished…") { chooseFolder(for: batch) }
                }
                Button("Done") { studio.exportingProjects = false }.keyboardShortcut(.defaultAction)
            }.padding(16)
        }
    }

    private func chooseFolder(for batch: BatchExport) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        switch batch.format {
        case .media(let type): panel.prompt = "Export \(type.title)s"
        case .project: panel.prompt = "Save Project Copies"
        }
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        studio.exportProjects(batch, to: folder) { report = $0 }
    }
}
