// Abraclaudabra: waits for one spoken phrase, then presses the voice button in Claude.
//   Claude in front -> the chat or Code session you are looking at
//   any other app   -> a new Claude chat
// Speech is recognized on this Mac only. Nothing heard is saved or sent.
import AppKit
import AVFoundation
import CoreAudio
import Speech
import SwiftUI
import ApplicationServices
import IOKit.ps

let claudeID = "com.anthropic.claudefordesktop"
let duetID = "com.anthropic.aibo.macOS"
let duetShortcut = "Start Duet Call"      // wraps Duet's own "Start Voice Conversation" action
var pauseForOthers: Bool {                // off while another app, such as Zoom, is using the mic
    get { UserDefaults.standard.object(forKey: "pauseForOthers") as? Bool ?? true }
    set { UserDefaults.standard.set(newValue, forKey: "pauseForOthers") }
}
let buttonNames: Set<String> = ["use voice mode", "talk to claude"]

func log(_ s: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/call-claude.log")
    let line = ISO8601DateFormatter().string(from: Date()) + " Listener: " + s + "\n"
    // Private to this user, and trimmed to the latest part once it passes 200 KB.
    if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 200_000, let old = try? Data(contentsOf: url) { try? old.suffix(50_000).write(to: url) }
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
    else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}

func builtInMic() -> AVCaptureDevice? {
    let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
    return found.first { $0.transportType == Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn) } ?? AVCaptureDevice.default(for: .audio)
}

// Starts a call in Claude Duet through its own action, so there is no button to look for.
func startDuet() -> String {
    let t0 = Date(), p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
    p.arguments = ["run", duetShortcut]
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return "failed: could not run the shortcut" }
    p.waitUntilExit()
    let took = String(format: "%.2fs", Date().timeIntervalSince(t0))
    return p.terminationStatus == 0 ? "pressed; Claude Duet; done \(took)" : "failed: the \(duetShortcut) shortcut did not run (\(p.terminationStatus)), \(took)"
}
// ---- Finding and pressing the voice button ----
struct Seen { var role = ""; var kids: [AXUIElement] = [] }
func attr(_ e: AXUIElement, _ n: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success ? v : nil
}
func element(_ v: CFTypeRef?) -> AXUIElement? {
    guard let v = v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
    return (v as! AXUIElement)
}
func look(_ e: AXUIElement) -> Seen {
    var v: CFArray?
    guard AXUIElementCopyMultipleAttributeValues(e, ["AXRole", "AXChildren"] as CFArray, [], &v) == .success,
          let a = v as? [AnyObject], a.count == 2 else { return Seen() }
    return Seen(role: a[0] as? String ?? "", kids: a[1] as? [AXUIElement] ?? [])
}
func label(_ e: AXUIElement) -> String {
    if let d = attr(e, "AXDescription") as? String, !d.isEmpty { return d }
    return attr(e, "AXTitle") as? String ?? ""
}
enum Found<T> { case button(T), onCall, none }

// Starts at the text cursor and works outward, never checking the same part twice.
func findNear<T>(_ start: T, limit: Int, count: inout Int, look: (T) -> (String, [T]), label: (T) -> String,
                 enabled: (T) -> Bool, parent: (T) -> T?, same: (T, T) -> Bool) -> Found<T> {
    let leaves: Set<String> = ["AXStaticText", "AXImage", "AXTextArea", "AXTextField"]
    var done: T?, at: T? = start, onCall = false, up = 0
    while let el = at, up < 60, count < limit {
        var queue = [el], i = 0
        while i < queue.count, count < limit {
            let e = queue[i]
            count += 1
            let (role, kids) = look(e)
            if role == "AXButton" {
                let name = label(e).trimmingCharacters(in: .whitespaces).lowercased()
                if buttonNames.contains(name), enabled(e) { return .button(e) }
                if ["end", "end call", "end voice mode"].contains(name) { onCall = true }
            } else if !leaves.contains(role) {
                for k in kids { if i == 0, let d = done, same(k, d) { continue }; queue.append(k) }
            }
            i += 1
        }
        if onCall { return .onCall }
        done = el; at = parent(el); up += 1
    }
    return .none
}
func onNewChat(_ focus: AXUIElement) -> Bool {
    var at: AXUIElement? = focus
    for _ in 0..<60 {
        guard let e = at else { return false }
        if attr(e, "AXRole") as? String == "AXWebArea", let u = attr(e, "AXURL") as? URL, u.path.hasSuffix("/new") { return true }
        at = element(attr(e, "AXParent"))
    }
    return false
}
func claudeApp() -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: claudeID).first }
// Asks Claude to keep its list of buttons ready, so the first call is not slow.
func warmUp() {
    guard AXIsProcessTrusted(), let c = claudeApp() else { return }
    let ax = AXUIElementCreateApplication(c.processIdentifier)
    AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
}
func startCall(newChat: Bool) -> String {
    let t0 = Date()
    func secs() -> Double { Date().timeIntervalSince(t0) }
    func f(_ d: Double) -> String { String(format: "%.2fs", d) }
    if newChat { DispatchQueue.main.async { NSWorkspace.shared.open(URL(string: "claude://claude.ai/new?surface=chat")!) } }
    while claudeApp() == nil, secs() < 8 { usleep(100_000) }
    guard let c = claudeApp() else { return "failed: Claude is not open" }
    let ax = AXUIElementCreateApplication(c.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 2)
    AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    var ready: Double?, looks = 0, count = 0
    while secs() < (newChat ? 12 : 6) {
        let focus = element(attr(ax, "AXFocusedUIElement"))
        if ready == nil {
            // New chat: wait for its page. Current session: wait briefly for the text cursor.
            if let e = focus, !newChat || onNewChat(e) { ready = secs() }
            else if secs() > (newChat ? 3 : 1.5) { ready = secs() }
            else { usleep(20_000); continue }
        }
        looks += 1; count = 0
        if let start = focus ?? element(attr(ax, "AXFocusedWindow")) {
            let r = findNear(start, limit: looks < 4 ? 1500 : 15000, count: &count,
                             look: { let s = look($0); return (s.role, s.kids) }, label: label,
                             enabled: { attr($0, "AXEnabled") as? Bool ?? true },
                             parent: { element(attr($0, "AXParent")) }, same: { CFEqual($0, $1) })
            switch r {
            case .button(let b):
                let found = secs(), e = AXUIElementPerformAction(b, "AXPress" as CFString)
                return (e == .success ? "pressed" : "failed: press error \(e.rawValue)") + "; \(newChat ? "new chat" : "current session"); ready \(f(ready ?? 0)), button found \(f(found)) (\(looks) looks, \(count) items\(focus == nil ? ", no text cursor" : "")), done \(f(secs()))"
            case .onCall: return "already on a call; did nothing"
            case .none: break
            }
        }
        usleep(20_000)
    }
    return "failed: no voice button after \(looks) looks"
}

// ---- Hearing: speech recognition runs only while there is sound ----
// Decides, every tenth of a second, whether there is sound worth recognizing.
struct Gate {
    static let piece = 1600                 // 0.1 s at 16 kHz
    static let keepBefore = 10              // 1.0 s kept, so the start of "Call" is not cut off
    static let quietToClose = 15            // 1.5 s of quiet ends a stretch
    var floor = 60.0, quiet = 0, open = false
    var threshold: Double { max(90, min(floor, 500) * 2) }   // steady loud noise never blocks recognition
    enum Change { case opened, closed, same }
    mutating func step(_ rms: Double) -> Change {
        let loud = rms > threshold
        if rms < floor { floor = floor * 0.7 + rms * 0.3 } else { floor = min(floor * 1.01 + 0.1, rms) }
        if loud { quiet = 0; if !open { open = true; return .opened } }
        else if open { quiet += 1; if quiet >= Gate.quietToClose { open = false; quiet = 0; return .closed } }
        return .same
    }
}

final class Hearing {
    let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    var onPhrase: (Target) -> Void = { _ in }, onText: (String) -> Void = { _ in }, onOpen: (Bool) -> Void = { _ in }
    // Used on the audio queue only
    private var gate = Gate(), pending: [Int16] = [], recent: [AVAudioPCMBuffer] = []
    private(set) var pieces = 0, peak = 0, level = 0
    var onLevel: ((Int) -> Void)?
    var onUtterance: ((String) -> Void)?     // while teaching: what was heard, instead of starting a call
    // Used on the main queue only
    private var request: SFSpeechAudioBufferRecognitionRequest?, task: SFSpeechRecognitionTask?
    private var before: [AVAudioPCMBuffer] = [], round = 0, active = false, lastError = ""

    func resetAudio() { gate = Gate(); pending = []; recent = []; pieces = 0; peak = 0 }
    func stop() { active = false; round += 1; task?.cancel(); task = nil; request = nil; before = [] }

    func feed(_ p: UnsafePointer<Int16>, _ n: Int) {
        pending.append(contentsOf: UnsafeBufferPointer(start: p, count: n))
        while pending.count >= Gate.piece {
            let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Gate.piece))!
            b.frameLength = AVAudioFrameCount(Gate.piece)
            var sum = 0.0, top = 0
            pending.withUnsafeBufferPointer { q in
                b.int16ChannelData![0].update(from: q.baseAddress!, count: Gate.piece)
                for i in 0..<Gate.piece { let v = Int(q[i]); sum += Double(v * v); top = max(top, abs(v)) }
            }
            pending.removeFirst(Gate.piece)
            pieces += 1; peak = max(peak, top)
            if let f = onLevel { DispatchQueue.main.async { f(top) } }
            let change = gate.step((sum / Double(Gate.piece)).squareRoot())
            recent.append(b)
            if recent.count > Gate.keepBefore { recent.removeFirst() }
            switch change {
            case .opened: let r = recent; DispatchQueue.main.async { self.begin(r) }
            case .closed: DispatchQueue.main.async { self.finish() }
            case .same: if gate.open { DispatchQueue.main.async { self.more(b) } }
            }
        }
    }
    private func begin(_ r: [AVAudioPCMBuffer]) { active = true; before = r; onOpen(true); listen(with: r) }
    private func more(_ b: AVAudioPCMBuffer) {
        guard active else { return }
        request?.append(b)
        before.append(b); if before.count > Gate.keepBefore { before.removeFirst() }
    }
    private func finish() { active = false; before = []; request?.endAudio(); request = nil; onOpen(false) }

    private func listen(with first: [AVAudioPCMBuffer]) {
        guard let r = recognizer else { return }
        round += 1
        let mine = round
        task?.cancel()
        let q = SFSpeechAudioBufferRecognitionRequest()
        q.requiresOnDeviceRecognition = true
        q.shouldReportPartialResults = true
        q.contextualStrings = Phrase.active.map(Phrase.text) + Phrase.active.flatMap { Phrase.text($0).split(separator: " ").map(String.init).filter { $0.count > 3 } }
        first.forEach { q.append($0) }
        request = q
        task = r.recognitionTask(with: q) { [weak self] result, error in DispatchQueue.main.async {
            guard let self = self, mine == self.round else { return }
            let text = result?.bestTranscription.formattedString ?? ""
            if !text.isEmpty { self.onText(text) }
            if let e = error as NSError?, "\(e.domain) \(e.code)" != self.lastError {
                self.lastError = "\(e.domain) \(e.code)"
                log("recognition note: \(self.lastError) \(e.localizedDescription)")
            }
            if let teach = self.onUtterance {
                if result?.isFinal == true, !text.isEmpty { teach(text) }
            } else if let target = Phrase.hit(text) {
                self.onPhrase(target)
                if self.active { self.listen(with: []) } else { self.round += 1; self.task?.cancel(); self.task = nil }
            }
            if mine == self.round, error != nil || result?.isFinal == true {
                self.round += 1
                let now = self.round
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if self.active, now == self.round { self.listen(with: self.before) } }
            }
        } }
        // Long stretches of sound are split up so a transcript never grows without limit.
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self] in if let s = self, s.active, mine == s.round { s.listen(with: s.before) } }
    }
}

// ---- Who is using the microphone? ----
func code(_ s: String) -> AudioObjectPropertySelector { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
struct MicUser { let id: String, pid: pid_t }
func micUsers() -> [MicUser] {
    func at(_ s: String) -> AudioObjectPropertyAddress {
        .init(mSelector: code(s), mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
    func number(_ id: AudioObjectID, _ s: String) -> UInt32? {
        var a = at(s), v: UInt32 = 0, n = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &n, &v) == noErr ? v : nil
    }
    let sys = AudioObjectID(kAudioObjectSystemObject)
    var a = at("prs#"), size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(sys, &a, 0, nil, &size, &ids) == noErr else { return [] }
    return ids.compactMap { id in
        guard number(id, "piri") == 1 else { return nil }
        var b = at("pbid"), name: Unmanaged<CFString>?, m = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &b, 0, nil, &m, &name) == noErr, let v = name?.takeRetainedValue() as String?, !v.isEmpty else { return nil }
        return MicUser(id: v, pid: pid_t(number(id, "ppid") ?? 0))
    }
}
func isClaude(_ id: String) -> Bool { [claudeID, duetID].contains { id == $0 || id.hasPrefix($0 + ".") } }
// Apple's background services (Siri, dictation, Voice Control) can hold the mic all day, so only these Apple ones count.
let appleApps: Set<String> = ["com.apple.FaceTime", "com.apple.avconferenced", "com.apple.WebKit.GPU", "com.apple.Safari", "com.apple.VoiceMemos",
                              "com.apple.QuickTimePlayerX", "com.apple.PhotoBooth", "com.apple.garageband10", "com.apple.logic10"]
func counts(_ id: String) -> Bool {
    !isClaude(id) && !id.hasPrefix("local.claude-listener") && (!id.hasPrefix("com.apple.") || appleApps.contains(id))
}
func appName(_ u: MicUser) -> String {
    if u.id == "com.apple.WebKit.GPU" { return "Safari" }
    if u.id == "com.apple.avconferenced" { return "FaceTime" }
    // "com.google.Chrome.helper" belongs to "com.google.Chrome"
    let main = u.id.range(of: ".helper", options: .caseInsensitive).map { String(u.id[..<$0.lowerBound]) } ?? u.id
    var parts = main.split(separator: ".").map(String.init)
    while parts.count >= 2 {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: parts.joined(separator: ".")) { return url.deletingPathExtension().lastPathComponent }
        parts.removeLast()
    }
    return NSRunningApplication(processIdentifier: u.pid)?.localizedName ?? "another app"
}
func otherApp(_ users: [MicUser]) -> String? { pauseForOthers ? users.first { counts($0.id) }.map(appName) : nil }

// Checked once a second during a call. Over after 2 checks without the mic,
// or after 15 if the call never got going, so the listener cannot stay stuck off.
struct CallWatch {
    var seen = false, misses = 0
    mutating func isOver(_ busy: Bool) -> Bool {
        if busy { seen = true; misses = 0; return false }
        misses += 1
        return misses >= (seen ? 2 : 15)
    }
}

func onBattery() -> Bool {
    let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
    return IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue
}
func idleSeconds() -> Double { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) }
let idleLimit = 300.0     // on battery, let go of the microphone after 5 minutes without keyboard or mouse

final class Listener: NSObject, NSApplicationDelegate, NSMenuDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    enum State { case off, listening, resting, onCall, yielding, paused }   // resting, onCall, yielding = let go of the mic by itself
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let status = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    let toggle = NSMenuItem(title: "Pause listening", action: #selector(flip), keyEquivalent: "")
    let heard = NSMenuItem(title: "Last heard: nothing yet", action: nil, keyEquivalent: "")
    let level = NSMenuItem(title: "Mic level: –", action: nil, keyEquivalent: "")
    let lines = Target.allCases.map { _ in NSMenuItem(title: "", action: nil, keyEquivalent: "") }
    let setup = SetupWindow()
    let magic = Bundle.main.url(forResource: "Magic", withExtension: "wav").flatMap { NSSound(contentsOf: $0, byReference: true) }
    let hearing = Hearing()
    let audioQueue = DispatchQueue(label: "mic")
    var session = AVCaptureSession()
    var state = State.off, screenOff = false, locked = false, checked = false, lastFire = Date.distantPast
    var timer: Timer?, call = CallWatch(), quiet = 0, forget: DispatchWorkItem?

    func applicationDidFinishLaunching(_ n: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        toggle.target = self
        menu.addItem(status); menu.addItem(heard); menu.addItem(level); menu.addItem(toggle); menu.addItem(.separator())
        lines.forEach { menu.addItem($0) }
        menu.addItem(.separator())
        for (title, act, key) in [("Settings…", #selector(openSettings), ","), ("About Abraclaudabra", #selector(about), "")] {
            let i = NSMenuItem(title: title, action: act, keyEquivalent: key); i.target = self; menu.addItem(i)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Abraclaudabra", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        show("Needs setup", .trouble)
        warmUp()
        hearing.onPhrase = { [weak self] t in self?.fire(t) }
        setup.model.teachMode = { [weak self] f in self?.hearing.onUtterance = f }
        hearing.onText = { [weak self] t in
            guard let self = self else { return }
            self.heard.title = "Last heard: " + String(t.suffix(50))
            self.forget?.cancel()
            let f = DispatchWorkItem { [weak self] in self?.heard.title = "Last heard: nothing in the last minute" }
            self.forget = f; DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: f)
        }
        let c = NSWorkspace.shared.notificationCenter
        c.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            if (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == claudeID { warmUp() }
        }
        for (name, off) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.willSleepNotification, true),
                            (NSWorkspace.screensDidWakeNotification, false)] {
            c.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.screenOff = off; self?.review() }
        }
        for (name, on) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in self?.locked = on; self?.review() }
        }
        setup.model.changed = { [weak self] in self?.settingsChanged() }
        setup.model.refresh()
        settingsChanged()
        if !(setup.model.mic && setup.model.speech && (Phrase.text(.claude).isEmpty || setup.model.access)) || !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            setup.open()
        }
    }
    // Starts as soon as the mic and speech recognition are allowed; follows choices made in the window.
    func settingsChanged() {
        for (t, i) in zip(Target.allCases, lines) { i.title = "Say “\(Phrase.text(t))” for \(t.name)"; i.isHidden = Phrase.text(t).isEmpty }
        if state == .yielding, !pauseForOthers { resume() }
        if state == .listening { show("Listening for \(Phrase.spoken)", .up) }
        setup.model.listening = state == .listening
        if state == .off, setup.model.mic, setup.model.speech { start() }
        if setup.model.access { warmUp() }
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { setup.open(); return false }
    @objc func openSettings() { setup.open() }
    @objc func about() { NSApp.activate(ignoringOtherApps: true); NSApp.orderFrontStandardAboutPanel(nil) }
    func show(_ text: String, _ icon: Hat) {
        status.title = text
        setup.model.status = text
        DispatchQueue.main.async { self.setup.model.listening = self.state == .listening }
        item.button?.image = hatImage(icon, text)
    }
    func fail(_ why: String) { log(why); letGo(); state = .off; show(why, .trouble); schedule() }

    @objc func flip() {
        if [.listening, .resting, .onCall, .yielding].contains(state) { letGo(); state = .paused; toggle.title = "Start listening"; show("Paused", .tucked); schedule() }
        else { start() }
    }
    // The mic level is only worked out while the menu is open.
    func menuWillOpen(_ m: NSMenu) { audioQueue.async { self.hearing.onLevel = { [weak self] top in
        self?.level.title = "Mic level: " + (top < 400 ? "quiet" : String(repeating: "|", count: min(20, top / 400))) } } }
    func menuDidClose(_ m: NSMenu) { audioQueue.async { self.hearing.onLevel = nil } }

    // Lets go of the mic during a call, while another app is using it, when the screen is off,
    // or after a while without input on battery.
    func review() {
        let users = micUsers(), busy = users.contains { isClaude($0.id) }
        switch state {
        case .onCall:
            guard call.isOver(busy) else { return }
            log(call.seen ? "call ended" : "no call started")
            resume(users)
        case .listening:
            if busy || otherApp(users) != nil || shouldRest() { letGo(); resume(users) }
        case .yielding:
            if otherApp(users) != nil, !busy { quiet = 0; return }
            quiet += 1
            if busy || quiet >= 2 { resume(users) }
        case .resting: if !shouldRest() { resume(users) }
        default: break
        }
    }
    func shouldRest() -> Bool { screenOff || locked || (onBattery() && idleSeconds() > idleLimit) }
    // Picks what to do next once the mic has been let go.
    func resume(_ users: [MicUser] = micUsers()) {
        if users.contains(where: { isClaude($0.id) }) { goOnCall() }
        else if shouldRest() { goRest() }
        else if let app = otherApp(users) { goYield(app) }
        else { start() }
    }
    func goYield(_ app: String) {
        state = .yielding; quiet = 0
        log("off while another app uses the mic")
        show("Off while \(app) uses the mic", .tucked); schedule()
    }
    func goRest() {
        state = .resting
        log("resting (" + (locked ? "locked" : screenOff ? "screen off" : "idle on battery") + ")")
        show("Resting until you’re back", .tucked); schedule()
    }
    func goOnCall() {
        letGo(); state = .onCall; call = CallWatch()
        log("off during the call")
        show("Off during your call", .tucked); schedule()
    }
    func schedule() {
        timer?.invalidate(); timer = nil
        guard state == .listening || state == .onCall || state == .yielding || (state == .resting && !screenOff && !locked) else { return }
        let every = state == .onCall ? 1.0 : state == .resting || state == .yielding ? 2.0 : 5.0
        let t = Timer(timeInterval: every, repeats: true) { [weak self] _ in self?.review() }
        t.tolerance = every / 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func start() {
        guard let r = hearing.recognizer, r.supportsOnDeviceRecognition else { return fail("On-device speech recognition is not available") }
        guard let mic = builtInMic(), let input = try? AVCaptureDeviceInput(device: mic) else { return fail("No microphone found") }
        session = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        output.setSampleBufferDelegate(self, queue: audioQueue)
        guard session.canAddInput(input), session.canAddOutput(output) else { return fail("Could not open the microphone") }
        session.addInput(input); session.addOutput(output)
        let s = session
        audioQueue.async { self.hearing.resetAudio(); s.startRunning() }
        state = .listening
        toggle.title = "Pause listening"
        show("Listening for \(Phrase.spoken)", .up)
        log("listening on " + mic.localizedName)
        if !checked { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.report() } }
        schedule()
    }
    func letGo() {
        let s = session
        s.outputs.forEach { ($0 as? AVCaptureAudioDataOutput)?.setSampleBufferDelegate(nil, queue: nil) }
        audioQueue.async { s.stopRunning(); DispatchQueue.main.async { if self.state != .listening { self.hearing.stop() } } }
        hearing.stop()
    }
    // One line in the log about whether sound is arriving (never what was said).
    func report() {
        guard state == .listening, !checked else { return }
        checked = true
        audioQueue.async {
            let n = self.hearing.pieces, top = self.hearing.peak
            log("sound check: \(n) tenths of a second, loudest \(top) of 32767")
            if n == 0 || top == 0 { DispatchQueue.main.async { self.show("No sound from the microphone", .trouble) } }
        }
    }
    func captureOutput(_ o: AVCaptureOutput, didOutput b: CMSampleBuffer, from c: AVCaptureConnection) {
        guard let block = CMSampleBufferGetDataBuffer(b) else { return }
        var len = 0; var ptr: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr, let p = ptr else { return }
        p.withMemoryRebound(to: Int16.self, capacity: len / 2) { hearing.feed($0, len / 2) }
    }
    func fire(_ target: Target) {
        guard Date().timeIntervalSince(lastFire) > 5 else { return }
        lastFire = Date()
        log("heard the phrase for " + target.name)
        let duet = target == .duet
        guard duet || AXIsProcessTrusted() else {
            log("needs Accessibility permission")
            show("Needs Accessibility permission", .trouble)
            NSSound(named: "Basso")?.play()
            return setup.open()
        }
        show("Listening for \(Phrase.spoken)", .up)
        (magic ?? NSSound(named: "Tink"))?.play()
        let newChat = NSWorkspace.shared.frontmostApplication?.bundleIdentifier != claudeID
        DispatchQueue.global(qos: .userInteractive).async {
            let r = duet ? startDuet() : startCall(newChat: newChat)
            log(r)
            if r.hasPrefix("pressed") || r.hasPrefix("already") { DispatchQueue.main.async { if self.state == .listening { self.goOnCall() } } }
            if r.hasPrefix("failed") { DispatchQueue.main.async { NSSound(named: "Basso")?.play() } }
        }
    }
}

#if TOOLS   // checks and previews; not in the shipped app
if CommandLine.arguments.contains("--selftest") {
    var wrong: [String] = []
    func check(_ c: String, _ d: String, _ cases: [(String, Target?)]) {
        Phrase.override = [.claude: c, .duet: d]
        wrong += cases.filter { Phrase.hit($0.0) != $0.1 }.map { "\(c)/\(d): \($0.0)" }
    }
    check("Call Claude", "Call Duet", [("Call Claude", .claude), ("call cloud", .claude), ("okay so call Claude", .claude), ("Call Claud.", .claude), ("called Claude", .claude),
        ("Call Duet", .duet), ("please call duet", .duet), ("Call dude", .duet), ("hey dude", nil), ("Claude", nil), ("call", nil), ("the cloud", nil), ("call me later", nil), ("duet", nil),
        ("call Claude about the thing we said before", nil), ("recall clouds", nil), ("cloud call", nil)])
    check("Call Claude", "Run it Claude", [("run it cloud", .duet), ("Run it, Claude", .duet), ("call Claude", .claude), ("run it", nil), ("it Claude", nil)])
    check(Target.claude.standard, Target.duet.standard, [("Abraclaudabra", .claude), ("Abracadabra!", .claude), ("abra cadabra", .claude), ("abra Claude abra", .claude), ("okay abra cloud abra", .claude),
        ("Hocus Pocus", .duet), ("Hocus Pocus focus", .duet), ("hocuspocus", .duet), ("abra", nil), ("hocus", nil), ("focus", nil), ("Claude", nil), ("candelabra", nil), ("call Claude", nil)])
    check("Hey Jarvis", "", [("hey, Jarvis!", .claude), ("HeyJarvis", .claude), ("so hey Jarvis please", .claude), ("Jarvis", nil), ("hey Travis", nil)])
    check("Computer", "", [("computer", .claude), ("commuter rail", nil), ("compute", nil)])
    Phrase.override = [.claude: "Call Claude", .duet: "Call Duet"]
    if Phrase.problem(.duet, "Call Cloud") == nil { wrong.append("near-duplicate allowed") }
    if Phrase.problem(.claude, "Yo") == nil || Phrase.problem(.duet, "") != nil || Phrase.problem(.duet, "Run it Claude") != nil || Phrase.clean("  a   b ") != "a b" { wrong.append("phrase rules") }
    Phrase.override = [.claude: Target.claude.standard, .duet: Target.duet.standard]
    if Phrase.problem(.duet, "Abracadabra") == nil { wrong.append("same spell allowed twice") }
    Phrase.override = [.claude: "Call Claude"]
    if Phrase.problem(.claude, "") == nil { wrong.append("both off allowed") }
    let who = ["us.zoom.xos": true, "com.google.Chrome.helper": true, "com.microsoft.teams2": true, "com.apple.WebKit.GPU": true, "com.apple.avconferenced": true,
               "com.apple.corespeechd": false, "com.apple.SpeechRecognitionCore.speechrecognitiond": false, claudeID + ".helper": false, duetID: false, "local.claude-listener": false]
    wrong += who.filter { counts($0.key) != $0.value }.map { "mic user \($0.key)" }
    let bad = wrong
    Phrase.override = nil
    print(bad.isEmpty ? "phrases and mic rules ok" : "WRONG: \(bad)")
    print("names: \(["us.zoom.xos", "com.google.Chrome.helper", "com.apple.WebKit.GPU"].map { appName(MicUser(id: $0, pid: 0)) })")
    final class N { let r: String, l: String; var k: [N]; weak var p: N?; init(_ r: String, _ l: String = "", _ k: [N] = []) { self.r = r; self.l = l; self.k = k; k.forEach { $0.p = self } } }
    func run(_ start: N, _ n: inout Int) -> String {
        switch findNear(start, limit: 15000, count: &n, look: { ($0.r, $0.k) }, label: { $0.l }, enabled: { _ in true }, parent: { $0.p }, same: { $0 === $1 }) {
        case .button(let b): return b.l
        case .onCall: return "on call"
        case .none: return "none" }
    }
    let box = N("AXTextArea"), talk = N("AXGroup", "", [N("AXButton", "Dictate"), N("AXButton", "Use voice mode")])
    let window = N("AXWindow", "", [N("AXGroup", "", [N("AXButton", "Talk to Claude")]), N("AXGroup", "", (0..<3000).map { _ in N("AXStaticText") }), N("AXGroup", "", [N("AXGroup", "", [box]), talk])])
    let box2 = N("AXTextArea"), window2 = N("AXWindow", "", [N("AXGroup", "", [box2, N("AXButton", "End")])])
    var a = 0, b = 0
    print("nearest button: \(run(box, &a)) after \(a) items; during a call: \(run(box2, &b))")
    _ = (window, window2)
    func ends(_ seq: String) -> Int { var w = CallWatch(); for (i, c) in seq.enumerated() where w.isOver(c == "1") { return i + 1 }; return 0 }
    let calls = [ends("0001111100"), ends("00011011111"), ends(String(repeating: "0", count: 20))]
    print("call watching: \(calls == [10, 0, 15] ? "ok" : "WRONG \(calls)"); on the mic now: \(micUsers().map(\.id))")
    print("built-in mic found: \(builtInMic() != nil)")
    print("on-device recognition: \(SFSpeechRecognizer(locale: Locale(identifier: "en-US"))?.supportsOnDeviceRecognition ?? false)")
    exit(bad.isEmpty ? 0 : 1)
}
// Recognizes a recording instead of the mic: --file in.wav out.txt
if let i = CommandLine.arguments.firstIndex(of: "--file"), CommandLine.arguments.count > i + 2 {
    let src = URL(fileURLWithPath: CommandLine.arguments[i + 1]), out = CommandLine.arguments[i + 2]
    func finish(_ t: String) { try? t.write(toFile: out, atomically: true, encoding: .utf8); exit(0) }
    var keep: SFSpeechRecognitionTask?
    let rec = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))!
    SFSpeechRecognizer.requestAuthorization { a in DispatchQueue.main.async {
        guard a == .authorized else { return finish("not authorized \(a.rawValue)") }
        let q = SFSpeechURLRecognitionRequest(url: src)
        q.requiresOnDeviceRecognition = true; q.contextualStrings = Phrase.active.map(Phrase.text)
        keep = rec.recognitionTask(with: q) { r, e in
            if let r = r, r.isFinal { finish("heard: \(r.bestTranscription.formattedString) / match: \(Phrase.hit(r.bestTranscription.formattedString)?.name ?? "none")") }
            else if let e = e { finish("error: \(e)") }
        }
    } }
    RunLoop.main.run()
}
if let i = CommandLine.arguments.firstIndex(of: "--phrase"), CommandLine.arguments.count > i + 1 { Phrase.override = [.claude: CommandLine.arguments[i + 1], .duet: CommandLine.arguments.count > i + 2 ? CommandLine.arguments[i + 2] : ""] }
// Plays a 16 kHz mono recording through the same path as the mic, in real time: --sim in.wav out.txt
if let i = CommandLine.arguments.firstIndex(of: "--sim"), CommandLine.arguments.count > i + 2 {
    let out = CommandLine.arguments[i + 2]
    let f = try! AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments[i + 1]), commonFormat: .pcmFormatInt16, interleaved: true)
    let all = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
    try! f.read(into: all)
    let h = Hearing(), t0 = Date()
    var lines: [String] = [], openFor = 0.0, openedAt = 0.0
    func at() -> Double { Date().timeIntervalSince(t0) }
    func note(_ s: String) { lines.append(String(format: "%.1fs ", at()) + s) }
    h.onPhrase = { note("PHRASE for " + $0.name) }
    if CommandLine.arguments.contains("--teach") { h.onUtterance = { note("teaching heard: " + $0) } } else { h.onText = { note("text: " + $0) } }
    h.onOpen = { o in if o { openedAt = at() } else { openFor += at() - openedAt }; note(o ? "recognizing" : "quiet") }
    DispatchQueue(label: "sim").async {
        let n = Int(all.frameLength), p = all.int16ChannelData![0]
        var k = 0
        while k < n {
            let m = min(160, n - k); h.feed(p + k, m); k += m
            let wait = Double(k) / 16000 - Date().timeIntervalSince(t0)
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            lines.append(String(format: "recognizing for %.1fs of %.1fs", openFor, Double(n) / 16000))
            try? lines.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8); exit(0)
        }
    }
    RunLoop.main.run()
}
// Draws the settings window to a picture, to check its layout: --render out.png [setup|ready] [dark]
if let i = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > i + 2 {
    _ = NSApplication.shared
    if CommandLine.arguments[i + 2] == "menubar" {
        let v = NSImage(size: NSSize(width: 640, height: 200), flipped: false) { _ in
            for (n, bg) in [NSColor(white: 0.95, alpha: 1), NSColor(white: 0.16, alpha: 1)].enumerated() {
                bg.setFill(); NSRect(x: n * 320, y: 0, width: 320, height: 200).fill()
                for (k, h) in [Hat.up, .tucked, .trouble].enumerated() {
                    let im = hatImage(h, ""), t = NSImage(size: im.size, flipped: false) { r in im.draw(in: r); (n == 0 ? NSColor.black : .white).set(); r.fill(using: .sourceAtop); return true }
                    t.draw(in: NSRect(x: n * 320 + 20 + k * 100, y: 80, width: 80, height: 72)); t.draw(in: NSRect(x: n * 320 + 50 + k * 100, y: 30, width: 20, height: 18))
                }
            }
            return true
        }
        try! NSBitmapImageRep(data: v.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])); exit(0)
    }
    let m = Setup(), done = CommandLine.arguments[i + 2] == "ready"
    m.mic = true; m.speech = done; m.access = done; m.login = done; m.duetReady = done; m.listening = done
    m.status = "Listening for \(Phrase.spoken)"
    let v = NSHostingView(rootView: SetupView(s: m).background(Color(nsColor: .windowBackgroundColor)))
    v.frame = CGRect(origin: .zero, size: v.fittingSize)
    let w = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: CommandLine.arguments.contains("dark") ? .darkAqua : .aqua)
    w.contentView = v; v.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: r)
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}
#endif
Phrase.upgrade()
let app = NSApplication.shared
let listener = Listener()
app.delegate = listener
app.setActivationPolicy(.accessory)
app.run()
