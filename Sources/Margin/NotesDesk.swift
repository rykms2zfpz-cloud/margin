import SwiftUI
import AppKit

// MARK: - Notes desk: general proofreading notes, answered by Claude, settled one card at a time
//
// A separate window (⌘⇧P, or right-click › Open Notes Window) for notes that aren't about one passage:
// "feels too long-winded", "humans should level from the essence of what they kill"… Claude answers each note
// directly, like a chat, and proposes concrete changes — an edit to the Story Bible / Style Guide / Series Planning /
// writing brief, a standing lesson, or a note on a chapter passage. Each proposal is a card the author applies
// (editable first), or skips. Margin applies them itself, offline, and every file change lands in History.
//
// Lean like the planning session: one `claude -p` per turn, read-only file tools, a short system prompt, structured
// JSON out, and `--resume` so a follow-up comes from the prompt cache.

struct DeskNote: Codable, Identifiable, Hashable {
    var id = UUID()
    var text: String
    var created = Date()
    var sent = false          // has been sent to Claude
}

struct DeskTurn: Codable, Identifiable, Hashable {
    var id = UUID()
    var fromAuthor: Bool
    var text: String
}

struct DeskProposal: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case edit, lesson, chapterNote }
    enum Status: String, Codable { case open, applied, skipped }
    var id = UUID()
    var kind: Kind
    var file: String
    var section: String?
    var find: String?
    var text: String
    var why: String
    var question: String?
    var status: Status = .open
}

struct NotesDesk: Codable {
    var notes: [DeskNote] = []
    var turns: [DeskTurn] = []
    var proposals: [DeskProposal] = []
    var sessionID: String?
    var openProposals: [DeskProposal] { proposals.filter { $0.status == .open } }
}

enum DeskAI {
    static var model: String { SetupAI.model }

    static let schema = #"""
    {"type":"object","properties":{
      "answer":{"type":"string"},
      "proposals":{"type":"array","items":{"type":"object","properties":{
        "kind":{"type":"string","enum":["edit","lesson","chapterNote"]},
        "file":{"type":"string"},"section":{"type":"string"},"find":{"type":"string"},
        "text":{"type":"string"},"why":{"type":"string"},"question":{"type":"string"}},
        "required":["kind","file","text","why"]}}},
     "required":["answer","proposals"]}
    """#

    static let system = """
    You are the story editor inside Margin, a novel-writing app, working in one novel's folder with read-only file tools.
    The author sends general proofreading notes about the novel. Reply like a chat:
    - "answer": a direct, short answer to each note (number them like the author did). Say what you'd change and why, in plain words.
    - "proposals": concrete changes so the note is honoured from now on. Margin shows each as a card the author applies or skips.
      kind "edit": change a planning file (Story Bible.md, Style Guide.md, Series Planning.md, .margin/brief.md, or another reference .md).
        "find" = the exact existing text to replace, copied verbatim (short but unique), or "" to add new text;
        "section" = the heading to add under when adding. "text" = the new text (Markdown).
      kind "lesson": a standing rule for every future chapter, one line, file ".margin/lessons.md".
      kind "chapterNote": a revision note on a passage; "file" = the chapter path, "find" = an exact quote from it, "text" = the note.
    Rules:
    - Read only what you need: Grep first, then read the smallest part. Never edit files — Margin applies the cards.
    - Keep canon: use only names that exist in the files. If a note contradicts canon or you are unsure, say so in the answer and put the question in that proposal's "question" — never guess silently.
    - A note that is only a question gets an answer and no proposals. At most 6 proposals per turn.
    """
}

extension ProjectStore {
    func loadDesk() { desk = load(NotesDesk.self, "notes-desk.json") ?? NotesDesk() }
    func saveDesk() { store(desk, "notes-desk.json") }

    func addDeskNote(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        desk.notes.append(DeskNote(text: t))
        saveDesk()
    }

    func removeDeskNote(_ n: DeskNote) { desk.notes.removeAll { $0.id == n.id }; saveDesk() }

    var unsentDeskNotes: [DeskNote] { desk.notes.filter { !$0.sent } }

    /// Sends the unsent notes (and/or a follow-up reply) to Claude.
    func askDesk(followUp: String = "") {
        guard !deskBusy else { return }
        guard let root else { toast = "Open a novel first."; return }
        guard let exe = ClaudeCLI.find() else { deskError = "Claude Code wasn't found — it ships with the Claude desktop app (Code tab)."; return }
        let notes = unsentDeskNotes
        let reply = followUp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !notes.isEmpty || !reply.isEmpty else { return }
        // Claude reads the files on disk: save what's open first.
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        for p in Array(drafts.keys) { save(p) }

        var msg = ""
        if !notes.isEmpty {
            msg += "My notes:\n" + notes.enumerated().map { "\($0.offset + 1). \($0.element.text)" }.joined(separator: "\n") + "\n\n"
        }
        if !reply.isEmpty { msg += (notes.isEmpty ? "" : "Also: ") + reply + "\n\n" }
        let fresh = desk.sessionID == nil
        if fresh {
            desk.sessionID = UUID().uuidString.lowercased()
            let docs = references.map(\.path).filter { !$0.hasPrefix("Proofreading") && !$0.hasPrefix("Upload") }
            msg += "Planning files: \(docs.joined(separator: ", "))\(fileExists(".margin/brief.md") ? ", .margin/brief.md" : "")\(fileExists(".margin/lessons.md") ? ", .margin/lessons.md" : "").\n"
            msg += "Chapters (\(chapters.count)): \(chapters.first?.path ?? "") … \(chapters.last?.path ?? "")\n"
            if let open = activePath, chapters.contains(where: { $0.path == open }) { msg += "Open chapter: \(open)\n" }
        }
        for i in desk.notes.indices where !desk.notes[i].sent { desk.notes[i].sent = true }
        deskRetry = reply
        deskRetryNotes = notes.map(\.id)
        let shown = notes.map(\.text) + (reply.isEmpty ? [] : [reply])
        desk.turns.append(DeskTurn(fromAuthor: true, text: shown.count == 1 ? shown[0] : shown.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")))
        saveDesk()
        deskBusy = true; deskError = nil
        runDeskTurn(exe: exe, dir: root, session: desk.sessionID!, fresh: fresh, message: msg, retried: false)
    }

    private func fileExists(_ rel: String) -> Bool { url(rel).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    private func runDeskTurn(exe: URL, dir: URL, session: String, fresh: Bool, message: String, retried: Bool) {
        let p = Process()
        p.executableURL = exe
        p.currentDirectoryURL = dir
        p.arguments = ["-p", message, "--output-format", "json",
                       "--tools", "Read,Grep,Glob", "--allowedTools", "Read,Grep,Glob",
                       "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands",
                       "--model", DeskAI.model, "--system-prompt", DeskAI.system, "--json-schema", DeskAI.schema]
            + (fresh ? ["--session-id", session] : ["--resume", session])
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (env["PATH"] ?? "/usr/bin:/bin") + ":/opt/homebrew/bin:/usr/local/bin"
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { deskBusy = false; deskError = "Couldn't start Claude: \(error.localizedDescription)"; return }
        deskProcess = p
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let status = p.terminationStatus, reason = p.terminationReason
            DispatchQueue.main.async {
                guard let self else { return }
                self.deskProcess = nil
                if reason == .uncaughtSignal { self.deskBusy = false; return }   // stopped by the author
                let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                if let so = obj?["structured_output"], let d = try? JSONSerialization.data(withJSONObject: so),
                   let reply = try? JSONDecoder().decode(DeskReply.self, from: d) {
                    self.applyDeskReply(reply)
                    return
                }
                // Session gone (other Mac, cleared cache): start a new one with the conversation so far.
                if !retried, !fresh {
                    self.desk.sessionID = UUID().uuidString.lowercased()
                    let recap = self.desk.turns.suffix(8).map { ($0.fromAuthor ? "Author: " : "You: ") + $0.text }.joined(separator: "\n")
                    self.runDeskTurn(exe: exe, dir: dir, session: self.desk.sessionID!, fresh: true,
                                     message: "Earlier in this conversation:\n\(recap)\n\n\(message)", retried: true)
                    return
                }
                self.deskBusy = false
                self.undoDeskSend()
                let e = (obj?["result"] as? String) ?? String(decoding: errData, as: UTF8.self)
                self.deskError = status == 0 && e.isEmpty ? "Claude's answer couldn't be read — try again." : String(e.trimmingCharacters(in: .whitespacesAndNewlines).suffix(400))
                    + (e.lowercased().contains("log") ? " (Open the Claude app once and sign in.)" : "")
            }
        }
    }

    struct DeskReply: Decodable {
        struct P: Decodable { var kind: String; var file: String; var section: String?; var find: String?; var text: String; var why: String; var question: String? }
        var answer: String
        var proposals: [P]
    }

    func applyDeskReply(_ r: DeskReply) {
        desk.turns.append(DeskTurn(fromAuthor: false, text: r.answer.trimmingCharacters(in: .whitespacesAndNewlines)))
        for p in r.proposals.prefix(8) {
            let kind = DeskProposal.Kind(rawValue: p.kind) ?? .edit
            let file = kind == .lesson ? ".margin/lessons.md" : p.file
            desk.proposals.append(DeskProposal(kind: kind, file: file, section: p.section?.nilIfBlank, find: p.find?.nilIfBlank,
                                               text: p.text, why: p.why, question: p.question?.nilIfBlank))
        }
        deskBusy = false
        saveDesk()
        if !r.proposals.isEmpty { toast = "Claude answered your notes — \(r.proposals.count) change\(r.proposals.count == 1 ? "" : "s") to settle." }
    }

    func stopDesk() { deskProcess?.terminate(); undoDeskSend() }

    /// A turn that failed or was stopped: its notes go back to unsent, so nothing the author wrote is lost.
    func undoDeskSend() {
        let ids = Set(deskRetryNotes)
        for i in desk.notes.indices where ids.contains(desk.notes[i].id) { desk.notes[i].sent = false }
        if desk.turns.last?.fromAuthor == true { desk.turns.removeLast() }
        deskRetryNotes = []
        saveDesk()
    }

    func retryDesk() { deskError = nil; askDesk(followUp: deskRetry) }

    func clearDeskConversation() {
        desk.turns = []; desk.sessionID = nil
        desk.proposals.removeAll { $0.status != .open }
        saveDesk()
    }

    // MARK: Offline checks and applying

    /// What Margin will do with a card, checked offline before the author decides. `problem` = something to look at.
    func deskPreflight(_ p: DeskProposal) -> (plan: String, problem: String?) {
        switch p.kind {
        case .lesson:
            return ("Adds a standing lesson to .margin/lessons.md — Claude reads it before every chapter.", nil)
        case .chapterNote:
            if let home = deskChapter(for: p), home != p.file {
                return ("Adds a note on the passage in \(displayName(home)) — Claude named \(displayName(p.file)), but the quote is only in \(displayName(home)).", nil)
            }
            guard chapters.contains(where: { $0.path == p.file }) else { return ("Adds a note.", "There's no chapter “\(p.file)” and the quote wasn't found in any chapter.") }
            guard let q = p.find, (text(p.file) as NSString).range(of: q).location != NSNotFound else {
                return ("Adds a note to \(displayName(p.file)).", "The quoted passage isn't in any chapter — the note goes to the start of \(displayName(p.file)).")
            }
            return ("Adds a note on the passage in \(displayName(p.file)).", nil)
        case .edit:
            let t = text(p.file)
            let name = (p.file as NSString).lastPathComponent
            if !fileExists(p.file) { return ("Creates \(name).", nil) }
            if let f = p.find {
                let n = t.components(separatedBy: f).count - 1
                if n == 1 { return ("Replaces the passage in \(name).", nil) }
                return ("Adds it to \(name)\(p.section.map { " under “\($0)”" } ?? "").",
                        n == 0 ? "The text Claude wanted to replace isn't in \(name) (maybe already changed) — it will be added instead."
                               : "The text to replace appears \(n) times in \(name) — it will be added instead of guessing which.")
            }
            if let s = p.section {
                return heading(s, in: t) != nil ? ("Adds it under “\(s)” in \(name).", nil) : ("Adds a new section “\(s)” at the end of \(name).", nil)
            }
            return ("Adds it at the end of \(name).", nil)
        }
    }

    /// The chapter that really holds a card's quote: the one Claude named if the quote is there, else the only
    /// chapter that contains it (Claude sometimes names the wrong chapter). Nil when no single chapter has it.
    func deskChapter(for p: DeskProposal) -> String? {
        guard let q = p.find, !q.isEmpty else { return nil }
        if chapters.contains(where: { $0.path == p.file }), text(p.file).contains(q) { return p.file }
        let hits = chapters.map(\.path).filter { text($0).contains(q) }
        return hits.count == 1 ? hits[0] : nil
    }

    private func heading(_ title: String, in text: String) -> (range: NSRange, level: Int)? {
        let ns = text as NSString
        var found: (NSRange, Int)?
        let want = title.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces))
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byLines) { line, r, _, stop in
            guard let line, line.hasPrefix("#") else { return }
            let level = line.prefix { $0 == "#" }.count
            let name = line.dropFirst(level).trimmingCharacters(in: .whitespaces).lowercased()
            if name == want || name.contains(want) { found = (r, level); stop.pointee = true }
        }
        return found
    }

    func applyDesk(_ p: DeskProposal, text newText: String) {
        let body = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        switch p.kind {
        case .chapterNote:
            let path = deskChapter(for: p) ?? p.file
            guard chapters.contains(where: { $0.path == path }) else { toast = "That chapter doesn't exist — the note wasn't added."; return }
            let ns = text(path) as NSString
            let r = p.find.map { ns.range(of: $0) } ?? NSRange(location: NSNotFound, length: 0)
            let range = r.location != NSNotFound ? r : ns.paragraphRange(for: NSRange(location: 0, length: 0))
            guard ns.length > 0 else { toast = "That chapter is empty — the note wasn't added."; return }
            annotations.append(Annotation(path: path, kind: .note, anchor: .make(range: range, in: ns), note: body))
            saveAnnotations()
        case .lesson:
            if drafts[p.file] != nil { save(p.file) }
            var t = diskText(p.file)
            if t.isEmpty { t = "# Standing lessons\n\n" }
            let line = body.hasPrefix("- ") ? body : "- " + body
            commit(p.file, t + (t.hasSuffix("\n") ? "" : "\n") + line + "\n", kind: "edit", summary: "Lesson from your notes")
        case .edit:
            if drafts[p.file] != nil { save(p.file) }
            let t = diskText(p.file)
            var out: String
            if let f = p.find, t.components(separatedBy: f).count == 2 {
                out = t.replacingOccurrences(of: f, with: body)
            } else if let s = p.section, let h = heading(s, in: t) {
                // Insert at the end of that section: before the next heading of the same or a higher level.
                let ns = t as NSString
                var end = ns.length
                ns.enumerateSubstrings(in: NSRange(location: NSMaxRange(h.range), length: ns.length - NSMaxRange(h.range)), options: .byLines) { line, r, _, stop in
                    guard let line, line.hasPrefix("#") else { return }
                    if line.prefix(while: { $0 == "#" }).count <= h.level { end = r.location; stop.pointee = true }
                }
                let before = ns.substring(to: end).replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
                out = before + "\n\n" + body + "\n\n" + ns.substring(from: end)
            } else {
                let base = t.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
                out = (base.isEmpty ? "" : base + "\n\n") + (p.section.map { "## \($0)\n\n" } ?? "") + body + "\n"
            }
            if !fileExists(p.file), let u = url(p.file) {
                try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            commit(p.file, out, kind: "edit", summary: "From your notes: \(p.why.prefix(60))")
            if !references.contains(where: { $0.path == p.file }) && !chapters.contains(where: { $0.path == p.file }) { scanFiles() }
        }
        setDesk(p, .applied)
    }

    func setDesk(_ p: DeskProposal, _ s: DeskProposal.Status) {
        if let i = desk.proposals.firstIndex(where: { $0.id == p.id }) { desk.proposals[i].status = s }
        saveDesk()
    }
}

private extension String {
    var nilIfBlank: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
}

// MARK: - The window

struct NotesDeskWindow: View {
    @EnvironmentObject var store: ProjectStore
    @State private var draft = ""
    @State private var followUp = ""
    @State private var editing: [UUID: String] = [:]
    @AppStorage("notesDeskOnTop") private var onTop = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.border)
            if store.root == nil {
                Spacer()
                Text("Open a novel first.").foregroundStyle(Theme.dim)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            conversation
                            cards
                            Color.clear.frame(height: 1).id("bottom")
                        }
                        .padding(16)
                    }
                    .onChange(of: store.desk.turns.count) { _ in withAnimation { proxy.scrollTo("bottom") } }
                }
                Divider().overlay(Theme.border)
                composer
            }
        }
        .frame(minWidth: 380, minHeight: 420)
        .background(Theme.editorBG)
        .preferredColorScheme(.dark)
        .background(WindowLevel(onTop: onTop))
    }

    var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "note.text").foregroundStyle(Theme.note)
            Text("Notes").font(.system(size: 13, weight: .semibold))
            if let r = store.root { Text(r.lastPathComponent).font(Theme.uiSmall).foregroundStyle(Theme.dim).lineLimit(1) }
            Spacer()
            Toggle(isOn: $onTop) { Image(systemName: "pin") }
                .toggleStyle(.button).buttonStyle(.borderless).help("Keep this window above the others")
            Menu {
                Button("Start a new conversation") { store.clearDeskConversation() }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize()
        }
        .padding(.horizontal, 14).frame(height: 40)
        .background(Theme.tabBG)
    }

    @ViewBuilder var conversation: some View {
        if store.desk.turns.isEmpty && store.desk.notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("General notes about the story").font(.system(size: 14, weight: .semibold))
                Text("Write anything that isn't about one passage — pacing, tone, how the power system should work. Claude answers each note and suggests changes to the Story Bible, Style Guide, lessons or chapters. You decide on every change.")
                    .font(Theme.ui).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
        ForEach(store.desk.turns) { t in
            HStack(alignment: .top) {
                if t.fromAuthor { Spacer(minLength: 40) }
                Text(t.text)
                    .font(.system(size: 13)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 12).fill(t.fromAuthor ? Theme.accent.opacity(0.35) : Color(hex: 0x2A2A2A)))
                if !t.fromAuthor { Spacer(minLength: 40) }
            }
        }
        ForEach(store.unsentDeskNotes) { n in
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "circle.dashed").foregroundStyle(Theme.note).font(.system(size: 11)).padding(.top, 2)
                Text(n.text).font(Theme.ui).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button { store.removeDeskNote(n) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).foregroundStyle(Theme.dim)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.note.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4])))
        }
        if store.deskBusy {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Claude is reading your notes…").font(Theme.ui).foregroundStyle(Theme.dim)
                Spacer()
                Button("Stop") { store.stopDesk() }.buttonStyle(.borderless)
            }
        }
        if let e = store.deskError {
            HStack(alignment: .top) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.strike)
                Text(e).font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Try again") { store.retryDesk() }.buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder var cards: some View {
        let open = store.desk.openProposals
        if !open.isEmpty {
            HStack {
                Text("\(open.count) change\(open.count == 1 ? "" : "s") to settle").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.dim)
                Spacer()
                Button("Apply all") { for p in open where store.deskPreflight(p).problem == nil { store.applyDesk(p, text: editing[p.id] ?? p.text) } }
                    .buttonStyle(.borderless).font(.system(size: 12))
                    .help("Applies every card that passed Margin's checks; cards with a warning stay for you to look at.")
            }
            ForEach(open) { p in card(p) }
        }
    }

    func card(_ p: DeskProposal) -> some View {
        let check = store.deskPreflight(p)
        let icon = p.kind == .lesson ? "graduationcap" : p.kind == .chapterNote ? "text.bubble" : "doc.text"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(Theme.accent)
                Text(store.displayName(p.kind == .chapterNote ? (store.deskChapter(for: p) ?? p.file) : p.file) + (p.section.map { " › \($0)" } ?? "")).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
            }
            Text(p.why).font(Theme.ui).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
            if let q = p.question {
                Label(q, systemImage: "questionmark.bubble").font(Theme.ui).foregroundStyle(Theme.similar).fixedSize(horizontal: false, vertical: true)
            }
            if let f = p.find, p.kind == .edit {
                Text(f).font(.system(size: 12)).strikethrough().foregroundStyle(Theme.strike.opacity(0.85))
                    .lineLimit(6).fixedSize(horizontal: false, vertical: true)
            } else if let f = p.find, p.kind == .chapterNote {
                Text("“\(f)”").font(.system(size: 12)).italic().foregroundStyle(Theme.dim).lineLimit(3)
            }
            TextEditor(text: Binding(get: { editing[p.id] ?? p.text }, set: { editing[p.id] = $0 }))
                .font(.system(size: 12.5)).scrollContentBackground(.hidden)
                .frame(minHeight: 50, maxHeight: 160)
                .padding(6).background(RoundedRectangle(cornerRadius: 6).fill(Theme.good.opacity(0.08)))
            Text(check.plan).font(Theme.uiSmall).foregroundStyle(Theme.dim)
            if let prob = check.problem {
                Label(prob, systemImage: "exclamationmark.triangle").font(Theme.uiSmall).foregroundStyle(Theme.similar).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Skip") { store.setDesk(p, .skipped) }
                Spacer()
                Button("Apply") { store.applyDesk(p, text: editing[p.id] ?? p.text); editing[p.id] = nil }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.small)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0x252526)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(check.problem == nil ? Theme.border : Theme.similar.opacity(0.5)))
    }

    var composer: some View {
        let unsent = store.unsentDeskNotes.count
        return VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                if draft.isEmpty {
                    Text(store.desk.turns.isEmpty ? "Add a note… (↩ adds it, ⇧↩ new line)" : "Add a note, or reply to Claude…")
                        .font(Theme.ui).foregroundStyle(Theme.dim).padding(.horizontal, 5).padding(.vertical, 8)
                }
                NoteInput(text: $draft, onSubmit: { add() })
                    .frame(minHeight: 44, maxHeight: 120)
            }
            .padding(6).background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x2A2A2A)))
            HStack(spacing: 8) {
                Button { add() } label: { Label("Add note", systemImage: "plus") }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
                if !store.desk.turns.isEmpty {
                    Button("Reply") { store.askDesk(followUp: draft); draft = "" }
                        .disabled(store.deskBusy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("Send what you typed to Claude as a reply in this conversation")
                }
                Button {
                    if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { add() }
                    store.askDesk()
                } label: {
                    Label(unsent > 0 ? "Ask Claude (\(unsent))" : "Ask Claude", systemImage: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(store.deskBusy || (unsent == 0 && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                .help("⌘↩ — sends every new note to Claude")
            }
            .controlSize(.regular)
        }
        .padding(12)
        .background(Theme.tabBG)
    }

    func add() { store.addDeskNote(draft); draft = "" }
}

/// A plain multi-line field: Return adds the note, Shift-Return makes a new line.
struct NoteInput: NSViewRepresentable {
    @Binding var text: String
    var onSubmit: () -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let s = NSTextView.scrollableTextView()
        let tv = s.documentView as! NSTextView
        tv.delegate = context.coordinator
        tv.font = .systemFont(ofSize: 13)
        tv.textColor = Theme.nsText
        tv.insertionPointColor = .white
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isContinuousSpellCheckingEnabled = true
        s.drawsBackground = false
        s.hasVerticalScroller = true
        s.scrollerStyle = .overlay
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        return s
    }

    func updateNSView(_ s: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if let tv = s.documentView as? NSTextView, tv.string != text { tv.string = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteInput
        init(_ p: NoteInput) { parent = p }
        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            parent.text = tv.string
        }
        func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
            guard sel == #selector(NSResponder.insertNewline(_:)) else { return false }
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { tv.insertNewlineIgnoringFieldEditor(nil); return true }
            if NSApp.currentEvent?.modifierFlags.contains(.command) == true { return false }
            parent.onSubmit()
            return true
        }
    }
}

/// Keeps the hosting window floating above the others while `onTop` is on.
struct WindowLevel: NSViewRepresentable {
    var onTop: Bool
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async { v.window?.level = onTop ? .floating : .normal }
    }
}
