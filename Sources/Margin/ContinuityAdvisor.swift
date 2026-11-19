import Foundation

// MARK: - A recommended fix for every continuity issue
//
// Before Claude writes, every blocking issue gets a fix Margin already picked, so the author only steps in where a
// recommendation feels wrong. Offline rules come first (flashback cues in the text, a character who isn't named in
// the passage, a setup that's still in the plan, a passage that only moved); whatever they can't settle goes to
// Claude in one short, tool-less call with just the nodes and a few sentences around them. Claude's answers are
// cached in .margin/issue-recs.json, keyed by the issue's text, so the same issue is never paid for twice.

struct RecOp: Codable, Hashable {
    var kind: String            // order | reverse | unwire | status | ignore | snooze
    var node: String?
    var link: String?
    var value: String?
    var before: String?
    var after: String?
}

struct IssueRec: Codable, Hashable {
    var fix: String             // a fix id from reviewFixes(for:), or "custom" (then `op`)
    var title: String?          // label for a custom fix
    var why: String
    var unsure: Bool
    var source: String          // "margin" or "claude"
    var key: String             // hash of the issue text: a changed issue is judged again
    var op: RecOp?
}

struct PendingWrite: Equatable {
    var count: Int
    var brief: String
}

extension Notification.Name {
    static let marginOpenReview = Notification.Name("marginOpenReview")
}

enum AdvisorAI {
    static let file = "issue-recs.json"

    static let schema = #"""
    {"type":"object","properties":{"recs":{"type":"array","items":{"type":"object","properties":{
      "issue":{"type":"string"},"fix":{"type":"string"},"title":{"type":"string"},"why":{"type":"string"},"unsure":{"type":"boolean"},
      "op":{"type":"object","properties":{
        "kind":{"type":"string","enum":["order","reverse","unwire","status","ignore","snooze"]},
        "node":{"type":"string"},"link":{"type":"string"},"value":{"type":"string"},"before":{"type":"string"},"after":{"type":"string"}},
        "required":["kind"]}},
      "required":["issue","fix","why","unsure"]}}},
     "required":["recs"]}
    """#

    static let system = """
    You are the continuity editor inside Margin, a novel-writing app. The author's story roadmap (events, characters, setups and the wires between them) has continuity issues. For each issue, pick the fix the author most likely wants, judging only from the facts and chapter excerpts given.
    - "fix": one of the issue's option ids. Use "custom" with "op" only when no option fits (op kinds: order = give "node" a story order just before "before" or just after "after" (node ids); reverse/unwire = the wire "link"; status = set "node"'s status to "value"; snooze = still planned, ask again later; ignore = it's fine).
    - "title": the action in under 8 words. "why": one short sentence that points at the text (quote a few words). "unsure": true when the excerpts don't settle it.
    - If the author added a note, follow it.
    - Never invent story facts. Answer every issue once.
    """
}

extension ProjectStore {
    // MARK: Fixes offered in the review

    /// The fixes the review offers: the one-click fixes, plus snoozing a setup or a character that's still planned and
    /// re-pinning a node to the passage it moved to. (Sending to the inbox is replaced by asking Claude in the review.)
    func reviewFixes(for issue: RoadIssue) -> [RoadFix] {
        var out = fixes(for: issue).filter { $0.id != "claude" && $0.id != "claudeNow" }
        let snoozeUntil = chapters.count + 10
        if issue.id.hasPrefix("thread-") || issue.id.hasPrefix("absent-") {
            let what = issue.id.hasPrefix("thread-") ? "The setup is still planned" : "They come back later"
            out.insert(RoadFix(id: "snooze", title: what, detail: "Keep it as it is; ask again after 10 more chapters.", icon: "clock") { [weak self] in
                self?.ignoreIssue("\(issue.id)@\(snoozeUntil)")
            }, at: 0)
        }
        if issue.id.hasPrefix("anchor-"), let id = issue.nodes.first, let (quote, at) = reanchorTarget(id) {
            out.insert(RoadFix(id: "reanchor", title: "Still true — pin it to the new passage",
                detail: "“\(quote.count > 90 ? String(quote.prefix(90)) + "…" : quote)”", icon: "pin") { [weak self] in
                self?.reanchor(id, quote: quote, at: at)
            }, at: 0)
        }
        if let rec = issueRecs[issue.id], rec.fix == "custom", let op = rec.op {
            out.insert(RoadFix(id: "custom", title: rec.title ?? "Claude's fix", detail: describe(op), icon: "sparkles") { [weak self] in
                self?.apply(op, issue: issue)
            }, at: 0)
        }
        return out
    }

    private func describe(_ op: RecOp) -> String {
        let n = op.node.flatMap { roadmap.node($0)?.title }.map { "“\($0)”" } ?? "the node"
        switch op.kind {
        case "order": return "Give \(n) a story order \(op.before != nil ? "just before" : "just after") “\(roadmap.node(op.before ?? op.after ?? "")?.title ?? "the other event")”."
        case "reverse": return "Turn the wire around."
        case "unwire": return "Remove the wire."
        case "status": return "Set \(n)'s status to “\(op.value ?? "")”."
        case "snooze": return "Keep it; ask again after 10 more chapters."
        default: return "Hide this warning for good."
        }
    }

    private func apply(_ op: RecOp, issue: RoadIssue) {
        let idx = Dictionary(uniqueKeysWithValues: chapterPaths.enumerated().map { ($1, $0) })
        switch op.kind {
        case "order":
            guard let id = op.node, let other = roadmap.node(op.before ?? op.after ?? ""), let t = RoadmapChecker.time(other, idx) else { return }
            setStoryOrder(id, op.before != nil ? t - 0.001 : t + 0.001)
        case "reverse": if let l = op.link ?? issue.link { reverseLink(l) }
        case "unwire": if let l = op.link ?? issue.link { deleteLink(l) }
        case "status":
            guard let id = op.node, let i = roadmap.nodes.firstIndex(where: { $0.id == id }) else { return }
            roadmap.nodes[i].status = op.value
            saveRoadmap()
        case "snooze": ignoreIssue("\(issue.id)@\(chapters.count + 10)")
        default: ignoreIssue(issue.id)
        }
    }

    // MARK: Applying the review

    /// Applies the chosen fix of each issue, in order. Fixes are looked up again before each one, since an earlier fix
    /// may already have settled (or changed) a later issue. Returns how many were applied.
    @discardableResult
    func applyReview(_ choices: [(issue: String, fix: String)]) -> Int {
        var n = 0
        for c in choices {
            guard let issue = roadIssues.first(where: { $0.id == c.issue }),
                  let fix = reviewFixes(for: issue).first(where: { $0.id == c.fix }) else { continue }
            fix.apply()
            n += 1
        }
        toast = n == 0 ? nil : "Applied \(n) fix\(n == 1 ? "" : "es") to the roadmap. Each is in History."
        return n
    }

    func openReview(write: PendingWrite? = nil, focus: String? = nil) {
        pendingWrite = write
        reviewFocus = focus
        refreshRecs()
        NotificationCenter.default.post(name: .marginOpenReview, object: nil)
    }

    // MARK: Recommendations

    /// Fills `issueRecs` for every blocking issue: offline rules, then cached Claude answers, then one Claude call for
    /// the rest.
    func refreshRecs(askClaude: Bool = true) {
        let open = blockingIssues
        let cached = load([String: IssueRec].self, "\(AdvisorAI.file)") ?? [:]
        var recs: [String: IssueRec] = [:]
        var ask: [RoadIssue] = []
        for i in open {
            let key = sha(i.text)
            let options = Set(reviewFixes(for: i).map(\.id))
            if let mine = issueRecs[i.id], mine.key == key, mine.source == "claude", options.contains(mine.fix) || mine.fix == "custom" {
                recs[i.id] = mine
            } else if let c = cached[i.id], c.key == key, options.contains(c.fix) || c.fix == "custom" {
                recs[i.id] = c
            } else if let r = offlineRec(i) {
                recs[i.id] = r
            } else {
                ask.append(i)
            }
        }
        issueRecs = recs
        if askClaude && !ask.isEmpty { requestClaudeRecs(ask) }
    }

    func offlineRec(_ i: RoadIssue) -> IssueRec? {
        let key = sha(i.text)
        func rec(_ fix: String, _ why: String, unsure: Bool = false) -> IssueRec { IssueRec(fix: fix, why: why, unsure: unsure, source: "margin", key: key) }
        let link = i.link.flatMap { id in roadmap.links.first { $0.id == id } }

        if i.id.hasPrefix("order-"), let l = link, let a = roadmap.node(l.from), let b = roadmap.node(l.to) {
            // The cause sits in a later chapter. A flashback cue around it (or at its chapter's start) says it's told late.
            if let cue = Self.flashbackCue(in: passage(a) + "\n" + chapterHead(a)) ?? Self.titleCue(display(a.chapter)).map({ ($0, false) }) {
                return rec("flashback", "“\(a.title)” is told in a flashback: \(display(a.chapter)) has “\(cue.text)”.", unsure: !cue.strong)
            }
            if let cue = Self.forwardCue(in: chapterHead(b) + "\n" + (b.chapter.map(display) ?? "")) {
                return rec("later", "“\(b.title)” is told ahead of time: \(display(b.chapter)) has “\(cue)”.", unsure: true)
            }
            return nil
        }
        if i.id.hasPrefix("status-"), let l = link, let who = roadmap.node(l.from), let e = roadmap.node(l.to) {
            let text = passage(e, radius: 900)
            guard !text.isEmpty else { return nil }
            let ns = text as NSString
            let names = who.names.filter { $0.count >= 2 }
            let hits = names.flatMap { n -> [NSRange] in
                guard let re = try? NSRegularExpression(pattern: "\\b\(NSRegularExpression.escapedPattern(for: n))\\b", options: .caseInsensitive) else { return [] }
                return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
            }
            if hits.isEmpty { return rec("notthere", "\(who.title) isn't named anywhere near “\(e.title)” in \(display(e.chapter)).") }
            let around = hits.map { r in ns.substring(with: NSRange(location: max(0, r.location - 160), length: min(ns.length - max(0, r.location - 160), r.length + 320))) }
            if around.allSatisfy({ Self.memoryCue(in: $0) != nil }), let cue = Self.memoryCue(in: around[0]) {
                return rec("notthere", "\(who.title) is only remembered there (“\(cue)”), not taking part.")
            }
            return nil
        }
        if i.id.hasPrefix("thread-"), let t = i.nodes.first.flatMap({ roadmap.node($0) }) {
            if let hit = planMention(t.names) { return rec("snooze", "Still in your plan: “\(hit)”.") }
            return nil
        }
        if i.id.hasPrefix("absent-"), let c = i.nodes.first.flatMap({ roadmap.node($0) }) {
            if let hit = planMention(c.names) { return rec("snooze", "\(c.title) is in your plan: “\(hit)”.") }
            return nil
        }
        if i.id.hasPrefix("anchor-"), let id = i.nodes.first, let n = roadmap.node(id), let a = n.anchor, let (quote, _) = reanchorTarget(id) {
            let score = Self.overlap(a.quote, quote)
            if score >= 0.55 { return rec("reanchor", "The passage was only reworded (\(Int(score * 100)) % of its words are still there).", unsure: score < 0.8) }
            return nil
        }
        return nil
    }

    /// Asks Claude about the issues the rules couldn't settle (or about one issue, with the author's note).
    func requestClaudeRecs(_ issues: [RoadIssue], note: String? = nil) {
        guard let root, let exe = ClaudeCLI.find() else {
            recError = "Claude Code wasn't found, so these need a pick from you."; return
        }
        let todo = issues.filter { !recsPending.contains($0.id) }.prefix(12)
        guard !todo.isEmpty else { return }
        recsPending.formUnion(todo.map(\.id))
        recError = nil

        var msg = "Recommend a fix for each issue.\n\n"
        var seen = Set<String>()
        for i in todo {
            msg += "## Issue `\(i.id)`\n\(i.text)\n"
            if let note, !note.isEmpty { msg += "The author's note: \(note)\n" }
            msg += "Options: " + reviewFixes(for: i).filter { $0.id != "custom" }.map { "`\($0.id)` = \($0.title) (\($0.detail))" }.joined(separator: "; ") + "\n"
            if let l = i.link.flatMap({ id in roadmap.links.first { $0.id == id } }) { msg += "Wire `\(l.id)`: `\(l.from)` \(l.kind.label) `\(l.to)`\n" }
            for id in i.nodes.prefix(3) where !seen.contains(id) {
                guard let n = roadmap.node(id) else { continue }
                seen.insert(id)
                msg += "- Node `\(n.id)` (\(n.kind.label)) “\(n.title)”, \(n.chapter.map(display) ?? "no chapter")"
                if let o = n.order { msg += ", story order \(o)" }
                if let s = n.status, !s.isEmpty { msg += ", status \(s)" }
                if !n.summary.isEmpty { msg += ": \(n.summary.prefix(240))" }
                let p = passage(n, radius: 300)
                let head = p.isEmpty ? chapterHead(n) : p
                if !head.isEmpty { msg += "\n  Excerpt: “\(head.prefix(700).replacingOccurrences(of: "\n", with: " "))”" }
                msg += "\n"
            }
            msg += "\n"
        }

        let p = Process()
        p.executableURL = exe
        p.currentDirectoryURL = root
        p.arguments = ["-p", msg, "--output-format", "json", "--tools", "", "--strict-mcp-config", "--setting-sources", "",
                       "--disable-slash-commands", "--model", SetupAI.model, "--system-prompt", AdvisorAI.system, "--json-schema", AdvisorAI.schema]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (env["PATH"] ?? "/usr/bin:/bin") + ":/opt/homebrew/bin:/usr/local/bin"
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        let ids = Set(todo.map(\.id))
        let keys = Dictionary(uniqueKeysWithValues: todo.map { ($0.id, sha($0.text)) })
        do { try p.run() } catch { recsPending.subtract(ids); recError = "Couldn't start Claude: \(error.localizedDescription)"; return }
        recProcess = p
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let reason = p.terminationReason
            DispatchQueue.main.async {
                guard let self else { return }
                if self.recProcess === p { self.recProcess = nil }
                self.recsPending.subtract(ids)
                if reason == .uncaughtSignal { return }
                struct Reply: Decodable {
                    struct R: Decodable { var issue: String; var fix: String; var title: String?; var why: String; var unsure: Bool; var op: RecOp? }
                    var recs: [R]
                }
                let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                guard let so = obj?["structured_output"], let d = try? JSONSerialization.data(withJSONObject: so),
                      let reply = try? JSONDecoder().decode(Reply.self, from: d) else {
                    let e = (obj?["result"] as? String) ?? String(decoding: errData, as: UTF8.self)
                    self.recError = "Claude couldn't recommend fixes" + (e.isEmpty ? "." : ": \(e.trimmingCharacters(in: .whitespacesAndNewlines).suffix(200))")
                    return
                }
                var cache = self.load([String: IssueRec].self, AdvisorAI.file) ?? [:]
                let live = Set(self.roadIssues.map(\.id))
                cache = cache.filter { live.contains($0.key) }
                for r in reply.recs where ids.contains(r.issue) {
                    guard let issue = self.roadIssues.first(where: { $0.id == r.issue }) else { continue }
                    let options = Set(self.reviewFixes(for: issue).map(\.id))
                    guard options.contains(r.fix) || (r.fix == "custom" && r.op != nil) else { continue }
                    let rec = IssueRec(fix: r.fix, title: r.title, why: r.why, unsure: r.unsure, source: "claude",
                                       key: keys[r.issue] ?? "", op: r.fix == "custom" ? r.op : nil)
                    self.issueRecs[r.issue] = rec
                    cache[r.issue] = rec
                }
                self.store(cache, AdvisorAI.file)
                let missing = ids.subtracting(reply.recs.map(\.issue))
                if !missing.isEmpty { self.recError = "Claude left \(missing.count) without a recommendation — pick one yourself." }
            }
        }
    }

    // MARK: Text helpers (offline)

    func display(_ path: String?) -> String { path.map { displayName($0) } ?? "no chapter" }

    /// A node's passage with `radius` characters either side, or "" when it has no anchor that still resolves.
    func passage(_ n: RoadNode, radius: Int = 400) -> String {
        guard let c = n.chapter, let a = n.anchor else { return "" }
        let t = text(c) as NSString
        guard let r = a.resolve(in: t) else { return "" }
        let lo = max(0, r.location - radius), hi = min(t.length, NSMaxRange(r) + radius)
        return t.substring(with: NSRange(location: lo, length: hi - lo))
    }

    /// The first lines of the node's chapter — where a flashback usually announces itself.
    func chapterHead(_ n: RoadNode) -> String {
        guard let c = n.chapter else { return "" }
        return String(text(c).prefix(900))
    }

    /// Where the planning material (plan cards, the brief's plan and series blueprint) still mentions one of `names`.
    func planMention(_ names: [String]) -> String? {
        var lines = roadmap.cards.map { "\($0.title) — \($0.synopsis)" }
        if let brief = marginDir.flatMap({ try? String(contentsOf: $0.appendingPathComponent("brief.md"), encoding: .utf8) }) {
            var keep = false
            for l in brief.components(separatedBy: "\n") {
                if l.hasPrefix("## ") { let h = l.lowercased(); keep = h.contains("plan") || h.contains("blueprint") || h.contains("arc"); continue }
                if keep { lines.append(l) }
            }
        }
        let stop: Set<String> = ["the", "and", "with", "from", "that", "this", "their", "about", "after", "before", "where", "which"]
        for name in names where name.count >= 3 {
            let words = name.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 5 && !stop.contains($0) }
            for l in lines {
                let low = l.lowercased()
                let whole = low.contains(name.lowercased())
                let partial = words.count >= 2 && words.filter { low.contains($0) }.count >= 2
                guard whole || partial else { continue }
                let probe = whole ? name.lowercased() : (words.first { low.contains($0) } ?? "")
                let at = (low as NSString).range(of: probe).location
                let ns = l as NSString
                let lo = max(0, at - 50), len = min(ns.length - lo, 130)
                return (lo > 0 ? "…" : "") + ns.substring(with: NSRange(location: lo, length: len)).trimmingCharacters(in: .whitespaces) + (lo + len < ns.length ? "…" : "")
            }
        }
        return nil
    }

    /// The sentence in the node's chapter that best matches its old quote, and where it starts.
    func reanchorTarget(_ id: String) -> (String, Int)? {
        guard let n = roadmap.node(id), let c = n.chapter, let a = n.anchor, !a.quote.isEmpty else { return nil }
        let raw = text(c)
        let memo = "\(id)|\(a.quote)|\(raw.utf16.count)|\(raw.hashValue)"
        if let hit = ReanchorMemo.cache[memo] { return hit }
        let result = bestSentence(for: a.quote, in: raw as NSString)
        if ReanchorMemo.cache.count > 200 { ReanchorMemo.cache = [:] }
        ReanchorMemo.cache[memo] = result
        return result
    }

    private func bestSentence(for quote: String, in t: NSString) -> (String, Int)? {
        var best: (String, Int, Double)?
        t.enumerateSubstrings(in: NSRange(location: 0, length: t.length), options: .bySentences) { s, r, _, _ in
            guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), s.count >= 12 else { return }
            let score = Self.overlap(quote, s)
            if score > (best?.2 ?? 0) { best = (s, r.location, score) }
        }
        guard let b = best, b.2 >= 0.35 else { return nil }
        return (b.0, b.1)
    }

    func reanchor(_ id: String, quote: String, at: Int) {
        guard let i = roadmap.nodes.firstIndex(where: { $0.id == id }) else { return }
        roadmap.nodes[i].anchor = Anchor(quote: quote, prefix: "", suffix: "", hint: at)
        saveRoadmap()
    }

    static func overlap(_ a: String, _ b: String) -> Double {
        func words(_ s: String) -> [String] { s.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 3 } }
        let wa = words(a), wb = Set(words(b))
        guard !wa.isEmpty else { return 0 }
        return Double(wa.filter { wb.contains($0) }.count) / Double(wa.count)
    }

    static func flashbackCue(in s: String) -> (text: String, strong: Bool)? {
        let strong = #"\b(?:(?:\w+|\d+) (?:years?|months?|weeks?|seasons?|winters?|summers?) (?:earlier|ago)|long ago|back then|flashback|years earlier|as a (?:child|girl|boy|kid)|in those days|before (?:the|it all)\b[^.\n]{0,20}\b(?:began|happened|started))\b"#
        let weak = #"\b(?:\w+ (?:years?|months?|seasons?) before|remembered|remembers|remembering|recalled|the memory|memories of|had once|once,? when|that (?:night|day|morning|winter|summer) long)\b"#
        for (p, isStrong) in [(strong, true), (weak, false)] {
            if let r = s.range(of: p, options: [.regularExpression, .caseInsensitive]) { return (String(s[r]), isStrong) }
        }
        return nil
    }

    /// A chapter title that says it's set in the past ("Interlude", "Flashback", "Before", "Then").
    static func titleCue(_ title: String) -> String? {
        title.range(of: #"\b(?:Interlude|Flashback|Before|Then|The Past|Memory|Memories|Years Ago)\b"#, options: [.regularExpression, .caseInsensitive]).map { String(title[$0]) }
    }

    static func forwardCue(in s: String) -> String? {
        s.range(of: #"\b(?:prologue|(?:\w+ )?(?:years?|months?|days?) later|in the future|one day,)\b"#, options: [.regularExpression, .caseInsensitive]).map { String(s[$0]) }
    }

    static func memoryCue(in s: String) -> String? {
        s.range(of: #"\b(?:remember\w*|memor(?:y|ies)|grave|funeral|corpse|body|ghost|mourn\w*|the late|death|died|dead|buried|missed (?:him|her|them))\b"#,
                options: [.regularExpression, .caseInsensitive]).map { String(s[$0]) }
    }
}

/// reviewFixes(for:) runs on every redraw of the review; finding the moved passage scans a whole chapter, so it's memoised.
private enum ReanchorMemo { static var cache: [String: (String, Int)?] = [:] }
