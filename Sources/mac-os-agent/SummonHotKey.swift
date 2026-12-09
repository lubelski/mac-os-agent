import AppKit
import Carbon.HIToolbox
import MacOSAgentCore

/// Holds one system-wide hotkey. A protocol, so tests and previews use one that never
/// registers anything and cannot collide with the installed app's hotkey.
@MainActor
protocol HotKeyRegistrar: AnyObject {
    /// Registers the chord in place of any held now. Returns `noErr` or the Carbon error.
    func register(_ chord: KeyChord) -> OSStatus
    func unregister()
}

/// A system-wide hotkey through Carbon's `RegisterEventHotKey`. Unlike an event tap or a
/// global event monitor, it needs no Accessibility or Input Monitoring permission.
///
/// It registers with `kEventHotKeyExclusive`, so a chord another app holds exclusively fails
/// with `eventHotKeyExistsErr` instead of going to both apps. Carbon does not report a chord
/// that one of macOS's own shortcuts uses. `SummonTriggerController` checks for that.
///
/// The app holds several, the launcher's and one per agent, each with an id of its own. Every
/// press reaches every handler, so each acts only on a press of its own id.
@MainActor
final class CarbonHotKey: HotKeyRegistrar {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let id: UInt32
    private let action: @MainActor () -> Void

    /// The launcher's id. Agents' are above it.
    static let launcherID: UInt32 = 1

    init(id: UInt32 = launcherID, action: @escaping @MainActor () -> Void) {
        self.id = id
        self.action = action
    }

    func register(_ chord: KeyChord) -> OSStatus {
        unregister()
        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: Self.signature, id: id)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(chord.keyCode), chord.modifiers.carbonFlags, id, GetApplicationEventTarget(),
            OptionBits(kEventHotKeyExclusive), &reference)
        if status == noErr { hotKey = reference }
        return status
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }

    private static let signature = OSType(0x6D_6F_61_67) // "moag"

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var pressed = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                Swift.MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            let hotKey = Unmanaged<CarbonHotKey>.fromOpaque(context).takeUnretainedValue()
            // Another of the app's hotkeys: left for its own handler.
            guard status == noErr, pressed.signature == CarbonHotKey.signature, MainActor.assumeIsolated({ pressed.id == hotKey.id }) else {
                return OSStatus(eventNotHandledErr)
            }
            MainActor.assumeIsolated { hotKey.action() }
            return noErr
        }, 1, &eventType, context, &handler)
    }

    isolated deinit {
        unregister()
        if let handler { RemoveEventHandler(handler) }
    }
}

/// A registrar that only remembers what it was asked, for tests and previews.
@MainActor
final class StandInHotKey: HotKeyRegistrar {
    private(set) var registered: KeyChord?
    /// Chords that fail as if another app held them.
    var taken: Set<KeyChord> = []

    func register(_ chord: KeyChord) -> OSStatus {
        unregister()
        if taken.contains(chord) { return OSStatus(eventHotKeyExistsErr) }
        registered = chord
        return noErr
    }

    func unregister() { registered = nil }
}
