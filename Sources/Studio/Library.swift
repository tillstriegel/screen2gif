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
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let dirs = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        return dirs.compactMap { dir -> Project? in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("Project.json")),
                  let project = try? JSONDecoder().decode(Project.self, from: data),
                  project.id.uuidString == dir.lastPathComponent, manager.fileExists(atPath: project.movie.path)
            else { return nil }
            return project
        }.sorted { $0.created > $1.created }
    }

    static func create(from movie: URL, title: String) async throws -> Project {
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
        project.settings.width = min(960, Int(size.width))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 360, height: 220)
        let poster = try await generator.image(at: .zero).image
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        try files.createDirectory(at: project.directory, withIntermediateDirectories: false)
        do {
            try NSBitmapImageRep(cgImage: poster).representation(using: .jpeg, properties: [.compressionFactor: 0.85])?
                .write(to: project.thumbnail)
            try project.save()
            // Move the original only after every other write succeeds.
            try files.moveItem(at: movie, to: project.movie)
        } catch {
            try? files.removeItem(at: project.directory)
            throw error
        }
        return project
    }

    func save() throws {
        try JSONEncoder().encode(self).write(to: metadata, options: .atomic)
    }
}

func timecode(_ seconds: Double) -> String {
    let ticks = Int((max(0, seconds) * 100).rounded())
    return String(format: "%02d:%02d.%02d", ticks / 6000, ticks / 100 % 60, ticks % 100)
}

extension Double {
    var mediaTime: CMTime { CMTime(seconds: self, preferredTimescale: 60_000) }
}
