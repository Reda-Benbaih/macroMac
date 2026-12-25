import Carbon
import Foundation

enum HotkeyCode {
    static let record = 97   // F6
    static let play = 98     // F7
    static let stop = 100    // F8
    static let clicker = 101 // F9
    static let react = 109   // F10 (⌥F10 picks the spot)
    static let all: Set<Int> = [record, play, stop, clicker, react]
    static let option = UInt32(optionKey)
}

/// Global hotkeys through Carbon's RegisterEventHotKey, which needs no extra permission
/// and works while any app is in front.
final class Hotkeys {
    static let shared = Hotkeys()
    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var installed = false

    func register(keyCode: Int, modifiers: UInt32 = 0, id: UInt32, action: @escaping () -> Void) {
        installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4D41_4352), id: id)
        let status = RegisterEventHotKey(UInt32(keyCode), modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            refs.append(ref)
            actions[id] = action
        }
    }

    private func installHandlerIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let id = hotKeyID.id
            DispatchQueue.main.async { Hotkeys.shared.actions[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
