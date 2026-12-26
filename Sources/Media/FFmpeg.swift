import Foundation

public struct MediaError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public enum FFmpeg {
    public static var executable: URL? {
        ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/opt/local/bin/ffmpeg"]
            .first(where: FileManager.default.isExecutableFile).map { URL(fileURLWithPath: $0) }
    }

    /// Call on a background task. Use a file so a full error pipe cannot block the child.
    public static func run(_ arguments: [String]) throws {
        guard let executable else {
            throw MediaError("FFmpeg is unavailable. Use Built into macOS in Settings or reinstall FFmpeg.")
        }
        try Task.checkCancellation()
        let process = Process()
        let log = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: log, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: log) }
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        process.executableURL = executable
        process.arguments = ["-nostdin", "-loglevel", "error", "-y"] + arguments
        process.standardError = handle
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        while process.isRunning {
            if Task.isCancelled { process.terminate(); break }
            Thread.sleep(forTimeInterval: 0.06)
        }
        process.waitUntilExit()
        try Task.checkCancellation()
        if process.terminationStatus != 0 {
            let diagnostics = try Data(contentsOf: log)
            let details = String(decoding: diagnostics.prefix(600), as: UTF8.self)
            throw MediaError(details.isEmpty ? "FFmpeg could not process this media." : details)
        }
    }
}
