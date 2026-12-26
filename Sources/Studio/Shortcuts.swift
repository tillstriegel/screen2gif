import Carbon.HIToolbox
import Media

/// An edit can keep existing hotkeys or move one to a different action.
/// Register new combinations before releasing any old ones. If registration
/// fails, the new tokens go out of scope and the previous set stays active.
struct RegisteredShortcuts {
    final class Token {
        let unregister: () -> Void
        init(_ unregister: @escaping () -> Void) { self.unregister = unregister }
        deinit { unregister() }
    }

    private var keys: [UInt32: (CaptureCommand, Token)] = [:]

    func command(for id: UInt32) -> CaptureCommand? { keys[id]?.0 }

    mutating func replace(with bindings: ShortcutBindings,
                          register: (CaptureShortcut, CaptureCommand) throws -> Token) throws {
        let wanted = try bindings.active()
        var next: [UInt32: (CaptureCommand, Token)] = [:]
        for (shortcut, command) in wanted {
            let id = shortcut.eventID
            let token = try keys[id]?.1 ?? register(shortcut, command)
            next[id] = (command, token)
        }
        keys = next
    }
}

/// Registers specific key combinations only. No keyboard event monitoring is needed.
@MainActor
final class Shortcuts {
    private var keys = RegisteredShortcuts()
    private var handler: EventHandlerRef?
    private weak var session: CaptureSession?
    private let signature: OSType = 0x53324746 // S2GF

    deinit {
        if let handler { RemoveEventHandler(handler) }
    }

    func enable(for session: CaptureSession, bindings: ShortcutBindings) throws {
        let installing = handler == nil
        if installing { try installHandler() }
        do {
            try keys.replace(with: bindings) { [signature] shortcut, command in
                var ref: EventHotKeyRef?
                let key = EventHotKeyID(signature: signature, id: shortcut.eventID)
                let result = RegisterEventHotKey(UInt32(shortcut.code), UInt32(shortcut.modifiers), key,
                                                 GetApplicationEventTarget(), 0, &ref)
                guard result == noErr, let ref else {
                    throw MediaError("The shortcut for \(command.title) is unavailable. Choose a different one.")
                }
                return RegisteredShortcuts.Token { UnregisterEventHotKey(ref) }
            }
            self.session = session
        } catch {
            if installing { disable() }
            throw error
        }
    }

    private func installHandler() throws {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            guard let event, let data else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let code = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                         nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard code == noErr else { return code }
            let target = Unmanaged<Shortcuts>.fromOpaque(data).takeUnretainedValue()
            return MainActor.assumeIsolated { target.trigger(key) }
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { throw MediaError("Cannot set up keyboard shortcuts.") }
    }

    func disable() {
        keys = RegisteredShortcuts()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        session = nil
    }

    private func trigger(_ key: EventHotKeyID) -> OSStatus {
        guard key.signature == signature, let session, let command = keys.command(for: key.id) else {
            return OSStatus(eventNotHandledErr)
        }
        if command == .pause {
            session.pause()
        } else if session.active || session.phase == .countdown {
            session.stop()
        } else {
            switch command {
            case .area: session.select(.area)
            case .window: session.select(.window)
            case .display: session.select(.display)
            case .pause: break
            }
        }
        return noErr
    }
}
