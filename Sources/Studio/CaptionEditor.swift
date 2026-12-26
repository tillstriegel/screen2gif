import SwiftUI

struct CaptionEditor: View {
    @ObservedObject var studio: Studio
    let draft: CaptionDraft
    @State private var text = ""
    @FocusState private var focused: Bool
    private var adding: Bool { draft.mark.ranges.isEmpty }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(adding ? "Add caption" : "Edit caption").font(.headline)
            TextField("Caption text", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...5).focused($focused)
            HStack(spacing: 6) {
                Text("Insert key").foregroundStyle(.secondary).fixedSize()
                Spacer(minLength: 0)
                modifierKey("⌃", name: "Control")
                modifierKey("⌥", name: "Option")
                modifierKey("⇧", name: "Shift")
                modifierKey("⌘", name: "Command")
                Menu("More") {
                    Button("Return  ↩") { insert("↩") }
                    Button("Tab  ⇥") { insert("⇥") }
                    Button("Delete  ⌫") { insert("⌫") }
                    Button("Escape  ⎋") { insert("⎋") }
                    Divider()
                    Button("Left  ←") { insert("←") }
                    Button("Right  →") { insert("→") }
                    Button("Up  ↑") { insert("↑") }
                    Button("Down  ↓") { insert("↓") }
                }.fixedSize().accessibilityLabel("Insert another key symbol")
            }
            Text("Press ⌥Return for a new line. Text scales to fit.").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { studio.captionDraft = nil }.keyboardShortcut(.cancelAction)
                Button(adding ? "Add caption" : "Save") {
                    var mark = draft.mark
                    mark.text = trimmed
                    studio.captionDraft = nil
                    studio.saveMark(mark, during: draft.range)
                }.keyboardShortcut(.defaultAction).disabled(trimmed.isEmpty)
            }
        }.padding(20).frame(width: 388)
            .background(Color(nsColor: .windowBackgroundColor))
            .onAppear { text = adding ? "" : draft.mark.text; focused = true }
    }

    private func modifierKey(_ symbol: String, name: String) -> some View {
        Button { insert(symbol) } label: {
            Text(symbol).font(.system(size: 15, weight: .medium)).frame(minWidth: 16)
        }
        .help("Insert \(name)").accessibilityLabel("Insert \(name)")
    }

    private func insert(_ symbol: String) {
        // Each button click is a separate edit, even between two runs of typing.
        if let editor = studio.window?.attachedSheet?.firstResponder as? NSTextView {
            editor.breakUndoCoalescing()
            editor.insertText(symbol, replacementRange: editor.selectedRange())
            editor.breakUndoCoalescing()
        } else {
            text.append(symbol)
            focused = true
        }
    }
}
