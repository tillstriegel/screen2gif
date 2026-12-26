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
            #expect(error.localizedDescription.contains("screen2gif-invalid-option"))
        }
    }

    @Test func finalFrameIncludesOnlyTheRemainingTimeAndPause() {
        var settings = ExportSettings()
        settings.endPause = 0.25
        for fps in 1...50 {
            settings.fps = fps
            for count in 1...100 {
                let total = (0..<count).reduce(0) { $0 + settings.gifDelay(at: $1, count: count) }
                let expected = Int((Double(count * 100) / Double(fps)).rounded()) + 25
                #expect(total == expected)
            }
        }
    }
}
