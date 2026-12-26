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
                                           mode: mode, options: options, key: "selection-\(id)",
                                           displayScale: screen.backingScaleFactor)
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
    private let displayScale: CGFloat
    private let windows: [SCWindow]
    private let key: String?
    private var start: CGPoint?
    private var initial = CGRect.zero
    private var hovered: SCWindow?
    private var mode: CaptureMode
    private var options: CaptureOptions
    private var pins: AreaPins
    var aspect = FrameAspect.free
    private(set) var rect = CGRect.zero
    private var toolbar: NSHostingView<SelectionToolbar>!
    var requestWindows: ((CaptureOptions) -> Void)?
    var chooseArea: ((CGRect, CaptureOptions) -> Void)?
    var choose: ((CaptureTarget?, CaptureOptions) -> Void)?

    init(frame: CGRect, displayOrigin: CGPoint, windows: [SCWindow], mode: CaptureMode,
         options: CaptureOptions, key: String?, displayScale: CGFloat = 1) {
        self.displayOrigin = displayOrigin
        self.displayScale = displayScale
        self.windows = windows
        self.mode = mode
        self.options = options
        self.key = key
        pins = AreaPins(display: key)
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
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A restored area has dimension fields. Leave the arrow keys on
        // the selection until the user clicks a field.
        window?.initialFirstResponder = self
    }

    private var region: CGRect {
        switch mode {
        case .area: return rect
        case .display: return bounds
        case .window:
            guard let hovered else { return .zero }
            return hovered.frame.offsetBy(dx: -displayOrigin.x, dy: -displayOrigin.y).integral.intersection(bounds)
        }
    }

    private var resolution: String {
        let size = options.pixelSize(for: region.size, displayScale: displayScale)
        return "\(Int(size.width)) × \(Int(size.height)) px"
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
        NSColor.black.withAlphaComponent(0.5).setStroke()
        for grip in Area.grips(in: area) {
            let path = NSBezierPath(roundedRect: grip, xRadius: 4, yRadius: 4)
            path.fill()
            path.stroke()
        }
        if start != nil { drawResolution(near: area) }
    }

    private func drawResolution(near area: CGRect) {
        let label = NSAttributedString(string: resolution, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        let size = label.size()
        let x = min(bounds.width - size.width - 26, max(6, area.midX - size.width / 2 - 10))
        let y = area.minY > 42 ? area.minY - 38 : min(area.maxY + 10, bounds.height - 36)
        let box = CGRect(x: x, y: y, width: size.width + 20, height: 28).integral
        NSColor.black.withAlphaComponent(0.82).setFill()
        NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
        label.draw(at: CGPoint(x: box.minX + 10, y: (box.midY - size.height / 2).rounded()))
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
        window?.makeFirstResponder(self)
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
        let ratio = aspect.ratio ?? (flags.contains(.shift) ? 1 : nil)
        rect = Area.drag(previous: initial, from: start, to: point, in: bounds, ratio: ratio)
        toolbar.isHidden = true
        needsDisplay = true
    }

    func end(at point: CGPoint, flags: NSEvent.ModifierFlags) {
        guard start != nil else { return }
        drag(to: point, flags: flags)
        start = nil
        toolbar.isHidden = false
        switch mode {
        case .area:
            if rect.isEmpty { aspect = .free }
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
        let sizes = CaptureSize.choices(in: bounds.size, options: options, displayScale: displayScale)
        return SelectionToolbar(mode: modeBinding, options: binding(\.options), rect: binding(\.rect),
                         aspect: binding(\.aspect), pins: binding(\.pins), sizes: sizes,
                         bounds: bounds, region: region, resolution: resolution,
                         windowName: hovered?.owningApplication?.applicationName,
                         chooseArea: { [weak self] area in
                             guard let self, bounds.contains(area), area.width >= 16, area.height >= 16 else { return }
                             rect = area
                             if aspect.ratio != nil { aspect = .locked(to: area.size) }
                             refresh()
                         },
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
        // A field can commit its value during SwiftUI layout, when the
        // hosting view has no intrinsic size yet. Keep the last frame.
        guard size.width > 0, size.height > 0 else { return }
        let limit = max(0, bounds.height - size.height)
        let margin = min(44, limit / 2)
        var y = limit - margin
        if mode == .area && !rect.isEmpty {
            // Prefer a gap below or above. For a full-height selection,
            // put the toolbar inside the area, clear of the bottom handle.
            if rect.maxY + 16 <= limit {
                y = max(y, rect.maxY + 8)
            } else if rect.minY >= size.height + 16 {
                y = min(margin, rect.minY - size.height - 8)
            } else if rect.height >= size.height + 16 {
                y = min(y, rect.maxY - size.height - 8)
            }
        }
        toolbar.frame = CGRect(x: bounds.midX - size.width / 2, y: y, width: size.width, height: size.height).integral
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
            let dimension: WritableKeyPath<CGSize, CGFloat> = dx == 0 ? \.height : \.width
            next.size = aspect.resizing(rect.size, dimension, to: rect.size[keyPath: dimension] + dx + dy)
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
    @Binding var aspect: FrameAspect
    @Binding var pins: AreaPins
    let sizes: [CaptureSize]
    let bounds: CGRect
    let region: CGRect
    let resolution: String
    let windowName: String?
    let chooseArea: (CGRect) -> Void
    let record: () -> Void
    let cancel: () -> Void

    private var hint: String {
        switch mode {
        case .area:
            if rect.isEmpty { return "Drag an area or choose a size" }
            return bounds.width < 440 ? resolution : "\(resolution)   ·   Drag an edge to resize"
        case .display: return "\(resolution)   ·   Click to record this display"
        case .window: return "Click to record or Option-click for an area · " + (windowName ?? "Choose a window")
        }
    }

    private var dimensions: some View {
        let compact = bounds.width < 360
        return HStack(spacing: compact ? 4 : 7) {
            dimension(\.width)
            Text("×")
            dimension(\.height)
            Text("pt").foregroundStyle(.secondary)
            AspectMenu(aspect: $aspect, rect: $rect, bounds: bounds.size).frame(width: compact ? 132 : 154)
        }.fixedSize()
    }

    var body: some View {
        let selected = mode == .area && !rect.isEmpty
        let narrow = bounds.width < 800
        let small = bounds.width < 460
        VStack(spacing: 12) {
            Text(hint).font(.headline).lineLimit(1).frame(maxWidth: bounds.width - 44)
            if selected && narrow { dimensions }
            HStack(spacing: small ? 4 : 10) {
                Picker("Capture mode", selection: $mode) {
                    ForEach(CaptureMode.allCases, id: \.self) { item in
                        Image(systemName: item.icon).tag(item).accessibilityLabel(item.rawValue).help(item.rawValue)
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(width: small ? 84 : 106)
                if mode == .area {
                    AreaPresets(pins: $pins, sizes: sizes, rect: rect, bounds: bounds, choose: chooseArea)
                }
                if selected && !narrow { dimensions }
                Toggle(isOn: $options.cursor) { Image(systemName: "cursorarrow") }
                    .toggleStyle(.button).accessibilityLabel("Show pointer").help("Show pointer")
                Toggle(isOn: $options.clicks) { Image(systemName: "cursorarrow.click.2") }
                    .toggleStyle(.button).accessibilityLabel("Highlight clicks").help("Highlight clicks")
                if mode != .window {
                    Button("Record") { record() }.buttonStyle(.borderedProminent).tint(.red)
                        .disabled(region.width < 16 || region.height < 16)
                        .keyboardShortcut(.return, modifiers: [])
                }
                Button { cancel() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Cancel").help("Cancel (Esc)")
            }
        }.controlSize(small ? .small : .regular)
            .padding(small ? 12 : 16).background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 18))
            .environment(\.colorScheme, .dark)
            .fixedSize()
    }

    private func dimension(_ path: WritableKeyPath<CGSize, CGFloat>) -> some View {
        let label = path == \.width ? "Width in points" : "Height in points"
        return TextField(label, value: Binding(get: { Int(rect.size[keyPath: path]) }, set: { value in
            guard value >= 16, !rect.isEmpty, value != Int(rect.size[keyPath: path]) else { return }
            let size = aspect.resizing(rect.size, path, to: CGFloat(value))
            guard size.width >= 16, size.height >= 16, size.width <= bounds.width, size.height <= bounds.height else { return }
            rect = CGRect(x: min(rect.minX, bounds.width - size.width), y: min(rect.minY, bounds.height - size.height),
                          width: size.width, height: size.height)
        }), formatter: NumberFormatter()).frame(width: 54).monospacedDigit().help(label)
    }
}
