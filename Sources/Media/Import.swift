import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImportMedia {
    public static func convert(_ files: [URL], to destination: URL, imageFPS: Int,
                               engine: MediaEngine = .preferred) async throws {
        guard let first = files.first else { throw MediaError("Select a movie or images.") }
        // ImageIO can create a lazy source for an MP4 even when it cannot decode a still.
        func isStill(_ url: URL) -> Bool {
            if let type = UTType(filenameExtension: url.pathExtension) {
                if type.conforms(to: .movie) || type == .gif { return false }
                if type.conforms(to: .image) { return true }
            }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
            return CGImageSourceGetCount(source) > 0
        }
        let sequence = files.count > 1 || isStill(first)
        guard (1...30).contains(imageFPS) else { throw MediaError("Choose an image rate from 1 to 30 fps.") }
        if sequence && !files.allSatisfy(isStill) {
            throw MediaError("Choose videos or a sequence of still images.")
        }
        let ordered = files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        if engine == .builtIn {
            if sequence || first.pathExtension.lowercased() == "gif" {
                try await importImages(ordered, animated: !sequence, imageFPS: imageFPS, to: destination)
            } else {
                let movie = try await MovieComposition(source: first)
                let size = CGSize(width: ceil(movie.bounds.width / 2) * 2, height: ceil(movie.bounds.height / 2) * 2)
                try await movie.writeMovie(to: destination, crop: CGRect(origin: .zero, size: size), size: size, fps: 30)
            }
            return
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var input: [String]
        if sequence {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var list = ""
            for (i, url) in ordered.enumerated() {
                let name = "frame\(i).\(url.pathExtension.lowercased())"
                try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent(name), withDestinationURL: url)
                list += "file '\(name)'\nduration \(1.0 / Double(imageFPS))\n"
                if i == ordered.count - 1 { list += "file '\(name)'\n" }
            }
            let manifest = folder.appendingPathComponent("list.txt")
            try list.write(to: manifest, atomically: true, encoding: .utf8)
            input = ["-f", "concat", "-safe", "1", "-i", manifest.path,
                     "-t", String(Double(files.count) / Double(imageFPS))]
        } else {
            input = ["-i", first.path]
        }
        try FFmpeg.run(input + ["-map", "0:v:0", "-an", "-vf", "pad=ceil(iw/2)*2:ceil(ih/2)*2,fps=30",
                                "-c:v", "libx264", "-crf", "14", "-preset", "veryfast", "-pix_fmt", "yuv420p",
                                "-g", "30", "-movflags", "+faststart", destination.path])
    }
}
