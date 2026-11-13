import Foundation
import NaturalLanguage

// MARK: - Similar-occurrence index (offline, lemma based)

struct Token: Sendable {
    let lemma: String
    let range: NSRange
}

enum Lemmatizer {
    static func tokens(_ text: String) -> [Token] {
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = text
        var out: [Token] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lemma,
                             options: [.omitWhitespace, .omitPunctuation]) { tag, r in
            let word = text[r].lowercased()
            let lemma = (tag?.rawValue.lowercased()).flatMap { $0.isEmpty ? nil : $0 } ?? word
            out.append(Token(lemma: lemma, range: NSRange(r, in: text)))
            return true
        }
        return out
    }
}

enum SimilarFinder {
    /// Finds every place whose lemma sequence equals the query's lemma sequence.
    static func find(query: String, in index: [String: [Token]], texts: [String: String], limit: Int = 400) -> [SimilarHit] {
        let q = Lemmatizer.tokens(query).map(\.lemma)
        guard !q.isEmpty else { return [] }
        var hits: [SimilarHit] = []
        for path in index.keys.sorted() {
            guard let toks = index[path], let text = texts[path] else { continue }
            let ns = text as NSString
            if toks.count < q.count { continue }
            var i = 0
            while i <= toks.count - q.count {
                if toks[i].lemma == q[0] {
                    var ok = true
                    for j in 1..<q.count where toks[i + j].lemma != q[j] { ok = false; break }
                    if ok {
                        let r = NSRange(location: toks[i].range.location,
                                        length: NSMaxRange(toks[i + q.count - 1].range) - toks[i].range.location)
                        hits.append(SimilarHit(path: path, range: r, context: contextSnippet(ns, r)))
                        if hits.count >= limit { return hits }
                        i += q.count; continue
                    }
                }
                i += 1
            }
        }
        return hits
    }
}

// MARK: - Rule engine

enum RuleEngine {
    static func regex(_ rule: Rule) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: rule.find, options: (rule.caseSensitive ?? false) ? [] : [.caseInsensitive])
    }

    static func scan(_ rule: Rule, path: String, text: String) -> [RuleHit] {
        guard rule.isEnabled, let re = regex(rule) else { return [] }
        if let scope = rule.scope, !scope.isEmpty, !path.hasPrefix(scope) { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            var rep: String?
            if let template = rule.replace, rule.mode != .flag {
                rep = re.replacementString(for: m, in: text, offset: 0, template: template)
                // keep capitalisation of the first letter
                let matched = ns.substring(with: m.range)
                if let f = matched.first, f.isUppercase, let r = rep, let rf = r.first, rf.isLowercase {
                    rep = rf.uppercased() + r.dropFirst()
                }
            }
            return RuleHit(ruleID: rule.id, path: path, range: m.range, matched: ns.substring(with: m.range),
                           replacement: rep, context: contextSnippet(ns, m.range))
        }
    }

    /// Applies hits (all in one file) back to front.
    static func apply(_ hits: [RuleHit], to text: String) -> String {
        let m = NSMutableString(string: text)
        for h in hits.sorted(by: { $0.range.location > $1.range.location }) {
            guard let rep = h.replacement, NSMaxRange(h.range) <= m.length,
                  m.substring(with: h.range) == h.matched else { continue }
            m.replaceCharacters(in: h.range, with: rep)
        }
        return m as String
    }
}

// MARK: - Learning from edits

enum EditLearner {
    /// Extracts small "from → to" replacements between two versions of a chapter.
    static func pairs(old: String, new: String) -> [(String, String)] {
        let a = old.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let b = new.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let diff = b.difference(from: a)
        var removed: [String] = [], inserted: [String] = []
        for change in diff {
            switch change {
            case .remove(_, let el, _): removed.append(el)
            case .insert(_, let el, _): inserted.append(el)
            }
        }
        guard removed.count == inserted.count, removed.count <= 60 else { return [] }
        var out: [(String, String)] = []
        for (x, y) in zip(removed, inserted) {
            let wa = x.split(separator: " ").map(String.init)
            let wb = y.split(separator: " ").map(String.init)
            var p = 0
            while p < wa.count, p < wb.count, wa[p] == wb[p] { p += 1 }
            var s = 0
            while s < wa.count - p, s < wb.count - p, wa[wa.count - 1 - s] == wb[wb.count - 1 - s] { s += 1 }
            let from = wa[p..<(wa.count - s)].joined(separator: " ")
            let to = wb[p..<(wb.count - s)].joined(separator: " ")
            let fc = wa.count - s - p, tc = wb.count - s - p
            if fc >= 1, fc <= 4, tc <= 4 { out.append((clean(from), clean(to))) }
        }
        return out.filter { !$0.0.isEmpty && $0.0 != $0.1 }
    }

    static func clean(_ s: String) -> String {
        s.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces)).lowercased()
    }
}

// MARK: - Voice meter

struct VoiceStats {
    var words = 0
    var avgSentence: Double = 0
    var oneLinerPct: Double = 0
    var dialoguePct: Double = 0

    static func compute(_ raw: String) -> VoiceStats {
        var st = VoiceStats()
        let paras = raw.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix(">") && $0 != "* * *" }
            .map { $0.replacingOccurrences(of: "*", with: "") }
        guard !paras.isEmpty else { return st }
        let tok = NLTokenizer(unit: .sentence)
        var sentences = 0, oneLiners = 0, dialogue = 0, words = 0
        for p in paras {
            tok.string = p
            var n = 0
            tok.enumerateTokens(in: p.startIndex..<p.endIndex) { _, _ in n += 1; return true }
            sentences += max(n, 1)
            if n <= 1 { oneLiners += 1 }
            if p.contains("\"") || p.contains("“") { dialogue += 1 }
            words += wordCount(p)
        }
        st.words = words
        st.avgSentence = Double(words) / Double(max(sentences, 1))
        st.oneLinerPct = 100 * Double(oneLiners) / Double(paras.count)
        st.dialoguePct = 100 * Double(dialogue) / Double(paras.count)
        return st
    }
}

// MARK: - Bible health check

struct HealthItem: Identifiable {
    let id: String
    let title: String
    let doc: String          // "bible" or "style"
    let keywords: [String]
    let why: String
    let prompt: String
    var present = false
}

enum BibleHealth {
    static let checklist: [HealthItem] = [
        .init(id: "logline", title: "Logline & premise", doc: "bible", keywords: ["logline", "premise", "series"], why: "Stops the story drifting from its core promise.", prompt: "Write a one-sentence logline and a short premise/hook section for Story Bible.md, based on the existing bible."),
        .init(id: "themes", title: "Themes", doc: "bible", keywords: ["theme"], why: "Themes decide which scenes matter; without them, arcs wander.", prompt: "Propose 2–4 themes for the story from what's already written, with where each shows up so far, as a Themes section in Story Bible.md."),
        .init(id: "tone", title: "Tone & limits", doc: "bible", keywords: ["tone"], why: "Keeps darkness and humour consistent.", prompt: "Add a Tone & content limits section to Story Bible.md."),
        .init(id: "world", title: "World & power rules", doc: "bible", keywords: ["world", "power", "magic", "cosmology", "essence"], why: "Hard rules with costs prevent power creep.", prompt: "Review the power-system rules in Story Bible.md and add the cost, limit and first appearance for each rule."),
        .init(id: "cast", title: "Character profiles", doc: "bible", keywords: ["character", "cast"], why: "Want/need/voice per character prevents out-of-character drift.", prompt: "Make sure every main character in Story Bible.md has want, need, voice, secrets and 'never' fields."),
        .init(id: "appearance", title: "Appearance sheet", doc: "bible", keywords: ["appearance", "portrait"], why: "Eye colour and scars stay the same across 100 chapters.", prompt: "Build an appearance sheet table for all recurring characters in Story Bible.md."),
        .init(id: "relationships", title: "Relationship map", doc: "bible", keywords: ["relationship"], why: "Tracks where every relationship stands right now.", prompt: "Add a Relationships table (A, B, current state, last change chapter, direction) to Story Bible.md from the canon log."),
        .init(id: "places", title: "Places / locations", doc: "bible", keywords: ["place", "location", "setting", "geography", "foxhole"], why: "Recurring places keep the same layout, smells and people.", prompt: "Collect every recurring location from the chapters into a Places section of Story Bible.md (look, sound, smell, who's there, first seen)."),
        .init(id: "factions", title: "Factions & organisations", doc: "bible", keywords: ["faction", "organisation", "organization", "order", "clan"], why: "Factions need goals and methods to act consistently.", prompt: "Add a Factions section to Story Bible.md: goal, leader, resources, methods, stance toward the protagonist, secrets, first seen."),
        .init(id: "timeline", title: "Timeline / calendar", doc: "bible", keywords: ["timeline", "calendar", "chronology"], why: "Stops 'three days later' maths errors and season slips.", prompt: "Build a Timeline table for Story Bible.md: one row per written chapter with in-story date, time of day, key event, weather."),
        .init(id: "canon", title: "Canon log", doc: "bible", keywords: ["canon", "summar", "written chapters"], why: "Later chapters must respect what earlier ones established.", prompt: "Update the canon log in Story Bible.md for any chapters not yet covered."),
        .init(id: "ledger", title: "Progression ledger", doc: "bible", keywords: ["ledger", "progression", "progress"], why: "Prevents 'she couldn't do that yet' errors.", prompt: "Build a Progression ledger table in Story Bible.md: chapter, change, cause, cost, new state — from the canon and Codex windows."),
        .init(id: "setups", title: "Setups & payoffs tracker", doc: "bible", keywords: ["foreshadow", "setup", "payoff", "seed"], why: "Every planted seed is a promise to readers.", prompt: "Build a Setups & payoffs table in Story Bible.md: seed, planted chapter, reminders, planned payoff, paid off."),
        .init(id: "threads", title: "Open threads & mysteries", doc: "bible", keywords: ["unresolved", "thread", "myster"], why: "Know which questions readers are holding.", prompt: "List every open question readers are currently asking in Story Bible.md."),
        .init(id: "glossary", title: "Glossary & spellings", doc: "bible", keywords: ["glossary", "terms", "spelling", "names"], why: "One spelling for every invented name — Margin can check it.", prompt: "Build a Glossary table in Story Bible.md of every invented term and name with exact spelling and capitalisation. Then add a Margin rule for each common misspelling."),
        .init(id: "continuity", title: "Hard continuity rules", doc: "bible", keywords: ["continuity"], why: "The never-break list.", prompt: "Add a short numbered Hard continuity rules section to Story Bible.md."),
        .init(id: "roadmap", title: "Roadmap / arc plan", doc: "bible", keywords: ["roadmap", "arc"], why: "Knowing the destination prevents drift.", prompt: "Add or update the arc roadmap in Story Bible.md."),
        .init(id: "decisions", title: "Decisions log", doc: "bible", keywords: ["decision"], why: "Stops re-arguing settled questions.", prompt: "Start a dated Decisions log at the end of Story Bible.md with the decisions already recorded inline."),
        .init(id: "voice", title: "Voice baseline", doc: "style", keywords: ["voice", "baseline"], why: "The locked voice everything is measured against.", prompt: "Make sure Style Guide.md has a locked voice baseline with a sample paragraph."),
        .init(id: "format", title: "Format rules", doc: "style", keywords: ["format"], why: "Consistent headings, breaks and system windows.", prompt: "Add a Format section to Style Guide.md."),
        .init(id: "stylesheet", title: "Copyeditor style sheet", doc: "style", keywords: ["style sheet", "punctuation", "numbers", "capitali"], why: "Numbers, dashes, capitals, hyphenation — the stuff readers notice.", prompt: "Add a copyeditor style sheet section to Style Guide.md (numbers, punctuation, capitalisation, italics, hyphenation), derived from how the chapters are actually written."),
        .init(id: "lessons", title: "Proofreading lessons", doc: "style", keywords: ["proofreading", "lesson"], why: "Every repeated fix becomes a rule once.", prompt: "Merge the latest Margin learned suggestions into the Proofreading lessons of Style Guide.md."),
    ]

    static func headings(_ text: String) -> [String] {
        text.components(separatedBy: "\n").filter { $0.hasPrefix("#") }.map { $0.lowercased() }
    }

    static func check(bible: String?, style: String?) -> [HealthItem] {
        let bh = headings(bible ?? "")
        let sh = headings(style ?? "")
        return checklist.map { item in
            var i = item
            let hs = item.doc == "bible" ? bh : sh
            i.present = hs.contains { h in item.keywords.contains { h.contains($0) } }
            return i
        }
    }
}
