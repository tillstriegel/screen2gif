import Foundation

enum LibraryOrder: String, CaseIterable {
    case newest = "Newest First"
    case oldest = "Oldest First"
    case name = "Name"
    case duration = "Longest First"
    case size = "Largest Source First"
}

/// Select an adjacent row after removal, even in a filtered list.
struct ProjectRemoval {
    let project: Project
    let next: UUID?

    init(_ project: Project, in visible: [Project]) {
        self.project = project
        guard let index = visible.firstIndex(where: { $0.id == project.id }) else {
            next = nil
            return
        }
        next = visible.dropFirst(index + 1).first?.id ?? visible.prefix(index).last?.id
    }
}

/// Retain only the row order. A slider change can update a project many
/// times per second without changing its place in the list.
final class LibrarySort {
    private struct Key: Equatable {
        let pinned: Bool
        let date: Date
        let name: String
        let duration: Double
        let bytes: Int64
    }

    private var lastOrder = LibraryOrder.newest
    private var keys: [Key] = []
    private var indices: [Int] = []

    func arrange(_ projects: [Project], by order: LibraryOrder, sizes: [UUID: Int64]) -> [Project] {
        // The library is already newest first, with pins at the top.
        guard order != .newest else { return projects }
        let current = projects.map {
            Key(pinned: $0.isPinned, date: $0.created, name: $0.title,
                duration: order == .duration ? $0.timeline.duration : 0,
                bytes: order == .size ? sizes[$0.id] ?? -1 : 0)
        }
        if order != lastOrder || keys != current {
            lastOrder = order
            keys = current
            indices = current.indices.sorted { i, j in
                let a = current[i], b = current[j]
                if a.pinned != b.pinned { return a.pinned }
                switch order {
                case .newest: return a.date > b.date
                case .oldest: return a.date < b.date
                case .name: return a.name.localizedStandardCompare(b.name) == .orderedAscending
                case .duration: return a.duration > b.duration
                case .size: return a.bytes > b.bytes
                }
            }
        }
        return indices.map { projects[$0] }
    }
}

struct LibraryStorage {
    private(set) var sizes: [UUID: Int64] = [:]
    private(set) var freeBytes: Int?

    /// File lengths are useful for comparing recordings, but copies can
    /// share disk blocks. Measure available space separately.
    static func read(_ ids: [UUID], in root: URL = Project.root) async throws -> Self {
        var result = Self()
        for id in ids {
            try Task.checkCancellation()
            let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
            let movie = folder.appendingPathComponent("Source.mov", isDirectory: false)
            guard fileType(folder) == .typeDirectory,
                  let info = fileDetails(movie), info.type == .typeRegular else { continue }
            result.sizes[id] = info.size
        }
        result.freeBytes = RecordingSpace.freeBytes(in: root)
        return result
    }

    func total(for projects: [Project]) -> Int64? {
        var total: Int64 = 0
        for project in projects {
            guard let length = sizes[project.id], length <= Int64.max - total else { return nil }
            total += length
        }
        return total
    }
}
