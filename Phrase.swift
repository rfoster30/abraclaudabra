// The phrases that start calls, one per app, and whether something heard counts as one of them.
import AppKit

enum Target: String, CaseIterable {
    case claude, duet
    var name: String { self == .claude ? "Claude" : "Claude Duet" }
    var standard: String { self == .claude ? "Abraclaudabra" : "Hocus Pocus" }
}
let duetInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: duetID) != nil

enum Phrase {
    static var override: [Target: String]?          // tests only
    // An empty phrase means that app is turned off.
    static func text(_ t: Target) -> String {
        if let o = override { return o[t] ?? "" }
        if t == .duet, !duetInstalled { return "" }
        return UserDefaults.standard.string(forKey: "phrase." + t.rawValue) ?? t.standard
    }
    static func set(_ t: Target, _ s: String) { UserDefaults.standard.set(s, forKey: "phrase." + t.rawValue); setLearned(t, []) }
    // Other ways this Mac writes the phrase down, collected by "Practice".
    static func learned(_ t: Target) -> [String] { override == nil ? UserDefaults.standard.stringArray(forKey: "heardAs." + t.rawValue) ?? [] : [] }
    static func setLearned(_ t: Target, _ v: [String]) { UserDefaults.standard.set(v, forKey: "heardAs." + t.rawValue) }
    static var active: [Target] { Target.allCases.filter { !text($0).isEmpty } }
    static var spoken: String { active.map { "“\(text($0))”" }.joined(separator: " or ") }

    // Up to 1.1 there was one phrase and a choice of app. A custom phrase stays with the app it was calling.
    static func upgrade() {
        let u = UserDefaults.standard
        guard let old = u.string(forKey: "phrase") ?? u.string(forKey: "callWith").map({ _ in "" }) else { return }
        let t: Target = u.string(forKey: "callWith") == "duet" && duetInstalled ? .duet : .claude
        if !old.isEmpty, old != Target.claude.standard {
            let heard = u.stringArray(forKey: "heardAs") ?? []
            set(t, old); setLearned(t, heard)
        }
        for k in ["phrase", "callWith", "heardAs"] { u.removeObject(forKey: k) }
    }
    // Names speech recognition is known to write differently.
    private static let alike: [String: Set<String>] = ["claude": ["claud", "cloud", "clod", "clawed", "claudia"], "call": ["called"], "duet": ["duets", "dude"]]

    static func words(_ s: String) -> [String] {
        s.lowercased().replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
    // The original spell, and ways "Abraclaudabra" gets written down, all count as the same word.
    private static func joined(_ w: some Sequence<String>) -> String {
        let j = w.joined()
        return ["abracadabra", "abraclaudeabra", "abracloudabra", "abraclawdabra"].contains(j) ? "abraclaudabra" : j
    }
    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 0..<a.count {
            var last = row[0]; row[0] = i + 1
            for j in 0..<b.count { let up = row[j + 1]; row[j + 1] = min(up + 1, row[j] + 1, last + (a[i] == b[j] ? 0 : 1)); last = up }
        }
        return row[b.count]
    }
    private static func same(_ heard: String, _ want: String) -> Bool {
        heard == want || alike[want]?.contains(heard) == true || (want.count >= 6 && heard.first == want.first && distance(heard, want) <= 1)
    }
    // Which app was asked for, if a phrase is among the last few words heard.
    static func hit(_ heard: String) -> Target? {
        active.first { t in matches(heard, text(t)) || learned(t).contains { matches(heard, $0, exact: true) } }
    }
    // One-word phrases must match exactly.
    static func matches(_ heard: String, _ form: String, exact: Bool = false) -> Bool {
        let want = words(form), n = want.count
        guard n > 0 else { return false }
        let tail = Array(words(heard).suffix(n + 2)), whole = joined(want)
        for size in max(1, n - 1)...(n + 2) where size <= tail.count {
            for i in 0...(tail.count - size) {
                let part = tail[i..<(i + size)]
                if joined(part) == whole { return true }               // "hey jarvis" heard as "heyjarvis"
                if !exact, n > 1, size == n, zip(part, want).allSatisfy({ same($0, $1) }) { return true }
            }
        }
        return false
    }
    enum Lesson { case known, learned, tooDifferent }
    static func learn(_ t: Target, _ heard: String) -> Lesson {
        if let h = hit(heard) { return h == t ? .known : .tooDifferent }
        let a = words(heard).joined(), b = words(text(t)).joined()
        guard a.count >= 5, Double(distance(a, b)) <= Double(max(a.count, b.count)) * 0.5 else { return .tooDifferent }
        setLearned(t, Array((learned(t) + [words(heard).joined(separator: " ")]).suffix(6)))
        return .learned
    }
    static func clean(_ s: String) -> String { String(s.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(40)) }
    static func problem(_ t: Target, _ s: String) -> String? {
        let others = active.filter { $0 != t }
        if s.isEmpty { return others.isEmpty ? "At least one app needs a magic word." : nil }
        if words(s).joined().count < 5 { return "That’s too short. It would go off by accident all day." }
        for o in others where matches(s, text(o)) || matches(text(o), s) { return "Too close to “\(text(o))”, which calls \(o.name)." }
        return nil
    }
    static func caution(_ s: String) -> String? {
        words(s).count == 1 && s.count < 9 ? "One word can go off by accident. Two or three words work better." : nil
    }
}
