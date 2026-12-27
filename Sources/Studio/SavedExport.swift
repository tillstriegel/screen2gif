import CoreTransferable
import Foundation
import Media

/// A saved export can be moved or replaced by another project. Only offer quick
/// sharing while the file still matches the last successful render of this edit.
struct SavedExport: Codable, Equatable {
    let bytes: Int
    let size: CGSize
    let selectionOnly: Bool
    let preview: PreviewSource?
    private let modified: Date
    private let inode: UInt64?
    private let changed: Date?

    init?(url: URL, bytes: Int, size: CGSize, selectionOnly: Bool, preview: PreviewSource? = nil) {
        guard let file = Self.details(of: url, bytes: bytes) else { return nil }
        self.bytes = bytes
        self.size = size
        self.selectionOnly = selectionOnly
        self.preview = preview
        modified = file.modified
        inode = file.inode
        changed = file.changed
    }

    func matches(_ url: URL) -> Bool {
        guard let file = Self.details(of: url, bytes: bytes), modified == file.modified else { return false }
        // Older projects stored only the file size and modification date.
        return (inode == nil || inode == file.inode) && (changed == nil || changed == file.changed)
    }

    private static func details(of url: URL, bytes: Int) -> FileDetails? {
        guard url.isFileURL, ExportFormat(rawValue: url.pathExtension.lowercased()) != nil,
              let file = fileDetails(url), file.type == .typeRegular, file.size == bytes, bytes > 0 else { return nil }
        return file
    }
}

/// A drag or Share menu can outlive the file that was on screen.
struct ExportFile: Transferable {
    let url: URL
    let info: SavedExport

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { (file: Self) -> URL in
            guard file.info.matches(file.url) else {
                throw MediaError("The exported file changed. Export again to share it.")
            }
            return file.url
        })
    }
}
