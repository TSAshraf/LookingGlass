import AppKit
import Carbon.HIToolbox

/// Registers ⌥⌘M as a system-wide hotkey via the Carbon Hot Key API. Apple has
/// not shipped a Cocoa replacement; `RegisterEventHotKey` still works and keeps
/// the dependency surface to zero.
final class HotKeyManager {
    static let shared = HotKeyManager()

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var callback: (() -> Void)?

    private init() {}

    var isRegistered: Bool { hotKeyRef != nil }

    func register(action: @escaping () -> Void) {
        unregister()
        callback = action

        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        var handler: EventHandlerRef?
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return noErr }
                let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { manager.callback?() }
                return noErr
            },
            1,
            &spec,
            userData,
            &handler
        )
        handlerRef = handler

        let hotKeyID = EventHotKeyID(signature: OSType(0x4D495252), id: 1) // 'MIRR'
        var ref: EventHotKeyRef?
        RegisterEventHotKey(
            UInt32(kVK_ANSI_M),
            UInt32(cmdKey | optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        hotKeyRef = ref
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        callback = nil
    }
}
