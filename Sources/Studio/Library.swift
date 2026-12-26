import AVFoundation
import AppKit
import Media

struct Project: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    let created: Date
    let size: CGSize
    let seconds: Double
    var timeline: Timeline
    var settings = ExportSettings()
    var lastExport: URL?
    var exportInfo: SavedExport?
    var pinned: Bool?

    var isPinned: Bool { pinned == true }
    var contentSize: CGSize { timeline.crop?.size ?? size }
    var originalWidth: Int { Int(settings.originalSize(for: contentSize).width) }

    static func libraryOrder(_ a: Project, _ b: Project) -> Bool {
        a.isPinned != b.isPinned ? a.isPinned : a.created > b.created
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || title.localizedStandardContains(query) || timeline.annotations.contains {
            $0.kind == .caption && $0.text.localizedStandardContains(query)
        }
    }

    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("screen2gif/Library", isDirectory: true)
    }
    var directory: URL { Self.root.appendingPathComponent(id.uuidString) }
    var movie: URL { directory.appendingPathComponent("Source.mov") }
    var thumbnail: URL { directory.appendingPathComponent("Poster.jpg") }
    var metadata: URL { directory.appendingPathComponent("Project.json") }

    var exportForSharing: URL? {
        guard let lastExport, let exportInfo, exportInfo.matches(lastExport) else { return nil }
        return lastExport
    }

    func dragExport() -> NSItemProvider {
        guard let url = exportForSharing else { return NSItemProvider() }
        return NSItemProvider(object: url as NSURL)
    }

    var previousExport: URL? {
        guard let lastExport, lastExport.isFileURL,
              ["gif", "mp4"].contains(lastExport.pathExtension.lowercased()),
              FileManager.default.fileExists(atPath: lastExport.path) else { return nil }
        return lastExport
    }

    mutating func recordExport(_ url: URL, bytes: Int, size: CGSize, selectionOnly: Bool) {
        lastExport = url
        exportInfo = SavedExport(url: url, bytes: bytes, size: size, selectionOnly: selectionOnly)
    }

    static func loadAll() throws -> [Project] {
        try ProjectLibrary().projects
    }

    static func create(from movie: URL, title: String, presets: ExportPresets? = nil,
                       clipStarts: [Double] = []) async throws -> Project {
        let asset = AVURLAsset(url: movie)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaError("This file has no video track.")
        }
        let seconds = try await track.load(.timeRange).duration.seconds
        let size = try await track.load(.naturalSize)
        guard seconds.isFinite, seconds > 0, size.width > 0, size.height > 0 else {
            throw MediaError("The video is empty.")
        }
        var project = Project(id: UUID(), title: title, created: Date(), size: size, seconds: seconds,
                              timeline: Timeline(duration: seconds))
        if let presets {
            project.settings = await presets.initialSettings(for: size)
        } else {
            project.settings.width = min(project.settings.width, Int(size.width))
        }
        if !clipStarts.isEmpty {
            // Combined clips already include their original backgrounds.
            project.settings.backdrop = nil
            project.settings.width = min(project.settings.width, Int(size.width))
            for start in clipStarts { project.timeline.split(at: start) }
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 360, height: 220)
        let poster = try await generator.image(at: .zero).image
        let jpeg = NSBitmapImageRep(cgImage: poster).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
        try Task.checkCancellation()
        try project.install(poster: jpeg) {
            try FileManager.default.moveItem(at: movie, to: project.movie)
        }
        return project
    }

    func duplicate(title: String) throws -> Project {
        let copy = Project(id: UUID(), title: title, created: Date(), size: size, seconds: seconds,
                           timeline: timeline, settings: settings)
        try copy.install(poster: try? Data(contentsOf: thumbnail)) {
            try Task.checkCancellation()
            try FileManager.default.copyItem(at: movie, to: copy.movie)
            try Task.checkCancellation()
        }
        return copy
    }

    private func install(poster: Data?, addSource: () throws -> Void) throws {
        let files = FileManager.default
        try files.createDirectory(at: Self.root, withIntermediateDirectories: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            try poster?.write(to: thumbnail)
            try save()
            // Move the original only after every other write succeeds.
            try addSource()
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }

    func save(backupEdits: Bool = true) throws {
        let data = try JSONEncoder().encode(self)
        try data.write(to: metadata, options: .atomic)
        if backupEdits {
            // A backup failure must not undo the successful save above.
            try? data.write(to: directory.appendingPathComponent("Backup.json"), options: .atomic)
        }
    }
}

func timecode(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds < Double(Int.max / 100) else { return "--:--.--" }
    let ticks = Int((max(0, seconds) * 100).rounded())
    return String(format: "%02lld:%02lld.%02lld", ticks / 6000, ticks / 100 % 60, ticks % 100)
}

extension Double {
    var mediaTime: CMTime { CMTime(seconds: self, preferredTimescale: 60_000) }

    /// Converting a fractional frame boundary can round down to the previous
    /// sample. Seek just inside the intended frame without moving the edit.
    var frameTime: CMTime {
        guard self > 0, self < Double(Int64.max / 60_000) else { return .zero }
        return CMTime(value: Int64((self * 60_000).rounded()) + 1, timescale: 60_000)
    }
}
