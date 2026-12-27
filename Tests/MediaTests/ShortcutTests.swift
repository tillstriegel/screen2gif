import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import Studio

struct ShortcutTests {
    @Test @MainActor func guideListsVisibleAppCommandsAndFindsKeys() throws {
        let target = NSObject()
        let menu = NSMenu(title: "File")
        for (title, key) in [("Copy GIF", "C"), ("Export GIF", "e"), ("Hidden", "b"), ("Other", "t"), ("No key", "")] {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: key)
            if title != "Other" { item.target = target }
            item.isHidden = title == "Hidden"
            menu.addItem(item)
        }
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let group = try #require(ShortcutGroup.commands(in: menu, target: target))
        #expect(group.rows.map(\.keys) == ["⇧⌘C", "⌘E", "⌘V"])
        #expect(group.matching("file")?.rows.count == 3)
        #expect(group.matching("gif")?.rows.map(\.action) == ["Copy GIF", "Export GIF"])
        #expect(group.matching("⌘v")?.rows.first?.action == "Paste media")
        #expect(group.matching("unrelated") == nil)
    }

    @Test func defaultsAndCustomShortcutsRoundTrip() throws {
        var bindings = ShortcutBindings()
        #expect(bindings[.area].code == kVK_ANSI_1)
        #expect(bindings[.window].code == kVK_ANSI_2)
        #expect(bindings[.display].code == kVK_ANSI_3)
        #expect(bindings[.pause].code == kVK_ANSI_P)
        #expect(bindings[.split].modifiers == 0)
        #expect(bindings[.stopAndCopy].modifiers == 0)
        #expect(try bindings.active().count == 4)
        bindings[.area] = CaptureShortcut(code: kVK_F3, modifiers: optionKey | shiftKey)
        bindings[.window].modifiers = 0
        let saved = try JSONEncoder().encode(bindings)
        let loaded = try JSONDecoder().decode(ShortcutBindings.self, from: saved)
        #expect(loaded == bindings)
        #expect(try loaded.active().count == 3)
        #expect(try loaded.active()[bindings[.area]] == .area)
        bindings[.split] = CaptureShortcut(code: kVK_F4, modifiers: optionKey | shiftKey)
        bindings[.stopAndCopy] = CaptureShortcut(code: kVK_F5, modifiers: optionKey | shiftKey)
        let updated = try JSONDecoder().decode(ShortcutBindings.self, from: JSONEncoder().encode(bindings))
        #expect(try updated.active()[bindings[.split]] == .split)
        #expect(try updated.active()[bindings[.stopAndCopy]] == .stopAndCopy)
        bindings[.stopAndCopy] = bindings[.split]
        #expect(throws: (any Error).self) { try bindings.active() }
    }

    @Test func duplicateAndInvalidCombinationsAreRejected() {
        var bindings = ShortcutBindings()
        bindings[.pause] = bindings[.area]
        #expect(throws: (any Error).self) { try bindings.active() }
        bindings[.pause] = CaptureShortcut(code: kVK_ANSI_Q, modifiers: cmdKey)
        #expect(throws: (any Error).self) { try bindings.active() }
        bindings[.pause] = CaptureShortcut(code: kVK_ANSI_X, modifiers: shiftKey | cmdKey)
        #expect(throws: (any Error).self) { try bindings.active() }
        bindings[.pause] = CaptureShortcut(code: -1)
        #expect(throws: (any Error).self) { try bindings.active() }
    }

    @Test func everySelectableKeyHasADistinctEventID() {
        var ids = Set<UInt32>()
        for key in CaptureShortcut.numbers + CaptureShortcut.letters + CaptureShortcut.functions {
            for modifiers in CaptureShortcut.combinations where modifiers != 0 {
                let shortcut = CaptureShortcut(code: key, modifiers: modifiers)
                #expect(ids.insert(shortcut.eventID).inserted)
            }
        }
        #expect(ids.count == 480)
    }

    @Test func aSystemConflictPreservesAllPreviousRegistrations() throws {
        struct Conflict: Error {}
        var registered = RegisteredShortcuts()
        var active = Set<CaptureShortcut>()
        func register(_ key: CaptureShortcut, _ command: CaptureCommand) -> RegisteredShortcuts.Token {
            #expect(active.insert(key).inserted)
            return RegisteredShortcuts.Token { active.remove(key) }
        }
        let original = ShortcutBindings()
        try registered.replace(with: original, register: register)
        let before = active
        var edited = original
        edited[.display].code = kVK_F1
        edited[.pause].code = kVK_F2
        var count = 0
        #expect(throws: Conflict.self) {
            try registered.replace(with: edited) { key, command in
                count += 1
                if count == 2 { throw Conflict() }
                return register(key, command)
            }
        }
        #expect(active == before)
        #expect(registered.command(for: original[.pause].eventID) == .pause)
        #expect(registered.command(for: edited[.display].eventID) == nil)

        edited[.area] = original[.window]
        edited[.window] = original[.area]
        edited[.pause].modifiers = 0
        try registered.replace(with: edited, register: register)
        #expect(registered.command(for: original[.area].eventID) == .window)
        #expect(registered.command(for: original[.pause].eventID) == nil)
        #expect(active == Set(try edited.active().keys))
        registered = RegisteredShortcuts()
        #expect(active.isEmpty)
    }
}
