import Foundation

// MARK: - Claude as the writer, on a token budget
//
// Each run of the Claude panel is one `claude -p` process. What makes that expensive is not the chapter but
// everything around it: Claude Code's own long system prompt, the tool definitions of every MCP server and skill
// installed on the Mac, and a tool round-trip (which re-sends the whole conversation) for every file Claude opens.
// So Margin starts Claude lean (five file tools, no MCP servers, no skills, no user settings, a short system prompt),
// hands it a *writing packet* with exactly what the next chapter needs instead of letting it read the 65 KB brief,
// the digest and the 65 KB roadmap.json, and takes roadmap additions as a small `roadmap-add.json` it merges itself.

enum ClaudeWriter {
    /// "opus" (best prose) or "sonnet" (about a fifth of the cost). Settings › Claude, or the Claude panel.
    static var model: String { UserDefaults.standard.string(forKey: "claudeModel") ?? "opus" }

    static let addFile = "roadmap-add.json"

    /// Short and stable, so it is cached between runs.
    static func system(variant: SpellingVariant?) -> String {
        """
        You are the co-writer inside Margin, a novel-writing app, working in one novel's folder with file tools only.
        The author edits everything you write; you mostly write and revise chapters.

        Rules:
        - Work only from what the prompt gives you. Open other files only for a detail that is missing, and then read the smallest part (Grep first).
        - Never read or edit .margin/roadmap.json, .margin/setup.json, .margin/history/ or the Story Bible/Series Planning files unless the task says so.
        - Use only names that exist in the material given. A new name, place, creature, rank, level, date or rule is allowed but must be flagged.
        - Never guess silently: for anything you are not sure about, write the most plausible version and add {"path", "quote", "note"} to .margin/flags.json (a JSON array; "quote" = exact text from the chapter, "note" = your question).
        \(variant.map { "- Spelling: \($0.label) English throughout (\($0.examples)). Canon names keep their own spelling." } ?? "- Keep the spelling variant (US or British) of the existing chapters.")
        - Chapters are Markdown: "# Title" first line, *italic*, **bold**, "* * *" for scene breaks, "> " lines for system windows. Short paragraphs that read well on a phone.
        - Roadmap: write what changed to .margin/\(addFile) as {"nodes": [...], "links": [...], "mapped": ["<chapter path>"], "cardsDone": ["<card id>"]}. Only plot-relevant events (3–8 per chapter), every new setup/mystery as a "thread", new characters/places/items/lore as nodes. Node: {"id","kind":"event|thread|character|place|item|lore","title","summary","chapter","anchor":{"quote"},"states":[{"entity","key","value"}],"comment"}. Link: {"id","from","to","kind":"causes|enables|prevents|plants|paysOff|involves|at|uses"}. Wire to existing nodes by the ids in the prompt. Put your reasoning or a question for the author in "comment". Margin merges it as proposals.
        - When you finish, reply in at most three short lines. Never repeat the chapter or the files in the reply.
        """
    }

    /// The CLI arguments for a lean run.
    static func arguments(prompt: String, variant: SpellingVariant?) -> [String] {
        ["-p", prompt, "--output-format", "stream-json", "--verbose",
         "--model", model,
         "--tools", "Read,Edit,MultiEdit,Write,Glob,Grep",
         "--allowedTools", "Read,Edit,MultiEdit,Write,Glob,Grep",
         "--permission-mode", "acceptEdits",
         "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands",
         "--system-prompt", system(variant: variant)]
    }

    /// The brief, cut to what writing chapter `chapterNumber` needs: every section, but in the plan only the current and
    /// next arc in full (other arcs by name), and in the series blueprint full lines only for what concerns those arcs.
    static func trimBrief(_ brief: String, arc: Int) -> String {
        var out: [String] = []
        var section = ""
        let near = Set([arc, arc + 1])
        func arcsIn(_ line: String) -> [Int] {
            guard let re = try? NSRegularExpression(pattern: "Arcs? (\\d+)(?:\\s*[–-]\\s*(\\d+))?") else { return [] }
            let ns = line as NSString
            return re.matches(in: line, range: NSRange(location: 0, length: ns.length)).flatMap { m -> [Int] in
                let a = Int(ns.substring(with: m.range(at: 1))) ?? 0
                let b = m.range(at: 2).location != NSNotFound ? Int(ns.substring(with: m.range(at: 2))) ?? a : a
                return a <= b && b - a < 40 ? Array(a...b) : [a]
            }
        }
        func short(_ line: String, _ n: Int) -> String { line.count > n ? String(line.prefix(n)) + "…" : line }
        for line in brief.components(separatedBy: "\n") {
            if line.hasPrefix("## ") { section = line; out.append(line); continue }
            if section.hasPrefix("## Plan") {
                if line.hasPrefix("- Arc ") {
                    let n = Int(line.dropFirst(6).prefix { $0.isNumber }) ?? 0
                    if near.contains(n) { out.append(line) }
                    else if n == arc - 1 || n == arc + 2 { out.append(short(line, 220)) }
                    else { out.append(line.components(separatedBy: ": ").prefix(2).joined(separator: ": ").prefix(90) + "") }
                    continue
                }
                if line.hasPrefix("- ") { out.append(short(line, 700)); continue }
            }
            if section.hasPrefix("## Series blueprint") && line.hasPrefix("- ") {
                let arcs = arcsIn(line)
                out.append(arcs.isEmpty || !near.isDisjoint(with: arcs) ? short(line, 480) : short(line, 140))
                continue
            }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }

    /// The arc a chapter belongs to, from the arcs' "Chapters a–b" spans; beyond the last known span, arcs are assumed
    /// to be as long as the first one.
    static func arc(forChapter n: Int, spans: [String]) -> Int {
        guard let re = try? NSRegularExpression(pattern: "(?:Chapters?|Ch\\.?)\\s*(\\d+)\\s*[–-]\\s*~?(\\d+)") else { return 1 }
        var known: [(Int, Int, Int)] = []
        for (i, s) in spans.enumerated() {
            let ns = s as NSString
            if let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
               let a = Int(ns.substring(with: m.range(at: 1))), let b = Int(ns.substring(with: m.range(at: 2))), b >= a {
                known.append((i + 1, a, b))
            }
        }
        if let k = known.first(where: { n >= $0.1 && n <= $0.2 }) { return k.0 }
        guard let last = known.last else { return 1 }
        let len = max(1, last.2 - last.1 + 1)
        return min(max(1, spans.count), last.0 + max(0, (n - last.2 - 1) / len + 1))
    }
}

extension ProjectStore {
    var claudeVariant: SpellingVariant? { spellingVariant }

    /// The file name for the next chapter, following the existing pattern ("Chapter 002 - Title.md").
    func nextChapterPath(title: String?) -> String {
        let folder = chapters.last.map { ($0.path as NSString).deletingLastPathComponent } ?? (settings.chapterFolder ?? "Chapters")
        let last = chapters.last.map { ($0.path as NSString).lastPathComponent } ?? "Chapter 000 - .md"
        let digits = last.drop { !$0.isNumber }.prefix { $0.isNumber }
        let width = max(3, digits.count)
        let n = (Int(digits) ?? chapters.count) + 1
        let prefix = String(last.prefix { !$0.isNumber })
        let num = String(repeating: "0", count: max(0, width - String(n).count)) + String(n)
        let clean = (title ?? "").replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        return "\(folder)/\(prefix.isEmpty ? "Chapter " : prefix)\(num) - \(clean.isEmpty ? "TITLE" : clean).md"
    }

    /// Compact roadmap state for the packet: who and what exists (with ids for wiring, current status), open setups,
    /// and the events of the last few chapters. Older events are in .margin/ROADMAP.md if ever needed.
    func roadmapPacket(recent: Int = 4, includeProposed: Bool = false) -> String {
        let map = roadmap
        let idx = Dictionary(uniqueKeysWithValues: chapterPaths.enumerated().map { ($1, $0) })
        var current: [String: String] = [:]
        let usable: (RoadNode) -> Bool = { includeProposed || !$0.isProposed }
        let evs = map.nodes.filter { $0.kind == .event && usable($0) }.sorted { (RoadmapChecker.time($0, idx) ?? 0) < (RoadmapChecker.time($1, idx) ?? 0) }
        for e in evs { for s in e.states ?? [] where s.key == "status" { current[s.entity] = s.value } }
        var md = "## Roadmap (ids for wiring)\n"
        for k in RoadNodeKind.allCases where k.isEntity {
            let ns = map.nodes.filter { $0.kind == k && usable($0) }.sorted { $0.title < $1.title }
            guard !ns.isEmpty else { continue }
            md += "\(k.label): " + ns.map { n in
                let st = current[n.id] ?? n.status
                return "\(n.title) `\(n.id)`" + (st.map { $0.isEmpty ? "" : " [\($0)]" } ?? "")
            }.joined(separator: "; ") + "\n"
        }
        let open = map.nodes.filter { $0.kind == .thread && usable($0) && ($0.status ?? "open") == "open" }
        if !open.isEmpty { md += "Open setups: " + open.map { "\($0.title) `\($0.id)`" }.joined(separator: "; ") + "\n" }
        let recentChapters = Set(chapterPaths.suffix(recent))
        let recentEvents = evs.filter { $0.chapter.map(recentChapters.contains) ?? false }
        if !recentEvents.isEmpty {
            // Built in steps: Swift 6 gives up type-checking this as one expression.
            let lines: [String] = recentEvents.map { e in
                let short: String = e.summary.count > 200 ? String(e.summary.prefix(200)) + "…" : e.summary
                let summary: String = e.summary.isEmpty ? "" : " — " + short
                let states: String = (e.states ?? []).map { " ⇒ \($0.entity).\($0.key)=\($0.value)" }.joined()
                return "- `\(e.id)` \(e.title)" + summary + states
            }
            md += "Recent events:\n" + lines.joined(separator: "\n") + "\n"
        }
        let warn = roadIssues.filter { $0.severity >= .warning }.prefix(8)
        if !warn.isEmpty { md += "Continuity warnings: " + warn.map(\.text).joined(separator: " | ") + "\n" }
        return md
    }

    /// Everything Claude needs to write the next chapter, in one message.
    func writingPacket(nextPath: String, card: PlanCard?, authorBrief: String, includeProposed: Bool = false) -> String {
        let n = chapters.count + 1
        let spans = setup?.entries("arcs").map { $0.fields["span"] ?? "" } ?? []
        let arc = ClaudeWriter.arc(forChapter: n, spans: spans)
        var md = "# Writing packet — chapter \(n)\n\n"
        md += "Write the new file `\(nextPath)`\(nextPath.contains("TITLE") ? " (replace TITLE with the chapter's title)" : "").\n\n"
        if let card {
            md += "## This chapter (card `\(card.id)`)\n\(card.title) — \(card.synopsis)\n"
            if let plan = setup?.entries("chapters").first(where: { $0.name.lowercased() == card.title.lowercased() }) {
                for (k, v) in plan.fields.sorted(by: { $0.key < $1.key }) where !v.isEmpty { md += "- \(k): \(v)\n" }
            }
            let later = planCardsSorted.dropFirst().prefix(2)
            if !later.isEmpty { md += "Coming next (don't write these, set them up): " + later.map { "\($0.title) — \($0.synopsis.prefix(160))" }.joined(separator: " | ") + "\n" }
            md += "\n"
        }
        if !authorBrief.isEmpty { md += "## The author's brief for this chapter\n\(authorBrief)\n\n" }
        let s = settings
        md += "## Targets\n\(s.chapterMin)–\(s.chapterMax) words; average sentence \(Int(s.sentenceMin))–\(Int(s.sentenceMax)) words; \(Int(s.oneLinerMin))–\(Int(s.oneLinerMax)) % one-line paragraphs.\n\n"
        if let lessons = marginDir.flatMap({ try? String(contentsOf: $0.appendingPathComponent("lessons.md"), encoding: .utf8) }),
           lessons.trimmingCharacters(in: .whitespacesAndNewlines).count > 40 {
            md += "## The author's standing lessons\n\(lessons.trimmingCharacters(in: .whitespacesAndNewlines))\n\n"
        }
        if let brief = marginDir.flatMap({ try? String(contentsOf: $0.appendingPathComponent("brief.md"), encoding: .utf8) }) {
            md += ClaudeWriter.trimBrief(brief, arc: arc).replacingOccurrences(of: "\n\n\n", with: "\n\n") + "\n\n"
        } else {
            md += "(No writing brief — read the Style Guide and Story Bible sections you need.)\n\n"
        }
        md += roadmapPacket(includeProposed: includeProposed) + "\n"
        if let prev = chapters.last {
            let words = text(prev.path).split(separator: " ", omittingEmptySubsequences: false)
            let tail = words.suffix(900).joined(separator: " ")
            md += "## End of the previous chapter (`\(prev.path)`)\n\(words.count > 900 ? "…" : "")\(tail)\n"
        }
        return md
    }

    /// Merges `.margin/roadmap-add.json` into the roadmap as proposals, records mapped hashes, removes done cards.
    func importRoadmapAdditions() {
        guard let u = marginDir?.appendingPathComponent(ClaudeWriter.addFile), let d = try? Data(contentsOf: u),
              d.count > 2, roadLoadError == nil else { return }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        guard let raw = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
            toast = "Claude's roadmap additions (.margin/\(ClaudeWriter.addFile)) aren't valid JSON — left in place for you to check."
            return
        }
        importIssueVerdicts(raw)
        // Each entry is read on its own: one malformed node doesn't lose the rest.
        func decode<T: Decodable>(_ o: Any) -> T? { (try? JSONSerialization.data(withJSONObject: o)).flatMap { try? dec.decode(T.self, from: $0) } }
        struct Comment: Decodable { var id: String; var comment: String? }
        let rawNodes = raw["nodes"] as? [[String: Any]] ?? []
        let rawLinks = (raw["links"] as? [[String: Any]] ?? []).map { l -> [String: Any] in
            var l = l; if l["id"] == nil { l["id"] = "l-\(UUID().uuidString.prefix(8).lowercased())" }; return l
        }
        let nodes: [RoadNode] = rawNodes.compactMap { decode($0) }
        let commentOnly: [Comment] = rawNodes.filter { $0["kind"] == nil }.compactMap { decode($0) }
        let links: [RoadLink] = rawLinks.compactMap { decode($0) }
        let mapped = raw["mapped"] as? [String] ?? []
        let cardsDone = raw["cardsDone"] as? [String] ?? []
        let metas: [String: ChapterMeta] = raw["chapters"].flatMap { decode($0) } ?? [:]
        var newNodes = 0, newLinks = 0, comments = 0
        let existing = Set(roadmap.nodes.map(\.id))
        for n in nodes {
            if existing.contains(n.id) {
                if let c = n.comment, !c.isEmpty, let i = roadmap.nodes.firstIndex(where: { $0.id == n.id }) {
                    roadmap.nodes[i].comment = [roadmap.nodes[i].comment, "Claude: \(c)"].compactMap { $0 }.joined(separator: "\n"); comments += 1
                }
                continue
            }
            var m = n
            m.proposed = true; m.origin = "claude"; m.x = nil; m.y = nil; m.created = m.created ?? Date()
            if let a = m.anchor, let c = m.chapter, a.prefix.isEmpty, let r = ((text(c) as NSString).range(of: a.quote).nilIfNotFound
                ?? spellingVariant.flatMap { (text(c) as NSString).range(of: Spelling.fix(a.quote, variant: $0, keep: spellingKeep).0).nilIfNotFound }) {
                m.anchor = Anchor.make(range: r, in: text(c) as NSString)
            }
            roadmap.nodes.append(m); newNodes += 1
        }
        for c in commentOnly where existing.contains(c.id) {
            if let t = c.comment, !t.isEmpty, let i = roadmap.nodes.firstIndex(where: { $0.id == c.id }) {
                roadmap.nodes[i].comment = [roadmap.nodes[i].comment, "Claude: \(t)"].compactMap { $0 }.joined(separator: "\n"); comments += 1
            }
        }
        let ids = Set(roadmap.nodes.map(\.id))
        for var l in links where ids.contains(l.from) && ids.contains(l.to) {
            if roadmap.links.contains(where: { $0.from == l.from && $0.to == l.to && $0.kind == l.kind }) { continue }
            if roadmap.links.contains(where: { $0.id == l.id }) { l.id = "l-\(UUID().uuidString.prefix(8).lowercased())" }
            l.proposed = true; l.origin = "claude"
            roadmap.links.append(l); newLinks += 1
        }
        for p in mapped where chapters.contains(where: { $0.path == p }) { roadmap.mapped[p] = sha(diskText(p)) }
        if !cardsDone.isEmpty { roadmap.cards.removeAll { cardsDone.contains($0.id) } }
        for (p, meta) in metas where roadmap.chapters[p] == nil { roadmap.chapters[p] = meta }
        RoadLayout.autoPlace(&roadmap, chapters: chapterPaths)
        saveRoadmap()
        try? "{}".write(to: u, atomically: true, encoding: .utf8)
        if newNodes + newLinks > 0 && claudeBatch == nil { roadReviewOpen = true }   // settle them right away, like the planning cards
        if newNodes + newLinks + comments == 0, let v = raw["issues"] as? [Any], !v.isEmpty {
            toast = "Claude judged \(v.count) continuity issue\(v.count == 1 ? "" : "s") — its verdicts are under each issue in Story Roadmap."
        }
        if newNodes + newLinks + comments > 0 {
            toast = "Claude proposed \(newNodes) node\(newNodes == 1 ? "" : "s") and \(newLinks) wire\(newLinks == 1 ? "" : "s")\(comments > 0 ? " and commented on \(comments)" : "") — settle them in Story Roadmap › Review."
        }
    }
}

extension NSRange {
    var nilIfNotFound: NSRange? { location == NSNotFound ? nil : self }
}
