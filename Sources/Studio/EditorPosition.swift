import CryptoKit
import Foundation
import Media

/// A local bookmark. It stays out of project copies and undo history.
struct EditorPosition: Codable, Equatable {
    let playhead: Double
    let selection: Range<Double>
    let selectionOnly: Bool
    let window: TimelineWindow

    func fits(duration: Double) -> Bool {
        guard duration > 0, window.duration == duration else { return false }
        let bounds = 0...duration
        return bounds.contains(playhead) &&
            !selection.isEmpty && selection.lowerBound >= 0 && selection.upperBound <= duration &&
            window.range.lowerBound >= 0 && window.range.upperBound <= duration &&
            window.length > 0 && window.length + 0.000001 >= min(TimelineWindow.minimumSpan, duration)
    }

    private struct Bookmark: Codable {
        let project: UUID
        let clips: Data
        let position: EditorPosition
    }

    // Two edits can have the same duration but different footage in the
    // selected range. Only restore the selection for the same clip sequence.
    private static func signature(_ timeline: Timeline) -> Data {
        // Hash the three numbers per clip directly. Encoding a second
        // copy of a long timeline as JSON can block a project switch.
        var values: [Double] = []
        values.reserveCapacity(timeline.clips.count * 3)
        for clip in timeline.clips {
            values.append(clip.start)
            values.append(clip.length)
            values.append(clip.rate)
        }
        return values.withUnsafeBytes { Data(SHA256.hash(data: $0)) }
    }

    private static func file(_ project: Project) -> URL {
        project.directory.appendingPathComponent("Position.json", isDirectory: false)
    }

    func save(for project: Project) throws {
        guard fits(duration: project.timeline.duration) else { return }
        let bookmark = Bookmark(project: project.id, clips: Self.signature(project.timeline), position: self)
        try JSONEncoder().encode(bookmark).write(to: Self.file(project), options: .atomic)
    }

    static func load(for project: Project) -> Self? {
        let url = file(project)
        guard fileType(url) == .typeRegular,
              let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= 4096,
              let data = try? Data(contentsOf: url),
              let bookmark = try? JSONDecoder().decode(Bookmark.self, from: data),
              bookmark.project == project.id, bookmark.position.fits(duration: project.timeline.duration),
              bookmark.clips == signature(project.timeline) else { return nil }
        return bookmark.position
    }
}
