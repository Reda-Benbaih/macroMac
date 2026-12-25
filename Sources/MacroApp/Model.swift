import Foundation

enum EventKind: String, Codable {
    case move, down, up, drag, scroll, keyDown, keyUp, flags
}

/// One recorded input event. `t` is seconds since the recording started.
struct MacroEvent: Codable, Hashable {
    var t: Double
    var kind: EventKind
    var x: Double = 0
    var y: Double = 0
    var button: Int = 0
    var clickState: Int = 1
    var keyCode: Int = 0
    var flags: UInt64 = 0
    var dx: Int = 0
    var dy: Int = 0
}

struct Macro: Codable, Identifiable {
    var id = UUID()
    var name: String
    var created = Date()
    /// Total length of one run, including any pause after the last event.
    var duration: Double
    var events: [MacroEvent]
    var speed: Double = 1
    /// 0 means repeat forever.
    var repeats: Int = 1

    var clickCount: Int { events.filter { $0.kind == .down }.count }
    var keyCount: Int { events.filter { $0.kind == .keyDown }.count }

    var summary: String {
        "\(events.count) events · \(formatSeconds(duration))"
    }

    static let placeholder = Macro(name: "", duration: 0, events: [])
}

func formatSeconds(_ s: Double) -> String {
    if s < 60 { return String(format: "%.1fs", s) }
    let m = Int(s) / 60
    return String(format: "%dm %02ds", m, Int(s) % 60)
}

enum MacroStore {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Macro", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var url: URL { folder.appendingPathComponent("macros.json") }

    static func load() -> [Macro] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        do {
            return try dec.decode([Macro].self, from: data)
        } catch {
            // Keep the unreadable file instead of overwriting it on the next save.
            let backup = folder.appendingPathComponent("macros-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: backup)
            return []
        }
    }

    static func save(_ macros: [Macro]) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(macros) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
