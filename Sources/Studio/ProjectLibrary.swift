import Foundation
import Darwin
import Media

/// A damaged project should not prevent the rest of the library from opening.
struct ProjectLibrary {
    private(set) var projects: [Project] = []
    private(set) var unavailable: [UnavailableProject] = []

    init(root: URL = Project.root) throws {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let folders = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        for folder in folders {
            guard UUID(uuidString: folder.lastPathComponent) != nil,
                  fileType(folder) == .typeDirectory else { continue }
            let hasMovie = fileType(folder.appendingPathComponent("Source.mov", isDirectory: false)) == .typeRegular
            if hasMovie, let project = Project.read(in: folder, name: "Project.json") {
                projects.append(project)
            } else {
                let backup = hasMovie ? Project.read(in: folder, name: "Backup.json") : nil
                unavailable.append(UnavailableProject(directory: folder, hasMovie: hasMovie, backup: backup))
            }
        }
        projects.sort(by: Project.libraryOrder)
    }
}

func fileType(_ url: URL) -> FileAttributeType? {
    fileDetails(url)?.type
}

/// Read type and size in one call. Do not follow links to other projects.
func fileDetails(_ url: URL) -> (type: FileAttributeType, size: Int64)? {
    url.withUnsafeFileSystemRepresentation { path in
        var attributes = stat()
        guard let path, lstat(path, &attributes) == 0 else { return nil }
        let type: FileAttributeType = switch attributes.st_mode & S_IFMT {
        case S_IFDIR: .typeDirectory
        case S_IFREG: .typeRegular
        case S_IFLNK: .typeSymbolicLink
        default: .typeUnknown
        }
        return (type, attributes.st_size)
    }
}

struct UnavailableProject: Identifiable {
    let directory: URL
    let hasMovie: Bool
    let backup: Project?
    var id: URL { directory }
    var folderLabel: String {
        guard let date = try? directory.resourceValues(forKeys: [.creationDateKey]).creationDate else {
            return "Unavailable project"
        }
        return date.formatted(date: .abbreviated, time: .standard)
    }

    func restore() throws -> Project {
        guard var project = backup,
              fileType(directory) == .typeDirectory,
              fileType(directory.appendingPathComponent("Source.mov")) == .typeRegular,
              Project.read(in: directory, name: "Backup.json") == project,
              Project.read(in: directory, name: "Project.json") == nil else {
            throw MediaError("The project changed. Reopen the library and try again.")
        }
        let metadata = directory.appendingPathComponent("Project.json")
        if let type = fileType(metadata) {
            guard type == .typeRegular else { throw MediaError("Check the project file in Finder.") }
            let copy = directory.appendingPathComponent("Unreadable-\(UUID().uuidString).json")
            try FileManager.default.copyItem(at: metadata, to: copy)
        }
        // Never share an export from a different revision of the project.
        project.lastExport = nil
        project.exportInfo = nil
        try JSONEncoder().encode(project).write(to: metadata, options: .atomic)
        return project
    }
}

extension Project {
    fileprivate static func read(in folder: URL, name: String) -> Project? {
        let url = folder.appendingPathComponent(name, isDirectory: false)
        guard fileType(url) == .typeRegular,
              let data = try? Data(contentsOf: url),
              var project = try? JSONDecoder().decode(Project.self, from: data),
              project.id.uuidString == folder.lastPathComponent, project.validEdits else { return nil }

        if let result = project.exportInfo, !validSize(result.size) || result.bytes <= 0 {
            project.exportInfo = nil
        }
        return project
    }

    static func validSize(_ size: CGSize) -> Bool {
        (2...65535).contains(size.width) && (2...65535).contains(size.height)
    }

    // Validate before building ranges, converting to integer pixels or asking
    // AVFoundation for a time at the composition's edit time scale.
    var validEdits: Bool {
        let duration = timeline.duration
        let limit = Double(Int64.max / Int64(MovieComposition.editTimeScale))
        let bounds = CGRect(origin: .zero, size: size)
        guard Self.validSize(size), seconds > 0, seconds < limit, duration > 0, duration < limit,
              timeline.clips.allSatisfy({ clip in
                  clip.start >= 0 && clip.length > 0 && Clip.supportedRates.contains(clip.rate) &&
                      clip.start + clip.length <= seconds + 0.00002
              }) else { return false }
        if let crop = timeline.crop, !Self.validSize(crop.size) || !bounds.contains(crop) { return false }
        var identifiers = Set<UUID>()
        for mark in timeline.annotations {
            guard identifiers.insert(mark.id).inserted, mark.isValid, mark.fits(in: size),
                  !mark.ranges.isEmpty else { return false }
            var end = 0.0
            for range in mark.ranges {
                guard range.lowerBound >= end, !range.isEmpty, range.upperBound <= duration + 0.00002 else {
                    return false
                }
                end = range.upperBound
            }
        }
        return true
    }
}

extension Annotation {
    func fits(in size: CGSize) -> Bool {
        (0...size.width).contains(from.x) && (0...size.width).contains(to.x) &&
            (0...size.height).contains(from.y) && (0...size.height).contains(to.y)
    }
}
