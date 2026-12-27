import AVFoundation
import Testing
@testable import Media

struct MovieImportTests {
    private struct Sample: Equatable {
        let time: Double
        let payload: Data
    }

    /// Read the compressed samples directly so a second lossy encode is visible.
    private func packets(in url: URL) async throws -> [Sample] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.load(.tracks)
        try #require(tracks.map(\.mediaType) == [.video])
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: tracks[0], outputSettings: nil)
        reader.add(output)
        try #require(reader.startReading())
        defer { reader.cancelReading() }
        var packets: [Sample] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let block = sample.dataBuffer, sample.totalSampleSize > 0 else { continue }
            let length = sample.totalSampleSize
            var data = Data(count: length)
            let result = data.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: bytes.baseAddress!)
            }
            try #require(result == noErr)
            packets.append(Sample(time: sample.presentationTimeStamp.seconds, payload: data))
        }
        try #require(reader.status == .completed)
        return packets
    }

    @Test func audioEncoderDelayDoesNotAddAnEmptyFrameToTheVideo() async throws {
        guard FFmpeg.executable != nil else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.mkv")
        try FFmpeg.run(["-f", "lavfi", "-i", "testsrc2=s=160x90:r=25:duration=1",
                        "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono",
                        "-metadata", "title=Original", "-c:v", "libx264", "-c:a", "aac", "-shortest", source.path])
        let copy = folder.appendingPathComponent("copy.mov")
        try await ImportMedia.convert([source], to: copy, imageFPS: 10, engine: .ffmpeg)
        let movie = try await MovieComposition(source: copy)
        #expect(movie.duration.seconds == 1)
        let output = AVAssetReaderTrackOutput(track: movie.track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        var timestamps: [Double] = []
        try await movie.readSamples(from: output) { next in
            while let sample = try await next() { timestamps.append(sample.presentationTimeStamp.seconds) }
        }
        #expect(timestamps == (0..<25).map { Double($0) / 25 })
        let metadata = try await AVURLAsset(url: copy).load(.commonMetadata)
        #expect(!metadata.contains { $0.commonKey == .commonKeyTitle })
        let tracks = try await AVURLAsset(url: copy).load(.tracks)
        #expect(tracks.map(\.mediaType) == [.video])
    }

    @Test func aCompatibleVariableRateMovieKeepsItsCompressedFrames() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.mp4")
        let writer = try FrameWriter(url: source, width: 160, height: 90, fps: 60, realTime: false)
        let frames: [Int64] = [0, 1, 2, 4, 17, 18, 30, 59]
        for index in frames {
            var image: CVPixelBuffer?
            let status = CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, nil, &image)
            try #require(status == kCVReturnSuccess)
            let buffer = try #require(image)
            try #require(CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess)
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(index * 4), CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            try await writer.appendWhenReady(buffer, at: index)
        }
        try await writer.finish()
        let original = try await packets(in: source)
        #expect(original.map(\.time) == frames.map { Double($0) / 60 })
        let seconds = try await MovieComposition(source: source).duration.seconds
        #expect(seconds == 1)
        let engines: [MediaEngine] = FFmpeg.executable == nil ? [.builtIn] : [.builtIn, .ffmpeg]
        for engine in engines {
            let copy = folder.appendingPathComponent("\(engine).mov")
            try await ImportMedia.convert([source], to: copy, imageFPS: 10, engine: engine)
            let imported = try await packets(in: copy)
            #expect(imported.map(\.time) == original.map(\.time))
            #expect(imported.elementsEqual(original))
            let movie = try await MovieComposition(source: copy)
            #expect(movie.duration.seconds == seconds)
        }
        let output = folder.appendingPathComponent("existing.mov")
        let previous = Data("existing edit".utf8)
        try previous.write(to: output)
        let listed = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        await #expect(throws: CocoaError.self) {
            try await ImportMedia.convert([source], to: output, imageFPS: 10, engine: .builtIn)
        }
        #expect(try Data(contentsOf: output) == previous)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == listed)
    }
}
