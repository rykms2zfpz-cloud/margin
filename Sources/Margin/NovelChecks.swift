import Foundation
import NaturalLanguage
import AppKit

// MARK: - Offline coherence checks
//
// Cheap, deterministic checks that run before Claude is ever asked: during planning after every turn (their findings go
// to Claude with the next message and must be dealt with before planning can end), and while writing on every chapter
// (highlighted in the draft). Anything Margin or Claude is unsure about is flagged where the author will see it.

struct SetupIssue: Identifiable, Hashable {
    enum Severity: String { case error, warning }
    var id: String
    var severity: Severity
    var text: String
    var about: String        // field key or "list:name" — highlighted in the planning view
}

/// Something Claude flagged during planning: a contradiction, a gap, or a guess it wants the author to confirm.
struct SetupFlag: Codable, Hashable, Identifiable {
    var id: String
    var about: String
    var note: String
    var date = Date()
}

enum TextChecks {
    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a.lowercased()), b = Array(b.lowercased())
        if a.isEmpty { return b.count }; if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)) }
            prev = cur
        }
        return prev[b.count]
    }

    /// Two different names a reader (or a model) could mix up: Mira / Myra, Kael / Kaela.
    static func confusable(_ a: String, _ b: String) -> Bool {
        let x = a.lowercased(), y = b.lowercased()
        guard x != y, min(x.count, y.count) >= 3 else { return false }
        let d = distance(x, y)
        return d == 1 || (d == 2 && min(x.count, y.count) >= 7)
    }

    /// Person, place and organisation names in a text (NaturalLanguage, on-device).
    static func properNames(_ text: String) -> [(String, NSRange)] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var out: [(String, NSRange)] = []
        let tags: Set<NLTag> = [.personalName, .placeName, .organizationName]
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, r in
            if let tag, tags.contains(tag) { out.append((String(text[r]), NSRange(r, in: text))) }
            return true
        }
        return out
    }

    /// Capitalised words that aren't sentence starts and aren't ordinary dictionary words — invented names the tagger may not know.
    static func capitalised(_ text: String) -> [(String, NSRange)] {
        guard let re = try? NSRegularExpression(pattern: "(?<=[a-z,;:\\)]\\s)\\p{Lu}[\\p{L}'’-]{2,}") else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { (ns.substring(with: $0.range), $0.range) }
            .filter { !isDictionaryWord($0.0) }
    }

    nonisolated(unsafe) static var wordCache: [String: Bool] = [:]
    static let wordLock = NSLock()
    /// True for ordinary words ("Where", "Ending"), false for invented names ("Vorathi").
    static func isDictionaryWord(_ w: String) -> Bool {
        let l = w.lowercased().replacingOccurrences(of: "’s", with: "").replacingOccurrences(of: "'s", with: "")
        wordLock.lock(); defer { wordLock.unlock() }
        if let c = wordCache[l] { return c }
        let ok = NSSpellChecker.shared.checkSpelling(of: l, startingAt: 0).location == NSNotFound
        wordCache[l] = ok
        return ok
    }

    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 5 })
    }

    static let commonCaps: Set<String> = ["The", "And", "But", "She", "He", "They", "Her", "His", "Their", "God", "Gods", "Lord", "Lady", "Mr", "Mrs", "Ms",
                                          "Arc", "Ch", "Chapter", "Day", "Night", "Act", "Book", "Part", "System", "Monday", "Tuesday", "Wednesday", "Thursday",
                                          "Friday", "Saturday", "Sunday", "January", "February", "March", "April", "May", "June", "July", "August", "September",
                                          "October", "November", "December", "English", "British", "American", "POV", "Royal", "Road", "Patreon", "Wattpad"]
}

enum PlanCheck {
    /// Every name the plan knows, with where it comes from.
    static func names(_ s: NovelSetup) -> [(name: String, about: String)] {
        ["characters", "cast", "places", "factions", "terms", "antagonists"].flatMap { l in
            s.entries(l).flatMap { e -> [(String, String)] in
                let parts = e.name.split(separator: " ").map(String.init).filter { $0.count >= 3 && $0.first?.isUppercase == true }
                return ([e.name] + (parts.count > 1 ? parts : [])).map { ($0, "\(l):\(e.name)") }
            }
        }
    }

    static func run(_ s: NovelSetup, accepted: Set<String>) -> [SetupIssue] {
        var out: [SetupIssue] = []
        func add(_ id: String, _ sev: SetupIssue.Severity, _ text: String, _ about: String) {
            guard !(sev == .warning && accepted.contains(id)) else { return }
            out.append(SetupIssue(id: id, severity: sev, text: text, about: about))
        }
        let known = names(s)
        let knownSet = Set(known.map { $0.name.lowercased() })

        // 1. The same entry twice, or two names that are easy to mix up.
        let full = ["characters", "cast", "places", "factions", "terms"].flatMap { l in s.entries(l).map { ($0.name, l) } }
        for i in full.indices {
            for j in full.indices where j > i {
                let (a, la) = full[i], (b, lb) = full[j]
                if a.caseInsensitiveCompare(b) == .orderedSame {
                    add("dup-\(a)-\(la)-\(lb)", .error, "“\(a)” is listed twice (\(la) and \(lb)). Keep one.", "\(lb):\(b)")
                } else if TextChecks.confusable(a, b) || TextChecks.confusable(String(a.split(separator: " ").first ?? ""), String(b.split(separator: " ").first ?? "")) {
                    add("confuse-\(a)-\(b)", .warning, "“\(a)” and “\(b)” look alike — readers (and Claude) will mix them up. Rename one, or keep both knowingly.", "\(lb):\(b)")
                }
            }
        }

        // 2. Chapter POV must be someone in the cast.
        for c in s.entries("chapters") {
            guard let pov = c.fields["pov"], !pov.isEmpty else { continue }
            let hit = known.contains { pov.range(of: $0.name, options: .caseInsensitive) != nil }
            if !hit { add("pov-\(c.name)", .error, "Chapter “\(c.name)”: POV “\(pov)” isn't in the cast. Add them or change the POV.", "chapters:\(c.name)") }
        }

        // 3. Names the plan uses but never introduces.
        var planText: [(String, String)] = []
        for k in ["plan.start", "plan.end", "plan.turns", "plan.escalation", "core.logline", "core.ending"] where !s.value(k).isEmpty { planText.append((s.value(k), k)) }
        for l in ["arcs", "chapters", "threads"] { for e in s.entries(l) { planText.append((e.fields.values.joined(separator: ". "), "\(l):\(e.name)")) } }
        var reported = Set<String>()
        for (text, about) in planText {
            let found = TextChecks.properNames(text).map(\.0) + TextChecks.capitalised(text).map(\.0)
            for n in found where !reported.contains(n.lowercased()) {
                let first = n.split(separator: " ").first.map(String.init) ?? n
                guard !TextChecks.commonCaps.contains(first), !knownSet.contains(n.lowercased()), !knownSet.contains(first.lowercased()),
                      !known.contains(where: { n.range(of: $0.name, options: .caseInsensitive) != nil || $0.name.range(of: n, options: .caseInsensitive) != nil }) else { continue }
                reported.insert(n.lowercased())
                if !n.contains(" "), TextChecks.isDictionaryWord(n), known.first(where: { TextChecks.confusable($0.name, first) }) == nil { continue }
                if let near = known.first(where: { TextChecks.confusable($0.name, first) }) {
                    add("typo-\(n)", .error, "“\(n)” in \(about.replacingOccurrences(of: ":", with: " ")) — did you mean “\(near.name)”?", about)
                } else {
                    add("unknown-\(n)", .warning, "“\(n)” is mentioned in \(about.replacingOccurrences(of: ":", with: " ")) but isn't in the cast, places or glossary.", about)
                }
            }
        }

        // 4. Every setup needs a planned payoff that exists, and should be planted somewhere in the plan.
        let arcCount = s.entries("arcs").count
        let planWords = TextChecks.words(s.entries("arcs").flatMap { $0.fields.values }.joined(separator: " ") + " " +
                                         s.entries("chapters").flatMap { $0.fields.values }.joined(separator: " ") + " " + s.value("plan.turns"))
        for t in s.entries("threads") {
            let payoff = t.fields["payoff"] ?? ""
            if let r = payoff.range(of: "arc\\s*(\\d+)", options: [.regularExpression, .caseInsensitive]),
               let n = Int(payoff[r].filter(\.isNumber)), arcCount > 0, n > arcCount {
                add("payoff-arc-\(t.name)", .error, "Setup “\(t.name)” pays off in Arc \(n), but only \(arcCount) arc\(arcCount == 1 ? " is" : "s are") planned. Sketch that arc or move the payoff.", "threads:\(t.name)")
            }
            let own = TextChecks.words(t.name + " " + (t.fields["seed"] ?? ""))
            if !own.isEmpty, own.isDisjoint(with: planWords), (t.fields["planted"] ?? "").isEmpty {
                add("unplanted-\(t.name)", .warning, "Setup “\(t.name)” isn't planted in any planned chapter or arc yet — when does the reader first see it?", "threads:\(t.name)")
            }
        }

        // 5. Main characters must have a job in the plan; somebody has to push back.
        let everything = planText.map(\.0).joined(separator: " ").lowercased()
        for c in s.entries("characters") {
            let first = c.name.split(separator: " ").first.map(String.init)?.lowercased() ?? c.name.lowercased()
            if !s.entries("arcs").isEmpty, !everything.contains(first) {
                add("idle-\(c.name)", .warning, "Main character “\(c.name)” doesn't appear in any arc, chapter card or turning point.", "characters:\(c.name)")
            }
        }
        let roles = s.entries("characters").compactMap { $0.fields["role"]?.lowercased() }.joined(separator: " ")
        if s.entries("characters").count >= 2, !["antagon", "villain", "rival", "enemy", "opposition", "nemesis"].contains(where: roles.contains) {
            add("no-antagonist", .warning, "No main character is marked as antagonist or rival. Who opposes the protagonist?", "characters")
        }

        // 6. Targets must be numbers Margin can measure.
        func nums(_ k: String) -> [Double] { s.value(k).components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init) }
        let limits: [(String, Double, Double)] = [("targets.sentence", 3, 40), ("targets.oneliners", 0, 100), ("targets.chapter", 300, 20000), ("targets.dialogue", 0, 100)]
        for (k, lo, hi) in limits where !s.value(k).isEmpty {
            let n = nums(k)
            if n.isEmpty || n.contains(where: { $0 < lo || $0 > hi }) || (n.count > 1 && n[0] > n[1]) {
                add("target-\(k)", .error, "\(SetupCatalog.field(k)?.title ?? k) “\(s.value(k))” isn't a usable range (\(Int(lo))–\(Int(hi))).", k)
            }
        }

        // 7. Rules need a cost; power without a limit breaks stories.
        if !s.value("world.power").isEmpty, !s.value("world.power").lowercased().contains("none"),
           !["cost", "limit", "price", "can't", "cannot", "never", "only"].contains(where: s.value("world.power").lowercased().contains) {
            add("power-limit", .warning, "The power system has no stated cost or limit.", "world.power")
        }

        // 8. Complete series plan: everything in arc order, inside the arcs that exist.
        if s.deep { deepChecks(s, known: known, add: add) }

        // 9. Claude's own flags block until they're settled.
        for f in s.flags { out.append(SetupIssue(id: f.id, severity: .error, text: "Claude: \(f.note)", about: f.about)) }
        return out.sorted { ($0.severity == .error ? 0 : 1) < ($1.severity == .error ? 0 : 1) }
    }
}

extension PlanCheck {
    /// "Arc 3", "arcs 2–4", "arc 1 and Arc 5" → [3], [2, 4], [1, 5]
    static func arcNumbers(_ s: String) -> [Int] {
        guard let re = try? NSRegularExpression(pattern: "arcs?\\s*(\\d+)(?:\\s*[–-]\\s*(\\d+))?", options: .caseInsensitive) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).flatMap { m -> [Int] in
            (1..<m.numberOfRanges).compactMap { m.range(at: $0).location == NSNotFound ? nil : Int(ns.substring(with: m.range(at: $0))) }
        }
    }

    static func deepChecks(_ s: NovelSetup, known: [(name: String, about: String)], add: (String, SetupIssue.Severity, String, String) -> Void) {
        let arcs = s.entries("arcs").count
        let planned = NovelSetup.number(s.value("plan.arcCount")) ?? arcs
        func beyond(_ text: String) -> Int? { arcNumbers(text).first { $0 > max(arcs, planned) || $0 < 1 } }
        func knows(_ n: String) -> Bool {
            let first = n.split(separator: " ").first.map(String.init) ?? n
            return known.contains { $0.name.caseInsensitiveCompare(n) == .orderedSame || $0.name.range(of: first, options: .caseInsensitive) != nil }
        }

        // Mysteries: truth decided, clues before the reveal, reveal inside the plan.
        for m in s.entries("mysteries") {
            let reveal = arcNumbers(m.fields["reveal"] ?? "").first
            if let r = reveal, let b = beyond(m.fields["reveal"] ?? "") { add("my-beyond-\(m.name)", .error, "Mystery “\(m.name)” is revealed in Arc \(b), outside the \(max(arcs, planned)) planned arcs.", "mysteries:\(m.name)"); _ = r }
            if let r = reveal {
                let late = arcNumbers(m.fields["clues"] ?? "").filter { $0 >= r }
                if !late.isEmpty { add("my-late-\(m.name)", .error, "Mystery “\(m.name)”: a clue in Arc \(late[0]) comes at or after the reveal in Arc \(r).", "mysteries:\(m.name)") }
                if arcNumbers(m.fields["clues"] ?? "").isEmpty, !(m.fields["clues"] ?? "").isEmpty {
                    add("my-noarc-\(m.name)", .warning, "Mystery “\(m.name)”: say in which arcs the clues are planted (e.g. “Arc 1, Arc 3”) so the order can be checked.", "mysteries:\(m.name)")
                }
            } else if !(m.fields["reveal"] ?? "").isEmpty {
                add("my-noreveal-\(m.name)", .warning, "Mystery “\(m.name)”: give the reveal as an arc number.", "mysteries:\(m.name)")
            }
        }

        // Fates: a real character, a real arc, and nobody acting after their death.
        for f in s.entries("fates") {
            let who = f.fields["who"] ?? f.name
            if !knows(who) { add("fate-who-\(f.name)", .error, "Fate “\(f.name)”: “\(who)” isn't in the cast.", "fates:\(f.name)") }
            if let b = beyond(f.fields["arc"] ?? "") { add("fate-arc-\(f.name)", .error, "Fate “\(f.name)” happens in Arc \(b), which isn't planned.", "fates:\(f.name)") }
            let what = (f.fields["what"] ?? "").lowercased()
            if let a = arcNumbers(f.fields["arc"] ?? "").first, ["dies", "death", "killed", "dead", "sacrific", "executed"].contains(where: what.contains) {
                let first = (who.split(separator: " ").first.map(String.init) ?? who).lowercased()
                for (i, arc) in s.entries("arcs").enumerated() where i + 1 > a {
                    let text = arc.fields.values.joined(separator: " ").lowercased()
                    if text.contains(first), !["ghost", "memory", "flashback", "vision", "legacy", "grave", "mourn"].contains(where: text.contains) {
                        add("fate-after-\(f.name)-\(i + 1)", .warning, "\(who) dies in Arc \(a) but appears in Arc \(i + 1) (“\(arc.name)”). Flashback, ghost — or a mistake?", "arcs:\(arc.name)")
                    }
                }
            }
        }

        // Power ladder: climbs in arc order and tops out inside the plan.
        var last = 0
        for t in s.entries("tiers") {
            guard let a = arcNumbers(t.fields["arcs"] ?? "").first else { continue }
            if a < last { add("tier-order-\(t.name)", .error, "Power tier “\(t.name)” is reached in Arc \(a), before the tier below it (Arc \(last)).", "tiers:\(t.name)") }
            if let b = beyond(t.fields["arcs"] ?? "") { add("tier-beyond-\(t.name)", .error, "Power tier “\(t.name)” is reached in Arc \(b), outside the plan.", "tiers:\(t.name)") }
            last = max(last, a)
        }

        // Opposition, interludes and relationships point at things that exist.
        var covered = Set<Int>()
        for o in s.entries("antagonists") {
            arcNumbers(o.fields["arc"] ?? "").forEach { covered.insert($0) }
            if let b = beyond(o.fields["arc"] ?? "") { add("opp-arc-\(o.name)", .error, "Antagonist “\(o.name)” is set in Arc \(b), which isn't planned.", "antagonists:\(o.name)") }
        }
        if arcs > 0, !s.entries("antagonists").isEmpty {
            let missing = (1...arcs).filter { !covered.contains($0) }
            if !missing.isEmpty { add("opp-missing", .warning, "No antagonist planned for Arc \(missing.map(String.init).joined(separator: ", ")).", "antagonists") }
        }
        for i in s.entries("interludes") where !(i.fields["pov"] ?? "").isEmpty && !knows(i.fields["pov"]!) {
            add("int-pov-\(i.name)", .error, "Interlude “\(i.name)”: POV “\(i.fields["pov"]!)” isn't in the cast.", "interludes:\(i.name)")
        }
        for r in s.entries("relationships") {
            let parts = r.name.components(separatedBy: CharacterSet(charactersIn: "&+/,")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            for p in parts where !knows(p) { add("rel-\(r.name)-\(p)", .warning, "Relationship “\(r.name)”: “\(p)” isn't in the cast.", "relationships:\(r.name)") }
        }
        if planned > 0, arcs > planned { add("arc-count", .warning, "\(arcs) arcs are planned but the scale says \(planned). Update one of them.", "plan.arcCount") }
        for t in s.entries("threads") { if let b = beyond(t.fields["payoff"] ?? "") { add("payoff-beyond-\(t.name)", .error, "Setup “\(t.name)” pays off in Arc \(b), outside the plan.", "threads:\(t.name)") } }
    }
}

// MARK: - While writing: canon checks on chapters

struct CanonHit: Hashable {
    var range: NSRange
    var message: String
    var severity: SetupIssue.Severity
}

struct Canon {
    var names: [String] = []           // cast, places, factions, glossary, roadmap entities (+ aliases)
    var caps: [String: String] = [:]   // lowercased term → required spelling
    var banned: [String] = []
    var thirdPerson = false
    var flagNewNames = false           // only for novels planned in Margin, whose name list is complete

    var isEmpty: Bool { names.isEmpty && banned.isEmpty }

    /// The main narration's POV: whichever of "first" / "third" person comes first ("First person … interludes in close third" is first).
    static func isThirdPerson(_ pov: String) -> Bool {
        let t = pov.lowercased()
        guard let third = t.range(of: "third")?.lowerBound else { return false }
        if let first = t.range(of: "first person")?.lowerBound ?? t.range(of: "first-person")?.lowerBound { return third < first }
        return true
    }

    /// `established`: true if a name already appears in another chapter (then it isn't new).
    static func scan(_ text: String, canon c: Canon, established: (String) -> Bool = { _ in false }) -> [CanonHit] {
        guard !c.isEmpty else { return [] }
        var out: [CanonHit] = []
        let ns = text as NSString
        let lower = Set(c.names.map { $0.lowercased() })
        let firsts = Set(c.names.compactMap { $0.split(separator: " ").first.map { $0.lowercased() } })
        var seenUnknown = Set<String>()
        let candidates = TextChecks.capitalised(text) + TextChecks.properNames(text)
        var done = Set<Int>()
        for (word, r) in candidates where !done.contains(r.location) {
            done.insert(r.location)
            let w = word.trimmingCharacters(in: CharacterSet(charactersIn: "'’-")).replacingOccurrences(of: "’s", with: "").replacingOccurrences(of: "'s", with: "")
            let first = w.split(separator: " ").first.map(String.init) ?? w
            guard !TextChecks.commonCaps.contains(first), !lower.contains(w.lowercased()), !firsts.contains(first.lowercased()) else { continue }
            if let near = c.names.first(where: { TextChecks.confusable($0.split(separator: " ").first.map(String.init) ?? $0, first) }) {
                out.append(CanonHit(range: r, message: "⚠ Canon: “\(w)” — did you mean “\(near)”?", severity: .error))
            } else if c.flagNewNames, !seenUnknown.contains(w.lowercased()), !TextChecks.isDictionaryWord(first), !established(w) {
                seenUnknown.insert(w.lowercased())
                out.append(CanonHit(range: r, message: "❓ New name “\(w)” — not in the bible or roadmap. Add it to the cast/glossary if it's meant to stay.", severity: .warning))
            }
        }
        for (key, spelling) in c.caps {
            guard let re = try? NSRegularExpression(pattern: "\\b\(NSRegularExpression.escapedPattern(for: key))\\b", options: .caseInsensitive) else { continue }
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) where ns.substring(with: m.range) != spelling {
                out.append(CanonHit(range: m.range, message: "⚠ Style sheet: spelled “\(spelling)”.", severity: .error))
            }
        }
        for b in c.banned where b.count >= 3 {
            guard let re = try? NSRegularExpression(pattern: "\\b\(NSRegularExpression.escapedPattern(for: b))\\b", options: .caseInsensitive) else { continue }
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                out.append(CanonHit(range: m.range, message: "⚠ Banned in the Style Guide: “\(ns.substring(with: m.range))”.", severity: .error))
            }
        }
        if c.thirdPerson, let re = try? NSRegularExpression(pattern: "\\b(I|me|my|mine|myself)\\b") {
            // Only narration: skip anything inside quotation marks.
            var inQuote = false
            var quoteMask = [Bool](repeating: false, count: ns.length)
            for i in 0..<ns.length {
                let ch = ns.character(at: i)
                if ch == 0x22 || ch == 0x201C || ch == 0x201D { inQuote = ch == 0x201C ? true : ch == 0x201D ? false : !inQuote }
                quoteMask[i] = inQuote
            }
            var n = 0
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) where !quoteMask[m.range.location] && n < 5 {
                let lineStart = ns.lineRange(for: NSRange(location: m.range.location, length: 0)).location
                if lineStart < ns.length, ns.character(at: lineStart) == 0x3E { continue }   // system boxes / letters
                if ns.substring(with: NSRange(location: max(0, m.range.location - 1), length: 1)) == "*" { continue }   // italic thoughts
                out.append(CanonHit(range: m.range, message: "⚠ POV: the Style Guide says third person — “\(ns.substring(with: m.range))” in narration.", severity: .warning))
                n += 1
            }
        }
        return out
    }
}

extension ProjectStore {
    /// Canon from the planning data (if this novel was planned in Margin) and the accepted roadmap.
    var canon: Canon {
        if let c = canonCache, c.0 == revisionForCanon { return c.1 }
        var c = Canon()
        if let s = setup {
            for l in ["characters", "cast", "places", "factions", "terms"] { c.names += s.entries(l).map(\.name) }
            for t in s.entries("terms") { if let sp = t.fields["caps"], !sp.isEmpty, sp.lowercased() == t.name.lowercased() { c.caps[sp.lowercased()] = sp } }
            c.banned = s.entries("banned").map(\.name).filter { !$0.contains(" ") || $0.count < 30 }
            c.thirdPerson = Canon.isThirdPerson(s.value("style.pov"))
            c.flagNewNames = s.done
        }
        for n in roadmap.nodes where n.kind.isEntity && !n.isProposed { c.names += n.names }
        c.names = Array(Set(c.names.filter { $0.count >= 2 })).sorted()
        canonCache = (revisionForCanon, c)
        return c
    }
    private var revisionForCanon: String { "\(roadmap.nodes.count)-\(setup?.lists.values.reduce(0) { $0 + $1.count } ?? 0)-\(setup?.done ?? false)" }

    func canonHits(_ path: String) -> [CanonHit] {
        let t = text(path)
        let key = sha(t) + revisionForCanon
        if let c = canonHitCache[path], c.0 == key { return c.1 }
        let others = chapters.map(\.path).filter { $0 != path }
        var hits = Canon.scan(t, canon: canon) { name in others.contains { self.text($0).contains(name) } }
        if let v = spellingVariant {
            hits += Spelling.scan(t, variant: v, keep: spellingKeep).map {
                CanonHit(range: $0.range, message: "⚠ Spelling (\(v.label)): “\($0.word)” → “\($0.fix)”\($0.soft ? " (your call)" : "").", severity: $0.soft ? .warning : .error)
            }
        }
        canonHitCache[path] = (key, hits)
        return hits
    }

    // MARK: Claude's "not sure" flags while writing

    /// Claude writes `.margin/flags.json` — `[{"path", "quote", "note"}]` — for anything it isn't sure about.
    /// Margin turns each into a note on that passage (highlighted in the draft) and empties the file.
    func importClaudeFlags() {
        guard let u = marginDir?.appendingPathComponent("flags.json"), let d = try? Data(contentsOf: u), !d.isEmpty else { return }
        struct F: Decodable { var path: String; var quote: String?; var note: String }
        guard let flags = try? JSONDecoder().decode([F].self, from: d), !flags.isEmpty else { return }
        for f in flags {
            let q = f.quote ?? ""
            let ns = text(f.path) as NSString
            var r = q.isEmpty ? NSRange(location: NSNotFound, length: 0) : ns.range(of: q)
            if r.location == NSNotFound, !q.isEmpty, let v = spellingVariant {   // the quote may predate Margin's spelling fix
                r = ns.range(of: Spelling.fix(q, variant: v, keep: spellingKeep).0)
            }
            let anchor = r.location == NSNotFound ? Anchor(quote: "", prefix: "", suffix: "", hint: 0)
                : Anchor(quote: ns.substring(with: r), prefix: ns.substring(with: NSRange(location: max(0, r.location - Anchor.contextLength), length: min(Anchor.contextLength, r.location))),
                         suffix: ns.substring(with: NSRange(location: NSMaxRange(r), length: min(Anchor.contextLength, ns.length - NSMaxRange(r)))), hint: r.location)
            annotations.append(Annotation(path: f.path, kind: .note, anchor: anchor, note: "❓ Claude: \(f.note)"))
        }
        store(annotations, "annotations.json")
        try? "[]".write(to: u, atomically: true, encoding: .utf8)
        toast = "Claude flagged \(flags.count) thing\(flags.count == 1 ? "" : "s") it wasn't sure about — highlighted in the text and listed in Notes."
        revision += 1
    }
}
