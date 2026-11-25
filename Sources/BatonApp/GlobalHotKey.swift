import Carbon.HIToolbox
import Foundation

/// ⌃⌥B, system-wide, via Carbon's `RegisterEventHotKey` (no accessibility permission, no dependencies).
/// Unregisters itself when released.
@MainActor
final class GlobalHotKey {
    private static let signature: OSType = 0x4254_4E42   // 'BTNB'
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var eventHandler: EventHandlerRef?

    private let id: UInt32
    private let action: () -> Void
    private var ref: EventHotKeyRef?

    init(action: @escaping () -> Void) {
        self.id = Self.nextID
        Self.nextID += 1
        self.action = action
    }

    /// Registers ⌃⌥B. Returns `noErr` (0) or the Carbon error (e.g. -9878 when the combination is taken).
    func register(keyCode: Int = kVK_ANSI_B, modifiers: Int = controlKey | optionKey) -> OSStatus {
        let installed = Self.installHandler()
        guard installed == noErr else { return installed }
        var hotKeyRef: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), 0, &hotKeyRef)
        guard status == noErr, let hotKeyRef else { return status == noErr ? OSStatus(eventInternalErr) : status }
        ref = hotKeyRef
        Self.handlers[id] = action
        return noErr
    }

    isolated deinit {
        if let ref { UnregisterEventHotKey(ref) }
        Self.handlers[id] = nil
    }

    /// One application-level handler dispatches every Baton hot key by id.
    private static func installHandler() -> OSStatus {
        guard eventHandler == nil else { return noErr }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        return InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr, hotKeyID.signature == GlobalHotKey.signature else { return OSStatus(eventNotHandledErr) }
            let id = hotKeyID.id
            Task { @MainActor in GlobalHotKey.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, &eventHandler)
    }
}
