import AVFoundation
import Foundation
import ImageIO
import Testing
@testable import Media

struct MarkupRenderTests {
    private let size = CGSize(width: 320, height: 180)
    private let crop = CGRect(x: 40, y: 10, width: 240, height: 160)
    private let output = CGSize(width: 120, height: 80)
    private let cover = Annotation(kind: .cover, from: CGPoint(x: 180.5, y: 82.4),
                                   to: CGPoint(x: 100.3, y: 30.25), color: .black)

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let sample = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
        return Array(UnsafeBufferPointer(start: data, count: 4))
    }

    @Test func captionsKeepBlankLinesBetweenInstructions() throws {
        func render(_ text: String) throws -> CFData {
            let caption = Annotation(kind: .caption, from: crop.origin, to: CGPoint(x: crop.maxX, y: crop.maxY),
                                     color: .black, text: text)
            let image = try AnnotationRenderer.image([caption], crop: crop, size: output)
            return try #require(image.dataProvider?.data)
        }
        let close = try render("Show\n⇧⌘E")
        let spaced = try render("Show\n\n⇧⌘E")
        #expect(!CFEqual(close, spaced))
        #expect(try CFEqual(spaced, render("Show\n \n⇧⌘E")))
        #expect(try CFEqual(spaced, render("Show\r\n\r\n⇧⌘E")))
    }

    @Test func overlappingHighlightsDimTheBackgroundOnlyOnceAndLeaveCoversOpaque() throws {
        var left = Annotation(kind: .highlight, from: CGPoint(x: 60, y: 40),
                              to: CGPoint(x: 170, y: 110), color: .yellow)
        var right = Annotation(kind: .highlight, from: CGPoint(x: 130, y: 80),
                               to: CGPoint(x: 220, y: 150), color: .blue)
        let outline = try AnnotationRenderer.image([left, right], crop: crop, size: output)
        #expect(try pixel(outline, 5, 5)[3] == 0)
        left.dimsBackground = true
        right.dimsBackground = true
        let single = try AnnotationRenderer.image([left], crop: crop, size: output)
        let both = try AnnotationRenderer.image([left, right], crop: crop, size: output)
        let outside = try pixel(single, 5, 5)
        #expect((120...180).contains(outside[3]))
        #expect(try pixel(both, 5, 5) == outside)
        #expect(try pixel(single, 80, 60) == outside)
        for (x, y) in [(25, 30), (55, 42), (80, 60)] {
            #expect(try pixel(both, x, y)[3] == 0)
        }
        let protected = try AnnotationRenderer.image([cover, left, right], crop: crop, size: output)
        #expect(try pixel(protected, 40, 25)[3] == 255)
        let croppedAway = try AnnotationRenderer.image([left], crop: CGRect(x: 185, y: 10, width: 120, height: 80),
                                                      size: output)
        #expect(try pixel(croppedAway, 40, 25)[3] == 0)
    }

    @Test func stepNumbersAndLayerOrderReachTheCroppedOutput() throws {
        var timeline = Timeline(duration: 1)
        timeline.setAnnotation(cover)
        var step = Annotation(kind: .step, from: CGPoint(x: 100, y: 30),
                              to: CGPoint(x: 180, y: 110), color: .blue, text: "1")
        timeline.setAnnotation(step)
        let visible = try AnnotationRenderer.image(timeline.annotations, crop: crop, size: output)
        #expect(try pixel(visible, 34, 30)[2] > 190)
        #expect(try pixel(visible, 30, 10)[2] < 30)
        #expect(try pixel(visible, 30, 49)[3] == 0)
        step.text = "77"
        timeline.setAnnotation(step)
        let changed = try AnnotationRenderer.image(timeline.annotations, crop: crop, size: output)
        let first = try #require(visible.dataProvider?.data)
        let second = try #require(changed.dataProvider?.data)
        #expect(!CFEqual(first, second))
        timeline.moveAnnotation(cover.id, to: 1)
        let behind = try AnnotationRenderer.image(timeline.annotations, crop: crop, size: output)
        #expect(try pixel(behind, 34, 30)[2] < 30)
        #expect(try pixel(behind, 50, 45)[2] > 190)
    }

    @Test func aCoverReachesTheOuterPixelsOfAFractionalCrop() throws {
        let layer = try AnnotationRenderer.image([cover], crop: crop, size: output)
        for (x, y) in [(30, 10), (70, 10), (70, 36), (30, 36)] {
            let rgba = try pixel(layer, x, y)
            #expect(rgba[3] == 255)
            #expect(rgba[1] < 30)
        }
        for (x, y) in [(29, 10), (71, 10), (70, 37), (30, 9)] {
            let rgba = try pixel(layer, x, y)
            #expect(rgba[3] == 0)
        }
    }

    @Test func smallPalettesOnlyReserveColorsForVisibleMarkup() throws {
        var settings = ExportSettings()
        settings.colors = 8
        settings.fps = 10
        var timeline = Timeline(duration: 1)
        func filter() throws -> String {
            try settings.paletteFilter(for: timeline.annotations, crop: crop, count: 10)
        }
        let empty = try filter()
        timeline.setAnnotation(cover)
        timeline.setAnnotation(Annotation(kind: .arrow, from: .zero, to: CGPoint(x: 10, y: 10), color: .yellow))
        timeline.setAnnotation(Annotation(kind: .highlight, from: cover.from, to: cover.to, color: .blue),
                               during: 0.02..<0.09)
        #expect(try filter() == empty)
        let arrow = Annotation(kind: .arrow, from: CGPoint(x: 100, y: 80), to: CGPoint(x: 100, y: 120), color: .red)
        timeline.setAnnotation(arrow)
        let one = try filter()
        #expect(one != empty)
        timeline.setAnnotation(Annotation(kind: .caption, from: cover.from, to: cover.to, color: .blue, text: "Next"))
        #expect(try filter() == one)
        settings.colors = 4
        #expect(try filter() == settings.paletteFilter(for: [], crop: crop, count: 10))
        settings.colors = 3
        #expect(throws: MediaError.self) { try filter() }
    }

    @Test func aBriefArrowKeepsItsColorInASmallGIFPalette() async throws {
        guard FFmpeg.executable != nil else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        // The gradient can fill the palette before the arrow appears.
        let context = try #require(CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for x in 0..<320 {
            let value = CGFloat(x) / 320
            context.setFillColor(red: value * 0.55, green: 0.22 + value * 0.72, blue: 0.4 + value * 0.46, alpha: 1)
            context.fill(CGRect(x: x, y: 0, width: 1, height: 180))
        }
        let image = try #require(context.makeImage())
        let writer = try FrameWriter(url: url, width: 320, height: 180, fps: 10, realTime: false)
        for _ in 0..<10 { try await writer.appendWhenReady(image) }
        try await writer.finish()
        var timeline = Timeline(duration: 1)
        let arrow = Annotation(kind: .arrow, from: CGPoint(x: 120, y: 90), to: CGPoint(x: 200, y: 90), color: .red)
        timeline.setAnnotation(arrow, during: 0.4..<0.5)
        var settings = ExportSettings()
        settings.fps = 10
        settings.colors = 8
        settings.dither = .none
        let file = try await Export.prepare(source: url, size: size, timeline: timeline,
                                            settings: settings, format: .gif, engine: .ffmpeg)
        defer { file.discard() }
        let frames = try await GIFFrames(preview: file)
        let before = try pixel(await frames.image(at: 3), 150, 90)
        let during = try pixel(await frames.image(at: 4), 150, 90)
        let after = try pixel(await frames.image(at: 5), 150, 90)
        #expect(before == after)
        #expect(before[0] < 110)
        #expect(during == [255, 71, 64, 255])
        var gif = try GIFOutput(data: Data(contentsOf: file.url))
        var opaque = Set<Data>()
        while let frame = try gif.next() {
            for index in Set(try frame.indices.decoded()) where Int(index) != frame.transparent {
                let start = frame.palette.startIndex + Int(index) * 3
                opaque.insert(frame.palette[start..<(start + 3)])
            }
        }
        #expect(opaque.count < settings.colors) // One slot is reserved for transparency.
    }

    @Test func reducingToOneThirdKeepsThinLines() async throws {
        // A one-pixel vertical line every three pixels should become gray.
        // Sampling just the center column turns the screen almost white.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try #require(CGContext(data: nil, width: 240, height: 120, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 240, height: 120))
        context.setFillColor(gray: 1, alpha: 1)
        for x in stride(from: 1, to: 240, by: 3) {
            context.fill(CGRect(x: x, y: 0, width: 1, height: 120))
        }
        let image = try #require(context.makeImage())
        let writer = try FrameWriter(url: url, width: 240, height: 120, fps: 10, realTime: false)
        for _ in 0..<4 { try await writer.appendWhenReady(image) }
        try await writer.finish()
        var settings = ExportSettings()
        settings.width = 80
        settings.fps = 10
        let engines: [MediaEngine] = FFmpeg.executable == nil ? [.builtIn] : [.builtIn, .ffmpeg]
        for engine in engines {
            for video in [false, true] {
                let file = try await Export.prepare(source: url, size: CGSize(width: 240, height: 120),
                                                    timeline: Timeline(duration: 0.4), settings: settings,
                                                    format: video ? .mp4 : .gif, engine: engine)
                let first: CGImage
                if video {
                    let movie = AVAssetImageGenerator(asset: AVURLAsset(url: file.url))
                    first = try await movie.image(at: .zero).image
                } else {
                    first = try await GIFFrames(url: file.url).image(at: 0)
                }
                let intensity = try pixel(first, 40, 20)[0]
                #expect((50...125).contains(intensity), "Engine \(engine), video \(video)")
            }
        }
    }

    @Test func frameBoundariesRoundOutForCoversOnly() throws {
        var timeline = Timeline(duration: 2)
        timeline.setAnnotation(cover, during: 0.35..<1.22)
        timeline.setAnnotation(Annotation(kind: .highlight, from: cover.from, to: cover.to, color: .red),
                               during: 0.35..<1.22)
        #expect(timeline.annotations[0].frameRanges(fps: 10, count: 20) == [3..<13])
        #expect(timeline.annotations[1].frameRanges(fps: 10, count: 20) == [4..<13])
        timeline.setAnnotation(cover, during: 0.3..<1.2)
        #expect(timeline.annotations[0].frameRanges(fps: 10, count: 20) == [3..<12])
    }

    @Test(arguments: [false, true])
    func everyExportedFrameHonorsTheCoverAcrossACut(framed: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.mov")
        let writer = try FrameWriter(url: source, width: 320, height: 180, fps: 10, realTime: false)
        let context = try #require(CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        let image = try #require(context.makeImage())
        for _ in 0..<24 { try await writer.appendWhenReady(image) }
        try await writer.finish()

        var timeline = Timeline(duration: 2.4)
        timeline.apply(.cut, to: 0.8..<1.2)
        timeline.setAnnotation(cover, during: 0.35..<1.22)
        timeline.crop = crop
        var settings = ExportSettings()
        settings.width = Int(output.width)
        settings.fps = 10
        if framed {
            var backdrop = Backdrop()
            backdrop.fill = .custom(0xE73549)
            settings.backdrop = backdrop
        }
        for (time, hidden) in [(0.34, false), (0.35, true), (1.21, true), (1.22, false)] {
            let png = try await Export.png(source: source, timeline: timeline, at: time, backdrop: settings.backdrop)
            let file = try #require(CGImageSourceCreateWithData(png as CFData, nil))
            let frame = try #require(CGImageSourceCreateImageAtIndex(file, 0, nil))
            #expect(frame.width == (framed ? 266 : 240))
            #expect(frame.height == (framed ? 186 : 160))
            let inset = framed ? 13 : 0
            let inside = try pixel(frame, 100 + inset, 40 + inset)
            let outside = try pixel(frame, 100 + inset, 120 + inset)
            #expect(hidden ? inside[1] < 60 : inside[1] > 200)
            #expect(outside[1] > 200)
            if framed {
                let corner = try pixel(frame, 2, 2)
                #expect(corner[0] > 170 && corner[1] < 100)
            }
        }
        // Even a partially covered GIF frame must keep the cover when
        // comparing it to the picture before compression.
        for index in [2, 3, 7, 8, 12, 13, 19] {
            let frame = try await Export.gifReferenceFrame(source: source, timeline: timeline,
                                                           settings: settings, at: index)
            #expect(frame.width == 120 && frame.height == (framed ? 84 : 80))
            let green = try pixel(frame, 50, 20)[1]
            #expect((3..<13).contains(index) ? green < 60 : green > 200)
            #expect(try pixel(frame, 50, 60)[1] > 200)
        }
        let engines: [MediaEngine] = FFmpeg.executable == nil ? [.builtIn] : [.builtIn, .ffmpeg]
        for engine in engines {
            for format in ExportFormat.available(using: engine) {
                var progress: [MediaProgress] = []
                let file = try await Export.prepare(source: source, size: size, timeline: timeline,
                                                    settings: settings, format: format, engine: engine) {
                    progress.append($0)
                }
                let fractions = progress.compactMap(\.fraction)
                #expect(fractions == fractions.sorted())
                #expect(fractions.last == 1)
                if engine == .ffmpeg && format == .gif {
                    #expect(fractions.contains(0.5))
                    #expect(progress.first?.title != progress.last?.title)
                }
                let animation = format == .mp4 ? nil : CGImageSourceCreateWithURL(file.url as CFURL, nil)
                let movie = format == .mp4 ? AVAssetImageGenerator(asset: AVURLAsset(url: file.url)) : nil
                movie?.requestedTimeToleranceBefore = .zero
                movie?.requestedTimeToleranceAfter = .zero
                if let animation { try #require(CGImageSourceGetCount(animation) == 20) }
                var hidden: [Int] = []
                for index in 0..<20 {
                    let frame: CGImage
                    if let movie {
                        frame = try await movie.image(at: CMTime(value: Int64(index), timescale: 10)).image
                    } else {
                        let source = try #require(animation)
                        frame = try #require(CGImageSourceCreateImageAtIndex(source, index, nil))
                    }
                    let inside = try pixel(frame, 50, 20)
                    let outside = try pixel(frame, 50, 60)
                    #expect(frame.width == 120 && frame.height == (framed ? 84 : 80))
                    if framed {
                        let corner = try pixel(frame, 2, 2)
                        #expect(corner[0] > 170 && corner[1] < 100 && corner[2] < 130)
                    }
                    if inside[1] < 60 { hidden.append(index) }
                    #expect(outside[1] > 200)
                }
                #expect(hidden == Array(3..<13), "Engine \(engine), format \(format)")
            }
        }
    }

    @Test func aRoundedCornerClipsTheFrameInsideThePadding() throws {
        var style = Backdrop()
        style.shadow = false
        style.fill = .white
        let padded = style.originalSize(for: size)
        let layer = try BackdropRenderer(style, source: size, size: padded)
        let frame = try AnnotationRenderer.image([Annotation(kind: .cover, from: .zero,
            to: CGPoint(x: size.width, y: size.height), color: .black)], crop: CGRect(origin: .zero, size: size), size: size)
        #expect(layer.layout.content == CGRect(x: 14, y: 14, width: 320, height: 180))
        let rounded = try layer.image(around: frame)
        #expect(try pixel(rounded, 14, 14)[0] > 240)
        #expect(try pixel(rounded, 14, 80)[0] < 35)
        style.rounded = false
        let square = try BackdropRenderer(style, source: size, size: padded).image(around: frame)
        #expect(try pixel(square, 14, 14)[0] < 35)
        #expect(try pixel(square, 13, 14)[0] > 240)
    }

    @Test func aSquareCanvasKeepsTheWholePictureAtFullResolution() throws {
        var style = Backdrop()
        style.canvas = .square
        style.shadow = false
        style.rounded = false
        style.fill = .white
        let canvas = style.originalSize(for: size)
        #expect(canvas == CGSize(width: 348, height: 348))
        let layer = try BackdropRenderer(style, source: size, size: canvas)
        let bounds = CGRect(origin: .zero, size: size)
        let mark = Annotation(kind: .cover, from: .zero, to: CGPoint(x: size.width, y: size.height), color: .black)
        let result = try layer.image(around: AnnotationRenderer.image([mark], crop: bounds, size: size))
        #expect(layer.layout.content == CGRect(x: 14, y: 84, width: 320, height: 180))
        for (x, y) in [(14, 84), (333, 84), (14, 263), (333, 263)] {
            #expect(try pixel(result, x, y)[0] < 30)
        }
        for (x, y) in [(13, 84), (334, 84), (14, 83), (333, 264)] {
            #expect(try pixel(result, x, y)[0] > 240)
        }
    }

    @Test func fixedCanvasSizesFitPortraitAndLandscapeClipsWithoutStretching() throws {
        var style = Backdrop()
        var settings = ExportSettings()
        for shape in CanvasAspect.allCases {
            style.canvas = shape
            settings.backdrop = style
            let data = try JSONEncoder().encode(settings)
            #expect(try JSONDecoder().decode(ExportSettings.self, from: data) == settings)
            for source in [size, CGSize(width: 391, height: 717), CGSize(width: 720, height: 720)] {
                let original = style.originalSize(for: source)
                #expect(original.width / original.height == shape.ratio)
                #expect(style.layout(for: source, in: original).content.size == source)
                for width in [2, 70, 127, 320, 960] {
                    settings.width = width
                    let target = settings.outputSize(for: source)
                    let content = style.layout(for: source, in: target).content
                    #expect(CGRect(origin: .zero, size: target).contains(content))
                    #expect(content == content.integral && content.width >= 2 && content.height >= 2)
                    #expect(abs(content.midX - target.width / 2) <= 0.5)
                    #expect(abs(content.midY - target.height / 2) <= 0.5)
                    let scale = min(target.width / original.width, target.height / original.height)
                    #expect(content.width == max(2, (source.width * scale).rounded()))
                    #expect(content.height == max(2, (source.height * scale).rounded()))
                }
            }
        }
    }

    @Test func olderSettingsOpenWithoutAFrameAndPresetsKeepTheStyle() throws {
        let old = Data(#"{"width":960,"fps":15,"colors":128,"dither":"bayer","loop":0,"endPause":0,"targetMB":0}"#.utf8)
        var settings = try JSONDecoder().decode(ExportSettings.self, from: old)
        #expect(settings == ExportSettings())
        #expect(settings.outputSize(for: size) == size)
        var backdrop = Backdrop()
        for fill in Backdrop.Fill.presets + [.custom(0x456789)] {
            backdrop.fill = fill
            for padding in Backdrop.Padding.allCases {
                backdrop.padding = padding
                settings.backdrop = backdrop
                let data = try JSONEncoder().encode(settings)
                #expect(try JSONDecoder().decode(ExportSettings.self, from: data) == settings)
                for source in [size, CGSize(width: 720, height: 1280), CGSize(width: 2, height: 2)] {
                    let original = settings.originalSize(for: source)
                    #expect(backdrop.layout(for: source, in: original).content.size == source)
                    for width in [2, 3, 70, 127, 320, 960] {
                        settings.width = width
                        let size = settings.outputSize(for: source)
                        let layout = backdrop.layout(for: source, in: size)
                        #expect(size.width == min(CGFloat(width), original.width))
                        #expect(layout.content.width >= 2 && layout.content.height >= 2)
                        #expect(layout.content == layout.content.integral)
                    }
                }
            }
        }
    }
}
