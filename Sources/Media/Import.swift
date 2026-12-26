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
        // A PNG or WebP can be a still or a timed animation. Multi-page
        // documents have several images too, so require timing metadata.
        if CGImageSourceGetCount(source) > 1 {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            if animationDelay(in: properties) != nil { return .animation }
        }
        return .still
    }

    /// Keep a still sequence in the position of its first image. Movies and
    /// animated images each have their own timing and always open separately.
    public static func groups(_ files: [URL], combineImages: Bool) async throws -> [[URL]] {
        var groups: [[URL]] = []
        var sequence: Int?
        for file in files {
            try Task.checkCancellation()
            if combineImages && !file.hasDirectoryPath && kind(of: file) == .still {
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

    public static func convert(_ files: [URL], to destination: URL, imageFPS: Int,
                               engine: MediaEngine = .preferred,
                               progress: (MediaProgress) -> Void = { _ in }) async throws {
        guard let first = files.first else { throw MediaError("Select a movie or images.") }
        let input = kind(of: first)
        guard (1...30).contains(imageFPS) else { throw MediaError("Choose an image rate from 1 to 30 fps.") }
        if files.count > 1 && (input != .still || !files.dropFirst().allSatisfy({ kind(of: $0) == .still })) {
            throw MediaError("Choose a single animation, a video or a sequence of still images.")
        }
        try Task.checkCancellation()
        let output = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(destination.pathExtension)
        defer { try? FileManager.default.removeItem(at: output) }
        if input != .movie {
            let ordered = files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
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
