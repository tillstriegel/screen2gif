import AVFoundation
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
            let source = fileDetails(folder.appendingPathComponent("Source.mov", isDirectory: false))
            let hasMovie = source?.type == .typeRegular
            if hasMovie, let project = Project.read(in: folder, name: "Project.json") {
                projects.append(project)
            } else {
                let backup = hasMovie ? Project.read(in: folder, name: "Backup.json") : nil
                unavailable.append(UnavailableProject(directory: folder, source: source, backup: backup))
            }
        }
        projects.sort(by: Project.libraryOrder)
    }
}

func fileType(_ url: URL) -> FileAttributeType? {
    fileDetails(url)?.type
}

struct FileDetails: Equatable {
    let type: FileAttributeType
    let size: Int64
    let device: dev_t
    let inode: ino_t
    let modified: Date
    let changed: Date
}

/// Read the file identity and size in one call. Do not follow links.
func fileDetails(_ url: URL) -> FileDetails? {
    url.withUnsafeFileSystemRepresentation { path in
        var attributes = stat()
        guard let path, lstat(path, &attributes) == 0 else { return nil }
        let type: FileAttributeType = switch attributes.st_mode & S_IFMT {
        case S_IFDIR: .typeDirectory
        case S_IFREG: .typeRegular
        case S_IFLNK: .typeSymbolicLink
        default: .typeUnknown
        }
        func date(_ time: timespec) -> Date {
            // Match FileManager's saved dates. Adding nanoseconds before
            // converting to the reference date loses precision.
            let seconds = Double(time.tv_sec) - Date.timeIntervalBetween1970AndReferenceDate
            return Date(timeIntervalSinceReferenceDate: seconds + Double(time.tv_nsec) / 1e9)
        }
        // Sync tools can preserve the modification date after a same-size edit.
        return FileDetails(type: type, size: attributes.st_size, device: attributes.st_dev,
                           inode: attributes.st_ino, modified: date(attributes.st_mtimespec),
                           changed: date(attributes.st_ctimespec))
    }
}

struct UnavailableProject: Identifiable {
    let directory: URL
    let source: FileDetails?
    let backup: Project?
    var hasMovie: Bool { source?.type == .typeRegular }
    var id: URL { directory }
    var folderLabel: String {
        guard let date = try? directory.resourceValues(forKeys: [.creationDateKey]).creationDate else {
            return "Unavailable project"
        }
        return date.formatted(date: .abbreviated, time: .standard)
    }

    private var movie: URL { directory.appendingPathComponent("Source.mov") }
    private var sameMovie: Bool {
        hasMovie && fileType(directory) == .typeDirectory && fileDetails(movie) == source
    }

    func restore() async throws -> Project {
        let project: Project
        if var backup {
            // Never share an export from a different revision of the project.
            backup.lastExport = nil
            backup.exportInfo = nil
            project = backup
        } else {
            project = try await originalMovie()
        }

        // The movie check can take time. Another window may have restored
        // the project since the recovery sheet opened.
        try Task.checkCancellation()
        guard sameMovie,
              Project.read(in: directory, name: "Backup.json") == backup,
              Project.read(in: directory, name: "Project.json") == nil else {
            throw MediaError("The project changed. Reopen the library and try again.")
        }
        let data = try JSONEncoder().encode(project)
        let metadata = directory.appendingPathComponent("Project.json")
        let backupFile = directory.appendingPathComponent("Backup.json")
        if backup == nil { try preserve(backupFile) }
        try preserve(metadata)
        try data.write(to: metadata, options: .atomic)
        if backup == nil { try? data.write(to: backupFile, options: .atomic) }
        return project
    }

    private func preserve(_ file: URL) throws {
        guard let type = fileType(file) else { return }
        guard type == .typeRegular else { throw MediaError("Check the project file in Finder.") }
        let copy = directory.appendingPathComponent("Unreadable-\(UUID().uuidString).json")
        try FileManager.default.copyItem(at: file, to: copy)
    }

    private func originalMovie() async throws -> Project {
        guard sameMovie, let id = UUID(uuidString: directory.lastPathComponent),
              id.uuidString == directory.lastPathComponent else {
            throw MediaError("The source movie is missing or changed. Reopen the library and try again.")
        }
        let (asset, size, seconds) = try await Project.readSource(movie)
        var project = Project(id: id, title: "Recovered \(folderLabel)", created: .now, size: size,
                              seconds: seconds, timeline: Timeline(duration: seconds))
        guard project.validEdits else { throw MediaError("The recording size or duration is invalid.") }
        project.settings.width = min(project.settings.width, Int(size.width))
        // Check that at least one picture decodes before replacing the settings.
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 360, height: 220)
        _ = try await generator.image(at: .zero)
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
