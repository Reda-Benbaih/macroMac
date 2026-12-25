import Cocoa
import QuartzCore

/// A thread-safe stop flag shared between the UI and a worker thread.
final class StopFlag {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ v: Bool) { lock.lock(); value = v; lock.unlock() }

    /// Sleeps until `target`; returns false if stopped first.
    func wait(until target: CFTimeInterval) -> Bool {
        while true {
            if isSet { return false }
            let remaining = target - CACurrentMediaTime()
            if remaining <= 0 { return true }
            Thread.sleep(forTimeInterval: min(remaining, 0.005))
        }
    }
}

/// Posts synthetic input events and remembers what is held down,
/// so a stopped macro never leaves a key or mouse button stuck.
final class EventPoster {
    private let src = CGEventSource(stateID: .hidSystemState)
    private var heldButtons = Set<Int>()
    private var heldKeys = Set<Int>()
    private var lastFlags: UInt64 = 0
    private var lastFlagKey = 56 // left shift

    func post(_ e: MacroEvent) {
        let p = CGPoint(x: e.x, y: e.y)
        var ev: CGEvent?
        switch e.kind {
        case .move:
            ev = mouse(.mouseMoved, p, 0)
        case .down:
            ev = mouse(Self.downType(e.button), p, e.button)
            ev?.setIntegerValueField(.mouseEventClickState, value: Int64(e.clickState))
            heldButtons.insert(e.button)
        case .up:
            ev = mouse(Self.upType(e.button), p, e.button)
            ev?.setIntegerValueField(.mouseEventClickState, value: Int64(e.clickState))
            heldButtons.remove(e.button)
        case .drag:
            ev = mouse(Self.dragType(e.button), p, e.button)
        case .scroll:
            ev = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 2,
                         wheel1: Int32(e.dy), wheel2: Int32(e.dx), wheel3: 0)
        case .keyDown:
            ev = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(e.keyCode), keyDown: true)
            heldKeys.insert(e.keyCode)
        case .keyUp:
            ev = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(e.keyCode), keyDown: false)
            heldKeys.remove(e.keyCode)
        case .flags:
            ev = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(e.keyCode), keyDown: true)
            ev?.type = .flagsChanged
            lastFlags = e.flags
            lastFlagKey = e.keyCode
        }
        guard let ev else { return }
        ev.flags = CGEventFlags(rawValue: e.flags)
        send(ev)
    }

    /// Single click at a point (used by the auto clicker).
    func click(button: Int, at p: CGPoint, clickState: Int) {
        for type in [Self.downType(button), Self.upType(button)] {
            guard let ev = mouse(type, p, button) else { continue }
            ev.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
            send(ev)
        }
    }

    /// Presses and keeps holding a mouse button.
    func press(button: Int, at p: CGPoint) {
        guard let ev = mouse(Self.downType(button), p, button) else { return }
        ev.setIntegerValueField(.mouseEventClickState, value: 1)
        send(ev)
        heldButtons.insert(button)
    }

    /// Re-sends a held button as a drag event so it stays pressed.
    func drag(button: Int, at p: CGPoint) {
        guard heldButtons.contains(button), let ev = mouse(Self.dragType(button), p, button) else { return }
        send(ev)
    }

    func release(button: Int, at p: CGPoint) {
        guard heldButtons.contains(button), let ev = mouse(Self.upType(button), p, button) else { return }
        ev.setIntegerValueField(.mouseEventClickState, value: 1)
        send(ev)
        heldButtons.remove(button)
    }

    func releaseAll() {
        let p = CGEvent(source: nil)?.location ?? .zero
        for b in heldButtons {
            if let ev = mouse(Self.upType(b), p, b) { send(ev) }
        }
        for k in heldKeys {
            if let ev = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(k), keyDown: false) { send(ev) }
        }
        let modifierBits: UInt64 = CGEventFlags.maskShift.rawValue | CGEventFlags.maskControl.rawValue
            | CGEventFlags.maskAlternate.rawValue | CGEventFlags.maskCommand.rawValue
        if lastFlags & modifierBits != 0,
           let ev = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(lastFlagKey), keyDown: false) {
            ev.type = .flagsChanged
            ev.flags = []
            send(ev)
        }
        heldButtons = []
        heldKeys = []
        lastFlags = 0
    }

    private func send(_ ev: CGEvent) {
        ev.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
        ev.post(tap: .cghidEventTap)
    }

    private func mouse(_ type: CGEventType, _ p: CGPoint, _ button: Int) -> CGEvent? {
        let b = CGMouseButton(rawValue: UInt32(button)) ?? .center
        let ev = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: b)
        ev?.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
        return ev
    }

    static func downType(_ b: Int) -> CGEventType { b == 0 ? .leftMouseDown : b == 1 ? .rightMouseDown : .otherMouseDown }
    static func upType(_ b: Int) -> CGEventType { b == 0 ? .leftMouseUp : b == 1 ? .rightMouseUp : .otherMouseUp }
    static func dragType(_ b: Int) -> CGEventType { b == 0 ? .leftMouseDragged : b == 1 ? .rightMouseDragged : .otherMouseDragged }
}

/// Replays a macro on a background thread.
final class Player {
    private let stopFlag = StopFlag()
    private(set) var isPlaying = false

    func play(_ macro: Macro, startDelay: Double,
              onLoop: @escaping (Int) -> Void,
              onFinish: @escaping () -> Void) {
        guard !isPlaying, !macro.events.isEmpty else { return }
        isPlaying = true
        stopFlag.set(false)

        let events = macro.events
        let speed = max(0.05, macro.speed)
        let repeats = macro.repeats
        let runLength = max(macro.duration, events.last?.t ?? 0, 0.02)
        let flag = stopFlag

        let thread = Thread {
            let poster = EventPoster()
            var loop = 0
            if flag.wait(until: CACurrentMediaTime() + startDelay) {
                outer: while repeats == 0 || loop < repeats {
                    loop += 1
                    let n = loop
                    DispatchQueue.main.async { onLoop(n) }
                    let base = CACurrentMediaTime()
                    for e in events {
                        if !flag.wait(until: base + e.t / speed) { break outer }
                        poster.post(e)
                    }
                    if !flag.wait(until: base + runLength / speed) { break }
                }
            }
            poster.releaseAll()
            DispatchQueue.main.async { [weak self] in
                self?.isPlaying = false
                onFinish()
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() { stopFlag.set(true) }
}

/// Clicks repeatedly wherever the pointer is.
final class AutoClicker {
    private let stopFlag = StopFlag()
    private(set) var isRunning = false

    func start(intervalMs: Double, button: Int, doubleClick: Bool, limit: Int, startDelay: Double,
               onProgress: @escaping (Int) -> Void,
               onFinish: @escaping (Int) -> Void) {
        guard !isRunning else { return }
        isRunning = true
        stopFlag.set(false)
        let interval = max(1, intervalMs) / 1000
        let flag = stopFlag
        // Don't flood the main thread with updates at very fast rates.
        let reportEvery = max(1, Int(0.05 / interval))

        let thread = Thread {
            let poster = EventPoster()
            var count = 0
            let base = CACurrentMediaTime() + startDelay
            if flag.wait(until: base) {
                while limit == 0 || count < limit {
                    let p = CGEvent(source: nil)?.location ?? .zero
                    poster.click(button: button, at: p, clickState: 1)
                    if doubleClick { poster.click(button: button, at: p, clickState: 2) }
                    count += 1
                    if count % reportEvery == 0 {
                        let n = count
                        DispatchQueue.main.async { onProgress(n) }
                    }
                    if !flag.wait(until: base + Double(count) * interval) { break }
                }
            }
            let total = count
            DispatchQueue.main.async { [weak self] in
                self?.isRunning = false
                onFinish(total)
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() { stopFlag.set(true) }
}
