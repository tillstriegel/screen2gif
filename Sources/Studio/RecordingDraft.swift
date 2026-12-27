import Darwin
import Foundation
import Media

/// A live capture stays in Application Support until its project is complete.
/// A second instance must never recover or trash a recording still in use.
final class RecordingDraft: Identifiable {
    static var root: URL {
        Project.root.deletingLastPathComponent().appendingPathComponent("Recordings", isDirectory: true)
    }

    private let directory: URL
    private let lock: Int32
    var id: URL { directory }
    var movie: URL { directory.appendingPathComponent("Recording.mov") }
    private var splitFile: URL { directory.appendingPathComponent("Splits.json") }
    private(set) var splits: [Double] = []

    private init(directory: URL) throws {
        self.directory = directory
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        lock = fd
        if fileType(splitFile) == .typeRegular, let data = try? Data(contentsOf: splitFile),
           let times = try? JSONDecoder().decode([Double].self, from: data) {
            splits = times
        }
    }

    deinit {
        // A child process can still hold a copy of the descriptor until exec.
        // Release ownership as soon as the draft leaves this app.
        flock(lock, LOCK_UN)
        close(lock)
    }

    static func start(in root: URL = root) throws -> RecordingDraft {
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return try RecordingDraft(directory: directory)
    }

    var details: (date: Date, bytes: Int)? {
        let values = try? movie.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                                          .fileSizeKey, .creationDateKey])
        guard let values, values.isRegularFile == true, values.isSymbolicLink != true,
              let bytes = values.fileSize, bytes > 0, let date = values.creationDate else { return nil }
        return (date, bytes)
    }

    static func unfinished(in root: URL = root) throws -> [RecordingDraft] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { return [] }
        let folders = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        return folders.compactMap { folder -> (RecordingDraft, Date)? in
            guard UUID(uuidString: folder.lastPathComponent) != nil,
                  let draft = try? RecordingDraft(directory: folder),
                  let details = draft.details else { return nil }
            return (draft, details.date)
        }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    func split(at seconds: Double) {
        guard seconds.isFinite, seconds > (splits.last ?? 0) else { return }
        splits.append(seconds)
        saveSplits()
    }

    func undoSplit() {
        guard splits.popLast() != nil else { return }
        saveSplits()
    }

    private func saveSplits() {
        // Keep the in-memory edit even if the recovery copy cannot be written.
        try? JSONEncoder().encode(splits).write(to: splitFile, options: .atomic)
    }

    private func removeEmptyDraft() {
        unlink(splitFile.path)
        rmdir(directory.path)
    }

    func discard() throws {
        if unlink(movie.path) != 0 && errno != ENOENT {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        removeEmptyDraft()
    }

    func moveToTrash() throws {
        guard details != nil else { throw MediaError("The recording file is missing.") }
        try FileManager.default.trashItem(at: movie, resultingItemURL: nil)
        removeEmptyDraft()
    }

    func makeProject(recovered: Bool, presets: ExportPresets) async throws -> Project {
        guard let details else { throw MediaError("The recording file is empty or missing.") }
        let date = details.date.formatted(date: .abbreviated, time: .standard).replacingOccurrences(of: ":", with: ".")
        let title = recovered ? "Recovered \(date)" : "Recording \(date)"
        let project = try await Project.create(from: movie, title: title, presets: presets, clipStarts: splits)
        removeEmptyDraft()
        return project
    }
}
