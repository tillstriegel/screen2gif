import SwiftUI

struct RecordingRecovery: View {
    @ObservedObject var studio: Studio
    @State private var trash: RecordingDraft?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Interrupted recordings").font(.title2.bold())
            Text("Recover the saved part of a recording as a new project. The last few seconds may be missing.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 0) {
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
                }
            }.frame(height: min(250, CGFloat(studio.recordings.count) * 70))
            if let error {
                Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                if let status = studio.busy {
                    ProgressView().controlSize(.small)
                    Text(status)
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
    }
}
