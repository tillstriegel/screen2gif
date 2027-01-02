import SwiftUI
import Combine
import Media

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate, NSMenuItemValidation {
    #if APP_UPDATES
    private var updates: AppUpdates?
    #endif
    private lazy var studio = Studio()
    private var window: NSWindow!
    private var guide: GuidePanel?
    private let onboarding = RecordingOnboarding()
    private var status: NSStatusItem!
    private var phaseObserver: AnyCancellable?
    private let tray = NSMenu()
    private var session: CaptureSession { studio.capture }

    private var pendingFiles: [URL] = []

    func application(_ sender: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        if window == nil { pendingFiles.append(contentsOf: files) }
        else if studio.available { studio.importFiles(files) }
        else { sender.reply(toOpenOrPrint: .failure); return }
        sender.reply(toOpenOrPrint: .success)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if CommandLine.arguments.contains("--check-export") {
            Task { await checkExportWorkflow() }
            return
        }
        if CommandLine.arguments.contains("--check-recording") {
            Task { await checkRecording() }
            return
        }
        #endif
        #if APP_UPDATES
        updates = AppUpdates()
        #endif
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1160, height: 750),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "screen2gif"
        window.isReleasedWhenClosed = false
        window.delegate = self
        let workspace = NSHostingView(rootView: Workspace(studio: studio, session: session))
        workspace.sizingOptions = [.minSize]
        window.contentView = workspace
        window.contentMinSize = NSSize(width: 960, height: 620)
        window.setContentSize(NSSize(width: 1160, height: 750))
        window.center()
        window.setFrameAutosaveName("StudioWindow")
        studio.window = window
        session.permissionRequired = { [weak self] in self?.showRecordingSetup() }
        NSApp.mainMenu = mainMenu()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        tray.delegate = self
        status.menu = tray
        if let button = status.button { _ = MenuDrop(button: button, studio: studio) }
        phaseObserver = session.$phase.sink { [weak self] phase in
            if phase != .idle { self?.guide?.orderOut(nil); self?.onboarding.dismiss() }
            let symbol = phase == .idle ? "rectangle.dashed.badge.record" :
                (phase == .paused ? "pause.circle.fill" : "record.circle.fill")
            let description = phase == .paused ? "screen2gif paused" : "screen2gif"
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)
                ?? NSImage(systemSymbolName: "record.circle", accessibilityDescription: "screen2gif")
            self?.status.button?.image = image
            self?.status.button?.contentTintColor = phase == .idle ? nil : (phase == .paused ? .systemOrange : .systemRed)
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window.isKeyWindow, self.window.attachedSheet == nil,
                  !(self.window.firstResponder is NSTextView), let project = self.studio.current,
                  self.studio.available, event.modifierFlags.intersection([.command, .control]).isEmpty
            else { return event }
            let playback = self.studio.playback
            if event.modifierFlags.contains(.option) {
                guard !self.studio.cropping, event.keyCode == 123 || event.keyCode == 124 else { return event }
                playback.jumpToCut(forward: event.keyCode == 124)
                return nil
            }
            if self.studio.markup != nil {
                if event.keyCode == 53 { self.studio.toggleMarkup(); return nil }
                if event.keyCode == 51 { self.studio.deleteMark(); return nil }
                if self.studio.selectedMark != nil {
                    let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
                    switch event.keyCode {
                    case 123: self.studio.nudgeMark(x: -step, y: 0, repeating: event.isARepeat); return nil
                    case 124: self.studio.nudgeMark(x: step, y: 0, repeating: event.isARepeat); return nil
                    case 125: self.studio.nudgeMark(x: 0, y: step, repeating: event.isARepeat); return nil
                    case 126: self.studio.nudgeMark(x: 0, y: -step, repeating: event.isARepeat); return nil
                    default: break
                    }
                }
            }
            if self.studio.cropping {
                let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
                let rect = self.studio.cropRect
                switch event.keyCode {
                case 123: self.studio.positionCrop(rect.offsetBy(dx: -step, dy: 0))
                case 124: self.studio.positionCrop(rect.offsetBy(dx: step, dy: 0))
                case 125: self.studio.positionCrop(rect.offsetBy(dx: 0, dy: step))
                case 126: self.studio.positionCrop(rect.offsetBy(dx: 0, dy: -step))
                case 36, 76: self.studio.crop(rect)
                case 53: self.studio.cropping = false
                case 49: playback.toggle()
                default: return event
                }
                return nil
            }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "i": playback.mark(start: true); return nil
            case "o": playback.mark(start: false); return nil
            case "z": playback.toggleZoom(); return nil
            default: break
            }
            switch event.keyCode {
            case 49: playback.toggle(selectionOnly: event.modifierFlags.contains(.shift))
            case 123, 124:
                let count = event.modifierFlags.contains(.shift) ? 10 : 1
                playback.step(event.keyCode == 123 ? -count : count)
            case 115, 119:
                playback.pause()
                playback.seek(event.keyCode == 115 ? 0 : project.timeline.duration)
            case 51: self.studio.edit(.cut)
            default: return event
            }
            return nil
        }
        studio.show()
        let hasFiles = !pendingFiles.isEmpty
        if RecordingOnboarding.shouldWelcome(seen: UserDefaults.standard.bool(forKey: "recordingOnboardingShown"),
            allowed: CGPreflightScreenCaptureAccess(), hasProjects: !studio.projects.isEmpty, openingFiles: hasFiles) {
            showOnboarding()
        }
        UserDefaults.standard.set(true, forKey: "recordingOnboardingShown")
        if hasFiles { studio.importFiles(pendingFiles); pendingFiles = [] }
    }

    func windowWillClose(_ notification: Notification) {
        studio.playback.pause()
        guide?.close()
        onboarding.dismiss()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if session.phase == .idle { studio.show() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        studio.playback.pause()
        studio.rememberPosition()
        studio.preview = nil
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if session.phase != .idle || studio.busy != nil {
            let alert = NSAlert()
            alert.messageText = "Finish the current task before quitting."
            alert.informativeText = "Stop the recording or cancel the current operation first."
            alert.runModal()
            return .terminateCancel
        }
        return .terminateNow
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self
        return entry
    }

    private func captureItems(_ menu: NSMenu) {
        menu.addItem(item("Record Area…", #selector(area), "1"))
        menu.addItem(item("Record Window…", #selector(recordWindow), "2"))
        menu.addItem(item("Record Display…", #selector(display), "3"))
    }

    private func mainMenu() -> NSMenu {
        let bar = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            let entry = NSMenuItem()
            entry.submenu = menu
            bar.addItem(entry)
            return menu
        }
        let app = submenu("screen2gif")
        app.addItem(withTitle: "About screen2gif", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        #if APP_UPDATES
        if let updates { app.addItem(updates.menuItem()) }
        #endif
        app.addItem(item("Settings…", #selector(settings), ","))
        app.addItem(.separator())
        app.addItem(withTitle: "Hide screen2gif", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit screen2gif", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = submenu("File")
        captureItems(file)
        file.addItem(.separator())
        file.addItem(item("Import…", #selector(browse), "o"))
        file.addItem(item("Save Project Copy…", #selector(saveProjectCopy), "s"))
        file.addItem(item("Duplicate Project", #selector(duplicateProject), "D"))
        file.addItem(item("Combine Projects…", #selector(combineProjects)))
        file.addItem(.separator())
        file.addItem(item("Preview GIF…", #selector(previewGIF), "p"))
        file.addItem(item("Copy GIF", #selector(copyGIF), "C"))
        file.addItem(item("Export GIF…", #selector(exportGIF), "e"))
        file.addItem(item("Export MP4…", #selector(exportMP4), "E"))
        file.addItem(item("Export Animated PNG…", #selector(exportPNG)))
        file.addItem(item("Export WebP…", #selector(exportWebP)))
        file.addItem(item("Export Projects…", #selector(exportProjects)))
        file.addItem(.separator())
        file.addItem(item("Copy Current Frame", #selector(copyFrame)))
        file.addItem(item("Save Current Frame…", #selector(saveFrame), "S"))
        file.addItem(item("Export PNG Sequence…", #selector(exportSequence)))
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = submenu("Edit")
        edit.addItem(item("Undo Edit", #selector(undoEdit), "z"))
        edit.addItem(item("Redo Edit", #selector(redoEdit), "Z"))
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(item("Find Project", #selector(findProject), "f"))
        edit.addItem(.separator())
        edit.addItem(item("Show Markup", #selector(markup), "A"))
        edit.addItem(item("Split at Playhead", #selector(split), "b"))
        edit.addItem(item("Trim to Selection", #selector(trim), "t"))
        edit.addItem(item("Shorten Pauses…", #selector(findPauses), "P"))
        edit.addItem(item("Duplicate Selection", #selector(duplicate), "d"))
        edit.addItem(item("Reset Edits", #selector(resetEdits)))
        let timeline = submenu("Timeline")
        timeline.addItem(item("Go to Time…", #selector(goToTime), "g"))
        timeline.addItem(item("Select Range…", #selector(selectRange), "r"))
        timeline.addItem(item("Select Current Frame", #selector(selectFrame), "R"))
        timeline.addItem(item("Hold Current Frame…", #selector(holdFrame), "H"))
        timeline.addItem(.separator())
        timeline.addItem(item("Zoom In", #selector(zoomIn), "+"))
        timeline.addItem(item("Zoom Out", #selector(zoomOut), "-"))
        timeline.addItem(item("Zoom to Selection", #selector(zoomSelection), "F"))
        timeline.addItem(item("Fit Timeline", #selector(fitTimeline), "0"))
        let windows = submenu("Window")
        windows.addItem(item("Show Library", #selector(show), "l"))
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.windowsMenu = windows
        let help = submenu("Help")
        help.addItem(item("screen2gif Help", #selector(openGuide), "?"))
        help.addItem(item("Keyboard Shortcuts", #selector(shortcutGuide), "k"))
        help.addItem(.separator())
        help.addItem(item("Getting Started…", #selector(showOnboarding)))
        help.addItem(item("Screen Recording Setup…", #selector(showRecordingSetup)))
        help.addItem(item("New Sample Project", #selector(newSample)))
        NSApp.helpMenu = help
        return bar
    }

    private var focusedText: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let editing = studio.available && studio.current != nil && !studio.cropping
        switch item.action {
        case #selector(openGuide), #selector(shortcutGuide): return session.phase == .idle
        case #selector(newSample): return studio.canCreateSample
        case #selector(showOnboarding), #selector(showRecordingSetup): return studio.available
        case #selector(NSText.cut(_:)), #selector(NSText.copy(_:)):
            return studio.canCopyMark && window?.isKeyWindow == true
        case #selector(NSText.paste(_:)):
            return studio.canPasteMedia && window?.isKeyWindow == true
        case #selector(findProject):
            return studio.available && studio.current != nil && window?.isKeyWindow == true
        case #selector(previewGIF), #selector(copyGIF), #selector(exportGIF), #selector(exportMP4),
             #selector(exportPNG), #selector(exportSequence):
            return studio.canExport
        case #selector(exportWebP):
            return studio.canExport && studio.mediaEngine == .ffmpeg
        case #selector(copyFrame), #selector(saveFrame):
            return studio.canExportFrame
        case #selector(saveProjectCopy):
            return editing && studio.markup?.drawing != true
        case #selector(goToTime), #selector(selectRange):
            return studio.available && studio.current != nil
        case #selector(selectFrame), #selector(holdFrame):
            return studio.canExportFrame && studio.playback.canSelectFrame
        case #selector(zoomIn): return editing && studio.playback.timelineWindow.canZoomIn
        case #selector(zoomOut), #selector(fitTimeline): return editing && studio.playback.timelineWindow.zoomed
        case #selector(zoomSelection):
            return editing && studio.playback.selection != 0..<studio.playback.timelineWindow.duration
        case #selector(markup):
            item.title = studio.markup == nil ? "Show Markup" : "Hide Markup"
            return editing
        case #selector(undoEdit):
            if let text = focusedText {
                item.title = text.undoManager?.undoMenuItemTitle ?? "Undo"
                return text.undoManager?.canUndo == true
            }
            item.title = "Undo Edit"
            return editing && !studio.undoStack.isEmpty
        case #selector(findPauses): return studio.canFindPauses
        case #selector(redoEdit):
            if let text = focusedText {
                item.title = text.undoManager?.redoMenuItemTitle ?? "Redo"
                return text.undoManager?.canRedo == true
            }
            item.title = "Redo Edit"
            return editing && !studio.redoStack.isEmpty
        case #selector(split):
            return editing && studio.playback.position > 0 &&
                studio.playback.position < (studio.current?.timeline.duration ?? 0)
        case #selector(trim):
            return editing && studio.playback.selection != 0..<(studio.current?.timeline.duration ?? 0)
        case #selector(duplicate):
            item.title = studio.markup == nil ? "Duplicate Selection" : "Duplicate Mark"
            return editing && (studio.markup == nil || studio.selectedMark != nil)
        case #selector(resetEdits), #selector(duplicateProject), #selector(exportProjects): return editing
        case #selector(combineProjects): return editing && studio.projects.count >= 2
        case #selector(area), #selector(recordWindow), #selector(display), #selector(browse),
             #selector(recent(_:)), #selector(settings): return studio.available
        default: return true
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if session.canCancelStart {
            let title = session.phase == .selecting ? "Cancel Selection" : "Cancel Countdown"
            menu.addItem(item(title, #selector(stop)))
        } else if session.active {
            if let summary = session.storage?.summary {
                menu.addItem(withTitle: summary, action: nil, keyEquivalent: "")
                menu.addItem(.separator())
            }
            if let request = session.discardRequest {
                menu.addItem(item(request.wasRecording ? "Resume" : "Keep Take", #selector(keepTake)))
            } else {
                menu.addItem(item(session.phase == .paused ? "Resume" : "Pause", #selector(pause)))
                menu.addItem(item("Split Clip Here", #selector(splitRecording)))
                if session.splitCount > 0 { menu.addItem(item("Undo Last Split", #selector(undoRecordingSplit))) }
                menu.addItem(item("Save and Record Again", #selector(nextTake)))
                menu.addItem(.separator())
                menu.addItem(item("Stop and Preview GIF", #selector(stopAndPreview)))
                menu.addItem(item("Stop and Copy GIF", #selector(stopAndCopy)))
            }
            menu.addItem(item("Stop and Edit", #selector(stop)))
        } else if session.phase == .idle {
            menu.addItem(item("Open screen2gif", #selector(show)))
            menu.addItem(.separator())
            captureItems(menu)
            menu.addItem(item("Import…", #selector(browse)))
            if !studio.projects.isEmpty { menu.addItem(.separator()) }
            for project in studio.projects.prefix(5) {
                let entry = item(project.title, #selector(recent(_:)))
                entry.representedObject = project.id
                menu.addItem(entry)
            }
            menu.addItem(.separator())
            menu.addItem(item("Screen Recording Setup…", #selector(showRecordingSetup)))
            menu.addItem(item("Settings…", #selector(settings)))
            #if APP_UPDATES
            if let updates { menu.addItem(updates.menuItem()) }
            #endif
            menu.addItem(withTitle: "Quit screen2gif", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        } else {
            let status = session.phase == .starting ? "Starting recording…" : "Saving recording…"
            menu.addItem(withTitle: status, action: nil, keyEquivalent: "")
        }
    }

    @objc func recent(_ sender: NSMenuItem) {
        guard studio.available, let id = sender.representedObject as? UUID else { return }
        studio.select(studio.projects.first { $0.id == id })
        studio.show()
    }
    @objc func show() { if session.phase == .idle { studio.showLibrary = true; studio.show() } }
    @objc func openGuide() { showGuide(.guide) }
    @objc func shortcutGuide() { showGuide(.shortcuts) }

    private func showGuide(_ page: QuickGuide.Page) {
        guard session.phase == .idle else { return }
        let panel = guide ?? GuidePanel()
        guide = panel
        let menus = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
        let commands = menus.compactMap { ShortcutGroup.commands(in: $0, target: self) }
        panel.show(page, studio: studio, menus: commands)
    }

    @objc func showOnboarding() {
        guard studio.available else { return }
        onboarding.show(.welcome, sample: { [weak self] in self?.newSample() })
    }
    @objc func showRecordingSetup() {
        guard studio.available else { return }
        onboarding.show(.permission, sample: { [weak self] in self?.newSample() })
    }

    @objc func newSample() {
        guard studio.canCreateSample else { return }
        studio.show()
        studio.createSample()
    }
    @objc func findProject() { studio.findProject() }
    @objc func settings() { if studio.available { studio.show(); studio.settingsOpen = true } }
    @objc func area() { session.select(.area) }
    @objc func recordWindow() { session.select(.window) }
    @objc func display() { session.select(.display) }
    @objc func pause() { session.pause() }
    @objc func keepTake() { session.keepTake() }
    @objc func nextTake() { session.saveAndRecordAgain() }
    @objc func stopAndPreview() { session.stopAndPreview() }
    @objc func stopAndCopy() { session.stopAndCopy() }
    @objc func splitRecording() { session.splitClip() }
    @objc func undoRecordingSplit() { session.undoSplit() }
    @objc func stop() { session.stop() }
    @objc func browse() { studio.browse() }
    // Text fields handle these commands first through the AppKit responder chain.
    @objc func cut(_ sender: Any?) { studio.copyMark(to: .general, cut: true) }
    @objc func copy(_ sender: Any?) { studio.copyMark(to: .general) }
    @objc func paste(_ sender: Any?) { studio.pasteMedia(from: .general) }
    @objc func goToTime() { studio.openTime(.playhead) }
    @objc func selectRange() { studio.openTime(.selection) }
    @objc func selectFrame() { studio.playback.selectFrame() }
    @objc func holdFrame() { studio.openTime(.hold) }
    @objc func zoomIn() { studio.playback.zoom(by: 2) }
    @objc func zoomOut() { studio.playback.zoom(by: 0.5) }
    @objc func zoomSelection() { studio.playback.zoomToSelection() }
    @objc func fitTimeline() { studio.playback.fitTimeline() }
    @objc func saveProjectCopy() {
        if let project = studio.current { studio.saveProjectCopy(project) }
    }

    @objc func duplicateProject() {
        if let project = studio.current { studio.duplicateProject(project) }
    }
    @objc func previewGIF() { studio.export(.previewGIF) }
    @objc func copyGIF() { studio.export(.copyGIF(.general)) }
    @objc func exportGIF() { studio.export(.save(.gif)) }
    @objc func exportMP4() { studio.export(.save(.mp4)) }
    @objc func exportPNG() { studio.export(.save(.png)) }
    @objc func exportWebP() { studio.export(.save(.webp)) }
    @objc func exportProjects() { studio.chooseProjectsForExport() }
    @objc func combineProjects() { studio.chooseProjectsToCombine() }
    @objc func copyFrame() { studio.exportFrame(to: .clipboard(.general)) }
    @objc func saveFrame() { studio.saveFrame() }
    @objc func exportSequence() { studio.exportPNGSequence() }
    @objc func undoEdit() {
        if let text = focusedText { text.undoManager?.undo() }
        else if studio.available { studio.undo() }
    }

    @objc func redoEdit() {
        if let text = focusedText { text.undoManager?.redo() }
        else if studio.available { studio.redo() }
    }
    @objc func markup() { studio.toggleMarkup() }
    @objc func findPauses() { studio.findPauses() }
    @objc func duplicate() {
        guard studio.available else { return }
        if studio.markup != nil { studio.duplicateMark() }
        else { studio.edit(.duplicate) }
    }
    @objc func split() { if studio.available { studio.split() } }
    @objc func trim() { if studio.available { studio.edit(.trim) } }
    @objc func resetEdits() {
        if studio.available, let project = studio.current { studio.replace(Timeline(duration: project.seconds)) }
    }
}

MainActor.assumeIsolated {
    #if DEBUG
    if CommandLine.arguments.contains("--check-selection") { checkSelection() }
    #endif
    let application = NSApplication.shared
    #if APP_UPDATES
    if CommandLine.arguments.contains("--check-updater") { AppUpdates.verifyPackaging() }
    #endif
    let delegate = AppDelegate()
    application.setActivationPolicy(.regular)
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}
