import Carbon.HIToolbox
import Media

/// Registers specific key combinations only. No keyboard event monitoring is needed.
@MainActor
final class Shortcuts {
    private var keys: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private weak var session: CaptureSession?
    private let signature: OSType = 0x53324746 // S2GF

    func enable(for session: CaptureSession) throws {
        disable()
        self.session = session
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
        for (index, code) in [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_P].enumerated() {
            var ref: EventHotKeyRef?
            let key = EventHotKeyID(signature: signature, id: UInt32(index))
            let result = RegisterEventHotKey(UInt32(code), UInt32(cmdKey | optionKey | controlKey), key,
                                             GetApplicationEventTarget(), 0, &ref)
            guard result == noErr, let ref else {
                disable()
                throw MediaError("Another app uses one of these shortcuts. Global shortcuts remain off.")
            }
            keys.append(ref)
        }
    }

    func disable() {
        for key in keys { UnregisterEventHotKey(key) }
        keys.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    private func trigger(_ key: EventHotKeyID) -> OSStatus {
        guard key.signature == signature, let session else { return OSStatus(eventNotHandledErr) }
        if key.id == 3 {
            session.pause()
        } else if session.active || session.phase == .countdown {
            session.stop()
        } else if key.id < 3 {
            session.select([.area, .window, .display][Int(key.id)])
        }
        return noErr
    }
}
