import AppKit
import ApplicationServices
import SwiftUI

/// All app state. Every method is called on the main thread.
final class AppState: ObservableObject {
    @Published var macros: [Macro] = MacroStore.load()
    @Published var selection: UUID?
    @Published var isRecording = false
    @Published var recordedCount = 0
    @Published var isPlaying = false
    @Published var currentLoop = 0
    @Published var trusted = AXIsProcessTrusted()
    @Published var status = "Ready"

    // Auto clicker settings
    @Published var clickInterval: Double = 100
    @Published var clickButton = 0
    @Published var doubleClick = false
    @Published var clickLimit = 0
    @Published var isClicking = false
    @Published var clicksDone = 0

    // Hold & React
    @Published var react = ReactionConfig.load() {
        didSet { react.save() }
    }
    @Published var isReacting = false
    @Published var isPicking = false
    @Published var reactProgress = ReactionProgress()
    @Published var liveColor: RGB?
    private let watcher = ScreenWatcher()
    private let reactor = Reactor()
    private var reactCancelled = false

    /// Seconds to wait when something is started from a button in this window,
    /// so you can move the pointer or switch to the target app first.
    let buttonStartDelay = 3.0

    private let recorder = Recorder()
    private let player = Player()
    private let clicker = AutoClicker()
    private var timer: Timer?
    private var pendingSave: DispatchWorkItem?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        recorder.ignoredKeyCodes = HotkeyCode.all
        Hotkeys.shared.register(keyCode: HotkeyCode.record, id: 1) { [weak self] in self?.toggleRecording(fromButton: false) }
        Hotkeys.shared.register(keyCode: HotkeyCode.play, id: 2) { [weak self] in self?.togglePlay(fromButton: false) }
        Hotkeys.shared.register(keyCode: HotkeyCode.stop, id: 3) { [weak self] in self?.stopEverything() }
        Hotkeys.shared.register(keyCode: HotkeyCode.clicker, id: 4) { [weak self] in self?.toggleClicker(fromButton: false) }
        Hotkeys.shared.register(keyCode: HotkeyCode.react, id: 5) { [weak self] in self?.toggleReaction(fromButton: false) }
        Hotkeys.shared.register(keyCode: HotkeyCode.react, modifiers: HotkeyCode.option, id: 6) { [weak self] in self?.pickSpot(fromButton: false) }

        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        if selection == nil { selection = macros.first?.id }
        if !trusted { requestAccess() }
    }

    private func tick() {
        let now = AXIsProcessTrusted()
        if now != trusted { trusted = now }
        if isRecording, recorder.events.count != recordedCount { recordedCount = recorder.events.count }
        if isReacting { liveColor = watcher.latest }
    }

    // MARK: Permissions

    func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        trusted = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func ensureTrusted() -> Bool {
        trusted = AXIsProcessTrusted()
        if !trusted {
            requestAccess()
            status = "Allow Macro in System Settings → Privacy & Security → Accessibility, then try again."
        }
        return trusted
    }

    // MARK: Recording

    func toggleRecording(fromButton: Bool) {
        if isRecording {
            let result = recorder.stop(trimTrailingClick: fromButton)
            isRecording = false
            guard !result.events.isEmpty else {
                status = "Nothing was recorded."
                return
            }
            let macro = Macro(name: nextName(), duration: result.duration, events: result.events)
            macros.insert(macro, at: 0)
            selection = macro.id
            saveNow()
            status = "Saved “\(macro.name)” — \(macro.events.count) events, \(formatSeconds(macro.duration))."
            return
        }
        guard !isPlaying, !isClicking, !isReacting else {
            status = "Stop playback first (F8)."
            return
        }
        guard ensureTrusted() else { return }
        if recorder.start() {
            isRecording = true
            recordedCount = 0
            status = "Recording… press F6 to stop."
        } else {
            CGRequestListenEventAccess()
            status = "Couldn't start recording. Allow Macro under Privacy & Security → Accessibility and Input Monitoring."
        }
    }

    private func nextName() -> String {
        var n = macros.count + 1
        let names = Set(macros.map(\.name))
        while names.contains("Macro \(n)") { n += 1 }
        return "Macro \(n)"
    }

    // MARK: Playback

    func togglePlay(fromButton: Bool) {
        if isPlaying {
            player.stop()
            return
        }
        guard !isRecording else {
            status = "Stop recording first (F6)."
            return
        }
        guard let id = selection, let macro = macros.first(where: { $0.id == id }) else {
            status = "Select a macro to play."
            return
        }
        guard ensureTrusted() else { return }
        if isClicking { clicker.stop() }
        if isReacting { toggleReaction(fromButton: false) }

        let delay = fromButton ? buttonStartDelay : 0
        isPlaying = true
        currentLoop = 0
        status = delay > 0 ? "Playing “\(macro.name)” in \(Int(delay)) s… (F8 stops)" : "Playing “\(macro.name)”… (F8 stops)"
        player.play(macro, startDelay: delay, onLoop: { [weak self] loop in
            guard let self else { return }
            self.currentLoop = loop
            let of = macro.repeats == 0 ? "∞" : "\(macro.repeats)"
            self.status = "Playing “\(macro.name)” — run \(loop) of \(of). F8 stops."
        }, onFinish: { [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.status = "Finished “\(macro.name)”."
        })
    }

    // MARK: Auto clicker

    func toggleClicker(fromButton: Bool) {
        if isClicking {
            clicker.stop()
            return
        }
        guard !isRecording else {
            status = "Stop recording first (F6)."
            return
        }
        guard ensureTrusted() else { return }
        if isPlaying { player.stop() }
        if isReacting { toggleReaction(fromButton: false) }

        let delay = fromButton ? buttonStartDelay : 0
        isClicking = true
        clicksDone = 0
        status = delay > 0 ? "Auto clicker starts in \(Int(delay)) s — move the pointer to the target." : "Auto clicking… F9 or F8 stops."
        clicker.start(intervalMs: clickInterval, button: clickButton, doubleClick: doubleClick,
                      limit: clickLimit, startDelay: delay,
                      onProgress: { [weak self] n in
                          self?.clicksDone = n
                          self?.status = "Auto clicking… F9 or F8 stops."
                      },
                      onFinish: { [weak self] total in
                          self?.isClicking = false
                          self?.clicksDone = total
                          self?.status = "Auto clicker stopped after \(total) clicks."
                      })
    }

    // MARK: Hold & React

    private func ensureScreenAccess() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        CGRequestScreenCaptureAccess()
        status = "Allow Macro under Privacy & Security → Screen & System Audio Recording, then quit and reopen Macro."
        return false
    }

    func pickSpot(fromButton: Bool) {
        guard !isReacting, !isPicking else { return }
        guard ensureScreenAccess() else { return }
        isPicking = true
        status = fromButton ? "Put the pointer on the spot to watch — picking in 3 s…" : "Picking the spot under the pointer…"
        DispatchQueue.main.asyncAfter(deadline: .now() + (fromButton ? buttonStartDelay : 0)) { [weak self] in
            let p = CGEvent(source: nil)?.location ?? .zero
            Task { @MainActor in
                guard let self else { return }
                let color = await ScreenWatcher.sample(at: p)
                self.isPicking = false
                guard let color else {
                    self.status = "Couldn't read the screen. Check Screen Recording access for Macro."
                    return
                }
                var config = self.react
                config.pointX = p.x
                config.pointY = p.y
                config.pickedColor = color
                self.react = config
                self.status = "Watching the spot at \(Int(p.x)), \(Int(p.y))."
            }
        }
    }

    func toggleReaction(fromButton: Bool) {
        if isReacting {
            reactCancelled = true
            reactor.stop()
            return
        }
        guard !isRecording else {
            status = "Stop recording first (F6)."
            return
        }
        guard let point = react.point else {
            status = "Pick the spot to watch first (Pick button, or ⌥F10 with the pointer on it)."
            return
        }
        guard ensureTrusted(), ensureScreenAccess() else { return }
        player.stop()
        clicker.stop()

        isReacting = true
        reactCancelled = false
        reactProgress = ReactionProgress()
        let config = react
        let delay = fromButton ? buttonStartDelay : 0
        status = delay > 0 ? "Hold & React starts in \(Int(delay)) s — put the pointer where it should hold." : "Hold & React running… F10 or F8 stops."

        Task { @MainActor in
            do {
                try await self.watcher.start(at: point)
            } catch {
                self.isReacting = false
                self.status = "Couldn't watch the screen: \(error.localizedDescription)"
                return
            }
            if self.reactCancelled {
                await self.watcher.stop()
                self.isReacting = false
                self.status = "Hold & React stopped."
                return
            }
            self.reactor.start(config, watcher: self.watcher, startDelay: delay, onProgress: { [weak self] p in
                guard let self else { return }
                self.reactProgress = p
                self.status = "Cycle \(p.cycle): \(p.phase). F10 stops."
            }, onFinish: { [weak self] p in
                guard let self else { return }
                self.reactProgress = p
                self.isReacting = false
                self.liveColor = nil
                Task { await self.watcher.stop() }
                self.status = "Hold & React stopped after \(p.cycle) cycles — \(p.triggers) triggered, \(p.timeouts) timed out."
            })
        }
    }

    func stopEverything() {
        if isRecording { toggleRecording(fromButton: false) }
        player.stop()
        clicker.stop()
        if isReacting { toggleReaction(fromButton: false) }
    }

    // MARK: Editing

    func binding(for id: UUID) -> Binding<Macro>? {
        guard macros.contains(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { self.macros.first(where: { $0.id == id }) ?? .placeholder },
            set: { newValue in
                guard let i = self.macros.firstIndex(where: { $0.id == id }) else { return }
                self.macros[i] = newValue
                self.scheduleSave()
            }
        )
    }

    func duplicate(_ id: UUID) {
        guard let i = macros.firstIndex(where: { $0.id == id }) else { return }
        var copy = macros[i]
        copy.id = UUID()
        copy.created = Date()
        copy.name += " copy"
        macros.insert(copy, at: i + 1)
        selection = copy.id
        saveNow()
    }

    func delete(_ id: UUID) {
        guard let i = macros.firstIndex(where: { $0.id == id }) else { return }
        let name = macros[i].name
        macros.remove(at: i)
        if selection == id {
            selection = macros.indices.contains(i) ? macros[i].id : macros.last?.id
        }
        saveNow()
        status = "Deleted “\(name)”."
    }

    func revealMacrosFolder() {
        let file = MacroStore.url
        let target = FileManager.default.fileExists(atPath: file.path) ? file : MacroStore.folder
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        MacroStore.save(macros)
    }
}
