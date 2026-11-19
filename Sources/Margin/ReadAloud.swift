import Foundation
import AVFoundation
import AppKit
import SwiftUI

// MARK: - Read aloud
//
// Listen to a chapter in any mode: Write and Markdown highlight each word as it's spoken, the e-book view just reads.
// Voices: the Mac's *system voice* (System Settings › Accessibility › Spoken Content — the Siri voices can be picked
// there, and only that route lets an app use them) or any installed voice, enhanced and premium ones first.
// Play/pause, stop, speed, voice and "keep going into the next chapter" sit in a small player under the chapter.

enum NarratorVoices {
    static let system = "system"

    struct Voice: Identifiable, Hashable { let id: String; let name: String }

    /// Installed voices in the novel's language family, the best quality first.
    static func installed(language: String = "en") -> [Voice] {
        let vs = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(language) }
        func rank(_ v: AVSpeechSynthesisVoice) -> Int {
            switch v.quality { case .premium: return 0; case .enhanced: return 1; default: return 2 }
        }
        return vs.sorted { (rank($0), $0.name) < (rank($1), $1.name) }.map { v in
            let q = v.quality == .premium ? " (Premium)" : v.quality == .enhanced ? " (Enhanced)" : ""
            return Voice(id: v.identifier, name: "\(v.name)\(q) — \(v.language)")
        }
    }

    /// Same-length clean-up of Markdown so spoken positions still match the text: markers become spaces.
    static func speakable(_ s: String) -> String {
        var out = s.replacingOccurrences(of: MarkdownRenderer.sceneGlyph, with: "." + String(repeating: " ", count: max(0, MarkdownRenderer.sceneGlyph.utf16.count - 1)))
        out = out.replacingOccurrences(of: "* * *", with: ".    ")
        guard let re = try? NSRegularExpression(pattern: "(?m)^(#{1,6} |> ?|[-*] )|\\*{1,3}|_{2,}|`") else { return out }
        let ns = NSMutableString(string: out)
        for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
            ns.replaceCharacters(in: m.range, with: String(repeating: " ", count: m.range.length))
        }
        return ns as String
    }
}

@MainActor
final class Narrator: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, NSSpeechSynthesizerDelegate {
    enum State { case idle, speaking, paused }
    @Published private(set) var state: State = .idle
    @Published private(set) var path: String?
    @Published var voice: String = UserDefaults.standard.string(forKey: "readAloudVoice") ?? NarratorVoices.system {
        didSet { UserDefaults.standard.set(voice, forKey: "readAloudVoice"); restartAtCurrentWord() }
    }
    @Published var speed: Double = UserDefaults.standard.object(forKey: "readAloudSpeed") as? Double ?? 1.0 {
        didSet { UserDefaults.standard.set(speed, forKey: "readAloudSpeed"); restartAtCurrentWord() }
    }
    @Published var continueChapters: Bool = UserDefaults.standard.bool(forKey: "readAloudContinue") {
        didSet { UserDefaults.standard.set(continueChapters, forKey: "readAloudContinue") }
    }

    private let av = AVSpeechSynthesizer()
    private var ns: NSSpeechSynthesizer?
    private var text = ""            // what is being spoken
    private var base = 0             // where `text` starts in the shown chapter
    private var spoken = 0           // position of the current word in `text`
    private var highlight: ((NSRange?) -> Void)?
    /// Called when a chapter has been read to the end (for "keep going into the next chapter").
    var onChapterEnd: ((String) -> Void)?
    private var stopping = false

    override init() {
        super.init()
        av.delegate = self
    }

    var isActive: Bool { state != .idle }

    /// Starts reading `text` (a part of the chapter at `path` starting at `base`). `highlight` gets each word's range
    /// in the shown chapter, and nil when reading stops.
    func start(_ text: String, base: Int, path: String, highlight: ((NSRange?) -> Void)?) {
        stop()
        self.text = NarratorVoices.speakable(text)
        self.base = base
        self.spoken = 0
        self.path = path
        self.highlight = highlight
        speak(from: 0)
    }

    private func speak(from offset: Int) {
        let nsText = text as NSString
        guard offset < nsText.length else { finish(); return }
        let part = nsText.substring(from: offset)
        spoken = offset
        spokenResume = offset
        stopping = false
        if voice == NarratorVoices.system {
            // NSSpeechSynthesizer with no voice speaks in the system voice, which may be a Siri voice.
            let s = NSSpeechSynthesizer()
            s.delegate = self
            s.rate = Float(185 * speed)
            ns = s
            s.startSpeaking(part)
        } else {
            let u = AVSpeechUtterance(string: part)
            u.rate = min(AVSpeechUtteranceMaximumSpeechRate, Float(Double(AVSpeechUtteranceDefaultSpeechRate) * 0.95 * speed))
            u.voice = AVSpeechSynthesisVoice(identifier: voice) ?? AVSpeechSynthesisVoice(language: "en-US")
            av.speak(u)
        }
        state = .speaking
    }

    func togglePause() {
        switch state {
        case .speaking:
            if let ns { ns.pauseSpeaking(at: .wordBoundary) } else { av.pauseSpeaking(at: .word) }
            state = .paused
        case .paused:
            if let ns { ns.continueSpeaking() } else { av.continueSpeaking() }
            state = .speaking
        case .idle: break
        }
    }

    func stop() {
        stopping = true
        ns?.stopSpeaking(); ns = nil
        if av.isSpeaking || av.isPaused { av.stopSpeaking(at: .immediate) }
        highlight?(nil)
        highlight = nil
        state = .idle
        path = nil
    }

    /// Voice or speed changed while reading: carry on from the current word with the new settings.
    private func restartAtCurrentWord() {
        guard state != .idle else { return }
        let wasPaused = state == .paused
        stopping = true
        ns?.stopSpeaking(); ns = nil
        if av.isSpeaking || av.isPaused { av.stopSpeaking(at: .immediate) }
        speak(from: spokenResume)
        if wasPaused { togglePause() }
    }


    private func finish() {
        let p = path
        highlight?(nil)
        highlight = nil
        state = .idle
        path = nil
        ns = nil
        if let p, continueChapters { onChapterEnd?(p) }
    }

    private func didFinish() {
        guard !stopping else { return }
        finish()
    }

    // The word callbacks also tell where to resume from after a voice/speed change.
    private func noteWord(_ r: NSRange) {
        spokenResume = spoken + r.location
        highlight?(NSRange(location: base + spoken + r.location, length: r.length))
    }
    private var spokenResume = 0

    // MARK: Delegates

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeakRangeOfSpeechString r: NSRange, utterance: AVSpeechUtterance) {
        Task { @MainActor in self.noteWord(r) }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.didFinish() }
    }
    nonisolated func speechSynthesizer(_ sender: NSSpeechSynthesizer, willSpeakWord r: NSRange, of string: String) {
        Task { @MainActor in self.noteWord(r) }
    }
    nonisolated func speechSynthesizer(_ sender: NSSpeechSynthesizer, didFinishSpeaking finishedSpeaking: Bool) {
        Task { @MainActor in if finishedSpeaking { self.didFinish() } }
    }
}

extension ProjectStore {
    /// Reads a chapter aloud without an editor (the e-book view): no highlighting, from the start.
    func readAloudPlain(_ path: String) {
        narrator.start(text(path), base: 0, path: path, highlight: nil)
    }

    /// Listen button / ⌥⌘R: the open editor reads from the cursor (with highlighting); the e-book view reads plainly.
    func toggleReadAloud() {
        if narrator.isActive { narrator.stop(); return }
        guard let p = activePath, !isVirtual(p) else { toast = "Open a chapter to listen to it."; return }
        if mode(p) == .preview { readAloudPlain(p) } else { NotificationCenter.default.post(name: .marginEditorCommand, object: EditorCommand.readAloud) }
    }

    /// "Keep going into the next chapter": opens it and reads from the top.
    func readNextChapter(after path: String) {
        guard let i = chapters.firstIndex(where: { $0.path == path }), i + 1 < chapters.count else {
            toast = "That was the last chapter."; return
        }
        let next = chapters[i + 1].path
        openTab(next)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.activePath == next else { return }
                if self.mode(next) == .preview { self.readAloudPlain(next) }
                else { NotificationCenter.default.post(name: .marginEditorCommand, object: EditorCommand.readFromStart) }
            }
        }
    }
}

/// The small player under the chapter while it's being read.
struct NarratorBar: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject var narrator: Narrator
    @State private var voices: [NarratorVoices.Voice] = []

    var body: some View {
        if narrator.isActive {
            HStack(spacing: 12) {
                Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.accent)
                Text(narrator.path.map { store.displayName($0) } ?? "").font(Theme.uiSmall).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 8)
                Button { narrator.togglePause() } label: { Image(systemName: narrator.state == .paused ? "play.fill" : "pause.fill") }
                    .buttonStyle(.plain).help(narrator.state == .paused ? "Resume" : "Pause")
                Button { narrator.stop() } label: { Image(systemName: "stop.fill") }.buttonStyle(.plain).help("Stop (⌥⌘R)")
                Menu {
                    ForEach([0.8, 0.9, 1.0, 1.1, 1.25, 1.5], id: \.self) { v in
                        Button { narrator.speed = v } label: { Text((narrator.speed == v ? "✓ " : "") + "\(v.formatted())×") }
                    }
                } label: { Text("\(narrator.speed.formatted())×").font(Theme.uiSmall) }
                    .menuStyle(.borderlessButton).fixedSize().help("Speed")
                VoiceMenu(narrator: narrator, voices: voices)
                Toggle("Next chapter", isOn: $narrator.continueChapters).toggleStyle(.checkbox).font(Theme.uiSmall)
                    .help("Keep reading into the next chapter")
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(Theme.tabBG)
            .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
            .onAppear { if voices.isEmpty { voices = NarratorVoices.installed() } }
        }
    }
}

struct VoiceMenu: View {
    @ObservedObject var narrator: Narrator
    let voices: [NarratorVoices.Voice]
    var body: some View {
        Menu {
            Button((narrator.voice == NarratorVoices.system ? "✓ " : "") + "System voice (Siri voices: System Settings › Accessibility › Spoken Content)") {
                narrator.voice = NarratorVoices.system
            }
            Button("Open Spoken Content settings…") {
                if let u = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent") { NSWorkspace.shared.open(u) }
            }
            Divider()
            ForEach(voices) { v in Button((narrator.voice == v.id ? "✓ " : "") + v.name) { narrator.voice = v.id } }
            if voices.isEmpty { Text("More voices: System Settings › Accessibility › Spoken Content › System voice › Manage Voices") }
        } label: { Label("Voice", systemImage: "person.wave.2").font(Theme.uiSmall) }
            .menuStyle(.borderlessButton).fixedSize()
    }
}

/// The speaker button next to Write / Markdown / E-book.
struct ListenButton: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject var narrator: Narrator
    var body: some View {
        Button { store.toggleReadAloud() } label: {
            Label(narrator.isActive ? "Stop" : "Listen", systemImage: narrator.isActive ? "stop.circle" : "speaker.wave.2")
                .labelStyle(.titleAndIcon).font(Theme.uiSmall)
        }
        .buttonStyle(.plain).foregroundStyle(narrator.isActive ? Theme.accent : Theme.rule)
        .help("Read the chapter aloud from the cursor (⌥⌘R). Pick the voice and speed in the player.")
    }
}
