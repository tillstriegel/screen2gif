import CryptoKit
import Darwin
import Foundation
import Media
import UniformTypeIdentifiers

/// A portable project contains edits and the original movie. Library IDs,
/// saved export locations, pins and recovery files stay on this Mac.
struct ProjectDocument: Codable {
    static let type = UTType(exportedAs: "com.tillstriegel.screen2gif.project", conformingTo: .package)
    static let fileExtension = "screen2gif"
    static let privacyNotice = "Each copy includes the full recording, even the parts you cut, cropped or covered. " +
        "Export a GIF or MP4 to share only what’s visible."
    private static let metadata = "Project.json"
    private static let source = "Source.mov"
    private static let metadataLimit = 32 * 1024 * 1024

    let version: Int
    let title: String
    let seconds: Double
    let size: CGSize
    let timeline: Timeline
    let settings: ExportSettings
    let movieSHA256: Data

    static func recognizes(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == fileExtension
    }

    private static func validSettings(in project: Project) -> Bool {
        let options = project.settings
        return !project.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            options.width >= 2 && options.width <= project.originalWidth &&
            (1...50).contains(options.fps) && (4...256).contains(options.colors) &&
            (-1...65535).contains(options.loop) && (0...654).contains(options.endPause) &&
            options.targetMB >= 0 && options.targetMB * 1_000_000 < Double(Int.max)
    }

    /// A valid package may still contain someone else's newer edit.
    /// Capture all three identities before starting a potentially long copy.
    struct Destination: Equatable {
        let url: URL
        private let folder: FileDetails?
        private let edits: FileDetails?
        private let movie: FileDetails?

        init(_ url: URL) {
            self.url = url
            folder = fileDetails(url)
            let directory = folder?.type == .typeDirectory
            edits = directory ? fileDetails(url.appendingPathComponent(metadata)) : nil
            movie = directory ? fileDetails(url.appendingPathComponent(source)) : nil
        }

        func save(_ project: Project, progress: (MediaProgress) -> Void) async throws {
            try Task.checkCancellation()
            guard recognizes(url) else { throw MediaError("Choose a .screen2gif file name.") }
            let files = FileManager.default
            let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                        appropriateFor: url, create: true)
            defer { try? files.removeItem(at: staging) }
            let package = staging.appendingPathComponent("Copy.screen2gif", isDirectory: true)
            try writeNew(project, to: package, progress: progress)
            try Task.checkCancellation()
            guard folder != nil else {
                try moveNewItem(package, to: url)
                return
            }
            // Never replace an unrelated directory or discard extra files.
            guard folder?.type == .typeDirectory, fileType(url) == .typeDirectory,
                  Set(try files.contentsOfDirectory(atPath: url.path)).subtracting([".DS_Store"]) == [metadata, source],
                  (try? read(url)) != nil else {
                throw MediaError("Choose another name. This location contains other files.")
            }
            guard self == Destination(url) else {
                throw MediaError("This project changed while saving. Check the latest copy or choose another name.")
            }
            try Task.checkCancellation()
            _ = try files.replaceItemAt(url, withItemAt: package)
        }
    }

    static func writeNew(_ project: Project, to package: URL, progress: (MediaProgress) -> Void) throws {
        try Task.checkCancellation()
        guard project.validEdits, validSettings(in: project) else {
            throw MediaError("Check the edits and export settings before you save a copy.")
        }
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        let checksum = try copyMovie(from: project.movie, to: package.appendingPathComponent(source),
                                     title: "Saving project copy", progress: progress)
        let document = Self(version: 1, title: project.title, seconds: project.seconds, size: project.size,
                            timeline: project.timeline, settings: project.settings, movieSHA256: checksum)
        let data = try JSONEncoder().encode(document)
        guard data.count <= metadataLimit else { throw MediaError("There are too many edits to save a copy.") }
        try data.write(to: package.appendingPathComponent(metadata))
    }

    static func open(_ package: URL, copyingTo movie: URL, progress: (MediaProgress) -> Void) async throws -> Project {
        try Task.checkCancellation()
        let (project, expectedChecksum) = try read(package)
        let checksum = try copyMovie(from: package.appendingPathComponent(source), to: movie,
                                     title: "Importing project", progress: progress)
        guard checksum == expectedChecksum else {
            throw MediaError("The recording is incomplete or has changed. Import the original project copy.")
        }
        try Task.checkCancellation()
        let (asset, size, seconds) = try await Project.readSource(movie)
        guard size == project.size, seconds == project.seconds else {
            throw MediaError("The recording does not match the saved project.")
        }
        try await project.install(movie: movie, asset: asset)
        return project
    }

    static func read(_ package: URL) throws -> (project: Project, checksum: Data) {
        let json = package.appendingPathComponent(metadata)
        guard recognizes(package), fileType(package) == .typeDirectory,
              fileType(json) == .typeRegular, fileType(package.appendingPathComponent(source)) == .typeRegular,
              let bytes = try json.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= metadataLimit,
              let document = try? JSONDecoder().decode(Self.self, from: Data(contentsOf: json)) else {
            throw MediaError("This project copy is incomplete or damaged.")
        }
        guard document.version == 1 else { throw MediaError("This version of screen2gif cannot read this project.") }
        let project = Project(id: UUID(), title: document.title, created: Date(), size: document.size,
                              seconds: document.seconds, timeline: document.timeline, settings: document.settings)
        guard document.movieSHA256.count == SHA256.byteCount, project.validEdits, validSettings(in: project) else {
            throw MediaError("The saved edits or export settings are invalid.")
        }
        return (project, document.movieSHA256)
    }

    /// Copy the bytes only. Do not copy Finder metadata or follow a movie link.
    private static func copyMovie(from source: URL, to destination: URL, title: String,
                                  progress: (MediaProgress) -> Void) throws -> Data {
        guard fileType(source) == .typeRegular,
              let bytes = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0 else {
            throw MediaError("The source recording is missing or empty.")
        }
        let descriptor = Darwin.open(source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let input = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? input.close() }
        try Data().write(to: destination, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var checksum = SHA256()
        var copied = 0
        while copied < bytes {
            try Task.checkCancellation()
            // Release each FileHandle buffer before reading the next one.
            try autoreleasepool {
                let length = min(1024 * 1024, bytes - copied)
                guard let block = try input.read(upToCount: length), !block.isEmpty else {
                    throw MediaError("The recording ended before the copy was complete.")
                }
                try output.write(contentsOf: block)
                checksum.update(data: block)
                copied += block.count
            }
            progress(MediaProgress(title, fraction: Double(copied) / Double(bytes)))
        }
        try Task.checkCancellation()
        guard try input.seekToEnd() == UInt64(bytes) else {
            throw MediaError("The recording changed while it was being copied.")
        }
        try output.synchronize()
        return Data(checksum.finalize())
    }
}
