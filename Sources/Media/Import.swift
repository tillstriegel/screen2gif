import Foundation
import UniformTypeIdentifiers

public enum ImportMedia {
    public static func convert(_ files: [URL], to destination: URL, imageFPS: Int) throws {
        guard let first = files.first else { throw MediaError("Select a movie or images.") }
        let isImage = { (url: URL) in
            UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
        }
        let sequence = files.count > 1 || (isImage(first) && first.pathExtension.lowercased() != "gif")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var input: [String]
        if sequence {
            guard files.allSatisfy(isImage) else {
                throw MediaError("Choose one movie at a time, or select several images for a sequence.")
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let ordered = files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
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
