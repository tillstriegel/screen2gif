import Foundation

public struct MediaError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public enum FFmpeg {
    /// Only a failure of the external tool can be retried with another encoder.
    public struct Failure: LocalizedError {
        public let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    public static var executable: URL? {
        ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/opt/local/bin/ffmpeg"]
            .first(where: FileManager.default.isExecutableFile).map { URL(fileURLWithPath: $0) }
    }

    public static func run(_ arguments: [String]) throws {
        try Command(arguments).wait()
    }

    /// The caller produces frames at the encoder's pace. Always signal EOF,
    /// including when the source reader fails partway through the movie.
    static func stream(_ arguments: [String], write: (FramePipe) async throws -> Void) async throws {
        let input = try FramePipe()
        let command = try Command(arguments, input: input.pipe)
        do {
            try await write(input)
        } catch {
            input.close()
            if error is FramePipe.Closed {
                // Prefer the encoder's diagnostic if it exited early.
                try command.wait()
                throw Failure("FFmpeg closed the video stream before the last frame.")
            }
            command.stop()
            throw error
        }
        input.close()
        try command.wait()
    }

    private final class Command {
        let process = Process()
        let log: FileHandle
        private let exited = DispatchSemaphore(value: 0)

        init(_ arguments: [String], input: Pipe? = nil) throws {
            guard let executable else {
                throw Failure("FFmpeg is unavailable. Use Built into macOS in Settings or reinstall FFmpeg.")
            }
            try Task.checkCancellation()
            // An unlinked file cannot fill an error pipe or leave logs behind.
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data().write(to: url, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: url) }
            log = try FileHandle(forUpdating: url)
            process.executableURL = executable
            process.arguments = ["-nostdin", "-loglevel", "error", "-y"] + arguments
            process.standardError = log
            process.standardOutput = FileHandle.nullDevice
            process.terminationHandler = { [exited] _ in exited.signal() }
            if let input { process.standardInput = input }
            do { try process.run() }
            catch { throw Failure("FFmpeg could not start. \(error.localizedDescription)") }
        }

        func stop() {
            guard process.isRunning else { return }
            process.terminate()
            // waitUntilExit() can stall in a worker's run loop after the
            // encoder has exited. Bound the wait for cancellation as well.
            _ = exited.wait(timeout: .now() + 2)
        }

        func wait() throws {
            while process.isRunning {
                if Task.isCancelled { stop(); break }
                if exited.wait(timeout: .now() + 0.02) == .success { break }
            }
            try Task.checkCancellation()
            guard process.terminationStatus == 0 else {
                try log.seek(toOffset: 0)
                let details = String(decoding: try log.read(upToCount: 600) ?? Data(), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if details.contains("Unknown encoder 'libwebp'") {
                    throw MediaError("This FFmpeg build cannot encode WebP. Use animated PNG or install FFmpeg with libwebp.")
                }
                if details.contains("No space left on device") {
                    throw MediaError("There is not enough disk space. Free up space and try again.")
                }
                if !details.isEmpty { throw Failure(details) }
                let status = process.terminationStatus
                if process.terminationReason == .uncaughtSignal {
                    throw Failure("FFmpeg stopped unexpectedly (signal \(status)).")
                }
                throw Failure("FFmpeg could not process this media (exit code \(status)).")
            }
        }

        deinit { try? log.close() }
    }
}
