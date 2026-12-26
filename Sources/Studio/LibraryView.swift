import SwiftUI
import Media

struct LibraryView: View {
    @ObservedObject var studio: Studio
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var renaming: UUID?
    @State private var name = ""

    var body: some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let projects = search.isEmpty ? studio.projects : studio.projects.filter { $0.matches(search) }
        let currentVisible = search.isEmpty || studio.current?.matches(search) == true
        VStack(spacing: 0) {
            HStack {
                Text("Library").font(.headline)
                Spacer()
                Text(search.isEmpty ? "\(projects.count)" : "\(projects.count) of \(studio.projects.count)")
                    .foregroundStyle(.secondary).monospacedDigit()
            }.padding(.horizontal, 16).frame(height: 48)
            HStack(spacing: 6) {
                TextField("Search", text: $query).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Find a project by name or caption")
                    .help("Search project names and captions (⌘F)")
                    .focused($searching)
                    .onChange(of: studio.focusLibrarySearch, initial: true) {
                        guard studio.focusLibrarySearch else { return }
                        searching = true
                        studio.focusLibrarySearch = false
                    }
                    .onSubmit {
                        guard let first = projects.first else { return }
                        searching = false
                        studio.select(first)
                    }
                    .onExitCommand { query = ""; searching = false }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
                }
            }.padding(.horizontal, 12)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if projects.isEmpty {
                            Text("No matching projects").foregroundStyle(.secondary).padding(.top, 16)
                            Button("Clear search") { query = "" }.buttonStyle(.borderless)
                        }
                        ForEach(projects) { item in
                            LibraryRow(item: item, selected: studio.selected == item.id, cropping: studio.cropping,
                                       drawing: studio.markup?.drawing == true, studio: studio,
                                       renaming: $renaming, name: $name)
                        }
                    }.padding(8)
                }
                .task(id: studio.selected) {
                    if studio.current?.matches(search) == false { query = "" }
                    await Task.yield()
                    if !Task.isCancelled, let id = studio.selected { reader.scrollTo(id) }
                }
            }
            Divider()
            HStack {
                Button { if let project = studio.current { reveal(project.movie) } } label: { Image(systemName: "folder") }
                    .accessibilityLabel("Show source in Finder").help("Show source in Finder")
                    .disabled(!currentVisible)
                Spacer()
                Button { if let project = studio.current { studio.duplicateProject(project) } } label: {
                    Image(systemName: "plus.square.on.square")
                }.accessibilityLabel("Duplicate project").help("Duplicate project (⇧⌘D)")
                    .disabled(!currentVisible || studio.cropping)
                Spacer()
                Button { studio.chooseProjectsToCombine() } label: { Image(systemName: "rectangle.stack.badge.plus") }
                    .accessibilityLabel("Combine projects")
                    .help("Combine projects into one timeline…")
                    .disabled(studio.cropping || studio.projects.count < 2)
                Spacer()
                Button { studio.chooseProjectsForExport() } label: { Image(systemName: "square.and.arrow.up.on.square") }
                    .accessibilityLabel("Export projects").help("Export multiple projects…").disabled(studio.cropping)
                Spacer()
                Button { studio.projectForTrash = studio.current } label: { Image(systemName: "trash") }
                    .accessibilityLabel("Move project to Trash").help("Move project to Trash")
                    .disabled(!currentVisible)
            }.buttonStyle(.plain).padding(14)
        }.frame(width: 184).background(.thinMaterial)
            .alert("Rename project", isPresented: Binding(
                get: { renaming != nil }, set: { if !$0 { renaming = nil } }
            ), presenting: renaming) { id in
                TextField("Name", text: $name)
                Button("Save") {
                    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    studio.update(id: id) { $0.title = title.replacingOccurrences(of: "/", with: "-") }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", role: .cancel) {}
            }
    }
}

private struct LibraryRow: View {
    let item: Project
    let selected: Bool
    let cropping: Bool
    let drawing: Bool
    let studio: Studio
    @Binding var renaming: UUID?
    @Binding var name: String

    var body: some View {
        Button { studio.select(item) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomTrailing) {
                    ProjectPoster(project: item)
                    Text(timecode(item.timeline.duration)).font(.caption2.monospacedDigit())
                        .padding(4).background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(.white).padding(4)
                }.frame(height: 86).clipShape(RoundedRectangle(cornerRadius: 6))
                HStack(spacing: 4) {
                    if item.isPinned {
                        Image(systemName: "pin.fill").font(.caption).accessibilityLabel("Pinned")
                    }
                    Text(item.title).lineLimit(1).truncationMode(.middle).font(.callout.weight(.medium))
                }
            }.padding(8).contentShape(Rectangle())
                .background(selected ? Color.studio.opacity(0.17) : .clear,
                            in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
            .overlay(alignment: .topLeading) {
                if let url = item.exportForSharing {
                    Label(url.pathExtension.uppercased(), systemImage: "arrow.up.right.square")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 5))
                        .onDrag { item.dragExport() }
                        .help("Drag the last export to another app").padding(12)
                }
            }
            .contextMenu {
                Button(item.isPinned ? "Unpin" : "Pin to Top") { studio.togglePin(item) }
                Button("Rename…") { name = item.title; renaming = item.id }
                Button("Duplicate Project") { studio.duplicateProject(item) }.disabled(cropping)
                Button("Save Project Copy…") { studio.saveProjectCopy(item) }
                    .disabled(cropping || drawing)
                if !selected {
                    Button("Combine with Current Project…") { studio.chooseProjectsToCombine(with: item) }
                        .disabled(cropping)
                }
                Divider()
                Button("Show source in Finder") { reveal(item.movie) }
                if let url = item.previousExport { Button("Show last export") { reveal(url) } }
                Divider()
                Button("Move to Trash…", role: .destructive) { studio.projectForTrash = item }
            }
    }
}
