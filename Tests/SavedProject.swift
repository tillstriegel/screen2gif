import Foundation
import Media
import ImageIO

private struct SavedProject: Decodable {
    let size: CGSize
    let timeline: Timeline
    let settings: ExportSettings
}

func checkSavedProject(directory: URL, output: URL, engine: MediaEngine) async throws {
    let json = try Data(contentsOf: directory.appendingPathComponent("Project.json"))
    let project = try JSONDecoder().decode(SavedProject.self, from: json)
    let result = try await Export.render(source: directory.appendingPathComponent("Source.mov"),
                                   size: project.size, timeline: project.timeline,
                                   settings: project.settings, destination: output, engine: engine)
    guard let source = CGImageSourceCreateWithURL(output as CFURL, nil) else {
        throw MediaError("No GIF exported")
    }
    let count = CGImageSourceGetCount(source)
    var duration = 0.0
    for index in 0..<count {
        let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil)! as NSDictionary
        let info = props[kCGImagePropertyGIFDictionary] as! NSDictionary
        duration += info[kCGImagePropertyGIFUnclampedDelayTime] as! Double
    }
    precondition(abs(duration - project.timeline.duration - project.settings.endPause) < 1 / Double(project.settings.fps))
    print("Saved project passed: \(count) frames, \(duration) s, \(result.bytes) bytes")
}
