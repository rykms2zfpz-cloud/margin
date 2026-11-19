import Foundation

// MARK: - Planning a novel that already exists
//
// When Margin opens a novel it has never planned (chapters or planning documents, but no `.margin/setup.json`), it
// starts the same planning session as for a new novel — only Claude begins by reading what's already there: the
// planning documents in full and the written chapters (their roadmap synopses, or the opening and closing lines of
// each). It fills every field those settle, flags what contradicts or what it had to guess, and then asks the author
// only to confirm or fill the rest, one card at a time. The written chapters are canon.
//
// Two optional extras on the start card:
//  • Bring the folder up to Margin's standard (offline): standard folders, "Chapter 001 - Title.md" names,
//    a "# Title" heading in every chapter, Unix line breaks, lessons.md. Every step is listed and can be unticked;
//    renames carry notes, history and roadmap along, edits land in History.
//  • Claude reads every written chapter (a normal Claude run with file tools) and leaves concrete suggestions on
//    the passages (.margin/flags.json) and maps them into the roadmap as proposals.
//
// The author's own documents are never overwritten while planning: on finishing, the originals move to
// "Reference Material/Before Margin/" and Margin writes the planned Story Bible, Style Guide and Series Plan.

struct AdoptStep: Identifiable, Hashable {
    enum Kind: Hashable { case folder(String), rename(from: String, to: String), heading(String, title: String), lineEndings(String), lessons }
    var kind: Kind
    var label: String
    var id: String { label }
}

enum AdoptNormalizer {
    /// The standard file name for chapter `n` with `title`.
    static func standardName(_ n: Int, title: String, width: Int = 3, suffix: String = "") -> String {
        let num = String(repeating: "0", count: max(0, width - String(n).count)) + String(n) + suffix
        let t = ChapterName.clean(title)
        return "Chapter \(num)" + (t.isEmpty ? "" : " - \(t)") + ".md"
    }

    /// The chapter's title: its "# heading" (without a "Chapter 3:" label), else the part of the file name after the number.
    static func title(fileName: String, text: String) -> String {
        if let h = text.components(separatedBy: "\n").prefix(8).first(where: { $0.hasPrefix("# ") }) {
            var t = String(h.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            if let r = t.range(of: "^(Chapter|Ch\\.?)\\s*\\d+\\s*[:.\\-–—]?\\s*", options: [.regularExpression, .caseInsensitive]) { t = String(t[r.upperBound...]) }
            if !t.isEmpty { return t }
        }
        var stem = fileName
        if stem.lowercased().hasSuffix(".md") { stem = String(stem.dropLast(3)) }
        if let r = stem.range(of: "^(Chapter|Ch\\.?)?\\s*\\d+\\s*[:.\\-–—]?\\s*", options: [.regularExpression, .caseInsensitive]) { stem = String(stem[r.upperBound...]) }
        if let r = stem.range(of: "^(Chapter|Ch\\.?)\\s*\\d+\\s*[:.\\-–—]?\\s*", options: [.regularExpression, .caseInsensitive]) { stem = String(stem[r.upperBound...]) }
        return stem.trimmingCharacters(in: .whitespaces)
    }

    /// What it would take to bring the folder to Margin's standard. `chapters` are paths in reading order.
    static func plan(root: URL, chapters: [String], text: (String) -> String) -> [AdoptStep] {
        let fm = FileManager.default
        var out: [AdoptStep] = []
        for f in ["Reference Material", "Proofreading", "Upload"] where !fm.fileExists(atPath: root.appendingPathComponent(f).path) {
            out.append(AdoptStep(kind: .folder(f), label: "Create the folder “\(f)”"))
        }
        let numbered = chapters.map { ChapterName.number($0) }
        let allNumbered = !numbered.contains(nil)
        let noneNumbered = numbered.allSatisfy { $0 == nil }
        let width = max(3, String((numbered.compactMap { $0 }.max() ?? chapters.count)).count)
        var taken = Set(chapters.map { $0.lowercased() })
        for (i, p) in chapters.enumerated() {
            let file = (p as NSString).lastPathComponent
            let folder = (p as NSString).deletingLastPathComponent
            let t = text(p)
            let title = Self.title(fileName: file, text: t)
            // Number from the file name; only when no file has a number, from the reading order. Names that already
            // follow the standard ("Chapter 012 - Title.md") are left alone.
            let standard = file.range(of: "^Chapter \\d{3,}[a-z]?( - .+)?\\.md$", options: .regularExpression) != nil
            if !standard, let n = allNumbered ? numbered[i] : noneNumbered ? i + 1 : nil {
                // Keep a letter after the number ("10b" side chapters) so the order stays as it was.
                let suffix = file.range(of: "\\d+([a-z])\\b", options: .regularExpression).map { String(file[$0].last!) } ?? ""
                let name = standardName(n, title: title, width: width, suffix: suffix)
                let dest = folder.isEmpty ? name : "\(folder)/\(name)"
                if dest != p, !taken.contains(dest.lowercased()) || dest.lowercased() == p.lowercased() {
                    taken.insert(dest.lowercased())
                    out.append(AdoptStep(kind: .rename(from: p, to: dest), label: "Rename “\(file)” → “\(name)”"))
                }
            }
            if !t.components(separatedBy: "\n").prefix(8).contains(where: { $0.hasPrefix("# ") }), !title.isEmpty {
                out.append(AdoptStep(kind: .heading(p, title: title), label: "Add the heading “# \(title)” to “\(file)”"))
            }
            if t.contains("\r\n") { out.append(AdoptStep(kind: .lineEndings(p), label: "Use Mac line breaks in “\(file)”")) }
        }
        if !fm.fileExists(atPath: root.appendingPathComponent(".margin/lessons.md").path) {
            out.append(AdoptStep(kind: .lessons, label: "Start the editing lessons file (.margin/lessons.md)"))
        }
        return out
    }
}

extension ProjectStore {
    /// A novel Margin has never planned: chapters or planning documents, but no planning session.
    var needsAdoption: Bool {
        guard root != nil, setup == nil else { return false }
        return !chapters.isEmpty || references.contains { SetupDoc.allCases.map(\.file).contains($0.path) }
    }

    /// Called when a novel opens: starts the planning session for a novel that existed before Margin planned it.
    func offerAdoptionIfNeeded() {
        guard needsAdoption else { return }
        var s = NovelSetup(title: bookSettings.title.isEmpty ? projectName : bookSettings.title)
        s.adopted = true
        s.chapterOffset = chapters.count
        setup = s
        store(s, "setup.json")
    }

    func pausePlanning(_ on: Bool) {
        guard var s = setup else { return }
        s.paused = on
        setup = s
        store(s, "setup.json")
        if on { toast = "Planning waits — Explorer › Continue planning picks it up where you left it." }
    }

    var adoptSteps: [AdoptStep] {
        guard let root else { return [] }
        return AdoptNormalizer.plan(root: root, chapters: chapterPaths, text: { self.text($0) })
    }

    /// Applies the chosen standardisation steps. Renames go in one batch so notes, history and roadmap move along.
    func applyAdoptSteps(_ steps: [AdoptStep]) {
        guard let root, let marginDir else { return }
        if claudeProcess != nil { toast = "Claude is working in the novel — wait until it's done."; return }
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        for p in Array(drafts.keys) { save(p) }
        let fm = FileManager.default
        var done = 0
        for s in steps {
            switch s.kind {
            case .folder(let f):
                if (try? fm.createDirectory(at: root.appendingPathComponent(f), withIntermediateDirectories: true)) != nil { done += 1 }
            case .lessons:
                let u = marginDir.appendingPathComponent("lessons.md")
                if !fm.fileExists(atPath: u.path), (try? "# Editing lessons — \(projectName)\n\nStanding rules for every chapter. Add a line whenever you correct the same thing twice.\n\n".write(to: u, atomically: true, encoding: .utf8)) != nil { done += 1 }
            default: break
            }
        }
        // Renames: through temporary names first, so "3 → 4" and "4 → 5" can't collide.
        let renames = steps.compactMap { s -> (String, String)? in if case .rename(let a, let b) = s.kind { return (a, b) }; return nil }
        var map: [String: String] = [:]
        var staged: [(String, String, String)] = []
        for (a, b) in renames {
            guard let ua = url(a) else { continue }
            let dir = (a as NSString).deletingLastPathComponent
            let tmp = (dir.isEmpty ? "" : dir + "/") + ".margin-rename-\(UUID().uuidString.prefix(8)).md"
            guard let ut = url(tmp), (try? fm.moveItem(at: ua, to: ut)) != nil else { continue }
            staged.append((a, tmp, b))
        }
        for (a, tmp, b) in staged {
            guard let ut = url(tmp), let ub = url(b) else { continue }
            if fm.fileExists(atPath: ub.path) || (try? fm.moveItem(at: ut, to: ub)) == nil {
                try? fm.moveItem(at: ut, to: url(a)!)   // put it back rather than lose it
                continue
            }
            map[a] = b; done += 1
        }
        if !map.isEmpty { migratePaths(map) }
        if settings.chapterFolder == nil, let f = chapters.first.map({ ($0.path as NSString).deletingLastPathComponent }), !f.isEmpty {
            settings.chapterFolder = f; store(settings, "settings.json")
        }
        for s in steps {
            switch s.kind {
            case .heading(let p, let title):
                let path = map[p] ?? p
                guard let t = readDisk(path) else { continue }
                commit(path, "# \(title)\n\n" + t.drop { $0 == "\n" }, kind: "edit", summary: "Heading added by Margin's standardisation")
                done += 1
            case .lineEndings(let p):
                let path = map[p] ?? p
                guard let t = readDisk(path) else { continue }
                commit(path, t.replacingOccurrences(of: "\r\n", with: "\n"), kind: "edit", summary: "Mac line breaks")
                done += 1
            default: break
            }
        }
        scanFiles()
        toast = "Applied \(done) of \(steps.count) step\(steps.count == 1 ? "" : "s"). Every changed chapter is in History."
    }

    // MARK: Claude reads the novel

    /// The first planning message for an existing novel: its documents and its chapters, condensed.
    func adoptMessage(note: String) -> String {
        guard let s = setup else { return "" }
        let words = chapters.reduce(0) { $0 + wordCount(text($1.path)) }
        var m = "[ADOPT] This novel already exists: “\(s.title)”, \(chapters.count) chapter\(chapters.count == 1 ? "" : "s") (\(words) words) written so far.\n"
        m += "Planning depth: \(s.deep ? "COMPLETE series plan" : "essentials")\n"
        if !note.isEmpty { m += "The author's note: \(note)\n" }
        // Planning documents in full (capped), the standard ones first.
        let docs = references.map(\.path).filter { !$0.hasPrefix("Reference Material/Before Margin/") && !$0.hasPrefix("Proofreading/") }
            .sorted { a, b in
                let std = SetupDoc.allCases.map(\.file)
                return (std.contains(a) ? 0 : 1, a) < (std.contains(b) ? 0 : 1, b)
            }
        var budget = 140_000
        m += "\n# The novel's documents\n"
        for d in docs where budget > 2_000 {
            let t = text(d).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            let cut = String(t.prefix(min(60_000, budget)))
            budget -= cut.count
            m += "\n## File: \(d)\n\(cut)\(cut.count < t.count ? "\n[… cut — \(t.count - cut.count) more characters]" : "")\n"
        }
        // Chapters: the roadmap synopsis when there is one, else how each one opens and ends.
        m += "\n# The written chapters (canon)\n"
        var chBudget = 60_000
        let per = max(500, min(2_200, chBudget / max(1, chapters.count)))
        for (i, c) in chapters.enumerated() {
            let t = text(c.path)
            var part = "\n## \(i + 1). \(c.name) — \(wordCount(t)) words\n"
            if let syn = roadmap.chapters[c.path]?.synopsis, !syn.isEmpty {
                part += "Synopsis: \(syn)\n"
            } else {
                let body = t.trimmingCharacters(in: .whitespacesAndNewlines)
                let head = String(body.prefix(per * 2 / 3)), tail = body.count > per ? String(body.suffix(per / 3)) : ""
                part += head + (tail.isEmpty ? "" : "\n[…]\n" + tail) + "\n"
            }
            if chBudget - part.count < 0 { m += "\n[… \(chapters.count - i) more chapters not shown]\n"; break }
            chBudget -= part.count
            m += part
        }
        m += """

        Do this now:
        1. Fill every field and list entry the documents and chapters already settle — faithful to the text, canon names exactly as written. Character status (alive, dead, missing…) as of the last chapter. Don't invent: leave a field open when nothing settles it.
        2. Flag every contradiction (between documents, between a document and the chapters, between chapters) and everything you had to guess or aren't sure the author means.
        3. The "chapters" list is the NEXT chapters to write after chapter \(chapters.count) — never the written ones.
        4. In react: what you found in a few words, and the 1–3 suggestions that would most improve the written chapters.
        5. next: the first thing to confirm (the most important flag or guess), otherwise the first open item.
        """
        return m
    }

    func startAdoption(note: String, analyseChapters: Bool) {
        guard var s = setup else { return }
        s.spark = note.isEmpty ? "Existing novel — \(chapters.count) chapters written." : note
        s.chapterOffset = chapters.count
        s.paused = false
        setup = s
        setupSend("", raw: adoptMessage(note: note))
        if analyseChapters { analyseWrittenChapters() }
    }

    /// Claude reads every written chapter and leaves suggestions on the passages, and maps them into the roadmap.
    func analyseWrittenChapters() {
        let list = chapterPaths
        guard !list.isEmpty else { return }
        let unmapped = Set(unmappedChapters)
        runClaude("""
        \(claudeContext)
        Read the written chapters of this novel in order, one at a time: \(list.map { "`\($0)`" }.joined(separator: ", ")).
        Don't edit any chapter. For each chapter, leave up to 5 concrete suggestions where they matter most — continuity slips, unclear or confusing passages, pacing that drags, setups that are dropped, voice drift, names spelled two ways — in .margin/flags.json as [{"path": "<chapter path>", "quote": "<exact words from the chapter, at most 12>", "note": "<the problem and a suggested fix, one or two sentences>"}]. Keep what's already in flags.json.
        \(unmapped.isEmpty ? "" : "Also map the chapters not on the roadmap yet (\(unmapped.count)) into .margin/roadmap-add.json — plot-relevant events (3–8 per chapter), wires, setups, new cast — and list them under \"mapped\".")
        Finish with a short overall verdict: the three things that would most improve the novel so far.
        """)
    }

    /// On finishing an adopted novel's plan: the author's original documents move aside before Margin writes its own.
    func archiveOriginalDocs() {
        guard let root else { return }
        let fm = FileManager.default
        let dir = root.appendingPathComponent("Reference Material/Before Margin")
        for d in SetupDoc.allCases {
            let u = root.appendingPathComponent(d.file)
            guard let t = try? String(contentsOf: u, encoding: .utf8), t != setupDocText(d) else { continue }
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var dest = dir.appendingPathComponent(d.file)
            var k = 2
            while fm.fileExists(atPath: dest.path) { dest = dir.appendingPathComponent("\(d.rawValue) \(k).md"); k += 1 }
            try? fm.moveItem(at: u, to: dest)
        }
    }
}

import SwiftUI

/// The planning session's first screen for a novel that already exists.
struct AdoptStartCard: View {
    @EnvironmentObject var store: ProjectStore
    @State private var note = ""
    @State private var analyse = true
    @State private var steps: [AdoptStep] = []
    @State private var off: Set<String> = []
    @State private var applied = false

    var body: some View {
        let s = store.setup
        VStack(alignment: .leading, spacing: 16) {
            Text("Let's plan “\(s?.title ?? store.projectName)”").font(.system(size: 28, weight: .semibold)).foregroundStyle(.white)
            Text("Margin hasn't planned this novel yet. Claude reads what's already here — \(store.chapters.count) chapter\(store.chapters.count == 1 ? "" : "s") and \(docCount) planning document\(docCount == 1 ? "" : "s") — fills the plan from it, flags contradictions and guesses, and then asks you only to confirm or fill what's missing, one card at a time. The written chapters count as canon. Your own documents stay untouched until you finish.")
                .font(.system(size: 13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)

            label("HOW MUCH SHOULD WE PLAN?")
            Picker("", selection: Binding(get: { store.setup?.deep ?? false }, set: { store.setup?.deep = $0 })) {
                Text("Essentials — bible, style, spine, current arc, next chapters").tag(false)
                Text("Complete series plan").tag(true)
            }.pickerStyle(.radioGroup).labelsHidden().font(.system(size: 12))

            if !steps.isEmpty && !applied {
                label("BRING THE FOLDER TO MARGIN'S STANDARD")
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(steps.prefix(60)) { st in
                        Toggle(st.label, isOn: Binding(get: { !off.contains(st.id) }, set: { if $0 { off.remove(st.id) } else { off.insert(st.id) } }))
                            .font(.system(size: 12)).toggleStyle(.checkbox)
                    }
                    if steps.count > 60 { Text("…and \(steps.count - 60) more").font(.system(size: 11)).foregroundStyle(Theme.dim) }
                    HStack {
                        Text("Renames carry notes, history and the roadmap along; edits land in History.").font(.system(size: 11)).foregroundStyle(Theme.dim)
                        Spacer()
                        Button("Apply \(steps.count - off.count)") {
                            store.applyAdoptSteps(steps.filter { !off.contains($0.id) }); applied = true; steps = store.adoptSteps
                        }.disabled(steps.count == off.count || store.claudeRunning)
                    }.padding(.top, 4)
                }
                .padding(12).background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0x262626)))
            } else if applied {
                Label("The folder follows Margin's standard.", systemImage: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.good)
            }

            label("ANYTHING CLAUDE SHOULD KNOW?")
            ZStack(alignment: .topLeading) {
                if note.isEmpty {
                    Text("Optional: where the story is heading, what you're unhappy with, what must not change…").font(.system(size: 13))
                        .foregroundStyle(Theme.dim.opacity(0.7)).padding(.horizontal, 12).padding(.vertical, 10).allowsHitTesting(false)
                }
                TextEditor(text: $note).font(.system(size: 13)).scrollContentBackground(.hidden).padding(.horizontal, 7).padding(.vertical, 6)
            }
            .frame(height: 110)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.25)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 1))

            if !store.chapters.isEmpty {
                Toggle("Also let Claude read every chapter and leave suggestions on the passages (and map them into the roadmap) — runs in the background, costs more tokens",
                       isOn: $analyse).font(.system(size: 12)).toggleStyle(.checkbox)
            }
            HStack {
                Button("Not now — open the chapters") { store.pausePlanning(true) }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.rule)
                Spacer()
                Button {
                    store.startAdoption(note: note.trimmingCharacters(in: .whitespacesAndNewlines), analyseChapters: analyse && !store.chapters.isEmpty)
                } label: {
                    Label("Read the novel and start planning", systemImage: "sparkles").font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(ClaudeCLI.find() != nil ? Theme.accent : Color(hex: 0x3A3A3A)))
                        .foregroundStyle(.white)
                }.buttonStyle(.plain).disabled(ClaudeCLI.find() == nil || store.setupBusy)
            }
            if ClaudeCLI.find() == nil {
                Text("Claude Code wasn't found. It comes with the Claude desktop app (Code tab). Install it, open it once to sign in, then come back.")
                    .font(.system(size: 12)).foregroundStyle(Theme.strike)
            }
            if store.setupBusy {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Reading the novel…").font(.system(size: 13)).foregroundStyle(Theme.dim) }
            }
            if let e = store.setupError { Text(e).font(.system(size: 12)).foregroundStyle(Theme.strike).textSelection(.enabled) }
        }
        .onAppear { steps = store.adoptSteps }
    }

    var docCount: Int { store.references.filter { !$0.path.hasPrefix("Reference Material/Before Margin/") }.count }

    func label(_ t: String) -> some View {
        Text(t).font(.system(size: 10, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.dim).padding(.top, 6)
    }
}
