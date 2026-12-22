import SwiftUI
import Media
import ScreenCaptureKit

enum CaptureMode: String, CaseIterable {
    case area = "Area", window = "Window", display = "Display"
    var icon: String {
        switch self {
        case .area: "viewfinder"
        case .window: "macwindow"
        case .display: "display"
        }
    }
}

class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class SelectionPanel: OverlayPanel {
    // Cover the menu bar and Dock too, including on secondary displays.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class SelectionPanels {
    private var panels: [NSPanel] = []
    private var monitor: Any?

    func show(_ content: SCShareableContent?, mode: CaptureMode, options: CaptureOptions,
              requestWindows: @escaping (CaptureOptions) -> Void,
              choose: @escaping (CaptureTarget?, CaptureOptions) -> Void) {
        let windows = (content?.windows ?? []).filter {
            $0.windowLayer == 0 && $0.isOnScreen && $0.frame.width > 30 && $0.frame.height > 30 &&
            $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier
        }
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            else { continue }
            let panel = SelectionPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = NSColor.black.withAlphaComponent(0.02)
            panel.ignoresMouseEvents = false
            panel.isMovable = false
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.acceptsMouseMovedEvents = true
            panel.isReleasedWhenClosed = false
            let surface = SelectionSurface(frame: CGRect(origin: .zero, size: screen.frame.size),
                                           displayOrigin: CGDisplayBounds(id).origin, windows: windows,
                                           mode: mode, options: options, key: "selection-\(id)")
            surface.chooseArea = { area, settings in choose(.area(id, area), settings) }
            surface.choose = choose
            if content == nil { surface.requestWindows = requestWindows }
            panel.contentView = surface
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            if screen.frame.contains(NSEvent.mouseLocation) { panel.makeKey() }
            panels.append(panel)
        }
        guard !panels.isEmpty else { choose(nil, options); return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { choose(nil, options); return nil }
            if (123...126).contains(event.keyCode), !(event.window?.firstResponder is NSTextView) {
                let panel = self?.panels.first { $0.frame.contains(NSEvent.mouseLocation) }
                (panel?.contentView as? SelectionSurface)?.nudge(event)
                return nil
            }
            return event
        }
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panels.forEach { $0.orderOut(nil) }
        panels = []
    }
}

/// The panel's content view owns the entire drag, including the clear part of a selection.
/// Only the small toolbar is hosted in SwiftUI.
final class SelectionSurface: NSView {
    private let displayOrigin: CGPoint
    private let windows: [SCWindow]
    private let key: String?
    private var start: CGPoint?
    private var initial = CGRect.zero
    private var hovered: SCWindow?
    private var mode: CaptureMode
    private var options: CaptureOptions
    private var locked = false
    private(set) var rect = CGRect.zero
    private var toolbar: NSHostingView<SelectionToolbar>!
    var requestWindows: ((CaptureOptions) -> Void)?
    var chooseArea: ((CGRect, CaptureOptions) -> Void)?
    var choose: ((CaptureTarget?, CaptureOptions) -> Void)?

    init(frame: CGRect, displayOrigin: CGPoint, windows: [SCWindow], mode: CaptureMode,
         options: CaptureOptions, key: String?) {
        self.displayOrigin = displayOrigin
        self.windows = windows
        self.mode = mode
        self.options = options
        self.key = key
        super.init(frame: frame)
        if let key, let saved = UserDefaults.standard.string(forKey: key) {
            let previous = NSRectFromString(saved)
            if bounds.contains(previous), previous.width >= 16, previous.height >= 16 { rect = previous }
        }
        toolbar = NSHostingView(rootView: controls)
        toolbar.sizingOptions = [.intrinsicContentSize]
        addSubview(toolbar)
        refresh()
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var region: CGRect {
        switch mode {
        case .area: return rect
        case .display: return bounds
        case .window:
            guard let hovered else { return .zero }
            return hovered.frame.offsetBy(dx: -displayOrigin.x, dy: -displayOrigin.y).integral.intersection(bounds)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
        addCursorRect(toolbar.frame, cursor: .arrow)
    }

    override func draw(_ dirtyRect: NSRect) {
        // Never leave a zero-alpha hole that WindowServer can pass clicks through.
        NSColor.black.withAlphaComponent(0.02).setFill()
        bounds.fill(using: .copy)
        let area = region
        let shade = NSBezierPath(rect: bounds)
        shade.windingRule = .evenOdd
        if !area.isEmpty { shade.append(NSBezierPath(rect: area)) }
        NSColor.black.withAlphaComponent(0.48).setFill()
        shade.fill()
        guard !area.isEmpty else { return }
        NSColor.systemMint.setStroke()
        let border = NSBezierPath(rect: area.insetBy(dx: 1, dy: 1))
        border.lineWidth = 2
        border.stroke()
        guard mode == .area else { return }
        NSColor.white.setFill()
        for x in [area.minX, area.maxX] {
            for y in [area.minY, area.maxY] {
                NSBezierPath(ovalIn: CGRect(x: x-5, y: y-5, width: 10, height: 10)).fill()
            }
        }
    }

    private func window(at point: CGPoint) -> SCWindow? {
        let global = CGPoint(x: point.x + displayOrigin.x, y: point.y + displayOrigin.y)
        return windows.first { $0.frame.contains(global) }
    }

    override func mouseMoved(with event: NSEvent) {
        guard mode == .window else { return }
        let target = window(at: convert(event.locationInWindow, from: nil))
        if target?.windowID != hovered?.windowID { hovered = target; refresh() }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(nil)
        begin(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        drag(to: convert(event.locationInWindow, from: nil), flags: event.modifierFlags)
    }

    override func mouseUp(with event: NSEvent) {
        end(at: convert(event.locationInWindow, from: nil), flags: event.modifierFlags)
    }

    func begin(at point: CGPoint) {
        start = point
        initial = rect
    }

    func drag(to point: CGPoint, flags: NSEvent.ModifierFlags) {
        guard let start, mode == .area else { return }
        rect = Area.drag(previous: initial, from: start, to: point,
                         in: bounds, locked: locked, square: flags.contains(.shift))
        toolbar.isHidden = true
        needsDisplay = true
    }

    func end(at point: CGPoint, flags: NSEvent.ModifierFlags) {
        guard start != nil else { return }
        drag(to: point, flags: flags)
        start = nil
        toolbar.isHidden = false
        switch mode {
        case .area: break
        case .window:
            hovered = window(at: point)
            if let hovered {
                if flags.contains(.option) { rect = region; mode = .area }
                else { choose?(.window(hovered), options); return }
            }
        case .display: record(); return
        }
        refresh()
    }

    private func record() {
        guard region.width >= 16, region.height >= 16 else { return }
        if mode == .area, let key { UserDefaults.standard.set(NSStringFromRect(rect), forKey: key) }
        chooseArea?(region, options)
    }

    private func binding<T>(_ path: ReferenceWritableKeyPath<SelectionSurface, T>) -> Binding<T> {
        let fallback = self[keyPath: path]
        return Binding(get: { [weak self] in self?[keyPath: path] ?? fallback },
                       set: { [weak self] value in
                           self?[keyPath: path] = value
                           self?.refresh()
                       })
    }

    private var controls: SelectionToolbar {
        let modeBinding = Binding<CaptureMode>(get: { [weak self] in self?.mode ?? .area }, set: { [weak self] mode in
            guard let self else { return }
            if mode == .window, let requestWindows {
                requestWindows(options)
            } else {
                self.mode = mode
                refresh()
            }
        })
        return SelectionToolbar(mode: modeBinding, options: binding(\.options), rect: binding(\.rect),
                         locked: binding(\.locked), bounds: bounds, region: region,
                         windowName: hovered?.owningApplication?.applicationName,
                         record: { [weak self] in self?.record() },
                         cancel: { [weak self] in
                             guard let self else { return }
                             self.choose?(nil, self.options)
                         })
    }

    private func refresh() {
        needsDisplay = true
        toolbar.rootView = controls
        let size = toolbar.intrinsicContentSize
        let top = mode == .area && rect.maxY > bounds.height - 135 && rect.minY > 145
        toolbar.frame = CGRect(x: bounds.midX - size.width / 2, y: (top ? 96 : bounds.height - 86) - size.height / 2,
                               width: size.width, height: size.height).integral
        toolbar.layoutSubtreeIfNeeded()
        window?.invalidateCursorRects(for: self)
    }

    func nudge(_ event: NSEvent) {
        guard mode == .area, !rect.isEmpty else { return }
        let flags = event.modifierFlags
        let step: CGFloat = flags.contains(.shift) ? 10 : 1
        let dx = event.keyCode == 123 ? -step : (event.keyCode == 124 ? step : 0)
        let dy = event.keyCode == 126 ? -step : (event.keyCode == 125 ? step : 0)
        var next = rect
        if flags.contains(.command) {
            next.size.width += dx
            next.size.height += dy
            if locked {
                let ratio = rect.width / rect.height
                if dx == 0 { next.size.width = (next.height * ratio).rounded() }
                else { next.size.height = (next.width / ratio).rounded() }
            }
            if flags.contains(.option) {
                next.origin.x = (rect.midX - next.size.width / 2).rounded()
                next.origin.y = (rect.midY - next.size.height / 2).rounded()
            }
        } else { next = rect.offsetBy(dx: dx, dy: dy) }
        if next.size.width >= 16 && next.size.height >= 16 && bounds.contains(next) { rect = next; refresh() }
    }
}

private struct SelectionToolbar: View {
    @Binding var mode: CaptureMode
    @Binding var options: CaptureOptions
    @Binding var rect: CGRect
    @Binding var locked: Bool
    let bounds: CGRect
    let region: CGRect
    let windowName: String?
    let record: () -> Void
    let cancel: () -> Void

    private var hint: String {
        switch mode {
        case .area: return rect.isEmpty ? "Drag to select an area" : "Move the area or drag a corner to resize"
        case .display: return "Click to record this display"
        case .window: return "Click to record or Option-click for an area · " + (windowName ?? "Choose a window")
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            Text(hint).font(.headline)
            HStack(spacing: 14) {
                Picker("", selection: $mode) {
                    ForEach(CaptureMode.allCases, id: \.self) { item in
                        Image(systemName: item.icon).tag(item).help(item.rawValue)
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 136)
                if mode == .area && !rect.isEmpty {
                    dimension(\.width)
                    Text("×")
                    dimension(\.height)
                    Toggle(isOn: $locked) {
                        Image(systemName: locked ? "lock" : "lock.open")
                    }.toggleStyle(.button).help("Lock aspect ratio")
                }
                Toggle(isOn: $options.cursor) { Image(systemName: "cursorarrow") }
                    .toggleStyle(.button).help("Show pointer")
                Toggle(isOn: $options.clicks) { Image(systemName: "cursorarrow.click.2") }
                    .toggleStyle(.button).help("Highlight clicks")
                if mode != .window {
                    Button("Record") { record() }.buttonStyle(.borderedProminent).tint(.red)
                        .disabled(region.width < 16 || region.height < 16)
                        .keyboardShortcut(.return, modifiers: [])
                }
                Button { cancel() } label: { Image(systemName: "xmark") }
                    .help("Cancel (Esc)")
            }
        }.padding(16).background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 18))
            .environment(\.colorScheme, .dark)
            .fixedSize()
    }

    private func dimension(_ path: WritableKeyPath<CGSize, CGFloat>) -> some View {
        TextField("", value: Binding(get: { Int(rect.size[keyPath: path]) }, set: { value in
            guard value >= 16, !rect.isEmpty else { return }
            var size = rect.size
            if locked {
                let ratio = CGFloat(value) / size[keyPath: path]
                size = CGSize(width: (size.width * ratio).rounded(), height: (size.height * ratio).rounded())
            }
            size[keyPath: path] = CGFloat(value)
            guard size.width <= bounds.width && size.height <= bounds.height else { return }
            rect = CGRect(x: min(rect.minX, bounds.width - size.width), y: min(rect.minY, bounds.height - size.height),
                          width: size.width, height: size.height)
        }), formatter: NumberFormatter()).frame(width: 54).monospacedDigit()
    }
}
