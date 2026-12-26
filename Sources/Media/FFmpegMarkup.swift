import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Give FFmpeg the same rendered pixels as the native encoder. Only app-generated
/// filenames and frame numbers enter the filter graph, never caption text.
struct FFmpegMarkup {
    private struct Layer {
        let path: String
        let ranges: [Range<Int>]
    }
    private var layers: [Layer] = []

    init(timeline: Timeline, crop: CGRect, size: CGSize, fps: Int, folder: URL) throws {
        let count = max(1, Int((timeline.duration * Double(fps)).rounded()))
        // Most drawings share the same timing. Flatten adjacent ones into a
        // single image, preserving their order when time ranges overlap.
        var groups: [(ranges: [Range<Int>], marks: [Annotation])] = []
        for mark in timeline.annotations {
            let ranges = mark.frameRanges(fps: fps, count: count)
            guard !ranges.isEmpty else { continue }
            if groups.last?.ranges == ranges {
                groups[groups.count - 1].marks.append(mark)
            } else {
                groups.append((ranges, [mark]))
            }
        }
        for (index, group) in groups.enumerated() {
            try Task.checkCancellation()
            let url = folder.appendingPathComponent("markup-\(index).png")
            try autoreleasepool {
                let image = try AnnotationRenderer.image(group.marks, crop: crop, size: size)
                guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString,
                                                                       1, nil) else {
                    throw MediaError("Cannot create the markup layer.")
                }
                CGImageDestinationAddImage(destination, image, nil)
                guard CGImageDestinationFinalize(destination) else { throw MediaError("Cannot save the markup layer.") }
            }
            layers.append(Layer(path: url.path, ranges: group.ranges))
        }
    }

    /// The clip has its own frame counter starting at zero. Convert the global
    /// ranges only after the cut and speed filters have set the output rate.
    func arguments(filters: [String], clip: Range<Int>) -> [String] {
        let source = filters.joined(separator: ",")
        var inputs: [String] = []
        var graph = "[0:v]\(source),format=rgb24[base]"
        var last = "[base]"
        var input = 0
        for layer in layers {
            let enabled = layer.ranges.filter { $0.overlaps(clip) }.map { range in
                let first = max(clip.lowerBound, range.lowerBound) - clip.lowerBound
                let end = min(clip.upperBound, range.upperBound) - clip.lowerBound
                return "between(n,\(first),\(end - 1))"
            }
            guard !enabled.isEmpty else { continue }
            inputs += ["-i", layer.path]
            input += 1
            let output = "[layer\(input)]"
            graph += ";\(last)[\(input):v]overlay=format=rgb:enable='\(enabled.joined(separator: "+"))'\(output)"
            last = output
        }
        if inputs.isEmpty { return ["-vf", source] }
        return inputs + ["-filter_complex", graph, "-map", last]
    }
}
