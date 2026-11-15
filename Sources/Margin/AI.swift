import Foundation
import SwiftUI
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - On-device edit suggestions
//
// Uses Apple's on-device language model (macOS 26+, Apple Intelligence on). Nothing leaves the Mac.
// The model gets the baseline style flags for the passage plus everything Margin has learned about the
// author (what they fix, ignore, cut and change, and which AI suggestions they took or refused).

struct AISuggestion: Identifiable, Hashable {
    let id = UUID()
    var path: String
    var original: String
    var replacement: String
    var reason: String
}

struct AIFeedback: Codable { var original: String; var replacement: String; var reason: String; var accepted: Bool; var date = Date() }

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
struct AIEditList {
    @Guide(description: "Zero to five small, concrete line edits for the passage. Empty if the passage is already good.")
    var edits: [AIEdit]
}

@available(macOS 26.0, *)
@Generable
struct AIEdit {
    @Guide(description: "A short stretch of the passage copied exactly, character for character (3 to 30 words).")
    var original: String
    @Guide(description: "The improved version of that stretch, in the author's voice.")
    var replacement: String
    @Guide(description: "Why, in at most 15 words.")
    var reason: String
}
#endif

enum OnDeviceAI {
    /// nil when the model can be used; otherwise a sentence saying why not.
    static var unavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: UserDefaults.standard.removeObject(forKey: "aiNotReadySince"); return nil
            case .unavailable(let r):
                switch r {
                case .deviceNotEligible: return "This Mac can't run Apple's on-device model (it needs Apple silicon)."
                case .appleIntelligenceNotEnabled: return "Turn on Apple Intelligence in System Settings to get on-device suggestions."
                case .modelNotReady:
                    let d = UserDefaults.standard
                    let since = d.object(forKey: "aiNotReadySince") as? Date ?? { d.set(Date(), forKey: "aiNotReadySince"); return Date() }()
                    let days = Int(Date().timeIntervalSince(since) / 86_400)
                    if days < 1 { return "macOS is still downloading Apple's on-device model. That usually takes a few hours on Wi-Fi with the Mac plugged in." }
                    return "macOS has reported Apple's on-device model as “not ready” for \(days) day\(days == 1 ? "" : "s"), so the download is probably stuck. In System Settings › Apple Intelligence & Siri, check that Apple Intelligence is on and that Siri's language matches your Mac's language (Settings › General › Language & Region); keep the Mac on Wi-Fi and power for a while. Switching Apple Intelligence off and on again restarts the download."
                @unknown default: return "Apple's on-device model isn't available right now."
                }
            }
        }
        #endif
        return "On-device suggestions need macOS 26 or later."
    }

    static func suggest(passage: String, flags: [String], instructions: String) async throws -> [(String, String, String)] {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let session = LanguageModelSession(instructions: instructions)
            var prompt = "Passage:\n\"\"\"\n\(passage)\n\"\"\"\n"
            if !flags.isEmpty { prompt += "\nMargin's checks flagged these spots (use them only if fixing them improves the prose):\n" + flags.map { "- \($0)" }.joined(separator: "\n") + "\n" }
            prompt += "\nSuggest line edits."
            let r = try await session.respond(to: prompt, generating: AIEditList.self)
            return r.content.edits.map { ($0.original, $0.replacement, $0.reason) }
        }
        #endif
        return []
    }
}

extension ProjectStore {
    var aiFeedback: [AIFeedback] {
        get { load([AIFeedback].self, "ai-feedback.json") ?? [] }
        set { store(Array(newValue.suffix(60)), "ai-feedback.json") }
    }

    func aiInstructions() -> String {
        var s = """
        You are a careful line editor for a novelist who publishes a web serial. Suggest only small, concrete edits that \
        tighten or sharpen the prose while keeping the author's voice, tense, point of view and spelling. Never change plot, \
        names, facts or dialogue meaning. Keep Markdown markers like *italic* intact. Copy `original` exactly from the passage. \
        If nothing needs changing, return no edits.

        What Margin has learned about this author:
        \(styleProfileSummary())
        """
        let lessons = editingLessons
        if !lessons.isEmpty { s += "\nThe author's standing editing lessons (follow them):\n" + String(lessons.prefix(2200)) + "\n" }
        let fb = aiFeedback.suffix(16)
        let yes = fb.filter(\.accepted).suffix(5), no = fb.filter { !$0.accepted }.suffix(5)
        if !yes.isEmpty { s += "\nEdits the author accepted (more like these):\n" + yes.map { "- “\($0.original)” → “\($0.replacement)” (\($0.reason))" }.joined(separator: "\n") }
        if !no.isEmpty { s += "\nEdits the author rejected (avoid these):\n" + no.map { "- “\($0.original)” → “\($0.replacement)” (\($0.reason))" }.joined(separator: "\n") }
        return s
    }

    /// The passage to work on: the selection, or the paragraph around the cursor plus the next few, up to ~350 words.
    func aiPassage() -> (path: String, range: NSRange)? {
        guard let p = activePath, chapters.contains(where: { $0.path == p }) else { return nil }
        let ns = text(p) as NSString
        if let sel = selection, sel.path == p, sel.range.length > 20 { return (p, sel.range) }
        var r = ns.paragraphRange(for: NSRange(location: min(selection?.range.location ?? 0, ns.length), length: 0))
        while wordCount(ns.substring(with: r)) < 250, NSMaxRange(r) < ns.length {
            r = NSUnionRange(r, ns.paragraphRange(for: NSRange(location: NSMaxRange(r), length: 0)))
        }
        return (p, r)
    }

    func askAI() {
        if let why = OnDeviceAI.unavailableReason { toast = why; return }
        guard let (p, r) = aiPassage() else { toast = "Open a chapter and put the cursor in the passage first."; return }
        let ns = text(p) as NSString
        let passage = ns.substring(with: r)
        guard wordCount(passage) <= 700 else { toast = "Select up to ~700 words at a time — the on-device model has a small memory."; return }
        let flags = styleHits(p).filter { NSIntersectionRange($0.range, r).length > 0 }.prefix(12).map { h in
            "\(h.check): “\(h.matched)”" }
        let instr = aiInstructions()
        aiBusy = true
        aiSuggestions = []
        Task {
            do {
                let res = try await OnDeviceAI.suggest(passage: passage, flags: Array(flags), instructions: instr)
                await MainActor.run {
                    self.aiSuggestions = res.filter { !$0.0.isEmpty && $0.0 != $0.1 && passage.contains($0.0) }
                        .map { AISuggestion(path: p, original: $0.0, replacement: $0.1, reason: $0.2) }
                    self.aiBusy = false
                    if self.aiSuggestions.isEmpty { self.toast = "No edits suggested for this passage." }
                }
            } catch {
                await MainActor.run { self.aiBusy = false; self.toast = "On-device model: \(error.localizedDescription)" }
            }
        }
    }

    func applyAI(_ s: AISuggestion) {
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        let t = text(s.path) as NSString
        let r = t.range(of: s.original)
        guard r.location != NSNotFound else { toast = "That text has changed since — suggestion skipped."; aiSuggestions.removeAll { $0.id == s.id }; return }
        drafts[s.path] = nil
        commit(s.path, t.replacingCharacters(in: r, with: s.replacement), kind: "edit", summary: "AI suggestion: \(s.reason)")
        aiFeedback = aiFeedback + [AIFeedback(original: s.original, replacement: s.replacement, reason: s.reason, accepted: true)]
        aiSuggestions.removeAll { $0.id == s.id }
    }

    func rejectAI(_ s: AISuggestion) {
        aiFeedback = aiFeedback + [AIFeedback(original: s.original, replacement: s.replacement, reason: s.reason, accepted: false)]
        aiSuggestions.removeAll { $0.id == s.id }
    }

    func aiToNote(_ s: AISuggestion) {
        let t = text(s.path) as NSString
        let r = t.range(of: s.original)
        guard r.location != NSNotFound else { return }
        annotations.append(Annotation(path: s.path, kind: .note, anchor: Anchor.make(range: r, in: t), note: "Suggestion: “\(s.replacement)” — \(s.reason)"))
        saveAnnotations()
        aiSuggestions.removeAll { $0.id == s.id }
        toast = "Kept as a note."
    }
}

struct AISection: View {
    @EnvironmentObject var store: ProjectStore
    @State private var recheck = 0
    var body: some View {
        SectionHeader(title: "Suggestions (on-device AI)")
        VStack(alignment: .leading, spacing: 6) {
            if let why = OnDeviceAI.unavailableReason {
                Text(why + " The style checks below work without it, and Claude is always available through the inbox.")
                    .font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    .id(recheck)
                HStack {
                    SmallButton(title: "Open Apple Intelligence settings", icon: "gearshape") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!)
                    }
                    SmallButton(title: "Check again", icon: "arrow.clockwise") {
                        recheck += 1
                        store.toast = OnDeviceAI.unavailableReason == nil ? "Apple's on-device model is ready." : "Still not ready — macOS hasn't finished the download."
                    }
                }
            } else {
                Text("Apple's model on this Mac suggests line edits for the selection (or the paragraphs at the cursor), using these checks and what you've taught Margin. Nothing leaves your Mac.")
                    .font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                if store.aiBusy { HStack { ProgressView().controlSize(.small); Text("Thinking…").font(Theme.uiSmall).foregroundStyle(Theme.dim) } }
                else { SmallButton(title: "Suggest edits here", icon: "sparkles", prominent: true) { store.askAI() } }
            }
            ForEach(store.aiSuggestions) { s in
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.original).strikethrough().foregroundStyle(Theme.strike).font(Theme.uiSmall)
                    Text(s.replacement).foregroundStyle(Theme.good).font(Theme.uiSmall)
                    Text(s.reason).foregroundStyle(Theme.dim).font(Theme.uiSmall)
                    HStack {
                        SmallButton(title: "Apply", icon: "checkmark") { store.applyAI(s) }
                        SmallButton(title: "Note") { store.aiToNote(s) }
                        SmallButton(title: "No", icon: "xmark") { store.rejectAI(s) }
                    }
                }
                .padding(8).background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.04)))
            }
        }.padding(.horizontal, 12).padding(.bottom, 6)
    }
}
