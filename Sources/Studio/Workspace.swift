import SwiftUI
import Media

struct Workspace: View {
    @ObservedObject var studio: Studio
    @ObservedObject var session: CaptureSession
    @State private var dropping = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button { studio.showLibrary.toggle() } label: { Image(systemName: "sidebar.left") }
                    .buttonStyle(.plain).help("Toggle library")
                Divider().frame(height: 18)
                ForEach(CaptureMode.allCases, id: \.self) { mode in
                    Button { session.select(mode) } label: { Label(mode.rawValue, systemImage: mode.icon) }
                        .help("Record \(mode.rawValue.lowercased())")
                }
                Spacer()
                if studio.recoveryCount > 0 {
                    Button {
                        studio.playback.pause()
                        studio.recoveryOpen = true
                    } label: {
                        Label("Recover (\(studio.recoveryCount))", systemImage: "clock.arrow.circlepath")
                    }.help("Review interrupted recordings and unavailable projects")
                }
                Toggle(isOn: $session.options.cursor) { Image(systemName: "cursorarrow") }
                    .toggleStyle(.button).help("Show pointer")
                Toggle(isOn: $session.options.clicks) { Image(systemName: "cursorarrow.click.2") }
                    .toggleStyle(.button).help("Highlight clicks")
                Divider().frame(height: 18)
                Button { studio.browse() } label: { Label("Import…", systemImage: "plus") }
                Button { studio.settingsOpen = true } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.plain).help("Settings")
            }.padding(.horizontal, 18).frame(height: 52)
            Divider()
            if let project = studio.current {
                HStack(spacing: 0) {
                    if studio.showLibrary {
                        LibraryView(studio: studio)
                        Divider()
                    }
                    Editor(studio: studio, playback: studio.playback, project: project).frame(minWidth: 500)
                    Divider()
                    if studio.markup != nil {
                        MarkupInspector(studio: studio, playback: studio.playback, project: project)
                    } else {
                        Inspector(studio: studio, project: project)
                    }
                }
            } else { Welcome(studio: studio) }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .disabled(!studio.available)
        .overlay {
            if let status = studio.busy {
                ZStack {
                    Color.black.opacity(0.22)
                    VStack(spacing: 16) {
                        ProgressView().controlSize(.regular)
                        Text(status).font(.headline)
                        if studio.work != nil {
                            Button("Cancel") { studio.cancel() }.keyboardShortcut(.cancelAction)
                        }
                    }.padding(28).frame(minWidth: 230).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
            } else if dropping {
                RoundedRectangle(cornerRadius: 16).strokeBorder(Color.studio, lineWidth: 4).padding(6)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard studio.available, urls.allSatisfy(\.isFileURL) else { return false }
            studio.importFiles(urls)
            return true
        } isTargeted: { dropping = $0 }
        .sheet(item: $studio.preview) { file in GIFPreview(studio: studio, file: file) }
        .sheet(item: $studio.captionDraft) { draft in CaptionEditor(studio: studio, draft: draft) }
        .sheet(isPresented: $studio.settingsOpen) { Preferences(studio: studio, session: session) }
        .sheet(isPresented: $studio.recoveryOpen) { LibraryRecovery(studio: studio) }
        .alert("screen2gif", isPresented: Binding(get: { studio.error != nil }, set: { if !$0 { studio.error = nil } })) {
            Button("OK") { studio.error = nil }
        } message: { Text(studio.error ?? "") }
        .alert("Move this project to Trash?", isPresented: $studio.confirmTrash) {
            Button("Move to Trash", role: .destructive) { studio.trash() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This moves the local source and edits to Trash. Exported files stay in place.") }
        .frame(minWidth: 960, minHeight: 620)
    }
}

struct Welcome: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
            VStack(spacing: 8) {
                Text("Make your first GIF").font(.system(size: 28, weight: .bold))
                Text("Record part of your screen or drop a video, GIF or image sequence here.")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Button { studio.capture.select(.area) } label: { Label("Record area", systemImage: "record.circle") }
                    .buttonStyle(.borderedProminent).tint(.studio)
                Button { studio.browse() } label: { Label("Import media…", systemImage: "folder") }
            }.controlSize(.large)
            Spacer()
            Text("⌘1  Area      ⌘2  Window      ⌘3  Display      ⌘O  Import")
                .foregroundStyle(.secondary).font(.callout).padding(.bottom, 28)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct LibraryView: View {
    @ObservedObject var studio: Studio
    @State private var query = ""
    @State private var renaming = false
    @State private var name = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Library").font(.headline)
                Spacer()
                Text("\(studio.projects.count)").foregroundStyle(.secondary).monospacedDigit()
            }.padding(.horizontal, 16).frame(height: 48)
            TextField("Search", text: $query).textFieldStyle(.roundedBorder).padding(.horizontal, 12)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(studio.projects.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }) { item in
                        Button { studio.select(item) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack(alignment: .bottomTrailing) {
                                    ProjectPoster(project: item)
                                    Text(timecode(item.timeline.duration)).font(.caption2.monospacedDigit())
                                        .padding(4).background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 4))
                                        .foregroundStyle(.white).padding(4)
                                }.frame(height: 86).clipShape(RoundedRectangle(cornerRadius: 6))
                                Text(item.title).lineLimit(1).truncationMode(.middle).font(.callout.weight(.medium))
                            }.padding(8).contentShape(Rectangle())
                                .background(studio.selected == item.id ? Color.studio.opacity(0.17) : .clear,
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
                                Button("Rename…") { studio.select(item); name = item.title; renaming = true }
                                Button("Show source in Finder") { reveal(item.movie) }
                                if let url = item.previousExport { Button("Show last export") { reveal(url) } }
                                Divider()
                                Button("Move to Trash…", role: .destructive) { studio.select(item); studio.confirmTrash = true }
                            }
                    }
                }.padding(8)
            }
            Divider()
            HStack {
                Button { if let project = studio.current { reveal(project.movie) } } label: { Image(systemName: "folder") }
                    .help("Show source in Finder")
                Spacer()
                Button { studio.confirmTrash = true } label: { Image(systemName: "trash") }.help("Move project to Trash")
            }.buttonStyle(.plain).padding(14)
        }.frame(width: 184).background(.thinMaterial)
            .alert("Rename project", isPresented: $renaming) {
                TextField("Name", text: $name)
                Button("Save") { studio.update { $0.title = name.replacingOccurrences(of: "/", with: "-") } }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", role: .cancel) {}
            }
    }
}
