import SwiftUI

struct LibraryRecovery: View {
    @ObservedObject var studio: Studio
    @State private var trash: RecordingDraft?
    @State private var restore: UnavailableProject?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Library recovery").font(.title2.bold())
            if let problem = studio.recordingProblem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if !studio.recordings.isEmpty {
                Text("Recover the saved part of an interrupted recording as a new project. The last few seconds may be missing.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !studio.unavailableProjects.isEmpty {
                Text("If a project won’t open, restore its backup or recover the original movie without edits.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(studio.recordings) { draft in
                        Divider()
                        HStack(spacing: 12) {
                            Image(systemName: "film").font(.title2).foregroundStyle(.secondary)
                            if let details = draft.details {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(details.date.formatted(date: .abbreviated, time: .standard)).font(.headline)
                                    Text(details.bytes.formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                                }
                            } else {
                                Text("File unavailable").foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Recover") {
                                error = nil
                                Task {
                                    do { try await studio.addRecording(draft, recovered: true) }
                                    catch { self.error = "Couldn’t open this recording. \(error.localizedDescription)" }
                                }
                            }
                            Menu {
                                Button("Show in Finder") { reveal(draft.movie) }
                                Button("Move to Trash…", role: .destructive) { trash = draft }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Recording actions")
                        }.padding(.vertical, 12)
                    }
                    ForEach(studio.unavailableProjects) { item in
                        Divider()
                        projectRow(item)
                    }
                }
            }.frame(height: min(250, CGFloat(studio.recoveryCount) * 70))
            if let error {
                Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                if let status = studio.busy {
                    ProgressView().controlSize(.small)
                    Text(status.title)
                }
                Spacer()
                Button("Close") { studio.recoveryOpen = false }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24).frame(width: 470)
        .background(Color(nsColor: .windowBackgroundColor))
        .disabled(studio.busy != nil)
        .interactiveDismissDisabled(studio.busy != nil)
        .alert("Move this recording to Trash?", isPresented: Binding(
            get: { trash != nil }, set: { if !$0 { trash = nil } }
        ), presenting: trash) { draft in
            Button("Move to Trash", role: .destructive) {
                do { try studio.trashRecording(draft) }
                catch { self.error = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This removes the interrupted recording from the recovery list.")
        }
        .alert(restore?.backup == nil ? "Recover the original movie?" : "Restore this backup?", isPresented: Binding(
            get: { restore != nil }, set: { if !$0 { restore = nil } }
        ), presenting: restore) { item in
            Button(item.backup == nil ? "Recover Movie" : "Restore") {
                error = nil
                Task {
                    do { try await studio.restoreProject(item) }
                    catch { self.error = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            if item.backup == nil {
                Text("The full recording will be visible, including anything you cut, cropped or covered. Check it before sharing. Copies of unreadable settings stay in the project folder.")
            } else {
                Text("Recent changes may be missing. Check the crop and any covers before sharing. Any unreadable project file stays in its folder.")
            }
        }
    }

    private func projectRow(_ item: UnavailableProject) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "folder").font(.title2).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.backup?.title ?? item.folderLabel).font(.headline).lineLimit(1)
                if let backup = item.backup {
                    Text(backup.created.formatted(date: .abbreviated, time: .standard)).foregroundStyle(.secondary)
                } else {
                    Text(item.hasMovie ? "No readable backup" : "Source movie missing").foregroundStyle(.secondary)
                }
            }
            Spacer()
            if item.hasMovie {
                Button(item.backup == nil ? "Recover Movie…" : "Restore Backup…") { restore = item }
            }
            Button { reveal(item.directory) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help("Show project folder in Finder")
                .accessibilityLabel("Show project folder in Finder")
        }.padding(.vertical, 12)
    }
}
