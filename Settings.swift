// The setup and settings window: permissions, which app to call, and starting at login.
import AppKit
import AVFoundation
import ServiceManagement
import Speech
import SwiftUI

final class Setup: ObservableObject {
    @Published var mic = false
    @Published var speech = false
    @Published var access = false
    @Published var duetReady = false
    @Published var login = false
    @Published var status = ""
    @Published var note = ""
    @Published var listening = false
    @Published var yields = pauseForOthers
    @Published var phrases = Dictionary(uniqueKeysWithValues: Target.allCases.map { ($0, Phrase.text($0)) })
    @Published var drafts = Dictionary(uniqueKeysWithValues: Target.allCases.map { ($0, Phrase.text($0)) })
    @Published var lesson = ""
    @Published var lessonFor = Target.claude
    @Published var taught = 0            // 0 when not teaching, else which of the 3 times is next
    var usesClaude: Bool { !(phrases[.claude] ?? "").isEmpty }
    var usesDuet: Bool { !(phrases[.duet] ?? "").isEmpty }
    var teachMode: (((String) -> Void)?) -> Void = { _ in }
    var changed: () -> Void = {}
    var ready: Bool { mic && speech && (!usesClaude || access) && (!usesDuet || duetReady) }
    // Permissions stick to a copy in Applications, not to one opened from the disk image.
    let misplaced = Bundle.main.bundlePath.hasPrefix("/Volumes/") || Bundle.main.bundlePath.contains("/AppTranslocation/")

    func refresh() {
        func set<T: Equatable>(_ k: ReferenceWritableKeyPath<Setup, T>, _ v: T) { if self[keyPath: k] != v { self[keyPath: k] = v } }
        let before = ready
        set(\.mic, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        set(\.speech, SFSpeechRecognizer.authorizationStatus() == .authorized)
        set(\.access, AXIsProcessTrusted())
        set(\.login, SMAppService.mainApp.status == .enabled)
        if ready != before { changed() }
    }
    func checkDuet() {
        DispatchQueue.global().async {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts"); p.arguments = ["list"]
            p.standardOutput = out; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return }
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let found = text.split(separator: "\n").contains { $0 == duetShortcut }
            DispatchQueue.main.async { if self.duetReady != found { self.duetReady = found } }
        }
    }
    static func open(_ pane: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!) }
    func allowMic() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.refresh(); self.changed() } }
        } else { Setup.open("Privacy_Microphone") }
    }
    func allowSpeech() {
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { _ in DispatchQueue.main.async { self.refresh(); self.changed() } }
        } else { Setup.open("Privacy_SpeechRecognition") }
    }
    func allowAccess() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        Setup.open("Privacy_Accessibility")
    }
    func addDuet() {
        if let u = Bundle.main.url(forResource: duetShortcut, withExtension: "shortcut") { NSWorkspace.shared.open(u) }
    }
    func setYields(_ on: Bool) { pauseForOthers = on; yields = on; changed() }
    func savePhrase(_ t: Target) {
        endLesson(); lessonFor = t
        let p = Phrase.clean(drafts[t] ?? "")
        if let why = Phrase.problem(t, p) { lesson = why; return }
        drafts[t] = p; phrases[t] = p; Phrase.set(t, p)
        lesson = p.isEmpty ? "Off. \(t.name) won’t be called by voice." : Phrase.caution(p) ?? "Saved. Click Practice if it doesn’t always hear you."
        log("the phrase for \(t.name) was changed")
        if t == .duet { checkDuet() }
        changed()
    }
    func startLesson(_ t: Target) {
        lessonFor = t; taught = 1; lesson = "Say “\(phrases[t] ?? "")” and pause. (1 of 3)"
        teachMode { [weak self] heard in self?.heardInLesson(heard) }
    }
    func heardInLesson(_ heard: String) {
        guard taught > 0 else { return }
        if Phrase.learn(lessonFor, heard) == .tooDifferent {
            lesson = "That came through as “\(heard.suffix(40))”. Try again, or pick an easier phrase. (\(taught) of 3)"
        } else if taught == 3 {
            endLesson(); lesson = "Ta-da! Say “\(phrases[lessonFor] ?? "")” any time."
        } else {
            taught += 1; lesson = "Good. Once more. (\(taught) of 3)"
        }
    }
    func endLesson() { if taught > 0 { taught = 0; lesson = "" }; teachMode(nil) }
    func setLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; note = "" }
        catch { note = "macOS didn’t change that: \(error.localizedDescription)" }
        refresh()
    }
}

struct StepRow: View {
    let title: String, why: String, done: Bool, button: String, act: () -> Void
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 19)).foregroundStyle(done ? Color.green : .secondary)
                .accessibilityLabel(done ? "Done" : "Not done")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(why).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !done { Button(button, action: act) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

struct SetupView: View {
    @ObservedObject var s: Setup
    func card<V: View>(@ViewBuilder _ v: () -> V) -> some View {
        VStack(spacing: 0, content: v).background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }
    func phraseRow(_ t: Target) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(duetInstalled ? "Magic word for \(t == .duet ? "Duet" : t.name)" : "Magic word")
                Spacer()
                TextField(duetInstalled ? "Off" : t.standard, text: Binding(get: { s.drafts[t] ?? "" }, set: { s.drafts[t] = $0 }))
                    .textFieldStyle(.roundedBorder).frame(width: 160).onSubmit { s.savePhrase(t) }
                    .accessibilityLabel("Magic word for \(t.name)")
                if Phrase.clean(s.drafts[t] ?? "") != s.phrases[t] { Button("Save") { s.savePhrase(t) } }
                else if s.taught > 0, s.lessonFor == t { Button("Stop", action: s.endLesson) }
                else { Button("Practice…") { s.startLesson(t) }.disabled(!s.listening || (s.phrases[t] ?? "").isEmpty) }
            }
            if s.lessonFor == t, !s.lesson.isEmpty { Text(s.lesson).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }.padding(.horizontal, 14).padding(.vertical, 10)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 68, height: 68).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.ready ? "Say \(Phrase.spoken)" : "Nearly magic").font(.title2).fontWeight(.semibold)
                    Text(s.ready ? s.status : "Allow the items below, then say the magic word to start a call.").foregroundStyle(.secondary)
                }
            }
            if s.misplaced {
                Label("Drag Abraclaudabra into Applications and open it from there before you allow anything.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            card {
                StepRow(title: "Microphone", why: "Listens for the magic word. No audio is recorded.", done: s.mic, button: "Allow…", act: s.allowMic)
                Divider().padding(.leading, 45)
                StepRow(title: "Speech Recognition", why: "Recognizes the magic word on this Mac. Audio is not sent anywhere.", done: s.speech, button: "Allow…", act: s.allowSpeech)
                Divider().padding(.leading, 45)
                if s.usesClaude {
                    StepRow(title: "Accessibility", why: "Presses the voice button in Claude for you.", done: s.access, button: "Allow…", act: s.allowAccess)
                }
                if s.usesClaude && s.usesDuet { Divider().padding(.leading, 45) }
                if s.usesDuet {
                    StepRow(title: "Start Duet Call shortcut", why: "Starts the call in Claude Duet. Click Add Shortcut when it opens.", done: s.duetReady, button: "Add…", act: s.addDuet)
                }
            }
            card {
                phraseRow(.claude)
                Divider().padding(.leading, 14)
                if duetInstalled { phraseRow(.duet); Divider().padding(.leading, 14) }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pause during meetings")
                        Text("Turns off while another app, such as Zoom, uses the mic.").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Pause during meetings", isOn: Binding(get: { s.yields }, set: { s.setYields($0) })).toggleStyle(.switch).labelsHidden()
                }.padding(.horizontal, 14).padding(.vertical, 10)
                Divider().padding(.leading, 14)
                HStack {
                    Text("Open at login")
                    Spacer()
                    Toggle("Open at login", isOn: Binding(get: { s.login }, set: { s.setLogin($0) })).toggleStyle(.switch).labelsHidden()
                }.padding(.horizontal, 14).padding(.vertical, 10)
            }
            if !s.note.isEmpty { Text(s.note).font(.callout).foregroundStyle(.red) }
            Text("Look for the hat in your menu bar: ears up means it’s listening. It turns off during calls, while your Mac is locked or the screen is off, and after 5 idle minutes on battery. An unofficial helper, not made by Anthropic.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(22).frame(width: 490)
    }
}

final class SetupWindow: NSObject, NSWindowDelegate {
    let model = Setup()
    private var window: NSWindow?, timer: Timer?, ticks = 0
    func open() {
        model.refresh(); model.checkDuet()
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SetupView(s: model)))
            w.title = "Abraclaudabra"; w.styleMask = [.titled, .closable]; w.isReleasedWhenClosed = false; w.delegate = self
            w.center(); window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        // Only while the window is open: notices permissions being switched on in System Settings.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let s = self else { return }
            s.model.refresh(); s.ticks += 1
            if s.model.usesDuet, !s.model.duetReady, s.ticks % 3 == 0 { s.model.checkDuet() }
        }
    }
    func windowWillClose(_ n: Notification) { model.endLesson(); model.lesson = ""; timer?.invalidate(); timer = nil }
}
