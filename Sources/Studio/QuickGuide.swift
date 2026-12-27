import SwiftUI

/// A separate panel lets people keep the instructions open beside their edit.
final class GuidePanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 440, height: 580),
                   styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: true)
        title = "screen2gif Help"
        isReleasedWhenClosed = false
        collectionBehavior = [.fullScreenAuxiliary]
        contentMinSize = NSSize(width: 350, height: 320)
        isFloatingPanel = true
        if let screen = NSScreen.main {
            let bounds = screen.visibleFrame.insetBy(dx: 20, dy: 20)
            setFrameTopLeftPoint(NSPoint(x: bounds.maxX - frame.width, y: bounds.maxY))
        }
        setFrameAutosaveName("GuideWindow")
    }

    func show(_ page: QuickGuide.Page, studio: Studio, menus: [ShortcutGroup]) {
        let view = NSHostingView(rootView: QuickGuide(page: page, studio: studio, menus: menus))
        view.sizingOptions = []
        contentView = view
        makeKeyAndOrderFront(nil)
    }

    override func cancelOperation(_ sender: Any?) { close() }
}

struct ShortcutGroup: Identifiable {
    struct Row: Identifiable {
        let action: String
        let keys: String
        var id: String { action }

        init(_ action: String, _ keys: String) {
            self.action = action
            self.keys = keys
        }
    }

    let title: String
    let rows: [Row]
    var note: String?
    var id: String { title }

    func matching(_ query: String) -> Self? {
        if query.isEmpty || title.localizedStandardContains(query) { return self }
        let matches = rows.filter { $0.action.localizedStandardContains(query) || $0.keys.localizedStandardContains(query) }
        return matches.isEmpty ? nil : Self(title: title, rows: matches, note: note)
    }

    // Read the menu shortcuts so a new key assignment also updates Help.
    @MainActor static func commands(in menu: NSMenu, target: AnyObject) -> Self? {
        let rows: [Row] = menu.items.compactMap { item in
            let key = item.keyEquivalent
            let paste = item.action == #selector(NSText.paste(_:))
            guard item.target === target || paste, !key.isEmpty, !item.isHidden else { return nil }
            let flags = item.keyEquivalentModifierMask
            var keys = ""
            if flags.contains(.control) { keys += "⌃" }
            if flags.contains(.option) { keys += "⌥" }
            if flags.contains(.shift) || key != key.lowercased() { keys += "⇧" }
            if flags.contains(.command) { keys += "⌘" }
            return Row(paste ? "Paste media" : item.title, keys + key.uppercased())
        }
        let title = menu.title == "screen2gif" ? "Application" : menu.title
        return rows.isEmpty ? nil : Self(title: title, rows: rows)
    }

    static let editor = ShortcutGroup(title: "In the editor", rows: [
        Row("Play or pause", "Space"), Row("Play selection", "⇧Space"),
        Row("Step one frame", "← →"), Row("Step ten frames", "⇧← ⇧→"),
        Row("Jump to a cut", "⌥← ⌥→"), Row("Go to start or end", "Home / End"),
        Row("Set selection start or end", "I / O"), Row("Cut selection", "Delete"),
        Row("Toggle timeline zoom", "Z")
    ])

    static let markup = ShortcutGroup(title: "Markup and crop", rows: [
        Row("Move one pixel", "Arrow keys"), Row("Move ten pixels", "⇧Arrows"),
        Row("Cut mark", "⌘X"), Row("Copy mark", "⌘C"), Row("Paste mark into selection", "⌘V"),
        Row("Delete selected mark", "Delete"), Row("Apply crop", "Return"),
        Row("Exit markup or cancel crop", "Esc")
    ])

    static let preview = ShortcutGroup(title: "GIF preview", rows: [
        Row("Play or pause GIF", "Space"), Row("Step one GIF frame", "← →"),
        Row("Copy GIF", "⌘C"), Row("Save new GIF", "Return"), Row("Close preview", "Esc")
    ])

    static let area = ShortcutGroup(title: "Area selection", rows: [
        Row("Move area", "Arrow keys"), Row("Resize area", "⌘Arrows"),
        Row("Resize from center", "⌥⌘Arrows"), Row("Start recording", "Return"),
        Row("Cancel selection", "Esc")
    ], note: "Hold Shift to move or resize by ten points.")
}

struct QuickGuide: View {
    enum Page { case guide, shortcuts }

    @State var page: Page
    @ObservedObject var studio: Studio
    let menus: [ShortcutGroup]
    @State private var search = ""
    @State private var keys = CaptureKey.choices()
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            Picker("Help", selection: $page) {
                Text("Quick guide").tag(Page.guide)
                Text("Keyboard shortcuts").tag(Page.shortcuts)
            }.labelsHidden().pickerStyle(.segmented).padding(16)
            Divider()
            if page == .guide {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        topic("Start with a sample", "play.rectangle",
                              "Choose Help → New Sample Project. Play the six-second postcard and click Markup to edit its captions.")
                        topic("Make a recording", "record.circle",
                              "Choose Area, Window or Display. Click the scissors to start a new clip. Stop to edit, or open the … menu to preview or copy a GIF with your default preset.")
                        topic("Choose what to keep", "scissors",
                              "Move the playhead and press I for the start and O for the end. Check with Shift-Space. Trim keeps the selection. Delete removes it.")
                        topic("Hide a detail", "rectangle.fill",
                              "In Markup, draw a Cover over the detail. Check its timing, then preview the GIF before sharing. A project copy includes the original, uncovered recording.")
                        topic("Show a shortcut", "keyboard",
                              "In Markup, add a caption. Click ⇧ and ⌘, then type E to show ⇧⌘E. Use More for arrows and other keys.")
                        topic("Share the result", "square.and.arrow.up",
                              "Choose Timeline or Selection, then Preview. Copy the GIF or save it from the preview. To make a smaller GIF, reduce the width or set a size limit.")
                        topic("Keep an editable copy", "folder",
                              "Edits save in the library. Use File → Save Project Copy to take the movie and edits to another Mac.")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                }.textSelection(.enabled)
            } else {
                shortcuts
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for: NSTextInputContext.keyboardSelectionDidChangeNotification)) { _ in
            keys = CaptureKey.choices()
        }
    }

    private func topic(_ title: String, _ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(Color.studio).frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var shortcuts: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let groups = ([.editor, .markup, .preview, .area] + menus + [globalShortcuts]).compactMap { $0.matching(query) }
        return VStack(spacing: 0) {
            HStack {
                TextField("Find a shortcut", text: $search)
                    .textFieldStyle(.roundedBorder).focused($searching)
                if !search.isEmpty {
                    Button { search = ""; searching = true } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
                }
            }.padding(16).onAppear { searching = true }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if groups.isEmpty { Text("No matching shortcuts").foregroundStyle(.secondary) }
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.title).font(.headline).accessibilityAddTraits(.isHeader)
                            if let note = group.note { Text(note).font(.callout).foregroundStyle(.secondary) }
                            Divider()
                            ForEach(group.rows) { row in
                                HStack {
                                    Text(row.action)
                                    Spacer()
                                    Text(row.keys).foregroundStyle(.secondary)
                                }.accessibilityElement(children: .combine)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 20)
            }.id(query)
        }
    }

    private var globalShortcuts: ShortcutGroup {
        let title = studio.globalKeys ? "Global recording shortcuts" : "Global recording shortcuts (off)"
        let rows = CaptureCommand.allCases.map { command in
            let shortcut = studio.bindings[command]
            let name = keys.first { $0.id == shortcut.code }?.name ?? ""
            let label = shortcut.modifiers == 0 ? "Off" : CaptureShortcut.symbols(shortcut.modifiers) + name
            return ShortcutGroup.Row(command.title, label)
        }
        let note = studio.globalKeys ? "Press a recording shortcut again to stop." : "Turn these on in Settings → Shortcuts."
        return ShortcutGroup(title: title, rows: rows, note: note)
    }
}
