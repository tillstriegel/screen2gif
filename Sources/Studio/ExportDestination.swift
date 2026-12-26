import Foundation
import Media

/// Publish a staged file or package only if its name is still free.
func moveNewItem(_ source: URL, to url: URL) throws {
    if renamex_np(source.path, url.path, UInt32(RENAME_EXCL)) == 0 { return }
    let code = errno
    if code == EEXIST { throw CocoaError(.fileWriteFileExists) }
    if code == ENOTSUP {
        // Some external volumes do not implement exclusive rename.
        try FileManager.default.moveItem(at: source, to: url)
        return
    }
    throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
}

/// Remember what the user agreed to replace before encoding starts.
struct ExportDestination: Sendable {
    enum Contents: Sendable {
        case media(EncodedMedia)
        case frame(Data)
    }

    let url: URL
    private let original: FileDetails?

    init(_ url: URL) {
        self.url = url
        original = fileDetails(url)
    }

    /// Keep the finished output until a save succeeds or the user cancels.
    @MainActor
    func save(_ contents: Contents, retry: (URL, Error) -> URL?) async -> URL? {
        var destination = self
        while true {
            do {
                try await destination.write(contents)
                return destination.url
            } catch {
                guard let next = retry(destination.url, error) else { return nil }
                destination = ExportDestination(next)
            }
        }
    }

    func write(_ contents: Contents) async throws {
        try await Task.detached {
            let files = FileManager.default
            let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                       appropriateFor: url, create: true)
            defer { try? files.removeItem(at: folder) }
            let copy = folder.appendingPathComponent("Export")
            switch contents {
            case .media(let file): try files.copyItem(at: file.url, to: copy)
            case .frame(let data): try data.write(to: copy)
            }

            // Check after the copy, which can take time on an external drive.
            guard fileDetails(url) == original else {
                throw MediaError("The destination changed during export. Check the file before replacing it.")
            }
            if let original {
                guard original.type == .typeRegular else {
                    throw MediaError("Choose a regular file or a new file name.")
                }
                _ = try files.replaceItemAt(url, withItemAt: copy)
            } else {
                try moveNewItem(copy, to: url)
            }
        }.value
    }
}
