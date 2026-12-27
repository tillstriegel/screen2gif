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
                    if studio.cropping {
                        CropInspector(studio: studio, project: project)
                    } else if studio.markup != nil {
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
            if let status = studio.busy, !studio.exportingProjects, studio.combination == nil {
                ZStack {
                    Color.black.opacity(0.22)
                    WorkProgress(studio: studio, status: status)
                        .padding(24)
                        .background {
                            RoundedRectangle(cornerRadius: 16).fill(Color(nsColor: .windowBackgroundColor))
                                .shadow(color: .black.opacity(0.2), radius: 16, y: 6)
                        }
                }
            } else if dropping {
                RoundedRectangle(cornerRadius: 16).strokeBorder(Color.studio, lineWidth: 4).padding(6)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) {
            if let notice = studio.exportNotice, studio.available {
                HStack {
                    Label(notice.message, systemImage: notice.icon)
                    if let folder = notice.folder {
                        Button("Show in Finder") { reveal(folder) }.buttonStyle(.link)
                    }
                }
                .font(.callout.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 8)
                .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                .padding(.top, 58).allowsHitTesting(notice.folder != nil)
            }
        }
        .task(id: studio.exportNotice) {
            guard let notice = studio.exportNotice else { return }
            try? await Task.sleep(for: .seconds(notice.folder == nil ? 2 : 6))
            if !Task.isCancelled { studio.exportNotice = nil }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard studio.available, urls.allSatisfy(\.isFileURL) else { return false }
            studio.importFiles(urls)
            return true
        } isTargeted: { dropping = $0 }
        .sheet(item: $studio.preview) { file in GIFPreview(studio: studio, file: file) }
        .sheet(item: $studio.captionDraft) { draft in CaptionEditor(studio: studio, draft: draft) }
        .sheet(item: $studio.timeTool) { tool in
            if tool == .hold { HoldFrameSheet(studio: studio) }
            else { TimeEntrySheet(studio: studio, tool: tool) }
        }
        .sheet(item: $studio.pauseReview) { review in PauseSheet(studio: studio, review: review) }
        .sheet(item: $studio.importReport) { report in ImportSummary(studio: studio, report: report) }
        .sheet(isPresented: $studio.exportingProjects) { BatchExportSheet(studio: studio) }
        .sheet(item: $studio.combination) { plan in CombineSheet(studio: studio, plan: plan) }
        .sheet(isPresented: $studio.settingsOpen) { Preferences(studio: studio, session: session) }
        .sheet(isPresented: $studio.recoveryOpen) { LibraryRecovery(studio: studio) }
        .alert("screen2gif", isPresented: Binding(get: { studio.error != nil }, set: { if !$0 { studio.error = nil } })) {
            Button("OK") { studio.error = nil }
        } message: { Text(studio.error ?? "") }
        .alert("Move project to Trash?", isPresented: Binding(
            get: { studio.pendingRemoval != nil }, set: { if !$0 { studio.pendingRemoval = nil } }
        ), presenting: studio.pendingRemoval) { request in
            Button("Move to Trash", role: .destructive) { studio.trash(request) }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text("This moves the recording and edits for “\(request.project.title)” to Trash. Exported files stay in place.")
        }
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
                Text("Record your screen, paste an image or drop media files here.")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Button { studio.capture.select(.area) } label: { Label("Record area", systemImage: "record.circle") }
                    .buttonStyle(.borderedProminent).tint(.studio)
                Button { studio.browse() } label: { Label("Import media…", systemImage: "folder") }
            }.controlSize(.large)
            Button { studio.createSample() } label: {
                Label("Try a sample project", systemImage: "play.rectangle")
            }.buttonStyle(.link)
                .help("Add an editable example to your library without recording your screen")
            Spacer()
            Text("⌘1  Area      ⌘2  Window      ⌘3  Display      ⌘O  Import      ⌘V  Paste")
                .foregroundStyle(.secondary).font(.callout).padding(.bottom, 28)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct WorkProgress: View {
    @ObservedObject var studio: Studio
    let status: MediaProgress

    var body: some View {
        VStack(spacing: 12) {
            if let fraction = status.fraction {
                HStack {
                    Text(status.title).font(.headline)
                    Spacer()
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                ProgressView(value: fraction).tint(.studio)
            } else {
                ProgressView().controlSize(.regular)
                Text(status.title).font(.headline)
            }
            if let detail = status.detail {
                Text(detail).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle)
            }
            if studio.work?.isCancelled == false {
                Button("Cancel") { studio.cancel() }.keyboardShortcut(.cancelAction)
            }
        }
        .frame(width: 290)
    }
}
