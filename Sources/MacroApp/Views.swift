import SwiftUI

@main
struct MacroApp: App {
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup("Macro") {
            ContentView()
                .environmentObject(app)
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        VStack(spacing: 0) {
            if !app.trusted { PermissionBanner() }
            TabView {
                MacrosView()
                    .tabItem { Text("Macros") }
                AutoClickerView()
                    .tabItem { Text("Auto Clicker") }
                ReactionView()
                    .tabItem { Text("Hold & React") }
            }
            .padding([.horizontal, .top], 10)
            .padding(.bottom, 6)
            Divider()
            StatusBar()
        }
        .frame(minWidth: 780, minHeight: 500)
        .onAppear { app.start() }
    }
}

// MARK: - Macros tab

struct MacrosView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $app.selection) {
                    ForEach(app.macros) { macro in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(macro.name.isEmpty ? "Untitled" : macro.name).lineLimit(1)
                            Text(macro.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                        .contextMenu {
                            Button("Duplicate") { app.duplicate(macro.id) }
                            Button("Delete", role: .destructive) { app.delete(macro.id) }
                        }
                    }
                }
                .listStyle(.sidebar)
                Divider()
                VStack(spacing: 6) {
                    Button {
                        app.toggleRecording(fromButton: true)
                    } label: {
                        Label(app.isRecording ? "Stop Recording" : "Record",
                              systemImage: app.isRecording ? "stop.circle.fill" : "record.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.large)
                    .disabled(app.isPlaying || app.isClicking || app.isReacting)
                    Text("or press F6 anywhere")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
            }
            .frame(width: 240)

            Divider()

            Group {
                if app.isRecording {
                    RecordingView()
                } else if let id = app.selection, let binding = app.binding(for: id) {
                    MacroDetail(macro: binding)
                } else {
                    EmptyStateView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct MacroDetail: View {
    @EnvironmentObject var app: AppState
    @Binding var macro: Macro

    private var forever: Binding<Bool> {
        Binding(get: { macro.repeats == 0 }, set: { macro.repeats = $0 ? 0 : 1 })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                TextField("Macro name", text: $macro.name)
                    .textFieldStyle(.plain)
                    .font(.title2.weight(.semibold))

                HStack(spacing: 28) {
                    StatView(label: "Length", value: formatSeconds(macro.duration))
                    StatView(label: "Events", value: "\(macro.events.count)")
                    StatView(label: "Clicks", value: "\(macro.clickCount)")
                    StatView(label: "Key presses", value: "\(macro.keyCount)")
                }

                GroupBox("Playback") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Speed").frame(width: 70, alignment: .leading)
                            Slider(value: $macro.speed, in: 0.25...4, step: 0.25)
                            Text(String(format: "%.2g×", macro.speed))
                                .monospacedDigit()
                                .frame(width: 48, alignment: .trailing)
                        }
                        HStack(spacing: 16) {
                            Text("Repeat").frame(width: 70, alignment: .leading)
                            Toggle("Forever", isOn: forever)
                            if macro.repeats > 0 {
                                Stepper(value: $macro.repeats, in: 1...100_000) {
                                    Text(macro.repeats == 1 ? "1 time" : "\(macro.repeats) times")
                                        .monospacedDigit()
                                }
                            }
                            Spacer()
                        }
                    }
                    .padding(8)
                }

                HStack(spacing: 12) {
                    Button {
                        app.togglePlay(fromButton: true)
                    } label: {
                        Label(app.isPlaying ? "Stop" : "Play", systemImage: app.isPlaying ? "stop.fill" : "play.fill")
                            .frame(minWidth: 90)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Text(app.isPlaying ? "Run \(max(app.currentLoop, 1))" : "Starts 3 s after you click, or instantly with F7")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Duplicate") { app.duplicate(macro.id) }
                    Button("Delete", role: .destructive) { app.delete(macro.id) }
                }

                HotkeyHelp()
            }
            .padding(24)
        }
    }
}

struct StatView: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.weight(.medium)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct RecordingView: View {
    @EnvironmentObject var app: AppState
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 14) {
            Circle()
                .fill(.red)
                .frame(width: 22, height: 22)
                .opacity(pulse ? 0.35 : 1)
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
                .onAppear { pulse = true }
            Text("Recording").font(.title2.weight(.semibold))
            Text("\(app.recordedCount) events")
                .font(.title3)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text("Do your clicks and keystrokes in any app, then press F6 to stop.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Stop Recording") { app.toggleRecording(fromButton: true) }
                .controlSize(.large)
        }
        .padding(30)
    }
}

struct EmptyStateView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "keyboard")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("No macro selected").font(.title3.weight(.semibold))
            Text("Press F6 anywhere, do your clicks and keystrokes,\nthen press F6 again to save them as a macro.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HotkeyHelp().frame(maxWidth: 380).padding(.top, 10)
        }
        .padding(30)
    }
}

struct HotkeyHelp: View {
    private let rows: [(String, String)] = [
        ("F6", "Start / stop recording"),
        ("F7", "Play / stop the selected macro"),
        ("F8", "Stop everything"),
        ("F9", "Start / stop the auto clicker"),
        ("F10", "Start / stop Hold & React"),
        ("⌥F10", "Pick the spot under the pointer"),
    ]

    var body: some View {
        GroupBox("Hotkeys (work from any app)") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows, id: \.0) { key, action in
                    HStack(spacing: 10) {
                        Text(key)
                            .font(.system(.callout, design: .monospaced).weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.15)))
                        Text(action).font(.callout)
                    }
                }
                Text("On a laptop keyboard you may need to hold fn.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }
}

// MARK: - Auto clicker tab

struct AutoClickerView: View {
    @EnvironmentObject var app: AppState

    private var noLimit: Binding<Bool> {
        Binding(get: { app.clickLimit == 0 }, set: { app.clickLimit = $0 ? 0 : 100 })
    }

    private var rate: String {
        let perSecond = 1000 / max(1, app.clickInterval)
        return perSecond >= 10 ? String(format: "≈ %.0f clicks per second", perSecond)
                               : String(format: "≈ %.1f clicks per second", perSecond)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Auto Clicker").font(.title2.weight(.semibold))
                    Text("Clicks over and over wherever the mouse pointer is.")
                        .foregroundStyle(.secondary)
                }

                GroupBox("Settings") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Every").frame(width: 80, alignment: .leading)
                            TextField("", value: $app.clickInterval, format: .number)
                                .frame(width: 80)
                                .multilineTextAlignment(.trailing)
                            Text("ms")
                            Text(rate).foregroundStyle(.secondary).padding(.leading, 8)
                        }
                        HStack {
                            Text("Button").frame(width: 80, alignment: .leading)
                            Picker("", selection: $app.clickButton) {
                                Text("Left").tag(0)
                                Text("Right").tag(1)
                                Text("Middle").tag(2)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 240)
                        }
                        HStack {
                            Text("Click").frame(width: 80, alignment: .leading)
                            Picker("", selection: $app.doubleClick) {
                                Text("Single").tag(false)
                                Text("Double").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 160)
                        }
                        HStack(spacing: 16) {
                            Text("Stop after").frame(width: 80, alignment: .leading)
                            Toggle("Never", isOn: noLimit)
                            if app.clickLimit > 0 {
                                Stepper(value: $app.clickLimit, in: 1...1_000_000, step: 10) {
                                    Text("\(app.clickLimit) clicks").monospacedDigit()
                                }
                            }
                        }
                    }
                    .padding(8)
                    .disabled(app.isClicking)
                }

                HStack(spacing: 12) {
                    Button {
                        app.toggleClicker(fromButton: true)
                    } label: {
                        Label(app.isClicking ? "Stop" : "Start", systemImage: app.isClicking ? "stop.fill" : "cursorarrow.click.2")
                            .frame(minWidth: 90)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.large)
                    Text(app.isClicking ? "\(app.clicksDone) clicks" : "Starts 3 s after you click, or instantly with F9")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                HotkeyHelp()
            }
            .padding(24)
        }
    }
}

// MARK: - Hold & React tab

extension RGB {
    var color: Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
}

struct Swatch: View {
    let rgb: RGB?

    var body: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(rgb?.color ?? Color.secondary.opacity(0.12))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.4)))
            .overlay { if rgb == nil { Text("?").foregroundStyle(.secondary) } }
            .frame(width: 26, height: 26)
    }
}

struct ReactionView: View {
    @EnvironmentObject var app: AppState

    private var forever: Binding<Bool> {
        Binding(get: { app.react.cycles == 0 }, set: { app.react.cycles = $0 ? 0 : 10 })
    }

    /// How far the live color is from what we compare it against.
    private var liveDifference: Double? {
        guard let live = app.liveColor else { return nil }
        if app.react.matchPicked, let target = app.react.pickedColor { return live.distance(to: target) }
        if let base = app.reactProgress.baseline { return live.distance(to: base) }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hold & React").font(.title2.weight(.semibold))
                    Text("Holds the mouse for the time you set, lets go, then watches one spot on the screen. The moment that spot changes, it spam-clicks, then starts over.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                GroupBox("1 · Hold") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Hold").frame(width: 100, alignment: .leading)
                            Picker("", selection: $app.react.holdButton) {
                                Text("Nothing").tag(-1)
                                Text("Left button").tag(0)
                                Text("Right button").tag(1)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 320)
                            Spacer()
                        }
                        if app.react.holdButton >= 0 {
                            HStack {
                                Text("Let go").frame(width: 100, alignment: .leading)
                                Picker("", selection: $app.react.releaseOnChange) {
                                    Text("After a set time").tag(false)
                                    Text("When the spot changes").tag(true)
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(width: 320)
                            }
                            if !app.react.releaseOnChange {
                                HStack {
                                    Text("Hold for").frame(width: 100, alignment: .leading)
                                    TextField("", value: $app.react.holdSeconds, format: .number.precision(.fractionLength(0...2)))
                                        .frame(width: 60)
                                        .multilineTextAlignment(.trailing)
                                    Stepper("", value: $app.react.holdSeconds, in: 0.05...60, step: 0.1)
                                        .labelsHidden()
                                    Text("seconds, then let go and watch the spot")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(8)
                }

                GroupBox("2 · Watch a spot") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Swatch(rgb: app.react.pickedColor)
                            if let p = app.react.point {
                                Text("Spot at \(Int(p.x)), \(Int(p.y))").monospacedDigit()
                            } else {
                                Text("No spot picked yet").foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(app.isPicking ? "Picking…" : "Pick spot (3 s)") { app.pickSpot(fromButton: true) }
                                .disabled(app.isPicking || app.isReacting)
                        }
                        Text("Or put the pointer on the spot and press ⌥F10. The pointer itself is ignored when reading the screen.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack {
                            Text("Trigger when").frame(width: 100, alignment: .leading)
                            Picker("", selection: $app.react.matchPicked) {
                                Text("It changes").tag(false)
                                Text("It turns the picked color").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 340)
                        }
                        HStack {
                            Text("Sensitivity").frame(width: 100, alignment: .leading)
                            Slider(value: $app.react.tolerance, in: 5...150, step: 1)
                                .frame(width: 240)
                            Text("\(Int(app.react.tolerance))").monospacedDigit().frame(width: 34, alignment: .trailing)
                            Text(app.react.matchPicked ? "how close counts as a match" : "how big a change counts")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("Wait first").frame(width: 100, alignment: .leading)
                            Stepper(value: $app.react.settle, in: 0...10, step: 0.1) {
                                Text(String(format: "%.1f s", app.react.settle)).monospacedDigit()
                            }
                            Text(app.react.holdButton >= 0 && !app.react.releaseOnChange
                                 ? "after letting go, before watching, so the release doesn't set it off"
                                 : "before watching, so the start of the hold doesn't set it off")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("Calm for").frame(width: 100, alignment: .leading)
                            Stepper(value: $app.react.calmTime, in: 0...5, step: 0.1) {
                                Text(String(format: "%.1f s", app.react.calmTime)).monospacedDigit()
                            }
                            Text("the spot must stay still this long before it starts watching for the event")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("Give up after").frame(width: 100, alignment: .leading)
                            Stepper(value: $app.react.timeout, in: 1...600, step: 1) {
                                Text("\(Int(app.react.timeout)) s").monospacedDigit()
                            }
                            Text("then let go and start a new cycle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if app.isReacting {
                            HStack(spacing: 10) {
                                Swatch(rgb: app.liveColor)
                                Text("Live")
                                if let d = liveDifference {
                                    Text("difference \(Int(d)) / trigger at \(Int(app.react.tolerance))")
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(app.reactProgress.phase)
                                .font(.callout.weight(.medium))
                        }
                        if let d = app.reactProgress.lastTriggerDifference {
                            Text("Last trigger: difference was \(Int(d)) (trigger at \(Int(app.react.tolerance))). If it fires too early, raise Sensitivity above numbers you see when nothing is happening.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(8)
                }

                GroupBox("3 · Spam click") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Click").frame(width: 100, alignment: .leading)
                            Picker("", selection: $app.react.spamButton) {
                                Text("Left").tag(0)
                                Text("Right").tag(1)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 160)
                        }
                        HStack {
                            Text("Every").frame(width: 100, alignment: .leading)
                            TextField("", value: $app.react.spamIntervalMs, format: .number)
                                .frame(width: 70)
                                .multilineTextAlignment(.trailing)
                            Text("ms, for")
                            TextField("", value: $app.react.spamSeconds, format: .number)
                                .frame(width: 60)
                                .multilineTextAlignment(.trailing)
                            Text("seconds")
                        }
                    }
                    .padding(8)
                }

                GroupBox("Repeat") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 16) {
                            Text("Cycles").frame(width: 100, alignment: .leading)
                            Toggle("Forever", isOn: forever)
                            if app.react.cycles > 0 {
                                Stepper(value: $app.react.cycles, in: 1...100_000) {
                                    Text("\(app.react.cycles) times").monospacedDigit()
                                }
                            }
                            Spacer()
                        }
                        HStack {
                            Text("Pause").frame(width: 100, alignment: .leading)
                            Stepper(value: $app.react.pause, in: 0...60, step: 0.5) {
                                Text(String(format: "%.1f s", app.react.pause)).monospacedDigit()
                            }
                            Text("between cycles").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                }
                .disabled(app.isReacting)

                HStack(spacing: 12) {
                    Button {
                        app.toggleReaction(fromButton: true)
                    } label: {
                        Label(app.isReacting ? "Stop" : "Start", systemImage: app.isReacting ? "stop.fill" : "bolt.fill")
                            .frame(minWidth: 90)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .controlSize(.large)
                    .disabled(app.react.point == nil && !app.isReacting)

                    if app.isReacting || app.reactProgress.cycle > 0 {
                        Text("Cycle \(app.reactProgress.cycle) · \(app.reactProgress.triggers) triggered · \(app.reactProgress.timeouts) timed out")
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Starts 3 s after you click, or instantly with F10")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                HotkeyHelp()
            }
            .padding(24)
        }
    }
}

// MARK: - Chrome

struct PermissionBanner: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("Macro needs Accessibility access").font(.headline)
                Text("macOS only lets apps record and replay your mouse and keyboard after you allow them in Privacy & Security → Accessibility. Turn Macro on there; this banner goes away by itself.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Open Settings") { app.openAccessibilitySettings() }
        }
        .padding(12)
        .background(Color.orange.opacity(0.12))
    }
}

struct StatusBar: View {
    @EnvironmentObject var app: AppState

    private var color: Color {
        if app.isRecording { return .red }
        if app.isPlaying { return .green }
        if app.isClicking { return .orange }
        if app.isReacting { return .purple }
        return .secondary.opacity(0.5)
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(app.status).lineLimit(1)
            Spacer()
            Button("Show Saved File") { app.revealMacrosFolder() }
                .buttonStyle(.link)
            Text("\(app.macros.count) macro\(app.macros.count == 1 ? "" : "s")")
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}
