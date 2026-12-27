import AVFoundation
import AppKit
import CoreTransferable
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

    static let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("screen2gif/Library", isDirectory: true)

    var directory: URL { Self.root.appendingPathComponent(id.uuidString, isDirectory: true) }
    var movie: URL { directory.appendingPathComponent("Source.mov", isDirectory: false) }
    var thumbnail: URL { directory.appendingPathComponent("Poster.jpg", isDirectory: false) }
    var metadata: URL { directory.appendingPathComponent("Project.json", isDirectory: false) }

    var fileForSharing: ExportFile? {
        guard let lastExport, let exportInfo, exportInfo.matches(lastExport) else { return nil }
        return ExportFile(url: lastExport, info: exportInfo)
    }

    var exportForSharing: URL? { fileForSharing?.url }

    func dragExport() -> NSItemProvider {
        let provider = NSItemProvider()
        if let file = fileForSharing { provider.register(file) }
        return provider
    }

    var previousExport: URL? {
        guard let lastExport, lastExport.isFileURL,
              ExportFormat(rawValue: lastExport.pathExtension.lowercased()) != nil,
              FileManager.default.fileExists(atPath: lastExport.path) else { return nil }
        return lastExport
    }

    mutating func recordExport(_ url: URL, bytes: Int, size: CGSize, selectionOnly: Bool,
                               preview: PreviewSource? = nil) {
        lastExport = url
        exportInfo = SavedExport(url: url, bytes: bytes, size: size, selectionOnly: selectionOnly, preview: preview)
    }

    static func loadAll() throws -> [Project] {
        try ProjectLibrary().projects
    }

    /// Project source files contain a single video track. Check this before
    /// accepting a movie from a project copy or rebuilding missing edits.
    static func readSource(_ movie: URL) async throws -> (asset: AVURLAsset, size: CGSize, seconds: Double) {
        let asset = AVURLAsset(url: movie, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
        let tracks = try await asset.load(.tracks)
        guard tracks.count == 1, let track = tracks.first, track.mediaType == .video,
              try await track.load(.isSelfContained), try await track.load(.preferredTransform).isIdentity else {
            throw MediaError("This file is not a screen2gif source movie.")
        }
        let size = try await track.load(.naturalSize)
        let seconds = try await track.load(.timeRange).duration.seconds
        return (asset, size, seconds)
    }

    static func create(from movie: URL, title: String, presets: ExportPresets? = nil,
                       clipStarts: [Double] = [], alreadyFramed: Bool = false) async throws -> Project {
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
                              timeline: Timeline(duration: seconds, clipStarts: clipStarts))
        if let presets {
            project.settings = await presets.initialSettings(for: size)
        } else {
            project.settings.width = min(project.settings.width, Int(size.width))
        }
        if alreadyFramed {
            // Combined clips already include their original backgrounds.
            project.settings.backdrop = nil
            project.settings.width = min(project.settings.width, Int(size.width))
        }
        try await project.install(movie: movie, asset: asset)
        return project
    }

    func install(movie source: URL, asset: AVAsset) async throws {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 360, height: 220)
        let poster = try await generator.image(at: .zero).image
        let jpeg = NSBitmapImageRep(cgImage: poster).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
        try Task.checkCancellation()
        try install(poster: jpeg) {
            try FileManager.default.moveItem(at: source, to: movie)
        }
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
