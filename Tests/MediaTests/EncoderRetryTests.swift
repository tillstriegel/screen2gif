import Foundation
import Testing
@testable import Media
@testable import Studio

@MainActor
struct EncoderRetryTests {
    @Test(arguments: [ExportFormat.gif, .mp4])
    func oneExportCanUseTheBuiltInEncoder(_ format: ExportFormat) async throws {
        var attempts: [MediaEngine] = []
        let result = try await MediaEngine.ffmpeg.encode(format, retry: { reason in
            #expect(reason == "Encoder failed")
            return true
        }) { engine in
            attempts.append(engine)
            if engine == .ffmpeg { throw FFmpeg.Failure("Encoder failed") }
            return "Finished"
        }
        #expect(attempts == [.ffmpeg, .builtIn])
        #expect(result == "Finished")
    }

    @Test func decliningIsACancellationAndDoesNotRunAnotherEncoder() async {
        var attempts = 0
        await #expect(throws: CancellationError.self) {
            try await MediaEngine.ffmpeg.encode(.gif, retry: { _ in false }) { _ in
                attempts += 1
                throw FFmpeg.Failure("Encoder failed")
            }
        }
        #expect(attempts == 1)
    }

    @Test func unsupportedFormatsAndOtherFailuresDoNotPrompt() async {
        func unexpected(_ message: String) -> Bool {
            Issue.record("Unexpected retry for \(message)")
            return false
        }
        for format in [ExportFormat.png, .webp] {
            await #expect(throws: FFmpeg.Failure.self) {
                try await MediaEngine.ffmpeg.encode(format, retry: unexpected) { _ in
                    throw FFmpeg.Failure("Encoder failed")
                }
            }
        }
        await #expect(throws: MediaError.self) {
            try await MediaEngine.ffmpeg.encode(.mp4, retry: unexpected) { _ in
                throw MediaError("The source is missing.")
            }
        }
        await #expect(throws: CancellationError.self) {
            try await MediaEngine.ffmpeg.encode(.gif, retry: unexpected) { _ in
                throw CancellationError()
            }
        }
    }

    @Test func aFailedRetryReportsTheSecondError() async {
        var prompts = 0
        do {
            try await MediaEngine.ffmpeg.encode(.mp4, retry: { _ in
                prompts += 1
                return true
            }) { engine in
                if engine == .ffmpeg { throw FFmpeg.Failure("FFmpeg failed") }
                throw MediaError("Built-in encoder failed")
            }
        } catch {
            #expect(error.localizedDescription == "Built-in encoder failed")
        }
        #expect(prompts == 1)
    }

    @Test func cancellingAsTheExternalEncoderExitsDoesNotOpenTheDialog() async {
        let task = Task {
            try await MediaEngine.ffmpeg.encode(.gif, retry: { _ in
                Issue.record("Offered a retry after cancellation")
                return false
            }) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                throw FFmpeg.Failure("Encoder stopped")
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
