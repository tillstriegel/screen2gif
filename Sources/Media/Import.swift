import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImportMedia {
    private enum Input { case movie, still, animation }

    // ImageIO can create a lazy source for a movie it cannot decode as a still.
    private static func kind(of url: URL) -> Input {
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .movie) == true { return .movie }
        if type == .gif { return .animation }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            return type?.conforms(to: .image) == true ? .still : .movie
        }
        // A timed animation can contain just one held picture. A multi-page
        // document can contain many images without any timing information.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return animationDelay(in: properties) == nil ? .still : .animation
    }

    /// Keep a still sequence in the position of its first image. Movies and
    /// animated images each have their own timing and always open separately.
    public static func groups(_ files: [URL], combineImages: Bool) async throws -> [[URL]] {
        var groups: [[URL]] = []
        var sequence: Int?
        for file in files {
            try Task.checkCancellation()
            if combineImages && !isFolder(file) && kind(of: file) == .still {
                if let sequence {
                    groups[sequence].append(file)
                    continue
                }
                sequence = groups.count
            }
            groups.append([file])
        }
        return groups
    }

    /// A file URL on the pasteboard may omit the final slash.
    public static func isFolder(_ url: URL) -> Bool {
        url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    /// Only read visible pictures directly inside the selected folder.
    /// In particular, never descend into a project package or follow aliases.
    private static func images(in folder: URL) throws -> [URL] {
        let info = try folder.resourceValues(forKeys: [.isPackageKey, .isSymbolicLinkKey])
        guard info.isPackage != true, info.isSymbolicLink != true else {
            throw MediaError("Choose the original folder of still images.")
        }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey]
        let contents = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        var images: [URL] = []
        for file in contents {
            try Task.checkCancellation()
            guard UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true ||
                    file.pathExtension.lowercased() == "apng" else { continue }
            let values = try file.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  values.isAliasFile != true else { continue }
            images.append(file)
        }
        guard !images.isEmpty else { throw MediaError("This folder contains no images. Choose a folder of still images.") }
        return images
    }

    public static func convert(_ files: [URL], to destination: URL, imageFPS: Int,
                               engine: MediaEngine = .preferred,
                               progress: (MediaProgress) -> Void = { _ in }) async throws {
        try Task.checkCancellation()
        guard let first = files.first else { throw MediaError("Select a movie, images or an image folder.") }
        guard (1...50).contains(imageFPS) else { throw MediaError("Choose an image rate from 1 to 50 fps.") }
        let folder = files.count == 1 && isFolder(first)
        let sources = folder ? try images(in: first) : files
        let input = folder || files.count > 1 ? .still : kind(of: first)
        if files.count > 1 {
            for file in files {
                try Task.checkCancellation()
                guard kind(of: file) == .still else {
                    throw MediaError("Import \(file.lastPathComponent) separately. A sequence needs still images.")
                }
            }
        }
        try Task.checkCancellation()
        let output = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(destination.pathExtension)
        defer { try? FileManager.default.removeItem(at: output) }
        if input != .movie {
            // Finder sorting creates temporary strings for every comparison.
            // Release them as we go, including on very large sequences.
            let ordered = try sources.sorted { lhs, rhs in
                try Task.checkCancellation()
                return autoreleasepool {
                    lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
                }
            }
            try await importImages(ordered, animated: input == .animation, imageFPS: imageFPS, to: output,
                                   engine: engine, progress: progress)
        } else {
            try await importMovie(first, to: output, engine: engine)
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: output, to: destination)
    }

    private static func importMovie(_ input: URL, to output: URL, engine: MediaEngine) async throws {
        let movie: MovieComposition?
        if engine == .builtIn { movie = try await MovieComposition(source: input) }
        else { movie = try? await MovieComposition(source: input) }
        try Task.checkCancellation()
        if let movie {
            if try await movie.copyVideo(to: output) { return }
            if engine == .builtIn {
                try await movie.normalizeVideo(to: output)
                return
            }
        }
        // Anchor the silent copy to its first video frame. An audio track
        // can start earlier and would otherwise leave a gap before the picture.
        try FFmpeg.run(["-i", input.path, "-map", "0:V:0", "-an", "-map_metadata", "-1", "-map_chapters", "-1",
                        "-vf", "setpts=PTS-STARTPTS,pad=ceil(iw/2)*2:ceil(ih/2)*2",
                        "-fps_mode", "passthrough", "-enc_time_base", "-1",
                        "-c:v", "libx264", "-crf", "14", "-preset", "veryfast", "-pix_fmt", "yuv420p",
                        "-g", "30", "-movflags", "+faststart", output.path])
    }
}
