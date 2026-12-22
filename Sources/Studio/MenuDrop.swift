import AppKit

/// Let the status button handle ordinary clicks and accept file drags above it.
final class MenuDrop: NSView {
    weak var studio: Studio?

    init(button: NSStatusBarButton, studio: Studio) {
        self.studio = studio
        super.init(frame: button.bounds)
        autoresizingMask = [.width, .height]
        registerForDraggedTypes([.fileURL])
        button.addSubview(self)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard studio?.available == true, sender.draggingSourceOperationMask.contains(.copy) else { return [] }
        (superview as? NSStatusBarButton)?.highlight(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        (superview as? NSStatusBarButton)?.highlight(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        draggingExited(sender)
        guard let studio, studio.available,
              let files = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                    options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty else { return false }
        studio.importFiles(files)
        return true
    }
}
