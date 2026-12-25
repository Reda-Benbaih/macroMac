import Cocoa
import QuartzCore

/// Tag placed on every event this app posts, so the recorder never records its own playback.
let syntheticMarker: Int64 = 0x4D41_4352

/// Records mouse and keyboard input system-wide with a listen-only event tap.
final class Recorder {
    private(set) var events: [MacroEvent] = []
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var startTime: CFTimeInterval = 0
    private var downButtons = Set<Int>()
    private var downKeys = Set<Int>()

    /// Key codes that are never recorded (the app's own hotkeys).
    var ignoredKeyCodes: Set<Int> = []

    var isRunning: Bool { tap != nil }

    func start() -> Bool {
        guard tap == nil else { return true }
        events = []
        downButtons = []
        downKeys = []

        let types: [CGEventType] = [
            .mouseMoved,
            .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged,
            .scrollWheel, .keyDown, .keyUp, .flagsChanged,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: recorderCallback,
            userInfo: refcon
        ) else { return false }

        self.tap = tap
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        source = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        startTime = CACurrentMediaTime()
        return true
    }

    /// Stops recording. When the user stopped by clicking a button in this app,
    /// `trimTrailingClick` drops that final click so it isn't replayed.
    func stop(trimTrailingClick: Bool) -> (events: [MacroEvent], duration: Double) {
        let elapsed = CACurrentMediaTime() - startTime
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        tap = nil
        source = nil

        var out = events
        events = []
        var duration = elapsed

        if trimTrailingClick,
           let i = out.lastIndex(where: { $0.kind == .down }),
           out[i...].allSatisfy({ [.down, .up, .move, .drag].contains($0.kind) }) {
            out.removeSubrange(i...)
            duration = (out.last?.t ?? 0) + 0.1
        }
        return (out, duration)
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        if event.getIntegerValueField(.eventSourceUserData) == syntheticMarker { return }

        let loc = event.location
        var e = MacroEvent(t: CACurrentMediaTime() - startTime, kind: .move, x: loc.x, y: loc.y)
        e.flags = event.flags.rawValue
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))

        switch type {
        case .mouseMoved:
            e.kind = .move
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            e.kind = .down
            e.button = button
            e.clickState = Int(event.getIntegerValueField(.mouseEventClickState))
            downButtons.insert(button)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            // Skip the release of a click that began before recording started.
            guard downButtons.remove(button) != nil else { return }
            e.kind = .up
            e.button = button
            e.clickState = Int(event.getIntegerValueField(.mouseEventClickState))
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            e.kind = .drag
            e.button = button
        case .scrollWheel:
            e.kind = .scroll
            e.dy = Int(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
            e.dx = Int(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
        case .keyDown:
            if ignoredKeyCodes.contains(keyCode) { return }
            e.kind = .keyDown
            e.keyCode = keyCode
            downKeys.insert(keyCode)
        case .keyUp:
            guard downKeys.remove(keyCode) != nil else { return }
            e.kind = .keyUp
            e.keyCode = keyCode
        case .flagsChanged:
            e.kind = .flags
            e.keyCode = keyCode
        default:
            return
        }
        events.append(e)
    }
}

private func recorderCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let refcon {
        Unmanaged<Recorder>.fromOpaque(refcon).takeUnretainedValue().handle(type: type, event: event)
    }
    return Unmanaged.passUnretained(event)
}
