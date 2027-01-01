import Foundation

/// A small companion sits outside the Settings window whenever possible.
/// AppKit and the window server have opposite vertical axes, even on a second display.
struct ScreenGuidePlacement: Equatable {
  let frame: CGRect
  let arrow: String
  static let size = CGSize(width: 264, height: 246)

  static func windowFrame(_ bounds: CGRect, primaryHeight: CGFloat) -> CGRect {
    CGRect(
      x: bounds.minX, y: primaryHeight - bounds.maxY, width: bounds.width, height: bounds.height)
  }

  static func beside(_ window: CGRect, in visibleFrame: CGRect) -> Self? {
    let area = visibleFrame.insetBy(dx: 10, dy: 10)
    let w = size.width
    let h = size.height
    guard area.width >= w, area.height >= h, window.intersects(area) else { return nil }
    func position(_ x: CGFloat, _ y: CGFloat, _ arrow: String) -> Self {
      let origin = CGPoint(
        x: max(area.minX, min(x.rounded(), area.maxX - w)),
        y: max(area.minY, min(y.rounded(), area.maxY - h)))
      return Self(frame: CGRect(origin: origin, size: size), arrow: arrow)
    }
    let y = window.midY - h / 2
    if window.maxX + 12 + w <= area.maxX {
      return position(window.maxX + 12, y, "arrow.left")
    }
    if window.minX - 12 - w >= area.minX {
      return position(window.minX - 12 - w, y, "arrow.right")
    }
    if window.minY - 12 - h >= area.minY {
      return position(window.midX - w / 2, window.minY - 12 - h, "arrow.up")
    }
    if window.maxY + 12 + h <= area.maxY {
      return position(window.midX - w / 2, window.maxY + 12, "arrow.down")
    }
    // On small displays leave the switches and Add button on the right accessible.
    return position(area.minX, y, "arrow.right")
  }
}

#if canImport(AppKit)
  import AppKit
  import SwiftUI

  /// The drag writes the running bundle's file URL to the drag pasteboard. Never
  /// use the general clipboard, a file promise, a copied app, or a path from JS.
  @MainActor final class ApplicationDragView: NSView, NSDraggingSource {
    let application: URL
    private let icon: NSImage
    var didDrop: () -> Void = {}
    private var start: NSPoint?

    init(application: URL, icon: NSImage) {
      self.application = application
      self.icon = icon
      super.init(frame: .zero)
      toolTip = "Drag screen2gif into the app list in System Settings"
    }

    required init?(coder: NSCoder) { nil }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
    override func mouseUp(with event: NSEvent) { start = nil }

    func dragItem(at point: NSPoint) -> NSDraggingItem {
      let item = NSDraggingItem(pasteboardWriter: application as NSURL)
      let rect = NSRect(x: point.x - 26, y: point.y - 26, width: 52, height: 52)
      item.setDraggingFrame(rect, contents: icon)
      return item
    }

    override func mouseDragged(with event: NSEvent) {
      let point = event.locationInWindow
      guard let start, hypot(start.x - point.x, start.y - point.y) >= 3 else { return }
      self.start = nil
      let item = dragItem(at: convert(point, from: nil))
      beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(
      _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
      context == .outsideApplication ? [.copy, .link, .generic] : []
    }

    func draggingSession(
      _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
    ) {
      if !operation.isEmpty { didDrop() }
    }
  }

  private struct ApplicationDragSource: NSViewRepresentable {
    let application: URL
    let icon: NSImage
    let didDrop: () -> Void
    func makeNSView(context: Context) -> ApplicationDragView {
      ApplicationDragView(application: application, icon: icon)
    }
    func updateNSView(_ view: ApplicationDragView, context: Context) { view.didDrop = didDrop }
  }

  @MainActor final class ScreenGuideState: ObservableObject {
    enum Phase { case drag, dropped, ready }
    @Published private(set) var phase: Phase = .drag
    @Published var arrow = "arrow.right"

    func dropped() {
      // A drop can land elsewhere or macOS can still refuse it.
      if phase == .drag { phase = .dropped }
    }

    func didCheck(allowed: Bool) {
      if allowed && phase != .ready { phase = .ready }
      if !allowed && phase == .ready { phase = .drag }
    }
  }

  /// This view is a screen2gif window, never a simulation of a macOS permission alert.
  struct ScreenGuideCard: View {
    @ObservedObject var state: ScreenGuideState
    let application: URL
    let icon: NSImage
    let close: () -> Void
    let back: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var accent: Color { .studio }
    private var instructions: String {
      switch state.phase {
      case .drag:
        return
          "Drag screen2gif into the screen recording list. If it’s already there, turn on its switch."
      case .dropped: return "Turn on screen2gif. If asked, choose Quit & Reopen to resume setup."
      case .ready: return "Return to screen2gif and choose what to record."
      }
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text("Screen access").font(.system(size: 16, weight: .semibold))
          Spacer()
          Button(action: close) {
            Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(
              .secondary)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Close screen2gif guide")
          .help("Close guide")
        }
        Text(instructions)
          .font(.system(size: 13))
          .lineSpacing(2)
          .fixedSize(horizontal: false, vertical: true)
        if state.phase == .ready {
          Label("Access granted", systemImage: "checkmark.circle.fill")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(
              scheme == .dark ? Color.mint : Color(red: 0.13, green: 0.43, blue: 0.32)
            )
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(Color.mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
        } else {
          HStack(spacing: 8) {
            Image(nsImage: icon).resizable().frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 2) {
              Text("screen2gif").font(.system(size: 14, weight: .semibold))
              Text(state.phase == .dropped ? "Drag to retry" : "Drag to Settings")
                .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.72))
            }
            Spacer()
            Image(systemName: state.arrow).font(.system(size: 18, weight: .semibold))
              .foregroundStyle(accent)
          }
          .padding(.horizontal, 12)
          .frame(height: 60)
          .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
          .overlay(
            RoundedRectangle(cornerRadius: 13).strokeBorder(
              accent.opacity(0.62), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
          )
          .overlay(
            ApplicationDragSource(application: application, icon: icon, didDrop: state.dropped)
          )
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("screen2gif app. Drag into the list, or use the Add button in Settings.")
          Text(
            state.phase == .dropped
              ? "Missing from the list? Try + instead." : "You can also use + to add the app."
          )
          .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.72))
        }
        Spacer(minLength: 0)
        Button(action: back) {
          HStack(spacing: 6) {
            Text(state.phase == .ready ? "Finish setup" : "Back to screen2gif").fontWeight(
              .medium)
            Image(systemName: "arrow.forward").font(.caption)
          }
        }
        .buttonStyle(.plain)
        .foregroundStyle(accent)
        .help("Return to screen2gif and check screen access")
      }
      .padding(18)
      .frame(width: ScreenGuidePlacement.size.width, height: ScreenGuidePlacement.size.height)
      .background(
        scheme == .dark
          ? Color(red: 0.13, green: 0.15, blue: 0.14) : Color(red: 1, green: 0.995, blue: 0.98)
      )
      .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 18, style: .continuous)
          .strokeBorder(.primary.opacity(0.14))
          .allowsHitTesting(false))
    }
  }

  @MainActor private final class GuideHost: NSHostingView<ScreenGuideCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  }

  @MainActor final class ScreenGuidePanel: NSPanel {
    let state = ScreenGuideState()

    init(application: URL, onClose: @escaping () -> Void, onBack: @escaping () -> Void) {
      super.init(
        contentRect: NSRect(origin: .zero, size: ScreenGuidePlacement.size),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      title = "screen2gif · Screen access"
      level = .floating
      hidesOnDeactivate = false
      becomesKeyOnlyIfNeeded = true
      isMovableByWindowBackground = true
      isOpaque = false
      backgroundColor = .clear
      hasShadow = true
      isReleasedWhenClosed = false
      collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
      let card = ScreenGuideCard(
        state: state, application: application,
        icon: NSWorkspace.shared.icon(forFile: application.path),
        close: onClose, back: onBack)
      contentView = GuideHost(rootView: card)
    }
    required init?(coder: NSCoder) { nil }
  }

  /// Short-lived companion to System Settings. No activation, screenshots,
  /// Accessibility permission, synthetic input or observation of user actions.
  @MainActor final class ScreenAccessGuide {
    private static let settingsID = "com.apple.systempreferences"
    private var panel: ScreenGuidePanel?
    private var timer: Timer?
    private var started = Date.distantPast
    private var lastPlacement: ScreenGuidePlacement?
    private var returnToApp: (() -> Void)?

    static func openSettings() -> Bool {
      // The pane identifier changed in System Settings. macOS can also
      // decline a deep link, so keep the manual path visible in the dashboard.
      let legacy = "com.apple.preference.security"
      let modern = "com.apple.settings.PrivacySecurity.extension"
      let panes: [String]
      if #available(macOS 26, *) { panes = [modern, legacy] } else { panes = [legacy, modern] }
      for pane in panes {
        if let url = URL(string: "x-apple.systempreferences:\(pane)?Privacy_ScreenCapture"),
          NSWorkspace.shared.open(url)
        {
          return true
        }
      }
      return false
    }

    func start(onReturn: @escaping () -> Void) -> Bool {
      stop()
      guard Bundle.main.bundleURL.pathExtension == "app", Self.openSettings() else { return false }
      returnToApp = onReturn
      started = Date()
      let timer = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.refresh() }
      }
      timer.tolerance = 0.15
      self.timer = timer
      RunLoop.main.add(timer, forMode: .default)
      refresh()
      return true
    }

    func stop() {
      timer?.invalidate()
      timer = nil
      panel?.orderOut(nil)
      panel = nil
      lastPlacement = nil
      returnToApp = nil
    }

    func foregroundChanged() {
      if timer != nil { refresh() }
    }

    private func makePanel() -> ScreenGuidePanel {
      let guide = ScreenGuidePanel(
        application: Bundle.main.bundleURL,
        onClose: { [weak self] in self?.stop() },
        onBack: { [weak self] in
          let action = self?.returnToApp
          self?.stop()
          action?()
        })
      panel = guide
      return guide
    }

    /// Read only the bounds of the Settings window. No title or pixel data.
    private func settingsFrame(pid: pid_t) -> CGRect? {
      guard let height = NSScreen.screens.first?.frame.height,
        let list = CGWindowListCopyWindowInfo(
          [.optionOnScreenOnly, .excludeDesktopElements],
          kCGNullWindowID) as? [[String: Any]]
      else { return nil }
      for info in list {
        guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
          info[kCGWindowLayer as String] as? Int == 0,
          let bounds = info[kCGWindowBounds as String] as? [String: Any],
          let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
          frame.width >= 480, frame.height >= 300
        else { continue }
        return ScreenGuidePlacement.windowFrame(frame, primaryHeight: height)
      }
      return nil
    }

    private func refresh() {
      // Allow for a cold Settings launch. Once shown, dismiss the guide
      // when the user leaves that window, even if Settings is still running.
      guard -started.timeIntervalSinceNow < (panel == nil ? 15 : 180) else {
        stop()
        return
      }
      guard let app = NSWorkspace.shared.frontmostApplication,
        app.bundleIdentifier == Self.settingsID,
        let frame = settingsFrame(pid: app.processIdentifier)
      else {
        if panel != nil { stop() }
        return
      }
      let screen = NSScreen.screens.filter { $0.frame.intersects(frame) }.max {
        let a = $0.frame.intersection(frame)
        let b = $1.frame.intersection(frame)
        return a.width * a.height < b.width * b.height
      }
      guard let screen,
        let placement = ScreenGuidePlacement.beside(frame, in: screen.visibleFrame)
      else {
        panel?.orderOut(nil)
        return
      }
      let guide = panel ?? makePanel()
      if placement != lastPlacement {
        guide.state.arrow = placement.arrow
        guide.setFrame(placement.frame, display: true)
        lastPlacement = placement
      }
      guide.state.didCheck(allowed: CGPreflightScreenCaptureAccess())
      if !guide.isVisible { guide.orderFrontRegardless() }
    }
  }
#endif
