import SwiftUI

struct ShortcutPreferences: View {
    @ObservedObject var studio: Studio
    @State private var keys = Key.choices()

    var body: some View {
        Section {
            Toggle("Use global shortcuts", isOn: Binding(get: { studio.globalKeys }, set: studio.setGlobalKeys))
            Text("Start a capture from any app. Press a recording shortcut again to stop.")
                .font(.caption).foregroundStyle(.secondary)
        }

        Section {
            ForEach(CaptureCommand.allCases, id: \.self) { command in
                HStack {
                    Text(command.title)
                    Spacer()
                    Picker("\(command.title) modifiers", selection: binding(command, \.modifiers)) {
                        ForEach(CaptureShortcut.combinations, id: \.self) { modifiers in
                            Text(CaptureShortcut.symbols(modifiers)).tag(modifiers)
                        }
                    }.labelsHidden().frame(width: 105, alignment: .trailing)
                    Picker("\(command.title) key", selection: binding(command, \.code)) {
                        ForEach(keys) { key in Text(key.name).tag(key.id) }
                    }.labelsHidden().frame(width: 70, alignment: .trailing)
                }
            }
            if let issue = studio.shortcutIssue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Button("Restore Default Shortcuts") {
                studio.setShortcuts(ShortcutBindings(), enabled: studio.globalKeys)
            }.disabled(studio.bindings == ShortcutBindings() && studio.shortcutIssue == nil)
        } footer: {
            Text("In screen2gif, use ⌘1, ⌘2 or ⌘3 for area, window or display capture.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSTextInputContext.keyboardSelectionDidChangeNotification)) { _ in
            keys = Key.choices()
        }
    }

    private func binding(_ command: CaptureCommand, _ path: WritableKeyPath<CaptureShortcut, Int>) -> Binding<Int> {
        Binding {
            studio.bindings[command][keyPath: path]
        } set: { value in
            var proposed = studio.bindings
            proposed[command][keyPath: path] = value
            let allOff = CaptureCommand.allCases.allSatisfy { proposed[$0].modifiers == 0 }
            studio.setShortcuts(proposed, enabled: studio.globalKeys && !allOff)
        }
    }

    private struct Key: Identifiable {
        let id: Int
        let name: String

        static func choices() -> [Key] {
            // Translate the physical key with the current layout. These events
            // are never posted, and the app does not listen for keystrokes.
            func key(_ code: Int, fallback: String) -> Key {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                            isARepeat: false, keyCode: UInt16(code))
                let name = event?.characters(byApplyingModifiers: [])?.uppercased() ?? ""
                return Key(id: code, name: name.isEmpty ? fallback : name)
            }
            let numbers = CaptureShortcut.numbers.enumerated().map { key($0.element, fallback: String($0.offset)) }
            let letters = zip(CaptureShortcut.letters, "ABCDEFGHIJKLMNOPQRSTUVWXYZ").map { key($0, fallback: String($1)) }
            let functions = CaptureShortcut.functions.enumerated().map { Key(id: $0.element, name: "F\($0.offset + 1)") }
            return numbers + letters.sorted { $0.name < $1.name } + functions
        }
    }
}
