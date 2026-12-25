import Foundation

enum DropConfig {
    static let hold: TimeInterval = 1.5
    static let holdHint = "Hold left click for \(hold) seconds"
    // Suppress click flashes without adding any time to the hold.
    static let ringDelay: TimeInterval = 0.18
    static let jitter: CGFloat = 9
}

struct Hold {
    private(set) var origin: CGPoint?
    private var began = 0.0
    mutating func down(_ p: CGPoint, at t: TimeInterval) {
        origin = p
        began = t
    }
    mutating func moved(_ p: CGPoint) {
        if let q = origin, hypot(p.x-q.x,p.y-q.y) > DropConfig.jitter { reset() }
    }
    func remaining(_ t: TimeInterval) -> TimeInterval {
        max(0, began + DropConfig.hold - t)
    }
    func progress(_ t: TimeInterval) -> Double? {
        guard origin != nil, t >= began + DropConfig.ringDelay else { return nil }
        return min(1, (t - began) / DropConfig.hold)
    }
    func due(_ t: TimeInterval) -> Bool { origin != nil && remaining(t) == 0 }
    mutating func reset() { origin = nil }
}

// SpeechTranscriber can revise the entire current phrase on every character.
struct Transcript {
    struct Part {
        var start: Double
        var end: Double
        var value: String
        var final: Bool
    }
    private var parts = [Part]()
    mutating func accept(start: Double, end: Double, value: String, final: Bool) {
        let e = max(end,start+0.0001)
        let overlaps: (Part)->Bool = { abs($0.start-start) < 0.00005 || ($0.start < e-0.00005 && $0.end > start+0.00005) }
        if !final && parts.contains(where: { $0.final && overlaps($0) }) { return }
        parts.removeAll(where: overlaps)
        parts.append(Part(start: start,end: e,value: value,final: final))
        parts.sort { $0.start < $1.start }
    }
    var text: String {
        parts.map(\.value).joined()
             .replacingOccurrences(of: #"[ \t]+([，。！？、：；）】])"#, with: "$1", options:.regularExpression)
             .trimmingCharacters(in:.whitespacesAndNewlines)
    }
}

// The up event ending dictation can never complete a paste click.
struct PasteClick {
    private var start: CGPoint?
    mutating func down(_ point: CGPoint) { start = point }
    mutating func move(_ point: CGPoint) {
        if let p = start, hypot(p.x-point.x,p.y-point.y) > 6 { start = nil }
    }
    mutating func up(_ point: CGPoint) -> CGPoint? {
        move(point)
        defer { start = nil }
        return start
    }
}

struct TranscriptHistory {
    private(set) var entries:[String] = []
    mutating func save(_ text:String) {
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        entries.removeAll { $0 == text }
        entries.insert(text,at:0)
        if entries.count > 10 { entries.removeLast() }
    }
    mutating func clear() { entries.removeAll() }
    static func title(_ text:String)->String {
        let line = text.split(whereSeparator:{ $0.isWhitespace }).joined(separator:" ")
        return String(line.prefix(32)) + (line.count > 32 ? "…" : "")
    }
}
