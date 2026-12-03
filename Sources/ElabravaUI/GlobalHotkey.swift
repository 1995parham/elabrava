import Carbon
import ElabravaCore

/// The hotkey ids of this app: "ELBV".
private let signature: OSType = 0x454C_4256

/// A hotkey for the whole system, with Carbon's `RegisterEventHotKey`: it
/// needs no Accessibility permission, and macOS gives the app only this one
/// key, never the others. The key does not reach the app in front while the
/// hotkey is registered. `unregister` gives it back.
@MainActor
final class GlobalHotkey {
    private static var lastID: UInt32 = 0

    private let id: UInt32
    private let action: () -> Void
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// Registers `hotkey`; nil when macOS refuses it, as when another app
    /// holds the same keys.
    init?(_ hotkey: Hotkey, action: @escaping () -> Void) {
        Self.lastID += 1
        id = Self.lastID
        self.action = action
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, data in
                guard let event, let data else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &key)
                guard status == noErr, key.signature == signature else { return OSStatus(eventNotHandledErr) }
                // The application target's events come on the main thread.
                return MainActor.assumeIsolated {
                    let hotkey = Unmanaged<GlobalHotkey>.fromOpaque(data).takeUnretainedValue()
                    guard key.id == hotkey.id else { return OSStatus(eventNotHandledErr) }
                    hotkey.action()
                    return noErr
                }
            }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard installed == noErr else { return nil }
        let registered = RegisterEventHotKey(
            UInt32(hotkey.keyCode), Self.carbonModifiers(hotkey.mods), EventHotKeyID(signature: signature, id: id),
            GetApplicationEventTarget(), 0, &reference)
        guard registered == noErr else {
            unregister()
            return nil
        }
    }

    /// Gives the keys back to the system. The owner calls it before it lets
    /// the hotkey go: the handler holds this object unretained.
    func unregister() {
        if let reference { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
        reference = nil
        handler = nil
    }

    /// Carbon's modifier bits (Events.h) for the core's `KeyMods`.
    static func carbonModifiers(_ mods: KeyMods) -> UInt32 {
        var bits = 0
        if mods.contains(.command) { bits |= cmdKey }
        if mods.contains(.shift) { bits |= shiftKey }
        if mods.contains(.option) { bits |= optionKey }
        if mods.contains(.control) { bits |= controlKey }
        return UInt32(bits)
    }
}
