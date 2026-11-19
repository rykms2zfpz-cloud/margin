import Foundation

// MARK: - New-novel planning session
//
// A new novel starts with a guided brainstorm: Claude poses one decision at a time (the problem, 1–5 suggestions,
// room for the author's own thoughts) until the story bible, style guide and series plan are complete. Everything is
// stored as compact data in `.margin/setup.json`; Margin renders the documents, the writing brief and the roadmap from
// it locally, so Claude only ever sends short JSON.

enum SetupDoc: String, Codable, CaseIterable {
    case bible = "Story Bible", style = "Style Guide", plan = "Series Planning"
    var file: String { rawValue + ".md" }
}

/// A single decision in a document, e.g. the logline. `targets` are the `- **Label**` lines in the templates it fills.
struct SetupField {
    let key: String
    let title: String
    let hint: String
    let targets: [(SetupDoc, String)]
}

/// A repeatable entry: characters, places, arcs, chapter cards…
struct SetupList {
    let id: String
    let title: String
    let singular: String
    let min: Int
    let fields: [(key: String, label: String)]
    let required: [String]
    let hint: String
}

struct SetupTopic: Identifiable {
    let id: String
    let title: String
    let icon: String
    let blurb: String
    let keys: [String]
    let lists: [String]
    var deep = false        // only in the complete series plan
}

enum SetupCatalog {
    static func f(_ key: String, _ title: String, _ hint: String, _ t: [(SetupDoc, String)]) -> SetupField {
        SetupField(key: key, title: title, hint: hint, targets: t)
    }

    static let fields: [SetupField] = [
        f("core.premise", "Premise & hook", "what makes a reader click chapter 1", [(.bible, "Premise / hook")]),
        f("core.genre", "Genre", "genre & sub-genre", [(.bible, "Genre & sub-genre")]),
        f("core.reader", "Readers & comps", "target reader and 2–3 comparable titles", [(.bible, "Target reader & comparable titles")]),
        f("plan.platform", "Format & platform", "web serial (where) or book; length ambitions", [(.plan, "Platform formatting")]),
        f("core.logline", "Logline", "one sentence: who wants what, against what, at what cost", [(.bible, "Logline")]),
        f("core.themes", "Themes", "2–4, what it's about underneath", [(.bible, "Themes")]),
        f("core.tone", "Tone & limits", "how dark/funny; what never goes on the page", [(.bible, "Tone & content limits")]),
        f("core.ending", "Ending", "the destination, even if vague", [(.bible, "Ending")]),
        f("world.power", "Power / magic", "sources, costs, limits, what it can never do", [(.bible, "Power / magic system")]),
        f("world.progression", "Progression", "tiers/levels and how they're measured", [(.bible, "Progression")]),
        f("world.system", "System text", "interface/status screens, or 'none'", [(.bible, "System / interface text")]),
        f("world.cosmology", "Cosmology", "gods, afterlife, metaphysics — or 'not relevant'", [(.bible, "Cosmology & metaphysics")]),
        f("world.everyday", "Everyday life", "tech level, money, food, travel, communication", [(.bible, "Technology, economy, everyday life")]),
        f("plan.start", "Where it starts", "status quo, the protagonist's lie", [(.plan, "Where it starts")]),
        f("plan.end", "Where it ends", "final state, truth learned", [(.plan, "Where it ends")]),
        f("plan.turns", "Turning points", "major turning points of the whole series, in order", [(.plan, "Major turning points")]),
        f("plan.escalation", "Escalation", "threat / scale per arc", [(.plan, "Escalation ladder")]),
        f("style.pov", "POV, tense, spelling", "e.g. close third, past, British", [(.style, "POV, tense, spelling variant"), (.bible, "POV & tense")]),
        f("style.voice", "Voice", "voice in three adjectives", [(.style, "Voice in three adjectives")]),
        f("style.sample", "Sample paragraph", "one paragraph that IS the voice (offer written samples)", [(.style, "Sample paragraph")]),
        f("style.notices", "What the narrator notices", "people, smells, threats, prices…", [(.style, "What the narrator notices first")]),
        f("style.emotion", "Emotion", "named vs implied, how it's shown", [(.style, "How emotion is shown")]),
        f("style.humour", "Humour", "type, who carries it, where it never appears", [(.style, "Humour")]),
        f("style.pacing", "Pacing & chapters", "scene types, rotation, how chapters end", [(.style, "Pacing & chapter structure")]),
        f("style.dialogue", "Dialogue", "tags, beats, per-character patterns", [(.style, "Dialogue")]),
        f("style.action", "Action", "how fights/action read", [(.style, "Action / combat")]),
        f("style.training", "Progression scenes", "training/levelling scenes, or 'none'", [(.style, "Training / progression scenes")]),
        f("style.description", "Description", "portraits on entry, sensory priorities", [(.style, "Description")]),
        f("style.worldbuilding", "Worldbuilding delivery", "no info-dumps — through what?", [(.style, "Worldbuilding delivery")]),
        f("style.limits", "Intimacy / violence", "what's shown, what fades to black", [(.style, "Intimacy / violence limits")]),
        f("style.format", "Chapter format", "heading format, scene breaks, italics, system boxes, texts", [(.style, "Format")]),
        f("sheet.numbers", "Numbers", "spell out up to…, times, dates", [(.style, "Numbers")]),
        f("sheet.caps", "Capitalisation", "titles, ranks, invented terms", [(.style, "Capitalisation")]),
        f("sheet.punct", "Punctuation", "dashes, ellipses, serial comma, quote marks", [(.style, "Punctuation")]),
        f("sheet.italics", "Italics for", "thoughts, foreign words, emphasis…", [(.style, "Italics for")]),
        f("targets.sentence", "Sentence length", "average words, as 'min–max' e.g. 10–16", []),
        f("targets.oneliners", "One-line paragraphs", "percent range e.g. 30–45", []),
        f("targets.chapter", "Chapter length", "words, range e.g. 2500–3500", []),
        f("targets.dialogue", "Dialogue share", "percent of paragraphs with speech e.g. 35", []),
        f("plan.schedule", "Release schedule", "chapters per week, buffer size", [(.plan, "Schedule")]),
        f("plan.notes", "Author's notes", "plan for author's notes, or 'none'", [(.plan, "Author's notes plan")]),
        f("plan.advance", "Advance chapters", "Patreon/advance tiers, or 'none'", [(.plan, "Advance chapters / Patreon tiers")]),
        // Complete series plan
        f("plan.length", "Total length", "target words and chapters for the whole series", []),
        f("plan.volumes", "Volumes / books", "how it splits into books or volumes, words per volume", []),
        f("plan.arcCount", "Number of arcs", "a number, e.g. 8 — every arc gets planned", []),
        f("plan.cadence", "Arc size & real time", "chapters and words per arc; how many months each takes at the schedule", []),
        f("world.calendar", "Calendar & time", "how time is counted and tracked in-story; the story's total time span", []),
        f("plan.powerScale", "Power scale & ceiling", "the whole scale, fixed now, and the protagonist's ceiling at the end", []),
        f("plan.bigbad", "The hidden plan", "the true antagonist's goal, secret plan and what they do offscreen while the story runs", []),
        f("plan.finale", "Finale", "the final confrontation: who, where, what is at stake, how it's won and what it costs", []),
        f("plan.resolutions", "How it all resolves", "how every major thread and relationship ends", []),
        f("plan.epilogue", "Epilogue", "the final image; where everyone ends up", []),
        f("plan.fixed", "Load-bearing beats", "the beats that must never change, whatever happens while writing", []),
        f("plan.flex", "What may change", "what is allowed to shift while writing without breaking the plan", []),
    ]

    static let lists: [SetupList] = [
        SetupList(id: "characters", title: "Main characters", singular: "character", min: 2,
                  fields: [("role", "Role in story"), ("age", "Age / birthday"), ("look", "Appearance"), ("want", "Want (conscious goal)"),
                           ("need", "Need"), ("wound", "Wound / lie they believe"), ("personality", "Personality & contradictions"),
                           ("voice", "Voice"), ("power", "Skills / power level"), ("relationships", "Relationships"), ("arc", "Arc"),
                           ("secrets", "Secrets"), ("never", "Never")],
                  required: ["role", "look", "want", "need", "wound", "voice", "arc", "never"],
                  hint: "protagonist and antagonist at least; one card per character"),
        SetupList(id: "cast", title: "Supporting cast", singular: "side character", min: 2,
                  fields: [("role", "Role"), ("look", "Look"), ("voice", "Voice"), ("status", "Status")], required: ["role"],
                  hint: "one line each"),
        SetupList(id: "rules", title: "World rules", singular: "rule", min: 2,
                  fields: [("rule", "Rule"), ("cost", "Cost / limit"), ("exceptions", "Exceptions")], required: ["rule", "cost"],
                  hint: "hard rules the story never breaks"),
        SetupList(id: "places", title: "Places", singular: "place", min: 2,
                  fields: [("look", "Look, smell, sound"), ("who", "Who is there"), ("rules", "Rules")], required: ["look"],
                  hint: "recurring locations"),
        SetupList(id: "factions", title: "Factions", singular: "faction", min: 0,
                  fields: [("goal", "Goal"), ("leader", "Leader"), ("methods", "Methods"), ("stance", "Stance toward protagonist"), ("secrets", "Secrets")],
                  required: ["goal"], hint: "ask whether the story has any"),
        SetupList(id: "threads", title: "Setups & mysteries", singular: "setup", min: 3,
                  fields: [("seed", "What is planted"), ("planted", "Planted"), ("payoff", "Payoff planned")], required: ["payoff"],
                  hint: "promises, mysteries, Chekhov's guns with their payoff"),
        SetupList(id: "arcs", title: "Arcs", singular: "arc", min: 1,
                  fields: [("span", "In-story time span"), ("question", "Arc question"), ("goal", "Protagonist goal → obstacle → result"),
                           ("antagonist", "Antagonist pressure"), ("newworld", "New world element introduced"),
                           ("relationships", "Relationship shifts"), ("progression", "Power progression across the arc"),
                           ("climax", "Climax"), ("hook", "Ending hook into next arc")],
                  required: ["question", "goal", "antagonist", "climax", "hook"],
                  hint: "arc 1 in detail, later arcs sketched (name + question)"),
        SetupList(id: "chapters", title: "Opening chapters", singular: "chapter", min: 5,
                  fields: [("date", "In-story date / time"), ("pov", "POV"), ("type", "Scene type"), ("purpose", "Purpose"),
                           ("interesting", "The interesting thing"), ("beats", "Beats"), ("setups", "Setups / payoffs touched"),
                           ("ending", "Ending line type")],
                  required: ["purpose", "beats", "ending"], hint: "chapter cards for the first chapters, in order"),
        SetupList(id: "history", title: "World history", singular: "era/event", min: 4,
                  fields: [("when", "When"), ("what", "What happened"), ("today", "Consequence today"), ("known", "Who knows the truth")],
                  required: ["when", "what", "today"], hint: "the backstory events the plot stands on, oldest first"),
        SetupList(id: "tiers", title: "Power ladder", singular: "tier", min: 3,
                  fields: [("abilities", "What it can do"), ("limit", "Cost / limit"), ("arcs", "Protagonist reaches it in (arc)"), ("others", "Who else is here")],
                  required: ["abilities", "limit", "arcs"], hint: "every tier, lowest first; 'arcs' like 'Arc 2' — controlled escalation, varied climaxes"),
        SetupList(id: "antagonists", title: "Opposition by arc", singular: "antagonist", min: 3,
                  fields: [("arc", "Arc"), ("goal", "Goal"), ("method", "Method / threat"), ("link", "Link to the hidden plan"), ("fate", "Fate")],
                  required: ["arc", "goal", "method", "fate"], hint: "the antagonist(s) of each arc and how they tie to the big bad"),
        SetupList(id: "relationships", title: "Relationship arcs", singular: "relationship", min: 3,
                  fields: [("start", "Start"), ("turns", "Turning points (arc)"), ("end", "End")], required: ["start", "turns", "end"],
                  hint: "name entries 'A & B' with cast names"),
        SetupList(id: "mysteries", title: "Mysteries", singular: "mystery", min: 3,
                  fields: [("question", "Reader's question"), ("truth", "The truth"), ("clues", "Clues (arc/where)"), ("herrings", "Red herrings"), ("reveal", "Revealed in (arc)")],
                  required: ["question", "truth", "clues", "reveal"], hint: "decide the truth first; every clue arc must come before the reveal arc"),
        SetupList(id: "fates", title: "Planned fates", singular: "fate", min: 2,
                  fields: [("who", "Who"), ("arc", "Arc"), ("what", "What happens"), ("why", "Why it matters")],
                  required: ["who", "arc", "what", "why"], hint: "deaths, exits, betrayals, transformations — planned so they're foreshadowed"),
        SetupList(id: "interludes", title: "Interludes & side POVs", singular: "interlude", min: 0,
                  fields: [("pov", "POV"), ("arc", "After arc"), ("purpose", "Purpose")], required: ["pov", "purpose"], hint: "optional"),
        SetupList(id: "banned", title: "Banned & rationed", singular: "pattern", min: 0,
                  fields: [("rule", "Rule"), ("why", "Why")], required: [], hint: "words/patterns to avoid"),
        SetupList(id: "terms", title: "Glossary", singular: "term", min: 0,
                  fields: [("caps", "Spelling / caps"), ("meaning", "Meaning")], required: ["meaning"], hint: "invented words and names"),
    ]

    static let topics: [SetupTopic] = [
        SetupTopic(id: "spark", title: "The spark", icon: "sparkles", blurb: "What it is and who it's for",
                   keys: ["core.premise", "core.genre", "core.reader", "plan.platform"], lists: []),
        SetupTopic(id: "scale", title: "Scale & structure", icon: "ruler", blurb: "Length, volumes, arcs, budget",
                   keys: ["plan.length", "plan.volumes", "plan.arcCount", "plan.cadence"], lists: [], deep: true),
        SetupTopic(id: "core", title: "Heart of the story", icon: "heart", blurb: "Logline, themes, tone, ending",
                   keys: ["core.logline", "core.themes", "core.tone", "core.ending"], lists: []),
        SetupTopic(id: "world", title: "World & rules", icon: "globe.europe.africa", blurb: "Power, progression, everyday life",
                   keys: ["world.power", "world.progression", "world.system", "world.cosmology", "world.everyday"], lists: ["rules"]),
        SetupTopic(id: "history", title: "History & time", icon: "hourglass", blurb: "What happened before page one",
                   keys: ["world.calendar"], lists: ["history"], deep: true),
        SetupTopic(id: "power", title: "Power ladder", icon: "chart.bar.fill", blurb: "The whole scale, fixed now",
                   keys: ["plan.powerScale"], lists: ["tiers"], deep: true),
        SetupTopic(id: "cast", title: "Cast", icon: "person.2", blurb: "Who carries the story", keys: [], lists: ["characters", "cast"]),
        SetupTopic(id: "opposition", title: "Opposition", icon: "bolt.shield", blurb: "The hidden plan and every arc's antagonist",
                   keys: ["plan.bigbad"], lists: ["antagonists"], deep: true),
        SetupTopic(id: "bonds", title: "Relationships", icon: "person.line.dotted.person", blurb: "How the bonds change",
                   keys: [], lists: ["relationships"], deep: true),
        SetupTopic(id: "places", title: "Places & factions", icon: "map", blurb: "Where it happens, who pulls strings", keys: [], lists: ["places", "factions"]),
        SetupTopic(id: "spine", title: "Series spine", icon: "point.topleft.down.to.point.bottomright.curvepath", blurb: "Start, end, turning points, promises",
                   keys: ["plan.start", "plan.end", "plan.turns", "plan.escalation"], lists: ["threads"]),
        SetupTopic(id: "endgame", title: "Endgame", icon: "flag.checkered", blurb: "Plan the ending, then work backwards",
                   keys: ["plan.finale", "plan.resolutions", "plan.epilogue", "plan.fixed", "plan.flex"], lists: [], deep: true),
        SetupTopic(id: "mysteries", title: "Mysteries", icon: "questionmark.diamond", blurb: "Truth first, then clues",
                   keys: [], lists: ["mysteries"], deep: true),
        SetupTopic(id: "arc", title: "Arcs", icon: "flag", blurb: "Arc 1 in detail, later arcs sketched", keys: [], lists: ["arcs"]),
        SetupTopic(id: "fates", title: "Fates", icon: "person.crop.circle.badge.xmark", blurb: "Deaths, exits, betrayals — planned",
                   keys: [], lists: ["fates", "interludes"], deep: true),
        SetupTopic(id: "chapters", title: "Opening chapters", icon: "rectangle.stack", blurb: "Chapter cards to start writing from", keys: [], lists: ["chapters"]),
        SetupTopic(id: "voice", title: "Voice", icon: "quote.bubble", blurb: "How it sounds",
                   keys: ["style.pov", "style.voice", "style.sample", "style.notices", "style.emotion", "style.humour"], lists: []),
        SetupTopic(id: "craft", title: "Craft rules", icon: "hammer", blurb: "Pacing, dialogue, action, description",
                   keys: ["style.pacing", "style.dialogue", "style.action", "style.training", "style.description", "style.worldbuilding", "style.limits"],
                   lists: ["banned"]),
        SetupTopic(id: "format", title: "Format & release", icon: "calendar", blurb: "Style sheet, targets, schedule",
                   keys: ["style.format", "sheet.numbers", "sheet.caps", "sheet.punct", "sheet.italics", "targets.sentence", "targets.oneliners",
                          "targets.chapter", "targets.dialogue", "plan.schedule", "plan.notes", "plan.advance"], lists: ["terms"]),
    ]

    static func topics(deep: Bool) -> [SetupTopic] { topics.filter { deep || !$0.deep } }
    static func field(_ key: String) -> SetupField? { fields.first { $0.key == key } }
    static func list(_ id: String) -> SetupList? { lists.first { $0.id == id } }
    static func topic(_ id: String) -> SetupTopic? { topics.first { $0.id == id } }

    /// The catalogue as Claude sees it once, in the system prompt.
    static func compact(deep: Bool) -> String {
        topics(deep: deep).map { t in
            var s = "• \(t.id) — \(t.title)"
            for k in t.keys { if let f = field(k) { s += "\n   \(k): \(f.title) (\(f.hint))" } }
            for l in t.lists { if let l = list(l) {
                s += "\n   list \(l.id): \(l.title), ≥\(l.min) (\(l.hint)); fields \(l.fields.map(\.key).joined(separator: ", "))"
                if !l.required.isEmpty { s += "; required \(l.required.joined(separator: ", "))" }
            } }
            return s
        }.joined(separator: "\n")
    }
}

// MARK: - Session state (.margin/setup.json)

struct SetupOption: Codable, Hashable {
    var title: String
    var detail: String
}

struct SetupCard: Codable, Hashable {
    var topic: String
    var problem: String
    var question: String
    var options: [SetupOption]
    var multi: Bool?
    var same: Bool?
}

struct SetupEntry: Codable, Hashable, Identifiable {
    var name: String
    var fields: [String: String] = [:]
    var id: String { name }
}

struct SetupTurn: Codable, Hashable {
    var question: String
    var answer: String
    var date: Date
}

struct NovelSetup: Codable {
    var title: String
    var spark: String = ""
    var done = false
    var started = false
    var sessionID: String?
    var topic: String = "spark"
    var values: [String: String] = [:]
    var lists: [String: [SetupEntry]] = [:]
    var card: SetupCard?
    var react: String?
    var history: [SetupTurn] = []
    var edited: [String] = []          // keys the author changed by hand since Claude last heard about it
    var changed: [String] = []         // keys/entries Claude touched in its last reply (highlighted in the UI)
    var flags: [SetupFlag] = []        // what Claude flagged: contradictions, gaps, guesses to confirm
    var accepted: [String] = []        // warnings the author chose to keep as they are
    var reviewed = false               // Claude's final coherence review came back clean (reset by any later change)
    var deep = false                   // complete series plan instead of the essentials
    var adopted = false                // a novel that already existed: Margin read it and the plan confirms and fills in what's there
    var paused = false                 // the author chose to work on the chapters first; planning waits in the Explorer
    var chapterOffset = 0              // chapters already written when the plan began — planned chapter cards come after them

    init(title: String) { self.title = title }

    enum CodingKeys: String, CodingKey { case title, spark, done, started, sessionID, topic, values, lists, card, react, history, edited, changed, flags, accepted, reviewed, deep, adopted, paused, chapterOffset }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Untitled"
        spark = try c.decodeIfPresent(String.self, forKey: .spark) ?? ""
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        started = try c.decodeIfPresent(Bool.self, forKey: .started) ?? false
        sessionID = try c.decodeIfPresent(String.self, forKey: .sessionID)
        topic = try c.decodeIfPresent(String.self, forKey: .topic) ?? "spark"
        values = try c.decodeIfPresent([String: String].self, forKey: .values) ?? [:]
        lists = try c.decodeIfPresent([String: [SetupEntry]].self, forKey: .lists) ?? [:]
        card = try? c.decodeIfPresent(SetupCard.self, forKey: .card)
        react = try c.decodeIfPresent(String.self, forKey: .react)
        history = (try? c.decodeIfPresent([SetupTurn].self, forKey: .history)) ?? []
        edited = try c.decodeIfPresent([String].self, forKey: .edited) ?? []
        changed = try c.decodeIfPresent([String].self, forKey: .changed) ?? []
        flags = (try? c.decodeIfPresent([SetupFlag].self, forKey: .flags)) ?? []
        accepted = try c.decodeIfPresent([String].self, forKey: .accepted) ?? []
        reviewed = try c.decodeIfPresent(Bool.self, forKey: .reviewed) ?? false
        deep = try c.decodeIfPresent(Bool.self, forKey: .deep) ?? false
        adopted = try c.decodeIfPresent(Bool.self, forKey: .adopted) ?? false
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        chapterOffset = try c.decodeIfPresent(Int.self, forKey: .chapterOffset) ?? 0
    }

    var issues: [SetupIssue] { PlanCheck.run(self, accepted: Set(accepted)) }
    /// Planning can end only when everything is decided, nothing is flagged, and the coherence review passed.
    var canFinish: Bool { isComplete && issues.isEmpty && reviewed }

    var topics: [SetupTopic] { SetupCatalog.topics(deep: deep) }
    static func number(_ s: String) -> Int? { s.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap(Int.init).first }
    /// How many entries a list needs: the complete plan wants every arc and arc 1 chapter by chapter.
    func minimum(_ l: SetupList) -> Int {
        guard deep else { return l.min }
        switch l.id {
        case "arcs": return max(3, Self.number(value("plan.arcCount")) ?? 3)
        case "chapters": return 10
        case "characters": return 3
        case "cast": return 5
        case "threads": return 6
        default: return l.min
        }
    }

    func value(_ k: String) -> String { (values[k] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    func entries(_ list: String) -> [SetupEntry] { lists[list] ?? [] }

    // MARK: Completeness

    /// What still has to be decided in a topic, in words Claude and the author both understand.
    func open(in t: SetupTopic) -> [String] {
        var out: [String] = []
        for k in t.keys where value(k).isEmpty { out.append(k) }
        for lid in t.lists {
            guard let l = SetupCatalog.list(lid) else { continue }
            let es = entries(lid)
            if es.count < minimum(l) { out.append("\(lid): \(es.count)/\(minimum(l))") }
            for e in es {
                let missing = l.required.filter { (e.fields[$0] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
                if !missing.isEmpty { out.append("\(lid) “\(e.name)” missing \(missing.joined(separator: ", "))") }
            }
        }
        return out
    }
    func progress(_ t: SetupTopic) -> Double {
        var total = 0.0, have = 0.0
        for k in t.keys { total += 1; if !value(k).isEmpty { have += 1 } }
        for lid in t.lists {
            guard let l = SetupCatalog.list(lid) else { continue }
            let es = entries(lid)
            let need = max(minimum(l), es.count)
            guard need > 0 else { continue }
            total += Double(need)
            have += es.prefix(need).reduce(0) { acc, e in
                let r = l.required.isEmpty ? 1 : Double(l.required.filter { !(e.fields[$0] ?? "").isEmpty }.count) / Double(l.required.count)
                return acc + r
            }
        }
        return total == 0 ? 1 : have / total
    }
    func isComplete(_ t: SetupTopic) -> Bool { open(in: t).isEmpty }
    var isComplete: Bool { topics.allSatisfy(isComplete) }
    var firstOpenTopic: SetupTopic? { topics.first { !isComplete($0) } }

    // MARK: Applying Claude's reply

    mutating func set(_ key: String, _ v: String) {
        let v = v.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SetupCatalog.field(key) != nil, !v.isEmpty else { return }
        values[key] = v
        changed.append(key)
    }

    mutating func upsert(list: String, name: String, rename: String?, fields: [String: String]) {
        guard let l = SetupCatalog.list(list) else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let allowed = Set(l.fields.map(\.key))
        var es = lists[list] ?? []
        let i = es.firstIndex { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        var e = i.map { es[$0] } ?? SetupEntry(name: name)
        for (k, v) in fields where allowed.contains(k) {
            let v = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { e.fields[k] = v }
        }
        if let r = rename?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty { e.name = r }
        if let i { es[i] = e } else { es.append(e) }
        lists[list] = es
        changed.append("\(list):\(e.name)")
    }

    /// Everything decided, compact — used to restart Claude's side of the conversation if its session is gone.
    var digest: String {
        var s = "Title: \(title)\nSpark: \(spark)\n"
        for f in SetupCatalog.fields where !value(f.key).isEmpty { s += "\(f.key): \(value(f.key))\n" }
        for l in SetupCatalog.lists {
            for e in entries(l.id) {
                s += "\(l.id) “\(e.name)”: " + l.fields.compactMap { k in e.fields[k.key].map { "\(k.key)=\($0)" } }.joined(separator: "; ") + "\n"
            }
        }
        return s
    }
}

// MARK: - Rendering the documents from the templates

enum SetupRender {
    static func date() -> String { Date().formatted(date: .abbreviated, time: .omitted) }

    /// Fills `- **Label**…:` lines in a template with the decided values.
    static func fillLabels(_ text: String, doc: SetupDoc, setup: NovelSetup) -> String {
        var byLabel: [String: String] = [:]
        for f in SetupCatalog.fields { for (d, label) in f.targets where d == doc { let v = setup.value(f.key); if !v.isEmpty { byLabel[label] = v } } }
        return text.components(separatedBy: "\n").map { line -> String in
            guard line.hasPrefix("- **"), let end = line.range(of: "**", range: line.index(line.startIndex, offsetBy: 4)..<line.endIndex) else { return line }
            let label = String(line[line.index(line.startIndex, offsetBy: 4)..<end.lowerBound])
            guard let v = byLabel[label] else { return line }
            return "- **\(label)**: \(v.replacingOccurrences(of: "\n", with: "\n  "))"
        }.joined(separator: "\n")
    }

    /// Range of the lines belonging to `## <n>. …` (heading excluded).
    static func section(_ lines: [String], _ n: Int) -> Range<Int>? {
        guard let h = lines.firstIndex(where: { $0.hasPrefix("## \(n). ") }) else { return nil }
        let end = lines[(h + 1)...].firstIndex { $0.hasPrefix("## ") } ?? lines.count
        return (h + 1)..<end
    }

    /// Replaces a placeholder block (from the line starting with `placeholder` to the section end) with `blocks`;
    /// or, if `placeholder` is nil, appends rows after the table separator / at the section's end.
    static func inject(_ text: String, section n: Int, placeholder: String? = nil, table: Bool = false, _ content: [String]) -> String {
        guard !content.isEmpty else { return text }
        var lines = text.components(separatedBy: "\n")
        guard let r = section(lines, n) else { return text }
        if let placeholder, let p = lines[r].firstIndex(where: { $0.hasPrefix(placeholder) }) {
            lines.replaceSubrange(p..<r.upperBound, with: content + [""])
        } else if table, let sep = lines[r].lastIndex(where: { $0.hasPrefix("|--") || $0.hasPrefix("|---") }) {
            lines.insert(contentsOf: content, at: sep + 1)
        } else {
            var at = r.upperBound
            while at > r.lowerBound, lines[at - 1].trimmingCharacters(in: .whitespaces).isEmpty { at -= 1 }
            lines.insert(contentsOf: [""] + content, at: at)
        }
        return lines.joined(separator: "\n")
    }

    static func cell(_ s: String?) -> String { (s ?? "").replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ") }

    static func block(_ heading: String, _ e: SetupEntry, _ l: SetupList) -> [String] {
        ["### \(heading)"] + l.fields.compactMap { f in e.fields[f.key].map { "- **\(f.label):** \($0.replacingOccurrences(of: "\n", with: "\n  "))" } } + [""]
    }

    static func render(_ doc: SetupDoc, template: String, setup s: NovelSetup) -> String {
        var t = template.replacingOccurrences(of: "<Title>", with: s.title)
        t = fillLabels(t, doc: doc, setup: s)
        let L = { (id: String) in SetupCatalog.list(id)! }
        switch doc {
        case .bible:
            t = t.replacingOccurrences(of: "Last updated: <date> · Covers up to: <chapter>", with: "Last updated: \(date()) · Covers up to: planning (no chapters yet)")
            let open = s.issues
            if !open.isEmpty {
                t = t.replacingOccurrences(of: "\n---\n", with: "\n> ⚠ **Open questions (\(open.count))** — settle these in the planning session:\n" +
                    open.map { "> - \($0.severity == .error ? "⛔" : "⚠") \($0.text)" }.joined(separator: "\n") + "\n\n---\n", options: [], range: t.range(of: "\n---\n"))
            }
            t = inject(t, section: 2, s.entries("rules").map { e in
                "- **\(e.name)** — \(e.fields["rule"] ?? "") · **cost/limit:** \(e.fields["cost"] ?? "—") · **first shown:** — · **exceptions:** \(e.fields["exceptions"] ?? "none")"
            })
            t = inject(t, section: 3, placeholder: "### <Name>", s.entries("characters").flatMap { block($0.name, $0, L("characters")) })
            t = inject(t, section: 4, table: true, s.entries("cast").map { e in
                "| \(cell(e.name)) | \(cell(e.fields["role"])) | — | \(cell(e.fields["look"])) | \(cell(e.fields["voice"])) | \(cell(e.fields["status"] ?? "alive")) |"
            })
            t = inject(t, section: 6, s.entries("places").flatMap { block($0.name, $0, L("places")) })
            t = inject(t, section: 7, s.entries("factions").flatMap { block($0.name, $0, L("factions")) })
            t = inject(t, section: 11, table: true, s.entries("threads").map { e in
                "| \(cell(e.name))\(e.fields["seed"].map { ": " + cell($0) } ?? "") | \(cell(e.fields["planted"] ?? "planned")) | | \(cell(e.fields["payoff"])) | |"
            })
            t = inject(t, section: 13, table: true, s.entries("terms").map { e in
                "| \(cell(e.name)) | \(cell(e.fields["caps"] ?? e.name)) | \(cell(e.fields["meaning"])) | planning |"
            })
            t = inject(t, section: 14, s.entries("rules").enumerated().map { "\($0.offset + 1). \($0.element.name): \($0.element.fields["rule"] ?? "")" })
            t = inject(t, section: 15, s.entries("arcs").enumerated().map { i, e in
                "- **Arc \(i + 1) — \(e.name):** \(e.fields["question"] ?? "")\(e.fields["climax"].map { " Climax: \($0)" } ?? "")"
            })
            let df = DateFormatter(); df.dateFormat = "d MMM"
            t = inject(t, section: 16, s.history.map { "- \(df.string(from: $0.date)) — \($0.question) → \($0.answer.replacingOccurrences(of: "\n", with: " "))" })
        case .style:
            var lines = t.components(separatedBy: "\n")
            func target(_ prefix: String, _ key: String, _ fmt: (String) -> String) {
                let v = s.value(key)
                guard !v.isEmpty, let i = lines.firstIndex(where: { $0.hasPrefix(prefix) }) else { return }
                lines[i] = fmt(v)
            }
            target("- Average sentence length:", "targets.sentence") { "- Average sentence length: **\($0) words** (tense scenes shorter)" }
            target("- One-line paragraphs:", "targets.oneliners") { "- One-line paragraphs: **\($0.replacingOccurrences(of: "%", with: "")) %** of paragraphs" }
            target("- Chapter length:", "targets.chapter") { "- Chapter length: **\($0.replacingOccurrences(of: " words", with: "")) words**" }
            target("- Dialogue share:", "targets.dialogue") { "- Dialogue share: **~\($0.replacingOccurrences(of: "%", with: "")) %** of paragraphs contain speech" }
            if !s.value("style.format").isEmpty, let i = lines.firstIndex(where: { $0.hasPrefix("- Chapter heading format") }) {
                lines[i] = s.value("style.format")
            }
            t = lines.joined(separator: "\n")
            t = inject(t, section: 4, table: true, s.entries("banned").map { e in "| \(cell(e.name)) | \(cell(e.fields["rule"])) | \(cell(e.fields["why"])) | suggest |" })
        case .plan:
            t = inject(t, section: 2, placeholder: "### Arc <N>", s.entries("arcs").enumerated().flatMap { block("Arc \($0.offset + 1) — \($0.element.name)", $0.element, L("arcs")) })
            t = inject(t, section: 3, placeholder: "### Ch. <N>", s.entries("chapters").enumerated().flatMap { block("Ch. \($0.offset + 1 + s.chapterOffset) — \($0.element.name)", $0.element, L("chapters")) })
            if s.deep { t += blueprint(s) }
        }
        return t
    }

    /// The complete series plan, appended to Series Planning.md.
    static func blueprint(_ s: NovelSetup) -> String {
        var md = "\n\n## 6. Complete series blueprint\n\nDecided before chapter 1. **Load-bearing beats never change**; everything else may flex as listed.\n"
        for t in SetupCatalog.topics where t.deep {
            md += "\n### \(t.title)\n"
            for k in t.keys { if let f = SetupCatalog.field(k) { md += "- **\(f.title):** \(s.value(k).isEmpty ? "—" : s.value(k).replacingOccurrences(of: "\n", with: "\n  "))\n" } }
            for lid in t.lists {
                guard let l = SetupCatalog.list(lid) else { continue }
                let es = s.entries(lid)
                if es.isEmpty { continue }
                md += "\n**\(l.title)**\n\n"
                for e in es {
                    md += "- **\(e.name)** — " + l.fields.compactMap { f in e.fields[f.key].map { "\(f.label): \($0)" } }.joined(separator: " · ") + "\n"
                }
            }
        }
        return md
    }

    // MARK: The writing brief (.margin/brief.md)

    /// Everything Claude needs to write a chapter, in as few tokens as possible. The full documents stay the reference.
    static func brief(_ s: NovelSetup) -> String {
        func v(_ k: String) -> String { s.value(k).replacingOccurrences(of: "\n", with: " ") }
        func line(_ label: String, _ k: String) -> String? { v(k).isEmpty ? nil : "- \(label): \(v(k))" }
        var md = "# \(s.title) — writing brief\n\n"
        md += "_Generated by Margin from the planning session. Read this instead of the full Story Bible / Style Guide; open those only for a detail that is missing here. Canon written later lives in the bible's canon log and `.margin/ROADMAP.md`._\n\n"
        md += "## Core\n" + [line("Logline", "core.logline"), line("Premise", "core.premise"), line("Genre", "core.genre"), line("Readers", "core.reader"),
                            line("Themes", "core.themes"), line("Tone & limits", "core.tone"), line("Ending", "core.ending"), line("Format", "plan.platform")]
            .compactMap { $0 }.joined(separator: "\n") + "\n\n"
        md += "## Voice\n" + [line("POV/tense/spelling", "style.pov"), line("Voice", "style.voice"), line("Narrator notices", "style.notices"),
                             line("Emotion", "style.emotion"), line("Humour", "style.humour"),
                             v("targets.sentence").isEmpty ? nil : "- Targets: sentences \(v("targets.sentence")) words, one-liners \(v("targets.oneliners")) %, dialogue ~\(v("targets.dialogue")) %, chapters \(v("targets.chapter")) words"]
            .compactMap { $0 }.joined(separator: "\n") + "\n"
        if !v("style.sample").isEmpty { md += "\nSample of the voice:\n> \(s.value("style.sample").replacingOccurrences(of: "\n", with: "\n> "))\n" }
        md += "\n## Craft\n" + [line("Pacing", "style.pacing"), line("Dialogue", "style.dialogue"), line("Action", "style.action"), line("Progression scenes", "style.training"),
                               line("Description", "style.description"), line("Worldbuilding", "style.worldbuilding"), line("Intimacy/violence", "style.limits"),
                               line("Format", "style.format"), line("Numbers", "sheet.numbers"), line("Caps", "sheet.caps"), line("Punctuation", "sheet.punct"), line("Italics", "sheet.italics")]
            .compactMap { $0 }.joined(separator: "\n") + "\n"
        let banned = s.entries("banned")
        if !banned.isEmpty { md += "- Avoid: " + banned.map { "\($0.name)\($0.fields["rule"].map { " (\($0))" } ?? "")" }.joined(separator: "; ") + "\n" }
        md += "\n## World\n" + [line("Power", "world.power"), line("Progression", "world.progression"), line("System text", "world.system"),
                               line("Cosmology", "world.cosmology"), line("Everyday", "world.everyday")].compactMap { $0 }.joined(separator: "\n") + "\n"
        for r in s.entries("rules") { md += "- Rule — \(r.name): \(r.fields["rule"] ?? "") (cost: \(r.fields["cost"] ?? "—"))\n" }
        md += "\n## Cast\n"
        for c in s.entries("characters") {
            let f = c.fields
            md += "- **\(c.name)** — \(f["role"] ?? ""). Look: \(f["look"] ?? "—"). Wants \(f["want"] ?? "—"); needs \(f["need"] ?? "—"). Lie: \(f["wound"] ?? "—"). Voice: \(f["voice"] ?? "—"). Never: \(f["never"] ?? "—").\n"
        }
        for c in s.entries("cast") { md += "- \(c.name) — \(c.fields["role"] ?? "")\(c.fields["voice"].map { "; voice: \($0)" } ?? "")\n" }
        let places = s.entries("places"), factions = s.entries("factions")
        if !places.isEmpty || !factions.isEmpty {
            md += "\n## Places & factions\n"
            for p in places { md += "- \(p.name): \(p.fields["look"] ?? "")\n" }
            for f in factions { md += "- \(f.name) (faction): \(f.fields["goal"] ?? "")\(f.fields["methods"].map { "; \($0)" } ?? "")\n" }
        }
        md += "\n## Plan\n" + [line("Starts", "plan.start"), line("Ends", "plan.end"), line("Turning points", "plan.turns"), line("Escalation", "plan.escalation")]
            .compactMap { $0 }.joined(separator: "\n") + "\n"
        for (i, a) in s.entries("arcs").enumerated() {
            md += "- Arc \(i + 1) — \(a.name): \(a.fields["question"] ?? "") Goal: \(a.fields["goal"] ?? "—"). Climax: \(a.fields["climax"] ?? "—"). Hook: \(a.fields["hook"] ?? "—").\n"
        }
        let threads = s.entries("threads")
        if !threads.isEmpty { md += "\nOpen setups (pay these off):\n" + threads.map { "- \($0.name) → \($0.fields["payoff"] ?? "?")" }.joined(separator: "\n") + "\n" }
        let terms = s.entries("terms")
        if !terms.isEmpty { md += "\nSpellings: " + terms.map { "\($0.fields["caps"] ?? $0.name) (\($0.fields["meaning"] ?? ""))" }.joined(separator: "; ") + "\n" }
        if s.deep {
            md += "\n## Series blueprint (author's eyes only — never reveal early)\n"
            for k in ["plan.length", "plan.arcCount", "plan.powerScale", "plan.bigbad", "plan.finale", "plan.fixed", "plan.flex"] where !v(k).isEmpty {
                md += "- \(SetupCatalog.field(k)?.title ?? k): \(v(k))\n"
            }
            for t in s.entries("tiers") { md += "- Tier \(t.name): \(t.fields["abilities"] ?? "") (limit: \(t.fields["limit"] ?? "—"); reached \(t.fields["arcs"] ?? "?"))\n" }
            for a in s.entries("antagonists") { md += "- Opposition \(a.fields["arc"] ?? ""): \(a.name) — \(a.fields["goal"] ?? ""); fate: \(a.fields["fate"] ?? "?")\n" }
            for m in s.entries("mysteries") { md += "- Mystery “\(m.fields["question"] ?? m.name)”: truth = \(m.fields["truth"] ?? "?"); clues \(m.fields["clues"] ?? "?"); reveal \(m.fields["reveal"] ?? "?")\n" }
            for f in s.entries("fates") { md += "- Fate: \(f.fields["who"] ?? f.name), \(f.fields["arc"] ?? "?") — \(f.fields["what"] ?? "") (foreshadow it)\n" }
            for r in s.entries("relationships") { md += "- \(r.name): \(r.fields["start"] ?? "") → \(r.fields["end"] ?? "")\n" }
            for h in s.entries("history") { md += "- History \(h.fields["when"] ?? ""): \(h.name) — \(h.fields["today"] ?? "")\n" }
        }
        md += "\nChapter cards for the next chapters live in `.margin/roadmap.json` → `cards` (also in Series Planning.md §3).\n"
        return md
    }
}
