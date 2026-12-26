import Foundation
import Testing
@testable import Media

struct StreamingTests {
    @Test func aClosedPipeReturnsAnErrorWithoutStoppingTheApp() throws {
        let input = try FramePipe()
        defer { input.close() }
        try input.pipe.fileHandleForReading.close()
        var byte: UInt8 = 0
        #expect(throws: FramePipe.Closed.self) { try input.write(&byte, count: 1) }
    }

    @Test func cancellationInterruptsAFullPipe() async throws {
        let started = AsyncStream<Void>.makeStream()
        let task = Task.detached {
            defer { started.continuation.finish() }
            let input = try FramePipe()
            defer { input.close() }
            let frame = Data(repeating: 0, count: 1_000_000)
            try frame.withUnsafeBytes { bytes in
                started.continuation.yield()
                try input.write(bytes.baseAddress!, count: bytes.count)
            }
        }
        for await _ in started.stream {
            try await Task.sleep(for: .milliseconds(50))
            task.cancel()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func anEncoderFailureIncludesItsDiagnostic() async throws {
        guard FFmpeg.executable != nil else { return }
        do {
            try await FFmpeg.stream(["-screen2gif-invalid-option"]) { input in
                let frame = Data(repeating: 0, count: 1_000_000)
                try frame.withUnsafeBytes { try input.write($0.baseAddress!, count: $0.count) }
            }
            Issue.record("FFmpeg accepted an invalid option.")
        } catch {
            #expect(error is FFmpeg.Failure)
            #expect(error.localizedDescription.contains("screen2gif-invalid-option"))
        }
    }

    @Test func aCancelledEncoderCanBeRestarted() async throws {
        guard FFmpeg.executable != nil else { return }
        let arguments = ["-f", "rawvideo", "-pixel_format", "bgra", "-video_size", "2x2",
                         "-i", "pipe:0", "-f", "null", "-"]
        let frame = Data(repeating: 255, count: 16)
        let started = AsyncStream<Void>.makeStream()
        let task = Task.detached {
            defer { started.continuation.finish() }
            try await FFmpeg.stream(arguments) { input in
                try frame.withUnsafeBytes { try input.write($0.baseAddress!, count: $0.count) }
                started.continuation.yield()
                try await Task.sleep(for: .seconds(5))
            }
        }
        for await _ in started.stream { task.cancel() }
        await #expect(throws: CancellationError.self) { try await task.value }
        try await FFmpeg.stream(arguments) { input in
            try frame.withUnsafeBytes { try input.write($0.baseAddress!, count: $0.count) }
        }
    }

    @Test func finalFrameIncludesOnlyTheRemainingTimeAndPause() {
        var settings = ExportSettings()
        settings.endPause = 0.25
        for fps in 1...50 {
            settings.fps = fps
            for count in 1...100 {
                for scale in [100, 1000] {
                    let total = (0..<count).reduce(0) { $0 + settings.delay(at: $1, count: count, scale: scale) }
                    let expected = Int((Double(count * scale) / Double(fps)).rounded()) + scale / 4
                    #expect(total == expected)
                }
            }
        }
    }
}
