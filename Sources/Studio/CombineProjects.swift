import Foundation
import Media

/// A snapshot of the projects in playback order. Only the new project owns
/// the rendered movie. Changing or removing an original cannot break it.
struct CombinedProject: Identifiable {
    enum Canvas: String, CaseIterable {
        case first = "First project"
        case landscape = "Landscape"
        case portrait = "Portrait"
        case square = "Square"
    }

    let id = UUID()
    var title: String
    var projects: [Project]
    var canvas = Canvas.first
    var fps = 30
    var whiteMargins = false

    var name: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
    }

    var size: CGSize {
        switch canvas {
        case .landscape: return CGSize(width: 1920, height: 1080)
        case .portrait: return CGSize(width: 1080, height: 1920)
        case .square: return CGSize(width: 1080, height: 1080)
        case .first:
            guard let first = projects.first else { return .zero }
            let source = first.settings.originalSize(for: first.contentSize)
            // Keep the new H.264 source within 4K in either orientation.
            let scale = min(1, 3840 / max(source.width, source.height), 2160 / min(source.width, source.height))
            return CGSize(width: max(2, ceil(source.width * scale / 2) * 2),
                          height: max(2, ceil(source.height * scale / 2) * 2))
        }
    }

    var duration: Double {
        let frames = projects.reduce(0.0) { $0 + Double($1.timeline.frameCount(fps: fps)) }
        return frames / Double(fps)
    }

    mutating func move(_ project: Project, by offset: Int) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }),
              projects.indices.contains(index + offset) else { return }
        projects.swapAt(index, index + offset)
    }

    func create(presets: ExportPresets, progress: @escaping @Sendable (MediaProgress) -> Void) async throws -> Project {
        guard !name.isEmpty else { throw MediaError("Name your combined project.") }
        let parts = projects.map {
            MovieSequence.Part(source: $0.movie, title: $0.title, size: $0.size,
                               timeline: $0.timeline, backdrop: $0.settings.backdrop)
        }
        let sequence = MovieSequence(parts: parts, size: size, fps: fps, whiteMargins: whiteMargins)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: file) }
        let clips = try await sequence.write(to: file, progress: progress)
        progress(MediaProgress("Adding to the library"))
        return try await Project.create(from: file, title: name, presets: presets, clipStarts: clips, alreadyFramed: true)
    }
}

extension Studio {
    func chooseProjectsToCombine(with other: Project? = nil) {
        guard available, !cropping, let current, projects.count > 1 else { return }
        playback.pause()
        var items = [current]
        if let other, current.id != other.id { items.append(other) }
        combination = CombinedProject(title: unusedTitle("Combined project"), projects: items)
    }

    func combine(_ plan: CombinedProject, failed: @escaping (String) -> Void) {
        guard combination?.id == plan.id, busy == nil, plan.projects.count >= 2 else { return }
        busy = MediaProgress("Preparing projects")
        work = Task {
            defer { complete() }
            do {
                let project = try await withProgress { progress in
                    try await plan.create(presets: presets, progress: progress)
                }
                insert(project)
                combination = nil
            } catch {
                if !Task.isCancelled { failed(error.localizedDescription) }
            }
        }
    }
}
