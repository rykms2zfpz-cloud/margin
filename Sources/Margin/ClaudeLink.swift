import Foundation
import SwiftUI
import AppKit

// MARK: - Claude, from inside Margin
//
// Runs Claude Code (the command-line tool that ships inside the Claude desktop app) in the novel's folder.
// Claude can read and edit files there — nothing else: no shell, no network tools. Margin records every
// file it changes as a history step, and roadmap additions arrive as proposals.

struct ClaudeLine: Identifiable, Hashable {
    enum Kind { case you, claude, tool, result, error }
    let id = UUID()
    var kind: Kind
    var text: String
}

/// Output collected from Claude's process; the pipes call back on background threads.
final class StreamBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var err = Data()
    func lines(appending chunk: Data) -> [String] {
        lock.lock(); defer { lock.unlock() }
        data.append(chunk)
        var out: [String] = []
        while let nl = data.firstIndex(of: 10) {
            out.append(String(decoding: data[data.startIndex..<nl], as: UTF8.self))
            data.removeSubrange(data.startIndex...nl)
        }
        return out
    }
    func appendError(_ chunk: Data) { lock.lock(); err.append(chunk); lock.unlock() }
    var errorText: String { lock.lock(); defer { lock.unlock() }; return String(decoding: err, as: UTF8.self) }
}

enum ClaudeCLI {
    /// The custom path from Settings, else the newest copy bundled with the Claude desktop app, else common install places.
    static func find() -> URL? {
        let fm = FileManager.default
        if let p = UserDefaults.standard.string(forKey: "claudePath"), fm.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        let home = fm.homeDirectoryForCurrentUser
        let bundled = home.appendingPathComponent("Library/Application Support/Claude/claude-code")
        var found: [(URL, Date)] = []
        if let versions = try? fm.contentsOfDirectory(at: bundled, includingPropertiesForKeys: nil) {
            for v in versions {
                for h in (try? fm.contentsOfDirectory(at: v, includingPropertiesForKeys: nil)) ?? [] {
                    let exe = h.appendingPathComponent("claude.app/Contents/MacOS/claude")
                    if fm.isExecutableFile(atPath: exe.path) {
                        found.append((exe, (try? exe.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast))
                    }
                }
            }
        }
        if let newest = found.max(by: { $0.1 < $1.1 }) { return newest.0 }
        for p in [".claude/local/claude", ".local/bin/claude"] where fm.isExecutableFile(atPath: home.appendingPathComponent(p).path) { return home.appendingPathComponent(p) }
        for p in ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"] where fm.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        return nil
    }

    /// Turns one line of `--output-format stream-json` into something readable.
    static func parse(_ line: String) -> [ClaudeLine] {
        guard let d = line.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
        switch o["type"] as? String {
        case "assistant":
            let content = ((o["message"] as? [String: Any])?["content"] as? [[String: Any]]) ?? []
            return content.compactMap { c in
                switch c["type"] as? String {
                case "text":
                    let t = (c["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return t.isEmpty ? nil : ClaudeLine(kind: .claude, text: t)
                case "tool_use":
                    let name = c["name"] as? String ?? "tool"
                    let input = c["input"] as? [String: Any] ?? [:]
                    let target = (input["file_path"] as? String).map { ($0 as NSString).lastPathComponent } ?? (input["pattern"] as? String) ?? ""
                    let verb = ["Edit": "Edited", "MultiEdit": "Edited", "Write": "Wrote", "Read": "Read", "Glob": "Looked for", "Grep": "Searched for"][name] ?? name
                    return ClaudeLine(kind: .tool, text: "\(verb) \(target)")
                default: return nil
                }
            }
        case "result":
            let isError = o["is_error"] as? Bool ?? false
            var t = isError ? "Stopped with an error." : "Done."
            if let secs = o["duration_ms"] as? Double { t += String(format: " (%.0f s)", secs / 1000) }
            return [ClaudeLine(kind: isError ? .error : .result, text: t)]
        default: return []
        }
    }
}

extension ProjectStore {
    func runClaude(_ prompt: String, onFinish: ((Bool) -> Void)? = nil) {
        guard let root else { toast = "Open a novel first."; return }
        guard claudeProcess == nil else { toast = "Claude is still working — wait or press Stop."; return }
        guard let exe = ClaudeCLI.find() else {
            toast = "Claude Code wasn't found. Install the Claude desktop app (Code tab) or set the path in the Claude panel."; return
        }
        // Claude edits the files on disk: save what's open first so nothing is overwritten.
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        for p in Array(drafts.keys) { save(p) }

        let p = Process()
        p.executableURL = exe
        p.currentDirectoryURL = root
        // Lean run: file tools only, no MCP servers, skills or user settings, Margin's short system prompt (see ClaudeWriter).
        p.arguments = ClaudeWriter.arguments(prompt: prompt, variant: claudeVariant)
        let before = Dictionary(chapters.map { ($0.path, sha(diskText($0.path))) }, uniquingKeysWith: { a, _ in a })
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (env["PATH"] ?? "/usr/bin:/bin") + ":/opt/homebrew/bin:/usr/local/bin"
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        let io = StreamBuffer()
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            guard !chunk.isEmpty else { return }
            let lines = io.lines(appending: chunk)
            let parsed = lines.flatMap(ClaudeCLI.parse)
            if !parsed.isEmpty { DispatchQueue.main.async { self?.claudeLog.append(contentsOf: parsed) } }
        }
        err.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            if !chunk.isEmpty { io.appendError(chunk) }
        }
        p.terminationHandler = { [weak self] proc in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                guard let self else { return }
                let ok = proc.terminationStatus == 0
                if proc.terminationStatus != 0 && proc.terminationReason != .uncaughtSignal {
                    let msg = io.errorText.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.claudeLog.append(ClaudeLine(kind: .error, text: msg.isEmpty ? "Claude stopped (code \(proc.terminationStatus)). If it asks you to log in, open the Claude app once." : String(msg.suffix(600))))
                }
                self.claudeProcess = nil
                self.claudeRunning = false
                self.scanFiles()
                self.toast = "Claude finished — changes are in History."
                let changed = self.chapters.map(\.path).filter { before[$0] != sha(self.diskText($0)) }
                self.fixSpellingAfterClaude(changed: changed)
                self.refreshOnActivate()
                self.importRoadmapAdditions()
                self.importClaudeFlags()
                self.canonHitCache = [:]
                onFinish?(ok)
                if self.claudeBatch == nil { self.finishPendingRename() }
            }
        }
        claudeLog.append(ClaudeLine(kind: .you, text: prompt))
        do {
            try p.run()
            claudeProcess = p
            claudeRunning = true
        } catch {
            claudeLog.append(ClaudeLine(kind: .error, text: "Couldn't start Claude: \(error.localizedDescription)"))
        }
    }

    func stopClaude() {
        if claudeBatch != nil { claudeBatch = nil; roadReviewOpen = roadProposalCount > 0 }
        claudeProcess?.terminate()
        claudeLog.append(ClaudeLine(kind: .error, text: "Stopped."))
    }

    /// Writes the next chapter; with `count` > 1, keeps going one chapter at a time (each run gets a fresh packet built
    /// from the chapter just written and the roadmap additions so far) until the batch is done, a run fails, or Stop.
    func writeChapters(count: Int, brief: String, done: Int = 0) {
        let total = max(1, count)
        if done == 0 && total > 1 { claudeBatch = (1, total) }
        let skipped = dropWrittenCards()
        if !skipped.isEmpty { claudeLog.append(ClaudeLine(kind: .tool, text: "Skipped plan cards already written: \(skipped.joined(separator: ", "))")) }
        let card = brief.isEmpty ? planCardsSorted.first : nil
        let path = nextChapterPath(title: card?.title)
        var authorBrief = brief
        if total > 1 && !brief.isEmpty {
            authorBrief += "\n\n(This brief covers a batch of \(total) chapters; this is chapter \(done + 1) of \(total). Pace it so the batch, not this chapter, delivers all of it.)"
        }
        let packet = writingPacket(nextPath: path, card: card, authorBrief: authorBrief, includeProposed: total > 1)
        let before = chapters.count
        runClaude("Write the next chapter from the packet below — it holds everything you need, so don't open other files unless a detail is missing. Then write .margin/roadmap-add.json (the chapter's events, wires, setups, new cast; \"mapped\": [the new path]\(card.map { "; \"cardsDone\": [\"\($0.id)\"]" } ?? "")) and flag anything you invented or weren't sure about in .margin/flags.json.\n\n\(packet)") { [weak self] ok in
            guard let self else { return }
            let next = done + 1
            guard total > 1, self.claudeBatch != nil else { return }
            if !ok || self.chapters.count <= before {
                self.claudeBatch = nil
                self.roadReviewOpen = self.roadProposalCount > 0
                self.toast = "Batch stopped after \(done) of \(total) chapters — \(ok ? "no new chapter file appeared" : "Claude stopped with an error")."
                return
            }
            if next >= total {
                self.claudeBatch = nil
                self.roadReviewOpen = self.roadProposalCount > 0
                self.toast = "Wrote \(total) chapters. Settle the roadmap proposals and read them through."
                return
            }
            self.claudeBatch = (next + 1, total)
            self.writeChapters(count: total, brief: brief, done: next)
        }
    }

    /// For tasks other than writing the next chapter (which gets a full packet): just enough to start.
    var claudeContext: String {
        "Before you change a chapter, read .margin/lessons.md (the author's standing lessons) if it exists; for story facts use .margin/brief.md and .margin/ROADMAP.md, reading only the sections you need (Grep first)."
    }
}

struct ClaudePanel: View {
    @EnvironmentObject var store: ProjectStore
    @State private var prompt = ""
    @State private var brief = ""
    @AppStorage("claudeBatch") private var batch = 1
    @State private var gateOpen = false
    @AppStorage("claudeModel") private var model = "opus"

    var body: some View {
        let exe = ClaudeCLI.find()
        VStack(alignment: .leading, spacing: 8) {
            Text("Claude works in this novel's folder with file tools only — no shell, no web, none of your other plugins — so each run stays small. Margin hands it a compact packet instead of letting it read every file. Every change shows up in History; roadmap additions arrive as proposals for you to settle.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            if exe == nil {
                Text("Claude Code wasn't found. It ships with the Claude desktop app (Code tab).").font(Theme.uiSmall).foregroundStyle(Theme.strike)
                SmallButton(title: "Choose the claude program…", icon: "folder") { choosePath() }
            }
        }.padding(12)

        HStack {
            Text("Model").font(Theme.uiSmall).foregroundStyle(Theme.dim)
            Picker("", selection: $model) {
                Text("Opus — best prose").tag("opus"); Text("Sonnet — cheaper, plainer").tag("sonnet")
            }.labelsHidden().controlSize(.small).frame(maxWidth: 210)
        }.padding(.horizontal, 12)

        SectionHeader(title: "Tasks")
        VStack(alignment: .leading, spacing: 6) {
            SmallButton(title: "Work through my notes (inbox)", icon: "tray.and.arrow.up", prominent: true) {
                store.exportInbox()
                store.runClaude("\(store.claudeContext) Then process .margin/inbox.md exactly as it describes: fix each item in the chapter files and mark it resolved in .margin/annotations.json; if it lists chapters to map, write their events to .margin/roadmap-add.json.")
            }.disabled(store.claudeRunning || exe == nil)
            SmallButton(title: "Map new chapters into the roadmap", icon: "point.3.connected.trianglepath.dotted") {
                let todo = store.unmappedChapters.prefix(5)
                let list = todo.isEmpty ? Array(store.chapterPaths.suffix(3)) : Array(todo)
                store.runClaude("Map these chapters into the story roadmap: \(list.map { "`\($0)`" }.joined(separator: ", ")). Read each chapter once, then write their plot-relevant events, wires, setups and new cast to .margin/roadmap-add.json (list the chapters under \"mapped\").\n\n\(store.roadmapPacket(recent: 6))")
            }.disabled(store.claudeRunning || exe == nil)
            if let p = store.activePath, store.chapters.contains(where: { $0.path == p }) {
                SmallButton(title: "Continuity check: \(store.displayName(p))", icon: "checkmark.shield") {
                    store.runClaude("Check `\(p)` for continuity errors, unexplained terms and dropped setups against the roadmap below, .margin/brief.md and the previous chapter (read only what you need). Don't edit the chapter: put each finding in .margin/flags.json on the exact passage; a suggestion for the roadmap goes in .margin/roadmap-add.json as {\"id\": \"<node id>\", \"comment\": \"…\"} or a new thread node.\n\n\(store.roadmapPacket(recent: 6))")
                }.disabled(store.claudeRunning || exe == nil)
            }
            Text("Write the next chapter").font(Theme.uiSmall).foregroundStyle(Theme.dim).padding(.top, 4)
            TextField("Brief: what should happen (optional)", text: $brief, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...5)
            HStack {
                SmallButton(title: batch == 1 ? "Write next chapter" : "Write next \(batch) chapters", icon: "pencil.line", prominent: batch > 1) {
                    if store.blockingIssues.isEmpty { store.writeChapters(count: batch, brief: brief) } else { gateOpen = true }
                }.disabled(store.claudeRunning || exe == nil)
                .popover(isPresented: $gateOpen, arrowEdge: .trailing) {
                    WriteGateView(chapters: batch, cancel: { gateOpen = false }) {
                        gateOpen = false
                        store.writeChapters(count: batch, brief: brief)
                    }.environmentObject(store)
                }
                Stepper(value: $batch, in: 1...20) { Text("×\(batch)").font(Theme.uiSmall).foregroundStyle(Theme.dim) }
                    .controlSize(.small).fixedSize()
                    .help("How many chapters to write in a row. Each one is a separate run with a fresh packet; Stop ends the batch.")
            }
            if !store.blockingIssues.isEmpty && store.claudeBatch == nil {
                Label("\(store.blockingIssues.count) roadmap problem\(store.blockingIssues.count == 1 ? "" : "s") to fix first", systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.uiSmall).foregroundStyle(Theme.strike)
            }
            if let b = store.claudeBatch {
                HStack(spacing: 6) {
                    ProgressView(value: Double(b.done - 1), total: Double(b.total)).frame(maxWidth: 140)
                    Text("Writing chapter \(b.done) of \(b.total)…").font(Theme.uiSmall).foregroundStyle(Theme.dim)
                }
            } else if batch > 1 {
                Text(store.planCardsSorted.isEmpty || !brief.isEmpty
                     ? "Each chapter is one Claude run. Roadmap proposals wait until the batch is done."
                     : "Follows your next \(min(batch, store.planCardsSorted.count)) plan cards\(store.planCardsSorted.count < batch ? ", then continues the story" : ""). Roadmap proposals wait until the batch is done.")
                    .font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.horizontal, 12)

        SectionHeader(title: "Ask Claude")
        VStack(alignment: .leading, spacing: 6) {
            TextField("Anything about this novel…", text: $prompt, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...6)
            HStack {
                SmallButton(title: "Send", icon: "paperplane", prominent: true) { store.runClaude("\(store.claudeContext) \(prompt)"); prompt = "" }
                    .disabled(prompt.trimmingCharacters(in: .whitespaces).isEmpty || store.claudeRunning || exe == nil)
                if store.claudeRunning { SmallButton(title: "Stop", icon: "stop.fill") { store.stopClaude() } }
            }
        }.padding(.horizontal, 12)

        if !store.claudeLog.isEmpty {
            HStack {
                SectionHeader(title: "Conversation")
                Spacer()
                if store.claudeRunning { ProgressView().controlSize(.small).padding(.trailing, 12) }
                else { Button("Clear") { store.claudeLog = [] }.buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule).padding(.trailing, 12) }
            }
            ForEach(store.claudeLog) { l in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: icon(l.kind)).font(.system(size: 10)).foregroundStyle(color(l.kind)).frame(width: 14)
                    Text(l.text).font(l.kind == .tool ? Theme.uiSmall : Theme.ui).foregroundStyle(l.kind == .tool ? Theme.dim : Theme.text)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .lineLimit(l.kind == .you ? 4 : nil)
                }.padding(.horizontal, 12).padding(.vertical, 2)
            }
        }
        if let exe {
            Text("Using \(exe.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))").font(.system(size: 9)).foregroundStyle(Theme.dim.opacity(0.6))
                .lineLimit(2).padding(12)
        }
        Spacer(minLength: 20)
    }

    func icon(_ k: ClaudeLine.Kind) -> String {
        switch k { case .you: return "person.fill"; case .claude: return "sparkles"; case .tool: return "wrench.and.screwdriver"; case .result: return "checkmark.circle.fill"; case .error: return "exclamationmark.triangle.fill" }
    }
    func color(_ k: ClaudeLine.Kind) -> Color {
        switch k { case .you: return Theme.rule; case .claude: return Theme.note; case .tool: return Theme.dim; case .result: return Theme.good; case .error: return Theme.strike }
    }

    func choosePath() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.message = "Choose the claude program (Claude Code)."
        if panel.runModal() == .OK, let u = panel.url { UserDefaults.standard.set(u.path, forKey: "claudePath"); store.revision += 1 }
    }
}
