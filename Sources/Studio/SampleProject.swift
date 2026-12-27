import AVFoundation
import CoreText
import Media

extension Studio {
    var canCreateSample: Bool { available && !cropping && markup?.drawing != true }

    func createSample() {
        guard canCreateSample else { return }
        playback.pause()
        let title = unusedTitle("Alpine Lake")
        busy = MediaProgress("Creating sample project")
        work = Task {
            do {
                let project = try await SampleProject.make(title: title)
                insert(project)
                complete()
            } catch { complete(error) }
        }
    }
}

/// A short, local example with ordinary clips and editable markup.
/// It needs no screen access and never reads the user's media.
enum SampleProject {
    private static let width = 960, height = 540, fps = 15
    private static let duration = 6

    static func make(title: String) async throws -> Project {
        let movie = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try Task.checkCancellation()
        let writer = try FrameWriter(url: movie, width: width, height: height, fps: fps, realTime: false)
        for index in 0..<(duration * fps) {
            try Task.checkCancellation()
            let frame = try autoreleasepool { try drawFrame(at: Double(index) / Double(fps)) }
            try await writer.appendWhenReady(frame)
        }
        try await writer.finish()

        var timeline = Timeline(duration: Double(duration), clipStarts: [2, 4])
        func instruction(_ text: String, during range: Range<Double>, around rect: CGRect) {
            timeline.setAnnotation(Annotation(kind: .caption, from: CGPoint(x: 166, y: 430),
                                              to: CGPoint(x: 488, y: 486), color: .black, text: text), during: range)
            timeline.setAnnotation(Annotation(kind: .highlight, from: rect.origin,
                                              to: CGPoint(x: rect.maxX, y: rect.maxY), color: .blue), during: range)
        }
        instruction("Choose Dusk", during: 0..<1.7, around: CGRect(x: 679, y: 218, width: 256, height: 66))
        instruction("Add a title", during: 2..<3.7, around: CGRect(x: 679, y: 378, width: 256, height: 66))
        instruction("Save the card", during: 4..<5.55, around: CGRect(x: 811, y: 8, width: 126, height: 54))

        var project = Project(id: UUID(), title: title, created: Date(), size: CGSize(width: width, height: height),
                              seconds: Double(duration), timeline: timeline)
        var frame = Backdrop()
        frame.fill = .mist
        frame.padding = .small
        project.settings.backdrop = frame
        try await project.install(movie: movie, asset: AVURLAsset(url: movie))
        return project
    }

    private static func drawFrame(at time: Double) throws -> CVPixelBuffer {
        var pixel: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &pixel) == kCVReturnSuccess,
              let pixel, CVPixelBufferLockBaseAddress(pixel, []) == kCVReturnSuccess else {
            throw MediaError("Cannot create the sample movie.")
        }
        defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
        let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height,
                                     bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: format) else {
            throw MediaError("Cannot draw the sample movie.")
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        Postcard(context: context).draw(at: time)
        return pixel
    }
}

private struct Postcard {
    let context: CGContext

    private func color(_ rgb: Int) -> CGColor {
        CGColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    private func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ rgb: Int, radius: CGFloat = 0) {
        let rect = CGRect(x: x, y: y, width: width, height: height)
        context.setFillColor(color(rgb))
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
    }

    private func text(_ string: String, x: CGFloat, y: CGFloat, size: CGFloat, ink: Int = 0x182b39) {
        guard let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil) else { return }
        let line = NSAttributedString(string: string, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(ink)
        ])
        context.saveGState()
        context.translateBy(x: x, y: y)
        context.scaleBy(x: 1, y: -1)
        context.textPosition = .zero
        CTLineDraw(CTLineCreateWithAttributedString(line), context)
        context.restoreGState()
    }

    func draw(at time: Double) {
        let dusk = time >= 1.2, title = time >= 3.2, saved = time >= 5.2
        box(0, 0, 960, 540, 0xffffff)
        box(0, 69, 960, 1, 0xdfe4e8)
        text("Postcards", x: 30, y: 44, size: 25)
        text("›", x: 162, y: 44, size: 23, ink: 0x94a2ac)
        text("Alpine Lake", x: 192, y: 43, size: 20, ink: 0x71808d)
        box(818, 15, 112, 40, saved ? 0x198167 : 0x18384a, radius: 11)
        text(saved ? "Saved" : "Save", x: saved ? 846 : 851, y: 42, size: 19, ink: 0xffffff)
        box(0, 70, 654, 470, 0xeff1f4)
        landscape(dusk: dusk)
        if title { text("ALPINE LAKE", x: 64, y: 158, size: 32, ink: 0xffffff) }
        text("Palette", x: 688, y: 126, size: 25)
        for (index, label) in ["Daylight", "Dusk", "Night"].enumerated() {
            let y = CGFloat(160 + index * 64)
            let active = index == (dusk ? 1 : 0)
            box(687, y, 240, 54, active ? 0xe6f4f3 : 0xf3f5f7, radius: 12)
            box(703, y + 11, 32, 32, [0x62bbcc, 0xf18a71, 0x49477d][index], radius: 16)
            text(label, x: 750, y: y + 34, size: 19)
            if active { text("✓", x: 891, y: y + 35, size: 22, ink: 0x087369) }
        }
        box(688, 365, 237, 1, 0xdfe4e8)
        text("Show title", x: 697, y: 418, size: 19)
        box(864, 396, 54, 30, title ? 0x138578 : 0xc3cbd3, radius: 15)
        box(title ? 891 : 867, 399, 24, 24, 0xffffff, radius: 12)
        pointer(at: time)
    }

    private func landscape(dusk: Bool) {
        func polygon(_ points: [(CGFloat, CGFloat)], _ rgb: Int) {
            context.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
            context.setFillColor(color(rgb))
            context.fillPath()
        }
        context.saveGState()
        let frame = CGRect(x: 28, y: 98, width: 598, height: 414)
        context.addPath(CGPath(roundedRect: frame, cornerWidth: 14, cornerHeight: 14, transform: nil))
        context.clip()
        box(28, 98, 598, 414, dusk ? 0xe78070 : 0x53b1c2)
        box(411, dusk ? 195 : 138, 116, 116, 0xffda82, radius: 58)
        polygon([(28, 239), (88, 207), (202, 287), (349, 180), (495, 305),
                 (585, 232), (626, 265), (626, 360), (28, 360)], dusk ? 0xac5165 : 0x377f97)
        polygon([(267, 240), (349, 180), (414, 236), (348, 211), (333, 230), (322, 222)], 0xffefda)
        polygon([(28, 303), (241, 219), (400, 335), (626, 259), (626, 360), (28, 360)],
                dusk ? 0x783c5a : 0x21536a)
        polygon([(28, 277), (167, 317), (288, 359), (427, 347), (626, 303),
                 (626, 390), (28, 390)], dusk ? 0x502e49 : 0x16394c)
        box(28, 363, 598, 150, dusk ? 0xcf6361 : 0x3c9eac)
        for i in 0..<13 {
            box(425 + CGFloat(i * 27 % 39), 370 + CGFloat(i * 11), CGFloat(74 - i * 4), 4, 0xffdb94, radius: 2)
        }
        let trees: [(CGFloat, CGFloat, CGFloat)] = [(41, 254, 145), (88, 290, 113), (119, 342, 74),
                                                    (535, 318, 113), (590, 258, 145), (623, 302, 93)]
        for (x, y, h) in trees {
            for level in 0...2 {
                let top = y + h * CGFloat(level) / 4
                let half = h * CGFloat(4 + level) / 24
                polygon([(x, top), (x + half, top + h / 2), (x - half, top + h / 2)], 0x142f3c)
            }
        }
        polygon([(28, 384), (128, 411), (275, 512), (28, 512)], 0x142f3c)
        polygon([(626, 383), (495, 442), (416, 512), (626, 512)], 0x142f3c)
        context.restoreGState()
    }

    private func pointer(at time: Double) {
        let stops = [CGPoint(x: 547, y: 287), CGPoint(x: 834, y: 254),
                     CGPoint(x: 887, y: 409), CGPoint(x: 903, y: 41), CGPoint(x: 777, y: 102)]
        let index = time >= 5.5 ? 3 : Int(time / 2)
        let local = time - Double(index * 2)
        let t = index == 3 ? (time - 5.5) * 2 : min(1, max(0, local - 0.2))
        let progress = t * t * (3 - 2 * t)
        let start = stops[index], end = stops[index + 1]
        context.translateBy(x: start.x + (end.x - start.x) * progress,
                            y: start.y + (end.y - start.y) * progress)
        if (1.2..<1.5).contains(local) {
            let radius = 12 + (local - 1.2) * 55
            context.setLineWidth(4)
            context.setStrokeColor(color(0xffbf22))
            context.strokeEllipse(in: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
        }
        context.addLines(between: [.zero, CGPoint(x: 1, y: 29), CGPoint(x: 9, y: 20), CGPoint(x: 22, y: 18)])
        context.closePath()
        context.setFillColor(color(0x172233))
        context.setStrokeColor(color(0xffffff))
        context.setLineWidth(2)
        context.drawPath(using: .fillStroke)
    }
}
