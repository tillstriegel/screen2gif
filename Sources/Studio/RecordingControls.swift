import SwiftUI

struct RecordingControls: View {
    static let size = CGSize(width: 276, height: 48)
    @ObservedObject var session: CaptureSession

    private var lowSpace: Bool { session.active && session.storage?.isLow == true }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: lowSpace ? "exclamationmark.triangle.fill" : "circle.fill")
                .foregroundStyle(session.phase == .paused || lowSpace ? .orange : .red)
                .frame(width: 14).accessibilityHidden(true)
            if let request = session.discardRequest {
                Text("Discard this take?").font(.callout.weight(.medium))
                Button(request.wasRecording ? "Resume" : "Keep") { session.keepTake() }
                    .buttonStyle(.bordered)
                // A destructive SwiftUI button can ignore clicks in a nonactivating panel.
                Button(request.restart ? "Restart" : "Discard") {
                    session.discardTake()
                }.buttonStyle(.bordered).foregroundStyle(Color.red.mix(with: .white, by: 0.35))
                    .accessibilityLabel(request.restart ? "Discard and restart" : "Discard recording")
            } else if session.phase == .countdown {
                Text("Starting in \(session.countdown)").fontWeight(.medium)
                Button("Cancel") { session.stop() }
            } else if session.active {
                VStack(spacing: 1) {
                    if lowSpace {
                        Text(session.phase == .paused ? "Paused · Low disk" : "Low disk space")
                            .font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                    } else if session.phase == .paused {
                        Text(session.pausedForSleep ? "Paused for sleep" : "Paused · Clip \(session.splitCount + 1)")
                            .font(.caption2.weight(.medium)).foregroundStyle(.orange)
                    } else {
                        Text("Clip \(session.splitCount + 1)").font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    Text(timecode(session.seconds)).monospacedDigit().fontWeight(.medium)
                }.lineLimit(1).minimumScaleFactor(0.85).frame(width: 90)
                    .help(session.storage?.summary ?? "Recording time")
                Button { session.splitClip() } label: { icon("scissors") }
                    .accessibilityLabel("Split clip here").help("Start a new clip in the same recording")
                Button { session.pause() } label: {
                    icon(session.phase == .paused ? "play.fill" : "pause.fill")
                }.accessibilityLabel(session.phase == .paused ? "Resume" : "Pause").help("Pause or resume")
                Button { session.stop() } label: { icon("stop.fill") }
                    .accessibilityLabel("Stop and edit").help("Stop and edit")
                Menu {
                    if let summary = session.storage?.summary {
                        Text(summary)
                        Divider()
                    }
                    Button("Save and Record Again") { session.saveAndRecordAgain() }
                    Button("Undo Last Split") { session.undoSplit() }.disabled(session.splitCount == 0)
                    Divider()
                    Button("Stop and Preview GIF") { session.stopAndPreview() }
                    Button("Stop and Copy GIF") { session.stopAndCopy() }
                    Divider()
                    Button("Discard and Restart…", role: .destructive) { session.askToDiscard(restart: true) }
                    Button("Discard Recording…", role: .destructive) { session.askToDiscard(restart: false) }
                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("Recording options")
            } else { Text(session.phase == .starting ? "Starting…" : "Saving…") }
        }.buttonStyle(.plain).padding(.horizontal, 12).frame(width: Self.size.width, height: Self.size.height)
            .background(.ultraThickMaterial, in: Capsule()).environment(\.colorScheme, .dark)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).frame(width: 25, height: 32).contentShape(Rectangle())
    }
}
