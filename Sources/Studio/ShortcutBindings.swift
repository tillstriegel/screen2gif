import Carbon.HIToolbox
import Foundation
import Media

enum CaptureCommand: String, CaseIterable, Codable {
    case area, window, display, pause, split, stopAndCopy

    var title: String {
        switch self {
        case .area: return "Record area"
        case .window: return "Record window"
        case .display: return "Record display"
        case .pause: return "Pause or resume"
        case .split: return "Split clip"
        case .stopAndCopy: return "Stop and copy GIF"
        }
    }

    var defaultShortcut: CaptureShortcut {
        switch self {
        case .area: return CaptureShortcut(code: kVK_ANSI_1)
        case .window: return CaptureShortcut(code: kVK_ANSI_2)
        case .display: return CaptureShortcut(code: kVK_ANSI_3)
        case .pause: return CaptureShortcut(code: kVK_ANSI_P)
        case .split: return CaptureShortcut(code: kVK_ANSI_B, modifiers: 0)
        case .stopAndCopy: return CaptureShortcut(code: kVK_ANSI_C, modifiers: 0)
        }
    }
}

struct CaptureShortcut: Hashable, Codable {
    var code: Int
    var modifiers: Int = controlKey | optionKey | cmdKey

    // Carbon reserves the low byte for the virtual key code. The event ID
    // stays the same when a shortcut moves to another action.
    var eventID: UInt32 { UInt32(modifiers | code) }

    static let numbers = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
                          kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
    static let letters = [kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F,
                          kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L,
                          kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R,
                          kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X,
                          kVK_ANSI_Y, kVK_ANSI_Z]
    static let functions = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
                            kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]

    // Require two modifiers, including Control or Option. Leave typing and
    // the app's Command and Shift-Command shortcuts alone.
    static let combinations = [
        0, controlKey | optionKey, controlKey | shiftKey, controlKey | cmdKey,
        optionKey | shiftKey, optionKey | cmdKey, controlKey | optionKey | shiftKey,
        controlKey | optionKey | cmdKey, controlKey | shiftKey | cmdKey,
        optionKey | shiftKey | cmdKey, controlKey | optionKey | shiftKey | cmdKey
    ]

    static func symbols(_ modifiers: Int) -> String {
        if modifiers == 0 { return "Off" }
        return [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & $0.0 != 0 }.map(\.1).joined()
    }
}

struct ShortcutBindings: Codable, Equatable {
    private var values: [CaptureCommand: CaptureShortcut] = [:]

    subscript(command: CaptureCommand) -> CaptureShortcut {
        get { values[command] ?? command.defaultShortcut }
        set {
            values[command] = newValue == command.defaultShortcut ? nil : newValue
        }
    }

    func active() throws -> [CaptureShortcut: CaptureCommand] {
        var result: [CaptureShortcut: CaptureCommand] = [:]
        for command in CaptureCommand.allCases {
            let shortcut = self[command]
            guard CaptureShortcut.combinations.contains(shortcut.modifiers),
                  (CaptureShortcut.numbers + CaptureShortcut.letters + CaptureShortcut.functions).contains(shortcut.code)
            else { throw MediaError("Choose a supported shortcut for \(command.title).") }
            guard shortcut.modifiers != 0 else { continue }
            if let other = result[shortcut] {
                throw MediaError("Choose different shortcuts for \(other.title) and \(command.title).")
            }
            result[shortcut] = command
        }
        return result
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: "captureShortcuts"),
              let stored = try? JSONDecoder().decode(Self.self, from: data),
              (try? stored.active()) != nil else { return Self() }
        return stored
    }
}
