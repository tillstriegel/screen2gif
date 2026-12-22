import SwiftUI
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

private let nudgeSelection = Notification.Name("screen2gif.nudgeSelection")

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class SelectionPanels {
    private var panels: [NSPanel] = []
    private var monitor: Any?

    func show(_ content: SCShareableContent, mode: CaptureMode, options: CaptureOptions,
              choose: @escaping (CaptureTarget?, CaptureOptions) -> Void) {
        let windows = content.windows.filter {
            $0.windowLayer == 0 && $0.isOnScreen && $0.frame.width > 30 && $0.frame.height > 30 &&
            $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier
        }
        for screen in NSScreen.screens {
            let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            guard let display = content.displays.first(where: { $0.displayID == id }) else { continue }
            let panel = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.acceptsMouseMovedEvents = true
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView: SelectionView(
                display: display, windows: windows, mode: mode, options: options, choose: choose))
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            if screen.frame.contains(NSEvent.mouseLocation) { panel.makeKey() }
            panels.append(panel)
        }
        guard !panels.isEmpty else { choose(nil, options); return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { choose(nil, options); return nil }
            if (123...126).contains(event.keyCode), !(event.window?.firstResponder is NSTextView) {
                NotificationCenter.default.post(name: nudgeSelection, object: event)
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

struct SelectionView: View {
    let display: SCDisplay
    let windows: [SCWindow]
    @State var mode: CaptureMode
    @State var options: CaptureOptions
    let choose: (CaptureTarget?, CaptureOptions) -> Void
    @State private var rect = CGRect.zero
    @State private var initial: CGRect?
    @State private var hovered: SCWindow?
    @State private var locked = false

    private var bounds: CGRect { CGRect(origin: .zero, size: display.frame.size) }
    private var key: String { "selection-\(display.displayID)" }
    private var region: CGRect {
        switch mode {
        case .display: return bounds
        case .area: return rect
        case .window:
            guard let hovered else { return .zero }
            return hovered.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY).intersection(bounds)
        }
    }

    var body: some View {
        ZStack {
            DragSurface(changed: { drag in
                if mode == .area { dragArea(drag) }
            }, ended: { drag in
                initial = nil
                if mode == .window, let target = window(at: drag.location) {
                    if NSEvent.modifierFlags.contains(.option) {
                        rect = target.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
                            .integral.intersection(bounds)
                        mode = .area
                    } else {
                        choose(.window(target), options)
                    }
                } else if mode == .display { record() }
            }, moved: { point in
                if mode == .window { hovered = window(at: point) }
            }).frame(maxWidth: .infinity, maxHeight: .infinity)
            Canvas { context, size in
                var mask = Path(CGRect(origin: .zero, size: size))
                if !region.isEmpty { mask.addRect(region) }
                context.fill(mask, with: .color(.black.opacity(0.5)), style: FillStyle(eoFill: true))
                if !region.isEmpty {
                    context.stroke(Path(region.insetBy(dx: 1, dy: 1)), with: .color(.mint), lineWidth: 2)
                    if mode == .area {
                        for x in [rect.minX, rect.maxX] {
                            for y in [rect.minY, rect.maxY] {
                                context.fill(Path(ellipseIn: CGRect(x: x-5, y: y-5, width: 10, height: 10)),
                                             with: .color(.white))
                            }
                        }
                    }
                }
            }.allowsHitTesting(false)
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
                    Button { choose(nil, options) } label: { Image(systemName: "xmark") }
                        .help("Cancel (Esc)")
                }
            }.padding(16).background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 18))
                .environment(\.colorScheme, .dark)
                .position(x: bounds.midX, y: mode == .area && rect.maxY > bounds.height - 135 && rect.minY > 145
                          ? 96 : bounds.height - 86)
                .opacity(initial == nil ? 1 : 0.15)
        }
        .onReceive(NotificationCenter.default.publisher(for: nudgeSelection)) { note in
            guard let event = note.object as? NSEvent, mode == .area, !rect.isEmpty,
                  let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }),
                  screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID == display.displayID
            else { return }
            nudge(event)
        }
        .onAppear {
            if let saved = UserDefaults.standard.string(forKey: key) {
                let previous = NSRectFromString(saved)
                if bounds.contains(previous) { rect = previous }
            }
        }
    }

    private var hint: String {
        switch mode {
        case .area: return rect.isEmpty ? "Drag to select an area" : "Move the area or drag a corner to resize"
        case .display: return "Click to record this display"
        case .window: return "Click to record or Option-click for an area · " + (hovered?.owningApplication?.applicationName ?? "Choose a window")
        }
    }

    private func window(at p: CGPoint) -> SCWindow? {
        let global = CGPoint(x: display.frame.minX + p.x, y: display.frame.minY + p.y)
        return windows.first { $0.frame.contains(global) }
    }

    private func record() {
        guard region.width >= 16, region.height >= 16 else { return }
        if mode == .area { UserDefaults.standard.set(NSStringFromRect(rect), forKey: key) }
        choose(.area(display, region), options)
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

    private func nudge(_ event: NSEvent) {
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
        if next.size.width >= 16 && next.size.height >= 16 && bounds.contains(next) { rect = next }
    }

    private func dragArea(_ drag: DragSurface.Drag) {
        let p = drag.startLocation
        if initial == nil { initial = rect }
        guard let old = initial else { return }
        let corner = !old.isEmpty && abs(abs(old.midX - p.x) - old.width / 2) < 14 &&
            abs(abs(old.midY - p.y) - old.height / 2) < 14
        if !corner && old.contains(p) {
            rect.origin.x = min(max(0, old.minX + drag.translation.width), bounds.width - old.width).rounded()
            rect.origin.y = min(max(0, old.minY + drag.translation.height), bounds.height - old.height).rounded()
            return
        }
        let origin = corner ? CGPoint(x: p.x < old.midX ? old.maxX : old.minX,
                                      y: p.y < old.midY ? old.maxY : old.minY) : p
        var dx = min(max(0, drag.location.x), bounds.width) - origin.x
        var dy = min(max(0, drag.location.y), bounds.height) - origin.y
        if locked || NSEvent.modifierFlags.contains(.shift) {
            let ratio = locked && !old.isEmpty ? old.width / old.height : 1
            let w = min(abs(dx), abs(dy) * ratio)
            dx = dx < 0 ? -w : w
            dy = dy < 0 ? -w / ratio : w / ratio
        }
        rect = CGRect(origin: origin, size: CGSize(width: dx, height: dy)).standardized.integral.intersection(bounds)
        if rect.isNull { rect = .zero }
    }
}
