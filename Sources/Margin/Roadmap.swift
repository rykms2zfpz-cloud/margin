import Foundation
import NaturalLanguage

// MARK: - Story roadmap model
//
// A node graph of the plot, drawn like a ComfyUI workflow: typed nodes with input sockets on the
// left, output sockets on the right, and coloured wires between them. Stored in `.margin/roadmap.json`
// so the author, Margin and Claude can all read and extend it.

enum RoadNodeKind: String, Codable, CaseIterable, Identifiable {
    case event, thread, character, place, item, lore
    var id: String { rawValue }

    var label: String {
        switch self {
        case .event: return "Event"
        case .thread: return "Setup / thread"
        case .character: return "Character"
        case .place: return "Place"
        case .item: return "Item"
        case .lore: return "Lore / rule"
        }
    }
    var icon: String {
        switch self {
        case .event: return "bolt.fill"
        case .thread: return "link"
        case .character: return "person.fill"
        case .place: return "mappin.and.ellipse"
        case .item: return "shippingbox.fill"
        case .lore: return "book.closed.fill"
        }
    }
    /// Characters, places, items and lore are "entities": things events act on.
    var isEntity: Bool { [.character, .place, .item, .lore].contains(self) }
}

enum RoadLinkKind: String, Codable, CaseIterable, Identifiable {
    case causes, enables, prevents   // event → event
    case plants                      // event → thread  (sets up a promise, mystery, Chekhov's gun)
    case paysOff                     // thread → event  (the payoff)
    case involves                    // character → event
    case at                          // place → event
    case uses                        // item / lore → event
    var id: String { rawValue }

    var label: String {
        switch self {
        case .causes: return "causes"
        case .enables: return "enables"
        case .prevents: return "prevents"
        case .plants: return "sets up"
        case .paysOff: return "paid off by"
        case .involves: return "involves"
        case .at: return "happens at"
        case .uses: return "uses"
        }
    }
    var isCausal: Bool { [.causes, .enables, .prevents].contains(self) }
}

/// A named socket on a node. Wires leave from an output socket and arrive at an input socket.
struct RoadSocket: Hashable {
    let name: String
    let kinds: [RoadLinkKind]
}

extension RoadNodeKind {
    var inputs: [RoadSocket] {
        switch self {
        case .event: return [RoadSocket(name: "because of", kinds: [.causes, .enables, .prevents]),
                             RoadSocket(name: "who", kinds: [.involves]),
                             RoadSocket(name: "where", kinds: [.at]),
                             RoadSocket(name: "uses", kinds: [.uses]),
                             RoadSocket(name: "pays off", kinds: [.paysOff])]
        case .thread: return [RoadSocket(name: "set up by", kinds: [.plants])]
        default: return []
        }
    }
    var outputs: [RoadSocket] {
        switch self {
        case .event: return [RoadSocket(name: "leads to", kinds: [.causes, .enables, .prevents]),
                             RoadSocket(name: "sets up", kinds: [.plants])]
        case .thread: return [RoadSocket(name: "paid off by", kinds: [.paysOff])]
        case .character: return [RoadSocket(name: "in", kinds: [.involves])]
        case .place: return [RoadSocket(name: "scene of", kinds: [.at])]
        case .item, .lore: return [RoadSocket(name: "used in", kinds: [.uses])]
        }
    }
    /// The link kind created when wiring from this node's output socket to a node of kind `to`.
    func defaultLink(to: RoadNodeKind) -> RoadLinkKind? {
        switch (self, to) {
        case (.event, .event): return .causes
        case (.event, .thread): return .plants
        case (.thread, .event): return .paysOff
        case (.character, .event): return .involves
        case (.place, .event): return .at
        case (.item, .event), (.lore, .event): return .uses
        default: return nil
        }
    }
}

/// "Bran.status = dead", "Sunblade.holder = Ada". Lets Margin check that later events still make sense.
struct StateChange: Codable, Hashable {
    var entity: String       // node id
    var key: String          // status, location, holder, … (free text; "status" drives the checks)
    var value: String
}

struct RoadNode: Codable, Identifiable, Hashable {
    var id: String
    var kind: RoadNodeKind
    var title: String
    var summary: String = ""
    var chapter: String?             // chapter path the node belongs to (events, threads) or first appears in
    var anchor: Anchor?              // the passage it comes from
    var storyTime: String?           // free text, e.g. "Day 3, dusk"
    var order: Double?               // story chronology when it differs from chapter order (flashbacks)
    var aliases: [String]?           // entities: other names to look for in the text
    var status: String?              // entities: alive/dead/…; threads: open/paid/dropped
    var states: [StateChange]?       // events: what this event changes
    var x: Double?
    var y: Double?
    var origin: String?              // author, claude, margin
    var proposed: Bool?              // true = waiting for the author's OK
    var comment: String?             // Claude's reasoning or a question for the author
    var created: Date?

    var isProposed: Bool { proposed ?? false }
    var names: [String] { [title] + (aliases ?? []) }

    init(id: String, kind: RoadNodeKind, title: String, summary: String = "", chapter: String? = nil, anchor: Anchor? = nil,
         storyTime: String? = nil, order: Double? = nil, aliases: [String]? = nil, status: String? = nil, states: [StateChange]? = nil,
         x: Double? = nil, y: Double? = nil, origin: String? = nil, proposed: Bool? = nil, comment: String? = nil, created: Date? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.summary = summary; self.chapter = chapter; self.anchor = anchor
        self.storyTime = storyTime; self.order = order; self.aliases = aliases; self.status = status; self.states = states
        self.x = x; self.y = y; self.origin = origin; self.proposed = proposed; self.comment = comment; self.created = created
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, summary, chapter, anchor, storyTime, order, aliases, status, states, x, y, origin, proposed, comment, created
    }
    // Only id, kind and title are required, so hand-written or Claude-written nodes can stay short.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(RoadNodeKind.self, forKey: .kind)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? id
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        chapter = try c.decodeIfPresent(String.self, forKey: .chapter)
        anchor = try? c.decodeIfPresent(Anchor.self, forKey: .anchor)
        storyTime = try c.decodeIfPresent(String.self, forKey: .storyTime)
        order = try c.decodeIfPresent(Double.self, forKey: .order)
        aliases = try c.decodeIfPresent([String].self, forKey: .aliases)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        states = try c.decodeIfPresent([StateChange].self, forKey: .states)
        x = try c.decodeIfPresent(Double.self, forKey: .x)
        y = try c.decodeIfPresent(Double.self, forKey: .y)
        origin = try c.decodeIfPresent(String.self, forKey: .origin)
        proposed = try c.decodeIfPresent(Bool.self, forKey: .proposed)
        comment = try c.decodeIfPresent(String.self, forKey: .comment)
        created = try? c.decodeIfPresent(Date.self, forKey: .created)
    }
}

struct RoadLink: Codable, Identifiable, Hashable {
    var id: String
    var from: String
    var to: String
    var kind: RoadLinkKind
    var note: String?
    var origin: String?
    var proposed: Bool?
    var isProposed: Bool { proposed ?? false }
}

struct Roadmap: Codable {
    var version = 1
    var nodes: [RoadNode] = []
    var links: [RoadLink] = []
    /// Chapter path → SHA-256 of the chapter text when it was last mapped. A different hash means
    /// the chapter changed since and its part of the roadmap needs checking.
    var mapped: [String: String] = [:]
    /// Planning layer (corkboard / outline / beat sheet) — stored with the roadmap so Margin and Claude share it.
    var chapters: [String: ChapterMeta] = [:]
    var cards: [PlanCard] = []
    var plan = PlanSettings()
    /// Continuity issues the author has looked at and dismissed (issue ids).
    var ignored: [String] = []

    init() {}

    // Tolerant decoding: Claude or the author may leave out any top-level key.
    enum CodingKeys: String, CodingKey { case version, nodes, links, mapped, chapters, cards, plan, ignored }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        nodes = try c.decodeIfPresent([RoadNode].self, forKey: .nodes) ?? []
        links = try c.decodeIfPresent([RoadLink].self, forKey: .links) ?? []
        mapped = try c.decodeIfPresent([String: String].self, forKey: .mapped) ?? [:]
        chapters = (try? c.decodeIfPresent([String: ChapterMeta].self, forKey: .chapters)) ?? [:]
        cards = (try? c.decodeIfPresent([PlanCard].self, forKey: .cards)) ?? []
        plan = (try? c.decodeIfPresent(PlanSettings.self, forKey: .plan)) ?? PlanSettings()
        ignored = (try? c.decodeIfPresent([String].self, forKey: .ignored)) ?? []
    }

    func node(_ id: String) -> RoadNode? { nodes.first { $0.id == id } }
    func links(of id: String) -> [RoadLink] { links.filter { $0.from == id || $0.to == id } }

    /// Removes links whose ends no longer exist.
    mutating func prune() {
        let ids = Set(nodes.map(\.id))
        links.removeAll { !ids.contains($0.from) || !ids.contains($0.to) }
    }

    /// Anything Margin hasn't seen before arrived from outside (Claude or a script): it waits for the author's OK,
    /// whatever the file itself says. With no record of what Margin has seen, everything not made by the author counts as new.
    mutating func markUnseenAsProposed(seen: Set<String>?) {
        for i in nodes.indices {
            let fresh = seen.map { !$0.contains(nodes[i].id) } ?? ((nodes[i].origin ?? "claude") != "author")
            if fresh { nodes[i].proposed = true; if nodes[i].origin == nil { nodes[i].origin = "claude" } }
        }
        for i in links.indices {
            let fresh = seen.map { !$0.contains(links[i].id) } ?? ((links[i].origin ?? "claude") != "author")
            if fresh { links[i].proposed = true; if links[i].origin == nil { links[i].origin = "claude" } }
        }
    }

    static func newID(_ kind: RoadNodeKind, _ title: String) -> String {
        let slug = title.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.prefix(4).joined(separator: "-")
        return "\(kind.rawValue.prefix(2))-\(slug.isEmpty ? "node" : slug)-\(UUID().uuidString.prefix(4).lowercased())"
    }
}

// MARK: - Layout

/// Fixed metrics so socket positions are known without measuring views.
enum RoadLayout {
    static let width: Double = 230
    static let header: Double = 26
    static let row: Double = 18
    static let column: Double = 300     // horizontal distance between chapters
    static let gap: Double = 30

    static func height(_ n: RoadNode) -> Double {
        let rows = Double(max(n.kind.inputs.count, n.kind.outputs.count))
        var h = header + 6 + rows * row
        if !n.summary.isEmpty { h += 34 }
        if let s = n.states, !s.isEmpty { h += Double(min(s.count, 3)) * 14 + 4 }
        h += 20   // footer
        return h
    }

    static func inputPoint(_ n: RoadNode, _ i: Int) -> CGPoint {
        CGPoint(x: n.x ?? 0, y: (n.y ?? 0) + header + 6 + Double(i) * row + row / 2)
    }
    static func outputPoint(_ n: RoadNode, _ i: Int) -> CGPoint {
        CGPoint(x: (n.x ?? 0) + width, y: (n.y ?? 0) + header + 6 + Double(i) * row + row / 2)
    }

    static func inputIndex(_ n: RoadNode, _ k: RoadLinkKind) -> Int? { n.kind.inputs.firstIndex { $0.kinds.contains(k) } }
    static func outputIndex(_ n: RoadNode, _ k: RoadLinkKind) -> Int? { n.kind.outputs.firstIndex { $0.kinds.contains(k) } }

    /// Most cast nodes stacked above one chapter column; the rest go to the shelf.
    static let maxEntityStack = 5
    /// Rows per shelf column.
    static let shelfRows = 8
    /// Space between the shelf and the first chapter column.
    static let shelfGap: Double = 80
    /// Order of the kinds on the shelf, left to right.
    static let shelfOrder: [RoadNodeKind] = [.thread, .event, .character, .place, .item, .lore]

    /// Places nodes that have no position yet: one column per chapter, events and threads stacked
    /// in the column, entities in a band above the column where they first appear. Nodes tied to no
    /// chapter (the planned cast, world rules, setups waiting for their chapter) go on the *shelf*: a
    /// grid left of the first chapter, one group of columns per kind — never a single tall tower.
    static func autoPlace(_ map: inout Roadmap, chapters: [String]) {
        let col = Dictionary(uniqueKeysWithValues: chapters.enumerated().map { ($1, $0) })
        var nextY: [Int: Double] = [:]      // story band, per column
        var nextEntityY: [Int: Double] = [:]
        var stacked: [Int: Int] = [:]       // entities above each column
        var minX = 0.0
        // Respect the space taken by nodes that already have positions.
        for n in map.nodes where n.x != nil && n.y != nil {
            let c = Int(((n.x ?? 0) / column).rounded())
            minX = min(minX, n.x ?? 0)
            guard (n.x ?? 0) > -shelfGap / 2 else { continue }   // shelf nodes don't take column space
            if n.kind.isEntity { nextEntityY[c] = min(nextEntityY[c] ?? -gap, (n.y ?? 0) - gap); stacked[c, default: 0] += 1 }
            else { nextY[c] = max(nextY[c] ?? 0, (n.y ?? 0) + height(n) + gap) }
        }
        var shelf: [Int] = []
        for i in map.nodes.indices where map.nodes[i].x == nil || map.nodes[i].y == nil {
            let n = map.nodes[i]
            // Nodes without a chapter (cast, threads) sit next to the earliest event they're wired to.
            let linked = map.links.filter { $0.from == n.id || $0.to == n.id }.map { $0.from == n.id ? $0.to : $0.from }
            let linkedCol = map.nodes.filter { linked.contains($0.id) }.compactMap { $0.chapter.flatMap { col[$0] } }.min()
            guard let c = n.chapter.flatMap({ col[$0] }) ?? linkedCol else { shelf.append(i); continue }
            if n.kind.isEntity {
                guard stacked[c, default: 0] < maxEntityStack else { shelf.append(i); continue }
                stacked[c, default: 0] += 1
                let top = (nextEntityY[c] ?? -gap) - height(n)
                map.nodes[i].x = Double(c) * column
                map.nodes[i].y = top
                nextEntityY[c] = top - gap
            } else {
                let y = nextY[c] ?? 0
                map.nodes[i].x = Double(c) * column
                map.nodes[i].y = y
                nextY[c] = y + height(n) + gap
            }
        }
        guard !shelf.isEmpty else { return }
        // The shelf: kinds in a fixed order, each kind starting a new column, `shelfRows` nodes per column.
        var columns: [[Int]] = []
        for k in shelfOrder {
            let ofKind = shelf.filter { map.nodes[$0].kind == k }.sorted { map.nodes[$0].title.localizedCompare(map.nodes[$1].title) == .orderedAscending }
            stride(from: 0, to: ofKind.count, by: shelfRows).forEach { columns.append(Array(ofKind[$0..<min($0 + shelfRows, ofKind.count)])) }
        }
        let right = min(minX, 0) - shelfGap - width
        for (j, ids) in columns.enumerated() {
            let x = right - Double(columns.count - 1 - j) * column
            var y = 0.0
            for i in ids {
                map.nodes[i].x = x
                map.nodes[i].y = y
                y += height(map.nodes[i]) + gap
            }
        }
    }

    /// True for a roadmap that was laid out before the shelf existed and is still one tall column
    /// (every node at x = 0 — what a planning session produced). Such a roadmap is re-laid out once.
    static func isTower(_ map: Roadmap) -> Bool {
        map.nodes.count >= 12 && map.nodes.allSatisfy { ($0.x ?? 0) == 0 }
    }
}

// MARK: - Continuity checks (offline)

struct RoadIssue: Identifiable, Hashable {
    enum Severity: Int, Comparable { case info, warning, error
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue } }
    var id: String
    var severity: Severity
    var text: String
    var nodes: [String]
    var forClaude: Bool = false   // needs judgment; goes to the inbox
    var link: String? = nil       // the wire the issue is about, for one-click fixes
}

enum RoadmapChecker {
    /// Status values that mean an entity can't take part in later events until a later change brings it back.
    static let unavailable: Set<String> = ["dead", "gone", "missing", "captured", "imprisoned", "destroyed", "lost", "left", "sealed"]

    struct Settings {
        var threadWarnAfter = 30      // chapters an open setup may wait before Margin warns
        var absentWarnAfter = 25      // chapters a character in an open thread may be absent
    }

    /// Position of a node on the story's timeline. Explicit `order` wins (flashbacks), else chapter index,
    /// with the anchor's place in the chapter as a tie-breaker.
    static func time(_ n: RoadNode, _ chapterIndex: [String: Int]) -> Double? {
        if let o = n.order { return o }
        guard let c = n.chapter, let i = chapterIndex[c] else { return nil }
        return Double(i) + min(Double(n.anchor?.hint ?? 0) / 1_000_000, 0.99)
    }

    static func check(_ map: Roadmap, chapters: [String], texts: (String) -> String,
                      mentions: [String: [Int: Int]] = [:], settings: Settings = Settings()) -> [RoadIssue] {
        var out: [RoadIssue] = []
        let idx = Dictionary(uniqueKeysWithValues: chapters.enumerated().map { ($1, $0) })
        let byID = Dictionary(map.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let accepted = map.links.filter { !$0.isProposed }
        func name(_ id: String) -> String { byID[id]?.title ?? id }
        func chName(_ n: RoadNode) -> String { n.chapter.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? "no chapter" }

        // 1. Effect before cause.
        // Within one chapter the passage order says nothing about story time (prose jumps back and forth, and
        // flashbacks often sit inside a chapter), and an order on just one of them can't be placed against the
        // other's position on the page — so two nodes of the same chapter are only compared when both have one.
        for l in accepted where l.kind.isCausal {
            guard let a = byID[l.from], let b = byID[l.to], let ta = time(a, idx), let tb = time(b, idx) else { continue }
            if a.chapter == b.chapter && (a.order == nil || b.order == nil) { continue }
            if ta > tb + 0.000001 {
                let wherePart = a.chapter == b.chapter ? "by story order" : "\(chName(a)) vs \(chName(b))"
                out.append(RoadIssue(id: "order-\(l.id)", severity: .error,
                    text: "“\(a.title)” \(l.kind.label) “\(b.title)”, but it happens later (\(wherePart)). Set a story order if one is a flashback.",
                    nodes: [a.id, b.id], link: l.id))
            }
        }
        // 2. Payoff before setup.
        for l in accepted where l.kind == .paysOff {
            guard let thread = byID[l.from], let payoff = byID[l.to], let tp = time(payoff, idx) else { continue }
            for p in accepted where p.kind == .plants && p.to == thread.id {
                if let setup = byID[p.from], let ts = time(setup, idx), ts > tp {
                    out.append(RoadIssue(id: "payoff-\(l.id)-\(p.id)", severity: .error,
                        text: "“\(thread.title)” is paid off in \(chName(payoff)) before it is set up in \(chName(setup)).",
                        nodes: [thread.id, payoff.id, setup.id], link: l.id))
                }
            }
        }
        // 3. Entities taking part after they died / were lost — replay state changes in story order.
        let events = map.nodes.filter { $0.kind == .event && !$0.isProposed }
            .compactMap { e in time(e, idx).map { (e, $0) } }.sorted { $0.1 < $1.1 }
        var status: [String: (String, RoadNode)] = [:]   // entity → (status, event that set it)
        for (e, _) in events {
            let participation = accepted.filter { $0.to == e.id && [.involves, .uses, .at].contains($0.kind) }
            for pl in participation {
                let p = pl.from
                if let (s, by) = status[p], unavailable.contains(s.lowercased()) {
                    out.append(RoadIssue(id: "status-\(e.id)-\(p)", severity: .error,
                        text: "\(name(p)) takes part in “\(e.title)” (\(chName(e))) but is \(s) since “\(by.title)” (\(chName(by))).",
                        nodes: [e.id, p, by.id], link: pl.id))
                }
            }
            for s in e.states ?? [] where s.key.lowercased() == "status" { status[s.entity] = (s.value, e) }
        }
        // 4. Open setups that have waited too long; threads marked paid without a payoff.
        let last = chapters.count - 1
        for t in map.nodes where t.kind == .thread && !t.isProposed {
            let paid = accepted.contains { $0.kind == .paysOff && $0.from == t.id }
            let st = (t.status ?? "open").lowercased()
            if !paid && st == "open" {
                let planted = accepted.filter { $0.kind == .plants && $0.to == t.id }.compactMap { byID[$0.from] }.compactMap { $0.chapter.flatMap { idx[$0] } }.min()
                    ?? t.chapter.flatMap { idx[$0] }
                if let p = planted, last - p >= settings.threadWarnAfter {
                    out.append(RoadIssue(id: "thread-\(t.id)", severity: .warning,
                        text: "Setup “\(t.title)” has been open for \(last - p) chapters. Pay it off, or mark it dropped on purpose.",
                        nodes: [t.id], forClaude: true))
                }
            } else if st == "paid" && !paid {
                out.append(RoadIssue(id: "paidnolink-\(t.id)", severity: .info,
                    text: "“\(t.title)” is marked paid off, but no event is wired to its “paid off by” socket.", nodes: [t.id]))
            }
        }
        // 5. Characters tied to open threads who have vanished from the text.
        if !mentions.isEmpty, last > 0 {
            let openThreads = Set(map.nodes.filter { $0.kind == .thread && ($0.status ?? "open") == "open" }.map(\.id))
            for c in map.nodes where c.kind == .character && !c.isProposed && !unavailable.contains((c.status ?? "").lowercased()) {
                let threadEvents = accepted.filter { openThreads.contains($0.to) && $0.kind == .plants }.map(\.from)
                guard accepted.contains(where: { $0.kind == .involves && $0.from == c.id && threadEvents.contains($0.to) }) else { continue }
                guard let lastSeen = mentions[c.id]?.keys.max() else { continue }
                if last - lastSeen >= settings.absentWarnAfter {
                    out.append(RoadIssue(id: "absent-\(c.id)", severity: .warning,
                        text: "\(c.title) is part of an open setup but hasn't appeared for \(last - lastSeen) chapters.", nodes: [c.id]))
                }
            }
        }
        // 6. Events that touch nothing — either they don't matter to the plot, or a wire is missing.
        for e in map.nodes where e.kind == .event && !e.isProposed {
            let ls = accepted.filter { ($0.from == e.id || $0.to == e.id) && ($0.kind.isCausal || $0.kind == .plants || $0.kind == .paysOff) }
            if ls.isEmpty && (e.states ?? []).isEmpty {
                out.append(RoadIssue(id: "isolated-\(e.id)", severity: .info,
                    text: "“\(e.title)” has no cause, effect or setup wired — is it plot-relevant?", nodes: [e.id]))
            }
        }
        // 7. Passages that changed under a node.
        for n in map.nodes where n.anchor != nil {
            guard let c = n.chapter, let a = n.anchor, idx[c] != nil else { continue }
            if a.resolve(in: texts(c) as NSString) == nil {
                out.append(RoadIssue(id: "anchor-\(n.id)", severity: .warning,
                    text: "The passage behind “\(n.title)” changed (\(chName(n))). Check the node is still true.",
                    nodes: [n.id], forClaude: true))
            }
        }
        // "id" hides an issue for good; "id@N" (snoozed) hides it until the novel has more than N chapters.
        var skip = Set<String>()
        for e in map.ignored {
            let parts = e.split(separator: "@", maxSplits: 1).map(String.init)
            if parts.count == 2, let until = Int(parts[1]) { if chapters.count <= until { skip.insert(parts[0]) } }
            else { skip.insert(e) }
        }
        return out.filter { !skip.contains($0.id) }.sorted { $0.severity > $1.severity }
    }

    /// Chapters whose text differs from what was last mapped (or that were never mapped).
    static func unmapped(_ map: Roadmap, chapters: [String], hash: (String) -> String) -> [String] {
        chapters.filter { map.mapped[$0] != hash($0) }
    }
}

// MARK: - Mentions & unmapped names (offline, NaturalLanguage)

enum RoadmapText {
    /// For each entity node: chapter index → number of mentions of its title or aliases.
    static func mentions(_ map: Roadmap, chapters: [String], texts: (String) -> String) -> [String: [Int: Int]] {
        let entities = map.nodes.filter { $0.kind.isEntity }
        guard !entities.isEmpty else { return [:] }
        var patterns: [(String, NSRegularExpression)] = []
        for e in entities {
            // Case-sensitive (so "Will" doesn't match "will"), but "the Warden" also matches "The Warden".
            let names = e.names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count >= 2 }
            let alts = Set(names + names.map { $0.prefix(1).uppercased() + $0.dropFirst() }).sorted().map(NSRegularExpression.escapedPattern(for:))
            guard !alts.isEmpty, let re = try? NSRegularExpression(pattern: "\\b(?:\(alts.joined(separator: "|")))\\b", options: []) else { continue }
            patterns.append((e.id, re))
        }
        var out: [String: [Int: Int]] = [:]
        for (i, c) in chapters.enumerated() {
            let t = texts(c)
            let r = NSRange(location: 0, length: (t as NSString).length)
            for (id, re) in patterns {
                let n = re.numberOfMatches(in: t, range: r)
                if n > 0 { out[id, default: [:]][i] = n }
            }
        }
        return out
    }

    struct Candidate: Identifiable, Hashable {
        var id: String { name }
        var name: String
        var kind: RoadNodeKind
        var count: Int
        var firstChapter: String
    }

    /// Personal and place names that appear often in the chapters but are not on the roadmap yet.
    static func unmappedNames(_ map: Roadmap, chapters: [String], texts: (String) -> String, minCount: Int = 4) -> [Candidate] {
        let known = Set(map.nodes.flatMap { $0.names.map { $0.lowercased() } })
        var counts: [String: (RoadNodeKind, Int, String)] = [:]
        let tagger = NLTagger(tagSchemes: [.nameType])
        for c in chapters {
            let t = texts(c)
            tagger.string = t
            tagger.enumerateTags(in: t.startIndex..<t.endIndex, unit: .word, scheme: .nameType,
                                 options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, r in
                let kind: RoadNodeKind? = tag == .personalName ? .character : (tag == .placeName ? .place : nil)
                if let kind {
                    let name = String(t[r]).trimmingCharacters(in: .punctuationCharacters)
                    if name.count > 1, !known.contains(name.lowercased()) {
                        let prev = counts[name]
                        counts[name] = (prev?.0 ?? kind, (prev?.1 ?? 0) + 1, prev?.2 ?? c)
                    }
                }
                return true
            }
        }
        return counts.filter { $0.value.1 >= minCount }
            .map { Candidate(name: $0.key, kind: $0.value.0, count: $0.value.1, firstChapter: $0.value.2) }
            .sorted { $0.count > $1.count }
    }
}

// MARK: - Compact text version for Claude (and for the author to skim)

enum RoadmapDigest {
    static func markdown(_ map: Roadmap, chapters: [String], projectName: String, issues: [RoadIssue], name: (String) -> String) -> String {
        let idx = Dictionary(uniqueKeysWithValues: chapters.enumerated().map { ($1, $0) })
        let accepted = map.links.filter { !$0.isProposed }
        let byID = Dictionary(map.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func t(_ id: String) -> String { byID[id]?.title ?? id }
        var md = "# Story roadmap — \(projectName)\n\n"
        md += "_Generated by Margin from `.margin/roadmap.json`. Read this before writing or revising a chapter so the story doesn't drift; "
        md += "edit `roadmap.json`, not this file. Proposed (unaccepted) items are left out._\n\n"

        let cast = map.nodes.filter { $0.kind.isEntity && !$0.isProposed }
        if !cast.isEmpty {
            md += "## Cast, places, items, lore\n\n"
            // Current status = last status change in story order.
            var current: [String: String] = [:]
            let evs = map.nodes.filter { $0.kind == .event && !$0.isProposed }
                .sorted { (RoadmapChecker.time($0, idx) ?? 0) < (RoadmapChecker.time($1, idx) ?? 0) }
            for e in evs { for s in e.states ?? [] { current["\(s.entity).\(s.key)"] = s.value } }
            for k in RoadNodeKind.allCases where k.isEntity {
                for n in cast.filter({ $0.kind == k }).sorted(by: { $0.title < $1.title }) {
                    var line = "- **\(n.title)** `\(n.id)` (\(k.label.lowercased())"
                    if let a = n.aliases, !a.isEmpty { line += "; aka \(a.joined(separator: ", "))" }
                    line += ")"
                    let st = current.filter { $0.key.hasPrefix(n.id + ".") }.map { "\($0.key.dropFirst(n.id.count + 1))=\($0.value)" }.sorted()
                    if let s = n.status, !s.isEmpty, !st.contains(where: { $0.hasPrefix("status=") }) { line += " status=\(s)" }
                    if !st.isEmpty { line += " " + st.joined(separator: ", ") }
                    if !n.summary.isEmpty { line += " — \(n.summary)" }
                    md += line + "\n"
                }
            }
            md += "\n"
        }

        let threads = map.nodes.filter { $0.kind == .thread && !$0.isProposed }
        let open = threads.filter { th in (th.status ?? "open") == "open" && !accepted.contains(where: { l in l.kind == .paysOff && l.from == th.id }) }
        if !open.isEmpty {
            md += "## Open setups (must be paid off or deliberately dropped)\n\n"
            for th in open {
                let by = accepted.filter { $0.kind == .plants && $0.to == th.id }.map { t($0.from) }
                md += "- **\(th.title)** `\(th.id)`" + (th.summary.isEmpty ? "" : " — \(th.summary)") + (by.isEmpty ? "" : " _(set up by: \(by.joined(separator: "; ")))_") + "\n"
            }
            md += "\n"
        }

        md += "## Timeline of plot events\n\n"
        let grouped = Dictionary(grouping: map.nodes.filter { $0.kind == .event && !$0.isProposed }, by: { $0.chapter ?? "" })
        for c in chapters + [""] {
            guard let evs = grouped[c], !evs.isEmpty else { continue }
            md += "### \(c.isEmpty ? "No chapter" : name(c))\n"
            for e in evs.sorted(by: { (RoadmapChecker.time($0, idx) ?? 0) < (RoadmapChecker.time($1, idx) ?? 0) }) {
                md += "- `\(e.id)` **\(e.title)**"
                if let st = e.storyTime, !st.isEmpty { md += " [\(st)]" }
                if !e.summary.isEmpty { md += " — \(e.summary)" }
                let who = accepted.filter { $0.to == e.id && [.involves, .at, .uses].contains($0.kind) }.map { t($0.from) }
                if !who.isEmpty { md += " · with \(who.joined(separator: ", "))" }
                let because = accepted.filter { $0.to == e.id && $0.kind.isCausal }.map { "\($0.kind.label) by \(t($0.from))".replacingOccurrences(of: "causes by", with: "caused by").replacingOccurrences(of: "enables by", with: "enabled by").replacingOccurrences(of: "prevents by", with: "blocked by") }
                if !because.isEmpty { md += " · \(because.joined(separator: "; "))" }
                for s in e.states ?? [] { md += " · ⇒ \(t(s.entity)).\(s.key)=\(s.value)" }
                md += "\n"
            }
            md += "\n"
        }

        let real = issues.filter { $0.severity >= .warning }
        if !real.isEmpty {
            md += "## Continuity warnings\n\n" + real.map { "- \($0.text)" }.joined(separator: "\n") + "\n"
        }
        return md
    }
}
