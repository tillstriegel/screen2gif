import SwiftUI
import Media

struct LibraryView: View {
    @ObservedObject var studio: Studio
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var renaming: UUID?
    @State private var name = ""
    @AppStorage("libraryOrder") private var order = LibraryOrder.newest
    @AppStorage("compactLibrary") private var compact = false
    @State private var sort = LibrarySort()
    @State private var storage: LibraryStorage?
    @State private var refresh = 0

    private struct Scan: Equatable {
        let ids: [UUID]
        let refresh: Int
    }

    var body: some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = sort.arrange(studio.projects, by: order, sizes: storage?.sizes ?? [:])
        let projects = search.isEmpty ? sorted : sorted.filter { $0.matches(search) }
        let ids = order == .size ? studio.projects.map(\.id) : []
        let currentVisible = search.isEmpty || studio.current?.matches(search) == true
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Library").font(.headline)
                Spacer()
                Text(search.isEmpty ? "\(projects.count)" : "\(projects.count) of \(studio.projects.count)")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    .minimumScaleFactor(0.8)
                Menu {
                    Picker("Sort by", selection: $order) {
                        ForEach(LibraryOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline)
                    Divider()
                    Toggle("Compact List", isOn: $compact)
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Library options").accessibilityValue(order.rawValue)
                    .help("Sort projects or change the list layout")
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
                    LazyVStack(spacing: compact ? 2 : 8) {
                        if projects.isEmpty {
                            Text("No matching projects").foregroundStyle(.secondary).padding(.top, 16)
                            Button("Clear search") { query = "" }.buttonStyle(.borderless)
                        }
                        ForEach(projects) { item in
                            LibraryRow(item: item, selected: studio.selected == item.id, cropping: studio.cropping,
                                       drawing: studio.markup?.drawing == true, compact: compact,
                                       sourceSize: order == .size ? sourceSize(for: item) : nil, studio: studio,
                                       renaming: $renaming, name: $name) {
                                studio.pendingRemoval = ProjectRemoval(item, in: projects)
                            }
                        }
                    }.padding(8)
                }
                .task(id: studio.selected) {
                    if studio.current?.matches(search) == false { query = "" }
                    await Task.yield()
                    if !Task.isCancelled, let id = studio.selected { reader.scrollTo(id) }
                }
                .onChange(of: order) {
                    if let first = projects.first { reader.scrollTo(first.id, anchor: .top) }
                }
            }
            Divider()
            if order == .size {
                storageSummary(projects, filtered: !search.isEmpty)
            }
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
                Button {
                    if let project = studio.current { studio.pendingRemoval = ProjectRemoval(project, in: projects) }
                } label: { Image(systemName: "trash") }
                    .accessibilityLabel("Move project to Trash").help("Move project to Trash")
                    .disabled(!currentVisible)
            }.buttonStyle(.plain).padding(14)
        }.frame(width: 184).background(.thinMaterial)
            .task(id: Scan(ids: ids, refresh: refresh)) {
                guard !ids.isEmpty else { storage = nil; return }
                let result = try? await LibraryStorage.read(ids)
                if !Task.isCancelled { storage = result }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                if order == .size { refresh += 1 }
            }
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

    private func sourceSize(for project: Project) -> String {
        guard let storage else { return "Checking size…" }
        guard let bytes = storage.sizes[project.id] else { return "Size unavailable" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func storageSummary(_ projects: [Project], filtered: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                if projects.isEmpty {
                    Text("No matching sources")
                } else if let total = storage?.total(for: projects) {
                    let size = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                    Text(filtered ? "Matches · \(size)" : "Sources · \(size)")
                } else {
                    Text(storage == nil ? "Checking sizes…" : "Total unavailable")
                }
                if let free = storage?.freeBytes {
                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(free), countStyle: .file)) free")
                        .foregroundStyle(.secondary)
                }
            }.font(.caption).monospacedDigit()
            Spacer()
            Button { refresh += 1 } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).accessibilityLabel("Refresh storage").help("Refresh storage")
        }.padding(.horizontal, 14).padding(.top, 10)
            .help("Source movie sizes and free disk space. Copies can share storage.")
    }
}

private struct LibraryRow: View {
    let item: Project
    let selected: Bool
    let cropping: Bool
    let drawing: Bool
    let compact: Bool
    let sourceSize: String?
    let studio: Studio
    @Binding var renaming: UUID?
    @Binding var name: String
    let requestRemoval: () -> Void

    private var title: some View {
        HStack(spacing: 4) {
            if item.isPinned {
                Image(systemName: "pin.fill").font(.caption).accessibilityLabel("Pinned")
            }
            Text(item.title).lineLimit(1).truncationMode(.middle).font(.callout.weight(.medium))
        }
    }

    @ViewBuilder private var contents: some View {
        if compact {
            HStack(spacing: 8) {
                ProjectPoster(project: item).frame(width: 46, height: 34).clipShape(RoundedRectangle(cornerRadius: 4))
                VStack(alignment: .leading, spacing: 3) {
                    title
                    Text(sourceSize ?? timecode(item.timeline.duration)).font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomTrailing) {
                    ProjectPoster(project: item)
                    Text(timecode(item.timeline.duration)).font(.caption2.monospacedDigit())
                        .padding(4).background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(.white).padding(4)
                }.frame(height: 86).clipShape(RoundedRectangle(cornerRadius: 6))
                title
                if let sourceSize {
                    Text(sourceSize).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }

    var body: some View {
        Button { studio.select(item) } label: {
            contents.padding(8).contentShape(Rectangle())
                .background(selected ? Color.studio.opacity(0.17) : .clear,
                            in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).help(item.title)
            .overlay(alignment: .topLeading) {
                if let url = item.exportForSharing {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.right.square")
                        if !compact { Text(url.pathExtension.uppercased()) }
                    }.font(.caption2.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, compact ? 3 : 6).padding(.vertical, 3)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 5))
                        .onDrag { item.dragExport() }
                        .accessibilityLabel("Drag last \(url.pathExtension.uppercased()) export")
                        .help("Drag the last export to another app").padding(compact ? 9 : 12)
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
                Button("Move to Trash…", role: .destructive, action: requestRemoval)
            }
    }
}
