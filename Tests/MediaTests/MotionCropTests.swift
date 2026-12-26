import AVFoundation
import Testing
@testable import Media

struct MotionCropTests {
    private let size = CGSize(width: 320, height: 180)
    private let click = CGRect(x: 192, y: 48, width: 16, height: 16)

    private func image(_ box: CGRect? = nil, gray: CGFloat = 0, tint: CGFloat = 0) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                              bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        if let box {
            context.setFillColor(red: gray + tint, green: gray, blue: gray - tint, alpha: 1)
            context.fill(CGRect(x: box.minX, y: size.height - box.maxY, width: box.width, height: box.height))
        }
        return try #require(context.makeImage())
    }

    private func movie(_ frames: [CGImage], check: (URL, Timeline) async throws -> Void) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try FrameWriter(url: url, width: Int(size.width), height: Int(size.height), fps: 10, realTime: false)
        defer { writer.cancel() }
        for frame in frames { try await writer.appendWhenReady(frame) }
        try await writer.finish()
        try await check(url, Timeline(duration: Double(frames.count) / 10))
    }

    @Test func aOneFrameClickGetsContextAndACutRemovesIt() async throws {
        let plain = try image()
        try await movie([plain, plain, image(click), plain, plain]) { url, original in
            let suggestion = try await MotionCrop.suggest(in: url, timeline: original)
            let rect = try #require(suggestion)
            #expect(rect.contains(click.insetBy(dx: -8, dy: -8)))
            #expect(rect.width < 80 && rect.height < 80)
            #expect(rect == rect.integral)
            var cut = original
            cut.apply(.cut, to: 0.2..<0.3)
            let still = try await MotionCrop.suggest(in: url, timeline: cut)
            #expect(still == nil)

            var outside = original
            outside.crop = CGRect(x: 0, y: 0, width: 160, height: 180)
            let noChange = try await MotionCrop.suggest(in: url, timeline: outside)
            #expect(noChange == nil)
        }
    }

    @Test func includeBothEndsOfAFadeAndMarksOutsideTheMovingArea() async throws {
        let frames = try (0...20).map { try image(click, gray: CGFloat($0) / 20) }
        try await movie(frames) { url, original in
            let caption = Annotation(kind: .caption, from: CGPoint(x: 50, y: 105), to: CGPoint(x: 150, y: 140),
                                     color: .white, text: "One click")
            let arrow = Annotation(kind: .arrow, from: CGPoint(x: 60, y: 42), to: CGPoint(x: 186, y: 42), color: .red)
            var edited = original
            edited.setAnnotation(caption, during: 1.5..<1.9)
            edited.setAnnotation(arrow, during: 0..<0.1)
            let suggestion = try await MotionCrop.suggest(in: url, timeline: edited)
            let rect = try #require(suggestion)
            #expect(rect.contains(click))
            #expect(rect.contains(caption.bounds))
            #expect(rect.contains(arrow.bounds.insetBy(dx: -1, dy: -12)))
            #expect(rect.maxX < 270)
        }
    }

    @Test func respectAnOffsetCropAndAProportionLockNearTheEdge() async throws {
        let edge = CGRect(x: 224, y: 32, width: 48, height: 32)
        try await movie([image(), image(edge)]) { url, original in
            var timeline = original
            let box = CGRect(x: 80, y: 32, width: 192, height: 108)
            timeline.crop = box
            let suggestion = try await MotionCrop.suggest(in: url, timeline: timeline, ratio: 16.0 / 9)
            let rect = try #require(suggestion)
            #expect(box.contains(rect) && rect.contains(edge))
            #expect(abs(rect.width - rect.height * 16.0 / 9) <= 1)
            #expect(rect.width < box.width)
        }
    }

    @Test func aQuarterTurnMapsMotionBackToUprightCoordinates() async throws {
        try await movie([image(), image(click), image()]) { url, timeline in
            let turned = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
            defer { try? FileManager.default.removeItem(at: turned) }
            let source = try await MovieComposition(source: url)
            source.track.preferredTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: size.height, ty: 0)
            let session = try #require(AVAssetExportSession(asset: source.asset, presetName: AVAssetExportPresetPassthrough))
            try await session.export(to: turned, as: .mov)
            var edit = timeline
            let box = CGRect(x: 25, y: 120, width: 140, height: 150)
            edit.crop = box
            let suggestion = try await MotionCrop.suggest(in: turned, timeline: edit)
            let rect = try #require(suggestion)
            let upright = CGRect(x: size.height - click.maxY, y: click.minX, width: click.height, height: click.width)
            #expect(box.contains(rect) && rect.contains(upright))
            #expect(rect.width < 80 && rect.height < 80)
        }
    }

    @Test func aSubtleChangeBesideAFlashStaysInsideTheCrop() async throws {
        let detail = CGRect(x: 32, y: 110, width: 55, height: 24)
        try await movie([image(), image(click), image(detail, gray: 0.93), image()]) { url, timeline in
            let suggestion = try await MotionCrop.suggest(in: url, timeline: timeline)
            let rect = try #require(suggestion)
            #expect(rect.contains(click))
            #expect(rect.contains(detail))
        }
    }

    @Test func aChangeOfColorWithoutAChangeOfBrightness() async throws {
        let neutral = try image(click, gray: 0.5)
        let tinted = try image(click, gray: 0.5, tint: 0.25)
        try await movie([neutral, tinted, neutral]) { url, timeline in
            let suggestion = try await MotionCrop.suggest(in: url, timeline: timeline)
            let rect = try #require(suggestion)
            #expect(rect.contains(click))
            #expect(rect.width < 80 && rect.height < 80)
        }
    }

    @Test func aStillDetailDoesNotSuggestACropWhenZoomedIn() async throws {
        let still = try image(click)
        try await movie(Array(repeating: still, count: 40)) { url, timeline in
            var edit = timeline
            edit.crop = CGRect(x: 181, y: 29, width: 75, height: 83)
            let suggestion = try await MotionCrop.suggest(in: url, timeline: edit)
            #expect(suggestion == nil)
        }
    }

    @Test func aFullScreenChangeAndCancellation() async throws {
        let box = CGRect(origin: .zero, size: size)
        try await movie([image(), image(box), image()]) { url, timeline in
            let extent = try await MotionCrop.suggest(in: url, timeline: timeline)
            #expect(extent == box)
            let task = Task {
                try await MotionCrop.suggest(in: url, timeline: timeline) { _ in
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
            await #expect(throws: CancellationError.self) { try await task.value }
        }
    }
}
