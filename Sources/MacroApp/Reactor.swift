import Cocoa
import QuartzCore

/// Settings for Hold & React, saved between launches.
struct ReactionConfig: Codable {
    var holdButton = 0          // -1 = don't hold anything
    var holdSeconds: Double = 1 // how long to hold before letting go
    var releaseOnChange = false // true: keep holding until the spot changes instead
    var spamButton = 0
    var pointX: Double?
    var pointY: Double?
    var pickedColor: RGB?
    var matchPicked = false     // false: trigger when the spot changes; true: when it turns the picked color
    var tolerance: Double = 40
    var settle: Double = 0.5    // seconds to wait after pressing before watching
    var calmTime: Double = 0.3  // the spot must stay still this long before watching starts
    var timeout: Double = 30    // give up and start a new cycle after this long
    var spamIntervalMs: Double = 50
    var spamSeconds: Double = 3
    var pause: Double = 1
    var cycles = 0              // 0 = forever

    var point: CGPoint? {
        guard let pointX, let pointY else { return nil }
        return CGPoint(x: pointX, y: pointY)
    }

    init() {}

    /// Reads saved settings, filling in defaults for anything missing,
    /// so adding a new setting never wipes the saved spot.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ReactionConfig()
        holdButton = try c.decodeIfPresent(Int.self, forKey: .holdButton) ?? d.holdButton
        holdSeconds = try c.decodeIfPresent(Double.self, forKey: .holdSeconds) ?? d.holdSeconds
        releaseOnChange = try c.decodeIfPresent(Bool.self, forKey: .releaseOnChange) ?? d.releaseOnChange
        spamButton = try c.decodeIfPresent(Int.self, forKey: .spamButton) ?? d.spamButton
        pointX = try c.decodeIfPresent(Double.self, forKey: .pointX)
        pointY = try c.decodeIfPresent(Double.self, forKey: .pointY)
        pickedColor = try c.decodeIfPresent(RGB.self, forKey: .pickedColor)
        matchPicked = try c.decodeIfPresent(Bool.self, forKey: .matchPicked) ?? d.matchPicked
        tolerance = try c.decodeIfPresent(Double.self, forKey: .tolerance) ?? d.tolerance
        settle = try c.decodeIfPresent(Double.self, forKey: .settle) ?? d.settle
        calmTime = try c.decodeIfPresent(Double.self, forKey: .calmTime) ?? d.calmTime
        timeout = try c.decodeIfPresent(Double.self, forKey: .timeout) ?? d.timeout
        spamIntervalMs = try c.decodeIfPresent(Double.self, forKey: .spamIntervalMs) ?? d.spamIntervalMs
        spamSeconds = try c.decodeIfPresent(Double.self, forKey: .spamSeconds) ?? d.spamSeconds
        pause = try c.decodeIfPresent(Double.self, forKey: .pause) ?? d.pause
        cycles = try c.decodeIfPresent(Int.self, forKey: .cycles) ?? d.cycles
    }

    static func load() -> ReactionConfig {
        guard let data = UserDefaults.standard.data(forKey: "reactionConfig"),
              let config = try? JSONDecoder().decode(ReactionConfig.self, from: data) else { return ReactionConfig() }
        return config
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: "reactionConfig")
        }
    }
}

struct ReactionProgress {
    var cycle = 0
    var triggers = 0
    var timeouts = 0
    var phase = ""
    var baseline: RGB?
    var lastTriggerDifference: Double?
}

/// Hold → wait for the watched spot to change → release → spam click → repeat.
final class Reactor {
    private let stopFlag = StopFlag()
    private(set) var isRunning = false

    func start(_ s: ReactionConfig, watcher: ScreenWatcher, startDelay: Double,
               onProgress: @escaping (ReactionProgress) -> Void,
               onFinish: @escaping (ReactionProgress) -> Void) {
        guard !isRunning else { return }
        isRunning = true
        stopFlag.set(false)
        let flag = stopFlag
        let interval = max(1, s.spamIntervalMs) / 1000

        let thread = Thread {
            let poster = EventPoster()
            var prog = ReactionProgress()
            func report() {
                let p = prog
                DispatchQueue.main.async { onProgress(p) }
            }
            func now() -> CFTimeInterval { CACurrentMediaTime() }
            func pointer() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

            // While a button is held, re-send it every 50 ms so the game
            // keeps seeing it pressed.
            var holding = false
            var lastKeepAlive: CFTimeInterval = 0
            func keepAlive() {
                guard holding, now() - lastKeepAlive >= 0.05 else { return }
                poster.drag(button: s.holdButton, at: pointer())
                lastKeepAlive = now()
            }
            func waitHolding(until t: CFTimeInterval) -> Bool {
                while now() < t {
                    if flag.isSet { return false }
                    keepAlive()
                    Thread.sleep(forTimeInterval: 0.002)
                }
                return !flag.isSet
            }
            func letGo() {
                guard holding else { return }
                poster.release(button: s.holdButton, at: pointer())
                holding = false
            }

            if flag.wait(until: now() + startDelay) {
                cycles: while s.cycles == 0 || prog.cycle < s.cycles {
                    prog.cycle += 1
                    prog.baseline = nil
                    if s.holdButton >= 0 {
                        poster.press(button: s.holdButton, at: pointer())
                        holding = true
                        lastKeepAlive = now()
                    }

                    if holding && !s.releaseOnChange {
                        prog.phase = String(format: "Holding for %.2g s", s.holdSeconds)
                        report()
                        if !waitHolding(until: now() + s.holdSeconds) { break cycles }
                        letGo()
                    }

                    prog.phase = "Waiting \(String(format: "%.1f", s.settle)) s before watching"
                    report()

                    if !waitHolding(until: now() + s.settle) { break cycles }

                    // Arm: wait until the spot has stopped moving for a moment, so the
                    // end of the release animation doesn't count as the event.
                    // In "picked color" mode it must also NOT already look like the event.
                    prog.phase = "Waiting for the spot to calm down"
                    prog.baseline = nil
                    report()
                    let deadline = now() + s.timeout
                    let calmLimit = max(4, s.tolerance / 3)
                    var baseline: RGB?
                    var calmSince = now()
                    var armed = false
                    while !armed {
                        if flag.isSet { break cycles }
                        if now() >= deadline { break }
                        keepAlive()
                        if let c = watcher.latest {
                            if let b = baseline, c.distance(to: b) <= calmLimit {
                                if now() - calmSince >= s.calmTime {
                                    let looksLikeEvent = s.matchPicked
                                        && (s.pickedColor.map { c.distance(to: $0) <= s.tolerance } ?? false)
                                    if looksLikeEvent {
                                        prog.phase = "Spot already looks like the picked color — waiting for it to go away"
                                        report()
                                        calmSince = now()
                                    } else {
                                        armed = true
                                    }
                                }
                            } else {
                                baseline = c
                                calmSince = now()
                            }
                        }
                        Thread.sleep(forTimeInterval: 0.002)
                    }

                    // Watch: the change has to last 20 ms, so a one-frame flicker doesn't count.
                    var triggered = false
                    if armed {
                        prog.baseline = baseline
                        prog.phase = holding ? "Holding — watching for the event" : "Watching for the event"
                        report()
                        var trueSince: CFTimeInterval?
                        while true {
                            if flag.isSet { break cycles }
                            keepAlive()
                            if let c = watcher.latest {
                                let hit: Bool
                                let diff: Double
                                if s.matchPicked, let target = s.pickedColor {
                                    diff = c.distance(to: target)
                                    hit = diff <= s.tolerance
                                } else {
                                    diff = c.distance(to: baseline ?? c)
                                    hit = diff > s.tolerance
                                }
                                if hit {
                                    if let t0 = trueSince {
                                        if now() - t0 >= 0.02 {
                                            triggered = true
                                            prog.lastTriggerDifference = diff
                                        }
                                    } else {
                                        trueSince = now()
                                    }
                                } else {
                                    trueSince = nil
                                }
                            }
                            if triggered || now() >= deadline { break }
                            Thread.sleep(forTimeInterval: 0.002)
                        }
                    }

                    letGo()

                    if triggered {
                        prog.triggers += 1
                        prog.phase = "Changed! Spam clicking"
                        report()
                        let base = now()
                        var n = 0
                        while now() < base + s.spamSeconds {
                            poster.click(button: s.spamButton, at: pointer(), clickState: 1)
                            n += 1
                            if !flag.wait(until: base + Double(n) * interval) { break cycles }
                        }
                    } else {
                        prog.timeouts += 1
                        prog.phase = armed
                            ? "Nothing happened in \(Int(s.timeout)) s — starting over"
                            : "The spot never calmed down — pick a spot that stays still"
                        report()
                    }

                    if !flag.wait(until: now() + s.pause) { break cycles }
                }
            }
            poster.releaseAll()
            prog.phase = "Stopped"
            let final = prog
            DispatchQueue.main.async { [weak self] in
                self?.isRunning = false
                onFinish(final)
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() { stopFlag.set(true) }
}
