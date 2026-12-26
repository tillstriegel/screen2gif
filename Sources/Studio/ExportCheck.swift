#if DEBUG
import SwiftUI
import ImageIO
import Media
import UniformTypeIdentifiers

/// Run with an empty, temporary home so project saves never touch the user's library.
@MainActor
func checkExportWorkflow() async {
    do {
        let files = FileManager.default
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              Project.root.path.hasPrefix(home + "/"), !files.fileExists(atPath: Project.root.path) else {
            throw MediaError("Run scripts/check-editor.sh to use a new temporary library.")
        }
        let folder = URL(fileURLWithPath: home)
        let movie = folder.appendingPathComponent("source.mov")
        let images = try (0..<6).map { index in
            let url = folder.appendingPathComponent("frame-\(index).png")
            let image = NSImage(size: CGSize(width: 480, height: 270), flipped: false) { rect in
                NSColor.systemTeal.setFill()
                rect.fill()
                NSColor.white.setFill()
                NSBezierPath(ovalIn: CGRect(x: 40 + index * 60, y: 95, width: 80, height: 80)).fill()
                return true
            }
            let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
            try bitmap.representation(using: .png, properties: [:])!.write(to: url)
            return url
        }
        try await ImportMedia.convert(images, to: movie, imageFPS: 2, engine: .builtIn)
        let project = try await Project.create(from: movie, title: "Moving circle")
        let studio = Studio()
        precondition(studio.current?.id == project.id && studio.mediaEngine == .builtIn)
        studio.update { $0.settings.fps = 10; $0.settings.endPause = 0.5; $0.settings.loop = 2 }
        studio.playback.selection = 0.5..<2
        studio.selectionOnly = true
        studio.playback.seek(1.25)
        let expected = studio.current!
        let export = folder.appendingPathComponent("selection.gif")

        let direct = NSPasteboard.withUniqueName()
        defer { direct.releaseGlobally() }
        direct.setString("Before copy", forType: .string)
        studio.export(.copyGIF(ClipboardRequest(direct)))
        studio.cancel()
        await studio.work?.value
        precondition(direct.string(forType: .string) == "Before copy" && studio.exportNotice == nil)
        studio.export(.copyGIF(ClipboardRequest(direct)))
        direct.clearContents()
        direct.setString("Newer copy", forType: .string)
        await studio.work?.value
        guard direct.string(forType: .string) == "Newer copy", studio.preview?.clipboardChanged == true else {
            throw MediaError("A GIF export replaced newer clipboard content or lost the finished GIF.")
        }
        let recovered = try await receivePreview(afterClosing: studio)
        studio.export(.copyGIF(ClipboardRequest(direct)))
        await studio.work?.value
        precondition(studio.available && studio.current == expected && studio.preview == nil)
        precondition(studio.exportNotice != nil && studio.error == nil)

        studio.export(.previewGIF)
        studio.cancel()
        await studio.work?.value
        precondition(studio.available && studio.preview == nil && studio.error == nil)
        studio.export(.previewGIF)
        await studio.work?.value
        guard let url = studio.preview?.url else { throw MediaError(studio.error ?? "Preview failed.") }
        let frames = try await GIFFrames(url: url)
        precondition(frames.playCount == 3 && frames.delays.count == 15)
        precondition(abs(frames.delays.reduce(0, +) - 2) < 0.001)
        precondition(!studio.available && studio.current == expected && studio.current?.exportInfo == nil)
        let bytes = try Data(contentsOf: url)
        precondition(direct.data(forType: NSPasteboard.PasteboardType(UTType.gif.identifier)) == bytes && recovered == bytes)
        precondition(studio.exportNotice == nil)
        print("Copy, drag and share matched the preview. Cancellation and export preserved newer clipboard items.")
        let pasteboard = NSPasteboard.withUniqueName()
        guard let snapshot = try await studio.preview?.frames().previewData else {
            throw MediaError("Missing GIF data.")
        }
        let copied = try ClipboardRequest(pasteboard).writeGIF(snapshot)
        precondition(copied)
        do {
            try await studio.savePreview(to: folder.appendingPathComponent("missing/export.gif"))
            preconditionFailure("Saving to a missing folder succeeded.")
        } catch {
            precondition(studio.preview?.url == url && studio.current == expected)
        }
        try await checkSaveRetry(studio, in: folder, expected: bytes)
        try await studio.savePreview(to: export)
        let saved = try Data(contentsOf: export)
        precondition(bytes == saved && studio.current?.exportInfo?.bytes == bytes.count)
        precondition(pasteboard.data(forType: NSPasteboard.PasteboardType(UTType.gif.identifier)) == bytes)
        pasteboard.releaseGlobally()
        precondition(studio.available && studio.preview == nil && !files.fileExists(atPath: url.path))
        precondition(studio.current?.timeline == expected.timeline && studio.undoStack.isEmpty)
        precondition(studio.playback.selection == 0.5..<2)
        let reloaded = try Project.loadAll()
        precondition(reloaded.first?.lastExport == export && reloaded.first?.timeline == expected.timeline)
        precondition(reloaded.first?.exportForSharing == export && reloaded.first?.exportInfo?.selectionOnly == true)
        try await checkPNGSequence(studio, in: folder)
        try await checkFrameExport(studio, folder: folder)
        studio.update { $0.settings.fps = 20 }
        studio.previewLastExport(export)
        precondition(studio.preview?.url == export && studio.preview?.draft == nil)
        precondition(studio.preview?.source?.gifSHA256?.count == 32)
        precondition(studio.preview?.source == reloaded.first?.exportInfo?.preview)
        guard let savedProject = studio.current, var mapping = studio.preview?.source,
              let reference = GIFReference(project: savedProject, source: mapping, selectionOnly: true, frames: frames) else {
            throw MediaError("The saved GIF comparison lost its selection.")
        }
        precondition(reference.timeline == savedProject.timeline.excerpt(0.5..<2))
        precondition(reference.settings.fps == 10 && savedProject.settings.fps == 20)
        let picture = try await reference.image(at: 8)
        precondition(picture.width == Int(frames.size.width) && picture.height == Int(frames.size.height))
        mapping.selectionEnd = nil
        precondition(GIFReference(project: savedProject, source: mapping, selectionOnly: true, frames: frames) == nil)
        guard let reviewed = try await studio.preview?.frames().previewData else {
            throw MediaError("The saved preview lost its GIF.")
        }
        let moved = folder.appendingPathComponent("moved.gif")
        try files.moveItem(at: export, to: moved)
        let shared = try ClipboardRequest(direct).writeGIF(reviewed)
        precondition(shared && direct.data(forType: NSPasteboard.PasteboardType(UTType.gif.identifier)) == saved)
        studio.editPreviewFrame(8, count: 15)
        precondition(studio.preview == nil && studio.playback.position == 1.3)
        studio.previewLastExport(export)
        precondition(studio.preview == nil && studio.error != nil)
        studio.error = nil
        try files.moveItem(at: moved, to: export)
        print("Saved preview kept the checked bytes after a move and rejected the missing file")
        studio.update { $0.settings.fps = 10 }
        studio.playback.seek(1.25)
        studio.export(.previewGIF)
        await studio.work?.value
        let retainedSheet = studio.preview!
        studio.editPreviewFrame(8, count: 15)
        precondition(studio.preview == nil && studio.playback.position == 1.3)
        precondition(studio.playback.selection == 0.5..<2 && studio.selectionOnly)
        studio.playback.seek(1.25)
        precondition(!files.fileExists(atPath: retainedSheet.url.path) && studio.current?.lastExport == export)
        studio.holdFrame(adding: 10)
        precondition(studio.playback.selection == 1..<11.5 && studio.selectionOnly)
        let held = try Project.loadAll()
        precondition(held.first?.timeline == studio.current?.timeline && held.first?.timeline.duration == 13)
        studio.undo()
        precondition(studio.current?.timeline == expected.timeline && studio.playback.position == 1.25)
        precondition(studio.playback.selection == 0.5..<2 && studio.selectionOnly)
        print("A held frame survived project reload and undo restored the selection")
        studio.edit(.speed(2))
        precondition(studio.playback.selection == 0.5..<1.25 && studio.selectionOnly)
        precondition(studio.current?.exportForSharing == nil && studio.current?.previousExport == export)
        studio.select(studio.current)
        precondition(studio.undoStack.count == 1)
        studio.undo()
        precondition(studio.playback.selection == 0.5..<2 && studio.playback.position == 1.25)
        studio.redo()
        precondition(studio.playback.selection == 0.5..<1.25)
        studio.crop(CGRect(x: 0, y: 0, width: 100, height: 100))
        precondition(studio.playback.selection == 0.5..<1.25 && studio.current?.settings.width == 100)
        studio.undo()
        precondition(studio.current?.settings.width == expected.settings.width)
        studio.select(nil)
        studio.select(studio.projects.first)
        precondition(studio.selectionOnly && studio.playback.selection == 0.5..<1.25)
        precondition(studio.undoStack.isEmpty && studio.redoStack.isEmpty)
        print("Selection preview, cancellation, retry, exact save, clipboard, cleanup and project reload passed")
        print("Speed, crop, undo, redo and selection history passed")
        try await checkSelectionPlayback(studio.playback)
        try checkCropSurface(studio)
        try await checkMotionCrop(studio)
        try checkClipSurface(studio)
        checkPresets(studio)
        try checkMarkupSurface(studio)
        try checkTimelineZoom(studio)
        try await checkRecovery(project)
        try await checkProjectCopies(studio)
        try await checkPauses(studio)
        try await checkBackground(studio, in: folder)
        try await checkImports(Studio(), movie: project.movie, images: images)
        try await checkPasting(Studio(), gif: bytes, images: images)
        try await checkProjectDocuments(Studio(), source: project, in: folder, images: images)
        try await checkSampleProject(Studio())
        try await checkImageFolders(Studio(), in: folder.appendingPathComponent("Image exports"))
        try checkCopiedMarks(Studio())
        exit(0)
    } catch {
        print("Export check failed: \(error)")
        exit(1)
    }
}

@MainActor
private func checkPNGSequence(_ studio: Studio, in folder: URL) async throws {
    let before = studio.current!
    let target = folder.appendingPathComponent("Image exports")
    let files = FileManager.default
    try files.createDirectory(at: target, withIntermediateDirectories: false)
    studio.exportPNGSequence(to: target)
    studio.cancel()
    await studio.work?.value
    let empty = try files.contentsOfDirectory(atPath: target.path)
    precondition(empty.isEmpty && studio.error == nil && studio.exportNotice == nil)
    for number in 1...2 {
        studio.exportPNGSequence(to: target)
        await studio.work?.value
        guard let output = studio.exportNotice?.folder else {
            throw MediaError(studio.error ?? "PNG sequence export failed.")
        }
        let suffix = number == 1 ? "" : " 2"
        precondition(output.lastPathComponent == before.title + " – Selection Frames" + suffix)
        let names = try files.contentsOfDirectory(atPath: output.path).sorted()
        precondition(names.count == 15 && names.first == "Frame-0001.png" && names.last == "Frame-0015.png")
        precondition(studio.current == before && studio.selectionOnly && studio.playback.selection == 0.5..<2)
    }
    let results = try files.contentsOfDirectory(atPath: target.path)
    precondition(results.count == 2 && studio.current?.exportForSharing != nil)
    print("Selected PNG sequence, cancellation, folder collision and previous GIF passed")
}

@MainActor
private func checkImageFolders(_ studio: Studio, in folder: URL) async throws {
    let files = FileManager.default
    let outputs = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    let empty = folder.appendingPathComponent("New frames.v2", isDirectory: true)
    try files.createDirectory(at: empty, withIntermediateDirectories: false)
    let count = studio.projects.count
    studio.imageFPS = 10
    studio.importFiles(outputs + [empty], combineImages: false)
    await studio.work?.value
    guard let report = studio.importReport else { throw MediaError("The empty image folder was missed.") }
    precondition(report.failures.map(\.files) == [[empty]])
    precondition(report.projects.map(\.title) == outputs.map(\.lastPathComponent))
    precondition(report.projects.count == 2 && report.projects.allSatisfy { $0.seconds == 1.5 })
    try files.copyItem(at: outputs[0].appendingPathComponent("Frame-0001.png"),
                       to: empty.appendingPathComponent("New.png"))
    studio.retryImports()
    await studio.work?.value
    precondition(studio.available && studio.current?.title == "New frames.v2")
    precondition(studio.projects.count == count + 3 && studio.current?.seconds == 0.1)
    print("Reimported both PNG folders with original timing and retried only the empty folder")
}

@MainActor
private func receivePreview(afterClosing studio: Studio) async throws -> Data {
    let provider = NSItemProvider()
    defer { withExtendedLifetime(provider) {} }
    guard let file = studio.preview, let data = try await file.frames().previewData else {
        throw MediaError("Missing GIF preview.")
    }
    provider.register(GIFTransfer(name: file.name, data: data))
    studio.preview = nil
    guard !FileManager.default.fileExists(atPath: file.url.path) else {
        throw MediaError("The preview left a temporary file.")
    }
    return try await withCheckedThrowingContinuation { result in
        provider.loadFileRepresentation(forTypeIdentifier: UTType.gif.identifier) { url, error in
            do {
                guard let url else { throw error ?? MediaError("Missing GIF attachment.") }
                guard url.lastPathComponent == "Moving circle – Selection.gif" else {
                    throw MediaError("The GIF attachment lost its name.")
                }
                result.resume(returning: try Data(contentsOf: url))
            } catch { result.resume(throwing: error) }
        }
    }
}

@MainActor
private func checkSampleProject(_ studio: Studio) async throws {
    let before = studio.projects
    studio.createSample()
    studio.cancel()
    await studio.work?.value
    precondition(studio.projects == before && studio.error == nil && studio.available)
    studio.createSample()
    studio.createSample()
    await studio.work?.value
    guard let sample = studio.current, studio.projects.count == before.count + 1 else {
        throw MediaError(studio.error ?? "The sample project did not open.")
    }
    let saved = try Project.loadAll()
    precondition(saved.contains(sample) && sample.validEdits && sample.timeline.clips.count == 3)
    let frame = try await Export.png(source: sample.movie, timeline: sample.timeline, at: 0)
    studio.toggleMarkup()
    studio.selectMark(sample.timeline.annotations.first)
    studio.deleteMark()
    let edited = try await Export.png(source: sample.movie, timeline: studio.current!.timeline, at: 0)
    precondition(frame != edited)
    studio.undo()
    precondition(studio.current == sample)
    print("Sample creation, cancellation, reload, editable captions and undo passed")
}

@MainActor
private func checkSaveRetry(_ studio: Studio, in folder: URL, expected: Data) async throws {
    guard let draft = studio.preview?.draft else { throw MediaError("Missing GIF draft.") }
    let first = folder.appendingPathComponent("Changing.gif")
    let next = folder.appendingPathComponent("Recovered.gif")
    let destination = ExportDestination(first)
    let newer = Data("Newer file".utf8)
    try newer.write(to: first)
    let saved = await destination.save(.media(draft)) { url, _ in url == first ? next : nil }
    let preserved = try Data(contentsOf: first)
    let recovered = try Data(contentsOf: next)
    precondition(saved == next && preserved == newer && recovered == expected)
    precondition(studio.preview?.url == draft.url)
}

@MainActor
private func checkFrameExport(_ studio: Studio, folder: URL) async throws {
    guard let before = studio.current else { throw MediaError("The test project is missing.") }
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let selection = studio.playback.selection
    let position = studio.playback.position
    let url = folder.appendingPathComponent("current.png")
    let sentinel = Data("Existing file".utf8)
    try sentinel.write(to: url)
    studio.exportFrame(to: .file(ExportDestination(url)))
    studio.cancel()
    await studio.work?.value
    let unchanged = try Data(contentsOf: url)
    precondition(unchanged == sentinel)

    pasteboard.setString("Before copy", forType: .string)
    studio.exportFrame(to: .clipboard(ClipboardRequest(pasteboard)))
    studio.cancel()
    await studio.work?.value
    precondition(pasteboard.string(forType: .string) == "Before copy" && studio.exportNotice == nil)

    studio.exportFrame(to: .clipboard(ClipboardRequest(pasteboard)))
    pasteboard.clearContents()
    pasteboard.setString("Newer copy", forType: .string)
    await studio.work?.value
    guard pasteboard.string(forType: .string) == "Newer copy", studio.exportNotice == .clipboardChanged else {
        throw MediaError("A PNG export replaced newer clipboard content without warning.")
    }

    studio.exportFrame(to: .clipboard(ClipboardRequest(pasteboard)))
    await studio.work?.value
    guard let png = pasteboard.data(forType: .png), let image = NSBitmapImageRep(data: png) else {
        throw MediaError(studio.error ?? "Could not read the PNG from the test clipboard.")
    }
    precondition(image.pixelsWide == Int(before.contentSize.width) && image.pixelsHigh == Int(before.contentSize.height))
    precondition(NSImage(pasteboard: pasteboard) != nil)
    studio.exportFrame(to: .file(ExportDestination(url)))
    await studio.work?.value
    let saved = try Data(contentsOf: url)
    precondition(saved == png && studio.current == before && studio.current?.exportForSharing != nil)
    precondition(studio.playback.selection == selection && studio.playback.position == position)
    precondition(studio.selectionOnly && studio.available && studio.error == nil)
    print("PNG copy, save and cancellation preserved the playhead, selection and previous export")
}

@MainActor
private func checkBackground(_ studio: Studio, in folder: URL) async throws {
    let project = studio.current!
    studio.replace(Timeline(duration: project.seconds))
    var style = Backdrop()
    style.padding = .large
    style.fill = .iris
    var preset = ExportSettings()
    preset.backdrop = style
    preset.width = 10000
    preset.fps = 5
    studio.applyPreset(preset)
    let size = style.originalSize(for: project.size)
    precondition(studio.canExport && studio.current!.settings.width == Int(size.width))
    studio.crop(CGRect(x: 10, y: 8, width: 120, height: 100))
    precondition(studio.canExport && studio.current!.settings.width == 148)
    studio.undo()
    precondition(studio.current!.settings.width == Int(size.width) && studio.current!.settings.backdrop == style)
    studio.export(.previewGIF)
    await studio.work?.value
    guard let draft = studio.preview?.draft else { throw MediaError(studio.error ?? "Cannot preview the background.") }
    precondition(draft.result.size == size)
    let url = folder.appendingPathComponent("background.gif")
    try await studio.savePreview(to: url)
    let saved = try Project.loadAll().first { $0.id == project.id }
    precondition(saved?.settings.backdrop == style && saved?.exportForSharing == url)
    style.canvas = .fourByFive
    studio.setBackdrop(style)
    precondition(studio.current?.exportForSharing == nil && studio.current?.previousExport == url)
    studio.export(.previewGIF)
    await studio.work?.value
    guard let portrait = studio.preview?.draft else { throw MediaError(studio.error ?? "Canvas preview failed.") }
    let restored = try Project.loadAll().first { $0.id == project.id }
    precondition(restored?.settings.backdrop == style && restored?.timeline == studio.current?.timeline)
    let canvas = studio.current!.settings.outputSize(for: project.size)
    precondition(portrait.result.size == canvas && canvas.height == (canvas.width * 1.25).rounded())
    studio.preview = nil
    studio.setBackdrop(nil)
    precondition(studio.current?.exportForSharing == nil && studio.current?.previousExport == url)
    precondition(studio.canExport && studio.current?.settings.width == Int(project.size.width))
    print("Background, crop, preset, original width, preview, saved file and reload passed")
}

@MainActor
private func checkPasting(_ studio: Studio, gif: Data, images: [URL]) async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let original = studio.current
    let count = studio.projects.count
    board.setString("https://example.invalid/image.png", forType: .string)
    studio.pasteMedia(from: board)
    precondition(studio.error != nil && studio.work == nil && studio.current == original)
    studio.error = nil
    for link in ["https://example.invalid/video.mov", "file://example.invalid/video.mov", "file:relative.mov"] {
        board.clearContents()
        board.setString(link, forType: .fileURL)
        studio.pasteMedia(from: board)
        precondition(studio.error != nil && studio.work == nil && studio.current == original)
        studio.error = nil
    }

    board.clearContents()
    let png = try Data(contentsOf: images[0])
    board.setData(png, forType: .png)
    studio.pasteMedia(from: board)
    studio.cancel()
    await studio.work?.value
    precondition(studio.projects.count == count && studio.error == nil && studio.current == original)
    studio.pasteMedia(from: board)
    await studio.work?.value
    precondition(studio.projects.count == count + 1 && studio.current?.seconds == 2)
    precondition(board.data(forType: .png) == png)

    // Some applications offer both an animation and a still preview.
    let item = NSPasteboardItem()
    item.setData(png, forType: .png)
    item.setData(gif, forType: NSPasteboard.PasteboardType(UTType.gif.identifier))
    board.clearContents()
    precondition(board.writeObjects([item]))
    studio.pasteMedia(from: board)
    board.clearContents()
    await studio.work?.value
    guard let pasted = studio.current, studio.projects.count == count + 2 else {
        throw MediaError(studio.error ?? "Could not paste the animation.")
    }
    let movie = try await MovieComposition(source: pasted.movie)
    precondition(movie.stepper.step(from: 0, forward: true) == 0.1)
    precondition(pasted.seconds == 2 && studio.error == nil)

    studio.imageFPS = 5
    precondition(board.writeObjects([images[1] as NSURL, images[0] as NSURL]))
    studio.pasteMedia(from: board)
    await studio.work?.value
    precondition(studio.projects.count == count + 3 && studio.current?.title == "Image sequence")
    precondition(studio.current?.seconds == 0.4 && studio.available && studio.error == nil)
    print("Private clipboard paste, cancellation, GIF timing, Finder files and text handling passed")
}

@MainActor
private func checkImports(_ studio: Studio, movie: URL, images: [URL]) async throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let first = folder.appendingPathComponent("First.mov")
    let unreadable = folder.appendingPathComponent("Retry.mov")
    let last = folder.appendingPathComponent("Last.mov")
    try files.copyItem(at: movie, to: first)
    try Data("Incomplete".utf8).write(to: unreadable)
    try files.copyItem(at: movie, to: last)
    let initial = studio.projects.count
    studio.imageFPS = 2
    var preset = ExportSettings()
    preset.width = 1200
    preset.fps = 24
    preset.backdrop = Backdrop()
    studio.presets.save(preset, as: "New imports")
    studio.presets.preferred = .saved("New imports")
    studio.importFiles([first, images[1], unreadable, images[0], last])
    await studio.work?.value
    guard let report = studio.importReport else { throw MediaError("Missing import summary.") }
    precondition(!studio.available && studio.current?.title == "Last")
    precondition(report.projects.map(\.title) == ["First", "Image sequence", "Last"])
    for imported in report.projects {
        precondition(imported.settings.width == imported.originalWidth)
        precondition(imported.settings.backdrop == preset.backdrop && imported.settings.fps == 24)
    }
    precondition(report.projects[1].seconds == 1 && report.failures.map(\.files) == [[unreadable]])
    precondition(studio.projects.count == initial + 3 && studio.error == nil)
    studio.retryImports()
    await studio.work?.value
    precondition(studio.importReport?.failures.count == 1 && studio.projects.count == initial + 3)
    try Data(contentsOf: movie).write(to: unreadable)
    studio.retryImports()
    await studio.work?.value
    precondition(studio.available && studio.projects.count == initial + 4 && studio.current?.title == "Retry")
    let retried = studio.current!
    studio.presets.remove("New imports")
    precondition(studio.presets.preferred == .balanced && retried.settings.fps == 24)
    studio.importFiles([images[0], images[1]], combineImages: false)
    await studio.work?.value
    precondition(studio.projects.count == initial + 6 && studio.current?.seconds == 0.5)
    precondition(studio.current!.settings.fps == 15 && studio.current!.settings.backdrop == nil)
    let cancelled = Task {
        await ImportReport.run([[first], [last]], fps: 2, engine: .builtIn) { progress in
            if progress.fraction == 0.5 { withUnsafeCurrentTask { $0?.cancel() } }
        }
    }
    let kept = await cancelled.value
    precondition(cancelled.isCancelled && kept.failures.isEmpty && kept.projects.map(\.title) == ["First"])
    let reloaded = try Project.loadAll()
    precondition(reloaded.contains(retried))
    precondition(reloaded.count == initial + 7 && reloaded.contains { $0.id == kept.projects.first?.id })
    print("Mixed imports, individual stills, retry without duplicates and partial cancellation passed")
    try await checkBatchExport(studio, projects: report.projects, in: folder)
    try await checkCombination(studio, other: report.projects[1], in: folder)
}

@MainActor
private func checkCombination(_ studio: Studio, other: Project, in folder: URL) async throws {
    let files = FileManager.default
    let original = studio.current!
    let selection = studio.playback.selection
    let displayed = studio.projects.count
    let before = try Project.loadAll()
    let source = try Data(contentsOf: other.movie)
    let metadata = try Data(contentsOf: other.metadata)
    studio.chooseProjectsToCombine(with: other)
    guard var plan = studio.combination else { throw MediaError("Cannot start combining projects.") }
    plan.move(other, by: -1)
    plan.fps = 24
    precondition(!studio.available && plan.projects == [other, original] && plan.duration == 1.5)
    var error: String?
    studio.combine(plan) { error = $0 }
    studio.cancel()
    await studio.work?.value
    precondition(error == nil && studio.combination?.id == plan.id && studio.current == original)

    let backup = folder.appendingPathComponent("Second.mov")
    try files.moveItem(at: other.movie, to: backup)
    studio.combine(plan) { error = $0 }
    await studio.work?.value
    precondition(error?.contains(other.title) == true && studio.busy == nil && studio.current == original)
    try files.moveItem(at: backup, to: other.movie)
    let afterFailure = try Project.loadAll()
    precondition(afterFailure == before && studio.combination?.id == plan.id)

    studio.presets.save(other.settings, as: "Framed")
    studio.presets.preferred = .saved("Framed")
    error = nil
    studio.combine(plan) { error = $0 }
    await studio.work?.value
    if let error { throw MediaError(error) }
    let joined = studio.current!
    precondition(studio.available && studio.projects.count == displayed + 1)
    precondition(joined.title == plan.name && joined.size == plan.size && joined.settings.backdrop == nil)
    precondition(joined.timeline.clipRanges == [0..<1, 1..<1.5] && joined.settings.fps == 24)
    let after = try Project.loadAll()
    precondition(after.contains(joined) && after.filter { $0.id != joined.id } == before)
    let unchangedSource = try Data(contentsOf: other.movie)
    let unchangedMetadata = try Data(contentsOf: other.metadata)
    precondition(source == unchangedSource && metadata == unchangedMetadata)
    studio.moveClip(1, before: 0)
    precondition(studio.current!.timeline.clips.first?.start == 1)
    studio.undo()
    precondition(studio.current == joined)

    // The combined movie must remain usable without its originals.
    try files.moveItem(at: other.movie, to: backup)
    studio.export(.previewGIF)
    await studio.work?.value
    guard let url = studio.preview?.url else { throw MediaError(studio.error ?? "Missing combined preview.") }
    let frames = try await GIFFrames(url: url)
    precondition(frames.delays.count == 36)
    studio.preview = nil
    try files.moveItem(at: backup, to: other.movie)
    studio.select(original)
    precondition(studio.selectionOnly && studio.playback.selection == selection)
    print("Combined clips, cancellation, retry, independent source, undo and library reload passed")
}

@MainActor
private func checkBatchExport(_ studio: Studio, projects: [Project], in folder: URL) async throws {
    let files = FileManager.default
    let output = folder.appendingPathComponent("Batch", isDirectory: true)
    try files.createDirectory(at: output, withIntermediateDirectories: false)
    let selected = studio.selected
    studio.selectionOnly = true
    studio.playback.selection = 0..<0.2
    studio.chooseProjectsForExport()
    precondition(!studio.available && studio.exportingProjects)
    var batch = BatchExport(projects: projects, format: .media(.gif))
    func run() async {
        studio.exportProjects(batch, to: output) { batch = $0 }
        await studio.work?.value
        precondition(studio.busy == nil && studio.work == nil && studio.error == nil)
    }

    let missing = projects[1].movie
    let backup = folder.appendingPathComponent("Offline.mov")
    try files.moveItem(at: missing, to: backup)
    await run()
    precondition(batch.saved.count == 2 && batch.failures.count == 1 && batch.remaining == [projects[1]])
    precondition(batch.failures[projects[1].id]?.contains(missing.lastPathComponent) == true)
    let first = batch.saved[projects[0].id]!
    let savedSource = studio.projects.first { $0.id == projects[0].id }?.exportInfo?.preview
    precondition(savedSource?.start == 0 && savedSource?.gifSHA256?.count == 32)
    let frames = try await GIFFrames(url: first, matching: savedSource?.gifSHA256)
    precondition(frames.delays.count == Int(projects[0].seconds * 24))
    try files.moveItem(at: backup, to: missing)
    await run()
    precondition(batch.remaining.isEmpty && batch.failures.isEmpty && batch.saved[projects[0].id] == first)
    let names = try files.contentsOfDirectory(atPath: output.path)
    precondition(names.count == 3)

    batch = BatchExport(projects: projects, format: .media(.mp4))
    let observer = studio.$projects.sink { items in
        if items.first(where: { $0.id == projects[0].id })?.lastExport?.pathExtension == "mp4" {
            studio.work?.cancel()
        }
    }
    await run()
    observer.cancel()
    precondition(batch.saved.count == 1 && batch.remaining.count == 2 && batch.failures.isEmpty)
    await run()
    let outputs = try files.contentsOfDirectory(atPath: output.path)
    precondition(batch.saved.count == 3 && batch.remaining.isEmpty && outputs.count == 6)
    let reloaded = try Project.loadAll()
    for (id, url) in batch.saved {
        let project = reloaded.first { $0.id == id }!
        precondition(project.exportForSharing == url && project.exportInfo?.selectionOnly == false)
    }
    batch = BatchExport(projects: projects, format: .media(.png))
    await run()
    precondition(batch.remaining.isEmpty && batch.failures.isEmpty)
    let updated = try Project.loadAll()
    for (id, url) in batch.saved {
        let project = updated.first { $0.id == id }!
        precondition(url.pathExtension == "png" && project.exportForSharing == url && project.exportInfo?.preview == nil)
        guard let animation = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw MediaError("The exported animation is unreadable.")
        }
        precondition(CGImageSourceGetCount(animation) == project.timeline.frameCount(fps: project.settings.fps))
    }
    let sharing = batch.saved
    batch = BatchExport(projects: projects, format: .project)
    await run()
    precondition(batch.remaining.isEmpty && batch.saved.count == projects.count)
    let originals = Set(batch.saved.values)
    batch = BatchExport(projects: projects, format: .project)
    await run()
    precondition(batch.saved.count == projects.count && originals.isDisjoint(with: batch.saved.values))
    for (id, url) in batch.saved {
        let copy = try ProjectDocument.read(url).project
        let project = studio.projects.first { $0.id == id }!
        precondition(copy.id != id && copy.timeline == project.timeline && copy.settings == project.settings)
        precondition(project.exportForSharing == sharing[id] && copy.exportForSharing == nil)
    }
    studio.exportingProjects = false
    precondition(studio.available && studio.selected == selected && studio.selectionOnly)
    print("Batch GIF, MP4, animated PNG and project export, retry, cancellation, sharing and reload passed")
}

@MainActor
private func checkPauses(_ studio: Studio) async throws {
    let length = studio.current!.seconds
    // The animation is on the right. Only the left strip is still.
    studio.replace(Timeline(duration: length))
    studio.findPauses()
    await studio.work?.value
    precondition(studio.pauseReview?.pauses == [])
    studio.pauseReview = nil
    studio.crop(CGRect(x: 0, y: 0, width: 32, height: 240))
    let before = studio.current!
    let undoCount = studio.undoStack.count
    studio.playback.selection = 0.25..<2.75
    studio.selectionOnly = true
    studio.playback.seek(1.75)
    studio.findPauses()
    studio.cancel()
    await studio.work?.value
    precondition(studio.pauseReview == nil && studio.available && studio.error == nil)
    studio.findPauses()
    await studio.work?.value
    guard let review = studio.pauseReview else { throw MediaError(studio.error ?? "No pause review.") }
    precondition(review.pauses == [0.25..<2.75] && !studio.available)
    precondition(studio.current == before && studio.undoStack.count == undoCount)
    let edits = PauseEdits(pauses: review.pauses, keeping: 1)
    precondition(edits.cuts == [0.75..<2.25] && edits.saved == 1.5)
    precondition(edits.preview(before, around: review.pauses[0])?.timeline.duration == 1.5)
    studio.shortenPauses(edits)
    precondition(studio.available && studio.selectionOnly && studio.undoStack.count == undoCount + 1)
    precondition(studio.current?.timeline.duration == 1.5 && studio.playback.selection == 0.25..<1.25)
    precondition(studio.playback.position == 0.75)
    let saved = try Project.loadAll().first { $0.id == before.id }
    precondition(saved?.timeline == studio.current?.timeline)
    studio.undo()
    precondition(studio.current?.timeline == before.timeline && studio.playback.selection == 0.25..<2.75)
    precondition(studio.playback.position == 1.75 && studio.selectionOnly)
    studio.redo()
    precondition(studio.current?.timeline.duration == 1.5 && studio.playback.position == 0.75)
    print("Pause review, cancellation, selection, crop, save and undo passed")
}

@MainActor
private func checkProjectCopies(_ studio: Studio) async throws {
    let original = studio.current!
    let history = studio.undoStack.count
    let redo = studio.redoStack.count
    studio.playback.seek(0.75)
    studio.playback.selection = 0.4..<1.7
    studio.playback.zoomToSelection()
    let window = studio.playback.timelineWindow
    studio.selectionOnly = true
    studio.duplicateProject(original)
    await studio.work?.value
    guard let copy = studio.current, copy.id != original.id else {
        throw MediaError(studio.error ?? "Could not duplicate the project.")
    }
    precondition(copy.timeline == original.timeline && copy.settings == original.settings)
    precondition(copy.lastExport == nil && copy.exportInfo == nil && copy.movie != original.movie)
    let copiedBytes = try Data(contentsOf: copy.movie)
    let originalBytes = try Data(contentsOf: original.movie)
    precondition(copiedBytes == originalBytes)
    precondition(!studio.selectionOnly && studio.undoStack.isEmpty && studio.redoStack.isEmpty)
    precondition(!studio.playback.timelineWindow.zoomed)
    studio.playback.selection = 0.2..<1.2
    studio.edit(.trim)
    let trimmed = studio.current!
    precondition(trimmed.timeline.duration == 1)
    studio.togglePin(original)
    precondition(studio.projects.first?.id == original.id && studio.current == trimmed)
    studio.select(studio.projects.first)
    precondition(studio.playback.position == 0.75 && studio.playback.selection == 0.4..<1.7)
    precondition(studio.playback.timelineWindow == window)
    precondition(studio.selectionOnly && studio.undoStack.count == history && studio.redoStack.count == redo)
    precondition(studio.current!.timeline == original.timeline)
    studio.select(trimmed)
    precondition(studio.current == trimmed && studio.undoStack.count == 1 && !studio.selectionOnly)
    studio.undo()
    precondition(studio.current!.timeline == original.timeline && studio.playback.selection == 0.2..<1.2)
    studio.playback.seek(0.65)
    studio.playback.zoomToSelection()
    studio.rememberPosition()
    let reopened = Studio()
    precondition(reopened.projects.first?.id == original.id && reopened.projects.first?.isPinned == true)
    precondition(reopened.current?.id == copy.id && reopened.undoStack.isEmpty)
    precondition(reopened.playback.position == 0.65 && reopened.playback.selection == 0.2..<1.2)
    precondition(!reopened.selectionOnly && reopened.playback.timelineWindow == studio.playback.timelineWindow)
    reopened.select(reopened.projects.first)
    precondition(reopened.playback.position == 0.75 && reopened.playback.selection == 0.4..<1.7)
    precondition(reopened.selectionOnly && reopened.playback.timelineWindow == window)
    precondition(reopened.undoStack.isEmpty && reopened.redoStack.isEmpty)
    reopened.select(copy)
    var rearranged = original
    rearranged.timeline.split(at: 0.125)
    _ = rearranged.timeline.moveClip(at: 0, before: rearranged.timeline.clips.count)
    precondition(rearranged.timeline.duration == original.timeline.duration)
    precondition(EditorPosition.load(for: original) != nil && EditorPosition.load(for: rearranged) == nil)
    print("Playhead, timeline zoom, selection and export range survived a relaunch")
    print("Independent project copies, pinning, history and last project passed")
    checkLibrarySelection(reopened, other: original)
}

@MainActor
private func checkLibrarySelection(_ studio: Studio, other: Project) {
    let active = studio.current!
    studio.showLibrary = false
    studio.findProject()
    precondition(studio.showLibrary && studio.focusLibrarySearch)
    let removeOther = ProjectRemoval(other, in: studio.projects)
    studio.pendingRemoval = removeOther
    precondition(!studio.available && studio.current == active)
    studio.pendingRemoval = nil
    let projects = studio.projects
    studio.trash(removeOther) { _ in throw MediaError("Cannot move the project.") }
    precondition(studio.error != nil && studio.projects == projects && studio.current == active)
    studio.error = nil
    var moved: [URL] = []
    studio.trash(removeOther) { moved.append($0) }
    studio.trash(removeOther) { moved.append($0) }
    precondition(studio.current == active && moved == [other.directory])
    let index = studio.projects.firstIndex(of: active)!
    let next = studio.projects.dropFirst(index + 1).first ?? studio.projects.prefix(index).last
    studio.trash(ProjectRemoval(active, in: studio.projects)) { moved.append($0) }
    precondition(studio.current == next && moved == [other.directory, active.directory])
    print("Library search, failed moves and project selection after removal passed")
}

@MainActor
private func checkRecovery(_ original: Project) async throws {
    let files = FileManager.default
    let draft = try RecordingDraft.start()
    try files.copyItem(at: original.movie, to: draft.movie)
    draft.split(at: 0.5)
    draft.split(at: 1.25)
    draft.split(at: original.seconds)
    let studio = Studio()
    precondition(studio.recordings.isEmpty)
    let problem = MediaError("Recording interrupted")
    studio.offerRecovery(draft, after: problem)
    studio.offerRecovery(draft, after: problem)
    precondition(studio.recoveryOpen && studio.recordingProblem == problem.localizedDescription)
    studio.presets.preferred = .detailed
    precondition(!studio.available && studio.recordings.count == 1)
    try await studio.addRecording(draft, recovered: true)
    studio.presets.preferred = .balanced
    precondition(studio.current!.settings.fps == 25 && studio.current!.settings.width == Int(original.size.width))
    precondition(studio.available && studio.recordings.isEmpty && studio.projects.count == 2)
    precondition(studio.recordingProblem == nil)
    precondition(studio.current!.seconds == original.seconds && studio.current!.id != original.id)
    precondition(studio.current!.timeline.clips.map(\.start) == [0, 0.5, 1.25])
    precondition(studio.current!.exportForSharing == nil && !files.fileExists(atPath: draft.movie.path))
    precondition(!files.fileExists(atPath: draft.id.path))
    let projects = try Project.loadAll()
    precondition(projects.count == 2 && projects.first == studio.current)

    let broken = try RecordingDraft.start()
    studio.offerRecovery(broken, after: problem)
    precondition(!studio.recoveryOpen && studio.recordings.isEmpty && studio.error == problem.localizedDescription)
    studio.error = nil
    try Data("incomplete".utf8).write(to: broken.movie)
    studio.offerRecovery(broken, after: problem)
    precondition(studio.recoveryOpen && studio.error == nil)
    do {
        try await studio.addRecording(broken, recovered: true)
        preconditionFailure("An unreadable recording was added to the library.")
    } catch {
        precondition(studio.projects.count == 2 && studio.recordings.count == 1)
        precondition(files.fileExists(atPath: broken.movie.path))
    }
    studio.recoveryOpen = false
    precondition(studio.recordingProblem == nil && studio.available)
    print("Recording recovery, saved splits, failed retry and project reload passed")
}

@MainActor
private func checkSelectionPlayback(_ playback: Playback) async throws {
    func waitFor(_ task: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            if ContinuousClock.now > deadline { throw MediaError("Timed out waiting for \(task).") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
    try await waitFor("the player to load") { playback.player.currentItem?.status == .readyToPlay }
    let full = playback.timelineWindow
    var startedStrip = false
    let observer = playback.$frames.sink { frames in
        if !frames.isEmpty && frames.count < Playback.thumbnailCount { startedStrip = true }
    }
    let close = full.zoom(by: 4, around: 1.5)
    playback.show(close)
    playback.show(close.centered(at: 2.5))
    playback.show(close.centered(at: 0.5))
    try await waitFor("the zoomed filmstrip") { playback.frames.count == Playback.thumbnailCount }
    observer.cancel()
    guard startedStrip, playback.frames.values.allSatisfy({ playback.timelineWindow.shows($0.time) }) else {
        throw MediaError("The filmstrip did not update progressively for the visible range.")
    }
    playback.show(full)
    print("Progressive thumbnails follow the most recent zoom and pan")
    playback.selection = full.range
    playback.mark(1.0 / 120, start: false)
    guard playback.selection == 0..<(1.0 / 120) else {
        throw MediaError("Setting Out for a 120 fps frame changed its length to \(playback.selection.upperBound).")
    }
    // The second image is inside the 2× speed edit above.
    playback.seek(0.73)
    playback.selectFrame()
    guard playback.position == 0.5 && playback.selection == 0.5..<0.75 else {
        throw MediaError("The selected picture did not follow the speed change.")
    }
    playback.seek(full.duration)
    playback.selectFrame()
    guard playback.position == 1.75 && playback.selection == 1.75..<2.25 else {
        throw MediaError("The selection did not include the last picture.")
    }
    print("Precise endpoints and single-frame selection passed")
    // Stop exactly at the boundary with the next, excluded picture.
    playback.selection = 0.25..<0.75
    playback.loop = false
    playback.toggle(selectionOnly: true)
    precondition(playback.playingSelection && playback.position == 0.25)
    try await waitFor("selection playback to finish") { !playback.playing }
    guard !playback.playingSelection, playback.selection == 0.25..<0.75,
          playback.selection.contains(playback.position), playback.currentFrame == 0.5..<0.75 else {
        throw MediaError("The selection stopped on a picture outside its range.")
    }
    playback.loop = true
    playback.toggle(selectionOnly: true)
    try await Task.sleep(for: .milliseconds(750))
    precondition(playback.playingSelection && playback.selection.contains(playback.position))
    playback.pause()
    precondition(playback.player.currentItem?.forwardPlaybackEndTime.isValid == false)
    playback.seek(0)
    playback.toggle()
    try await waitFor("playback to start") {
        playback.player.timeControlStatus == .playing && playback.player.currentTime().seconds > 0.1
    }
    // Simulate the last periodic display update arriving before Pause.
    playback.position = 0.05
    playback.pause()
    guard playback.position >= 0.1 else {
        throw MediaError("Pausing left the playhead behind the picture.")
    }
    try await waitFor("the player to finish seeking to the paused picture") {
        abs(playback.position - playback.player.currentTime().seconds) < 0.00001
    }
    print("Selected playback, loop and return to full playback passed")
}

@MainActor
private func checkPresets(_ studio: Studio) {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let presets = ExportPresets(defaults: defaults)
    var settings = ExportSettings()
    settings.width = 1200
    settings.fps = 25
    settings.dither = .sierra2_4a
    settings.targetMB = 3
    settings.loop = 2
    settings.endPause = 0.5
    settings.direction = .bounce
    presets.save(settings, as: "Demo")
    presets.save(ExportSettings(), as: "demo")
    presets.preferred = .saved("Demo")
    precondition(!presets.canSave("") && !presets.canSave("DEMO"))
    let reopened = ExportPresets(defaults: defaults)
    precondition(reopened.values == ["Demo": settings])
    precondition(reopened.preferred == .saved("Demo") && reopened.initialSettings(for: CGSize(width: 1800, height: 900)) == settings)
    studio.crop(CGRect(x: 10, y: 20, width: 240, height: 110))
    studio.selectionOnly = true
    let timeline = studio.current!.timeline
    studio.applyPreset(reopened.values["Demo"]!)
    settings.width = 240
    precondition(studio.current!.settings == settings && studio.current!.timeline == timeline && studio.selectionOnly)
    reopened.remove("Demo")
    precondition(ExportPresets(defaults: defaults).preferred == .balanced)
    precondition(ExportPresets(defaults: defaults).values.isEmpty && studio.current!.settings == settings)
    studio.update { $0.settings.direction = .forward }
    print("Custom preset reload, duplicate names, crop limits and removal passed")
}
#endif
