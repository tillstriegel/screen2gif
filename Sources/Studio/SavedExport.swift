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

    init?(url: URL, bytes: Int, size: CGSize, selectionOnly: Bool, preview: PreviewSource? = nil) {
        guard let date = Self.modificationDate(of: url, bytes: bytes) else { return nil }
        self.bytes = bytes
        self.size = size
        self.selectionOnly = selectionOnly
        self.preview = preview
        self.modified = date
    }

    func matches(_ url: URL) -> Bool {
        modified == Self.modificationDate(of: url, bytes: bytes)
    }

    private static func modificationDate(of url: URL, bytes: Int) -> Date? {
        guard url.isFileURL, ExportFormat(rawValue: url.pathExtension.lowercased()) != nil,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              attributes[.size] as? Int == bytes, bytes > 0 else { return nil }
        return attributes[.modificationDate] as? Date
    }
}
