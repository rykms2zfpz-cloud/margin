import XCTest
@testable import Margin

/// 0.5.0: roadmap shelf layout, US/UK spelling, the lean writing packet, roadmap-add.json, proposal review, e-book preview.
@MainActor
final class WriterTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("margin-writer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Chapters"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".margin"), withIntermediateDirectories: true)
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        UserDefaults.standard.removeObject(forKey: "lastProject")
    }

    func write(_ rel: String, _ s: String) throws { try s.write(to: dir.appendingPathComponent(rel), atomically: true, encoding: .utf8) }

    // MARK: Layout

    func testPlannedNodesGoOnAShelfNotATower() {
        var m = Roadmap()
        for i in 0..<30 { m.nodes.append(RoadNode(id: "lore\(i)", kind: .lore, title: "Rule \(i)")) }
        for i in 0..<12 { m.nodes.append(RoadNode(id: "ch\(i)", kind: .character, title: "Person \(i)")) }
        m.nodes.append(RoadNode(id: "ev", kind: .event, title: "Opening", chapter: "C/1.md"))
        RoadLayout.autoPlace(&m, chapters: ["C/1.md"])
        let shelf = m.nodes.filter { $0.kind.isEntity }
        XCTAssertTrue(shelf.allSatisfy { ($0.x ?? 0) < 0 }, "unanchored cast sits left of chapter 1")
        XCTAssertLessThanOrEqual(Set(shelf.map { $0.y ?? 0 }).count, RoadLayout.shelfRows, "no column taller than the shelf")
        XCTAssertGreaterThan(Set(shelf.map { $0.x ?? 0 }).count, 4)
        XCTAssertEqual(m.node("ev")?.x, 0)
        // Characters and lore never share a shelf column.
        let loreX = Set(m.nodes.filter { $0.kind == .lore }.map { $0.x! }), charX = Set(m.nodes.filter { $0.kind == .character }.map { $0.x! })
        XCTAssertTrue(loreX.isDisjoint(with: charX))
        // No two nodes overlap.
        let rects = m.nodes.map { CGRect(x: $0.x!, y: $0.y!, width: RoadLayout.width, height: RoadLayout.height($0)) }
        for i in rects.indices { for j in rects.indices where j > i { XCTAssertFalse(rects[i].intersects(rects[j]), "\(m.nodes[i].id) overlaps \(m.nodes[j].id)") } }
    }

    func testTowerFromThePlanningSessionIsRelaidOnce() throws {
        try write("Chapters/Chapter 001 - One.md", "# One\n\nKesh walked.\n")
        var m = Roadmap()
        var y = 0.0
        for i in 0..<20 { m.nodes.append(RoadNode(id: "l\(i)", kind: .lore, title: "Rule \(i)", x: 0, y: y, origin: "planning", proposed: false)); y += 150 }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try enc.encode(m).write(to: dir.appendingPathComponent(".margin/roadmap.json"))
        try JSONEncoder().encode(m.nodes.map(\.id)).write(to: dir.appendingPathComponent(".margin/history/roadmap-seen.json").creatingParent())
        let store = ProjectStore(); store.open(dir)
        XCTAssertFalse(RoadLayout.isTower(store.roadmap))
        XCTAssertTrue(store.roadmap.nodes.allSatisfy { ($0.x ?? 0) < 0 })
        XCTAssertTrue(store.roadmap.nodes.allSatisfy { !$0.isProposed }, "re-layout doesn't turn accepted nodes into proposals")
    }

    // MARK: Spelling

    func testVariantDetection() {
        XCTAssertEqual(SpellingVariant.detect("First person, past tense, narrated by Kesh. US spelling (armor, color)."), .us)
        XCTAssertEqual(SpellingVariant.detect("Close third. British spelling throughout."), .uk)
        XCTAssertNil(SpellingVariant.detect("Close third, past."))
    }

    func testUSNovelFixesBritishSlipsButKeepsNamesAndSoftWords() {
        let t = "The grey hazel had no colour left. Her armour, honoured and centred, sat in the Greywood. She travelled whilst Grey watched."
        let (fixed, n) = Spelling.fix(t, variant: .us, keep: ["grey"])
        XCTAssertTrue(fixed.contains("The grey hazel"), "a canon word is never touched")
        XCTAssertTrue(fixed.contains("no color left"))
        XCTAssertTrue(fixed.contains("Her armor, honored and centered"))
        XCTAssertTrue(fixed.contains("Greywood"))
        XCTAssertTrue(fixed.contains("traveled"))
        XCTAssertTrue(fixed.contains("whilst"), "taste words are flagged, not changed")
        XCTAssertEqual(n, 5)
        XCTAssertTrue(Spelling.scan(t, variant: .us).contains { $0.word == "whilst" && $0.soft })
        let (caps, _) = Spelling.fix("COLOUR. Colour.", variant: .us)
        XCTAssertEqual(caps, "COLOR. Color.")
    }

    func testBritishNovelLeavesAmbiguousAndOxfordSpellingsAlone() {
        let t = "The color of the story was gray. She would realize it at the center, check the tire, and analyze the program."
        let (fixed, _) = Spelling.fix(t, variant: .uk)
        XCTAssertTrue(fixed.contains("colour") && fixed.contains("grey") && fixed.contains("centre"))
        XCTAssertTrue(fixed.contains("story") && fixed.contains("check") && fixed.contains("tire") && fixed.contains("program"))
        XCTAssertTrue(fixed.contains("realize"), "-ize is Oxford spelling")
        XCTAssertTrue(fixed.contains("analyse"))
        XCTAssertFalse(Spelling.ukToUS.keys.contains("analyses"), "plural of analysis is not a verb")
    }

    func testCanonCheckShowsSpellingAndFixIsOneStep() throws {
        try write("Chapters/Chapter 001 - One.md", "# One\n\nThe colour of grey armour.\n")
        try write("Style Guide.md", "# Style\n\nUS spelling (color, armor).\n")
        let store = ProjectStore(); store.open(dir)
        XCTAssertEqual(store.spellingVariant, .us)
        let p = "Chapters/Chapter 001 - One.md"
        XCTAssertEqual(store.spellingHits(p).count, 3)
        XCTAssertEqual(store.fixSpelling(p), 3)
        XCTAssertEqual(store.diskText(p), "# One\n\nThe color of gray armor.\n")
        XCTAssertTrue(store.versions.contains { $0.path == p && $0.kind == "spelling" })
    }

    // MARK: Packet

    func testBriefIsTrimmedToTheCurrentArc() {
        let brief = """
        # X — writing brief

        ## Core
        - Logline: a kit.

        ## Plan
        - Starts: spring.
        - Arc 1 — Arc 1: First: \(String(repeating: "one ", count: 100))
        - Arc 2 — Arc 2: Second: \(String(repeating: "two ", count: 100))
        - Arc 3 — Arc 3: Third: \(String(repeating: "three ", count: 100))
        - Arc 9 — Arc 9: Ninth: \(String(repeating: "nine ", count: 100))

        ## Series blueprint (author's eyes only — never reveal early)
        - Fate: Hesk, Arc 9 — \(String(repeating: "dies ", count: 100))
        - Fate: Grub, Arc 2 — \(String(repeating: "lives ", count: 100))
        """
        let t = ClaudeWriter.trimBrief(brief, arc: 1)
        XCTAssertTrue(t.contains(String(repeating: "two ", count: 100)), "next arc in full")
        XCTAssertFalse(t.contains(String(repeating: "nine ", count: 50)), "far arcs by name only")
        XCTAssertTrue(t.contains("Arc 9: Ninth"))
        XCTAssertTrue(t.contains(String(repeating: "lives ", count: 60)))
        XCTAssertFalse(t.contains(String(repeating: "dies ", count: 50)))
        XCTAssertLessThan(t.count, brief.count - 900)
    }

    func testArcFromSpans() {
        let spans = ["Chapters 1–~33 (Book 1)", "", "", ""]
        XCTAssertEqual(ClaudeWriter.arc(forChapter: 2, spans: spans), 1)
        XCTAssertEqual(ClaudeWriter.arc(forChapter: 34, spans: spans), 2)
        XCTAssertEqual(ClaudeWriter.arc(forChapter: 70, spans: spans), 3)
        XCTAssertEqual(ClaudeWriter.arc(forChapter: 900, spans: spans), 4, "never past the last arc")
    }

    func testLeanArgumentsSkipPluginsAndSettings() {
        let a = ClaudeWriter.arguments(prompt: "hi", variant: .us)
        XCTAssertTrue(a.contains("--strict-mcp-config"))
        XCTAssertTrue(a.contains("--disable-slash-commands"))
        XCTAssertEqual(a[a.firstIndex(of: "--setting-sources")! + 1], "")
        XCTAssertEqual(a[a.firstIndex(of: "--tools")! + 1], "Read,Edit,MultiEdit,Write,Glob,Grep")
        XCTAssertTrue(a[a.firstIndex(of: "--system-prompt")! + 1].contains("US English"))
    }

    func testNextChapterPathFollowsThePattern() throws {
        try write("Chapters/Chapter 001 - Chapter 1: The Quiet End.md", "# Chapter 1: The Quiet End\n\nText.\n")
        let store = ProjectStore(); store.open(dir)
        XCTAssertEqual(store.nextChapterPath(title: "Chapter 2: Wet Darkness"), "Chapters/Chapter 002 - Chapter 2: Wet Darkness.md")
        let packet = store.writingPacket(nextPath: "Chapters/Chapter 002 - X.md", card: nil, authorBrief: "She wakes.")
        XCTAssertTrue(packet.contains("She wakes."))
        XCTAssertTrue(packet.contains("End of the previous chapter"))
    }

    // MARK: roadmap-add.json

    func testRoadmapAdditionsMergeAsProposals() throws {
        let p = "Chapters/Chapter 001 - One.md"
        try write(p, "# One\n\nKesh found the eye-stone in the ruin.\n")
        let store = ProjectStore(); store.open(dir)
        store.addRoadNode(.character, title: "Kesh")
        let kesh = store.roadmap.nodes.first { $0.title == "Kesh" }!.id
        store.roadmap.cards = [PlanCard(id: "card-1", title: "One")]
        store.saveRoadmap()
        try write(".margin/roadmap-add.json", """
        {"nodes": [{"id": "ev-found", "kind": "event", "title": "Finds the eye-stone", "chapter": "\(p)", "anchor": {"quote": "found the eye-stone"}, "comment": "Why?"},
                   {"id": "\(kesh)", "comment": "Her age isn't fixed."},
                   {"broken": true}],
         "links": [{"from": "\(kesh)", "to": "ev-found", "kind": "involves"}, {"from": "nope", "to": "ev-found", "kind": "causes"}],
         "mapped": ["\(p)"], "cardsDone": ["card-1"]}
        """)
        store.importRoadmapAdditions()
        let ev = store.roadmap.node("ev-found")
        XCTAssertEqual(ev?.isProposed, true)
        XCTAssertNotNil(ev?.x)
        XCTAssertFalse(ev?.anchor?.prefix.isEmpty ?? true, "anchor completed from the text")
        XCTAssertEqual(store.roadmap.links.filter(\.isProposed).count, 1, "wires to unknown nodes are dropped")
        XCTAssertTrue(store.roadmap.node(kesh)?.comment?.contains("age") ?? false)
        XCTAssertFalse(store.roadmap.node(kesh)?.isProposed ?? true, "a comment doesn't reopen an accepted node")
        XCTAssertNotNil(store.roadmap.mapped[p])
        XCTAssertTrue(store.roadmap.cards.isEmpty)
        XCTAssertTrue(store.roadReviewOpen)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent(".margin/roadmap-add.json"), encoding: .utf8), "{}")
    }

    // MARK: Review

    func testSimilarNodesAndMerge() throws {
        try write("Chapters/Chapter 001 - One.md", "# One\n\nText.\n")
        let store = ProjectStore(); store.open(dir)
        let grey = store.addRoadNode(.place, title: "The Greywood")
        let ev = store.addRoadNode(.event, title: "Walk", chapter: "Chapters/Chapter 001 - One.md")
        store.roadmap.nodes.append(RoadNode(id: "pl-new", kind: .place, title: "Greywood", origin: "claude", proposed: true))
        store.roadmap.links.append(RoadLink(id: "l-x", from: "pl-new", to: ev, kind: .at, origin: "claude", proposed: true))
        store.saveRoadmap()
        let n = store.roadmap.node("pl-new")!
        XCTAssertEqual(store.similarRoadNodes(to: n).first?.id, grey)
        XCTAssertEqual(store.roadProposals.first, .node("pl-new"))
        store.mergeRoadNode("pl-new", into: grey)
        XCTAssertNil(store.roadmap.node("pl-new"))
        XCTAssertEqual(store.roadmap.node(grey)?.aliases, ["Greywood"])
        XCTAssertTrue(store.roadmap.links.contains { $0.from == grey && $0.to == ev })
    }

    // MARK: Preview

    func testModesSwitchAndEbookHTML() throws {
        let p = "Chapters/Chapter 001 - One.md"
        try write(p, "# One: The Start\n\nThe *birds* went first.\n\n* * *\n\n> [Status]\n")
        let store = ProjectStore(); store.open(dir)
        store.openTab(p)
        store.setMode(.preview)
        XCTAssertEqual(store.mode(p), .preview)
        store.togglePreview()
        XCTAssertEqual(store.mode(p), .reader)
        store.setMode(.source); store.setMode(.preview); store.toggleMode()
        XCTAssertEqual(store.mode(p), .source, "⌘E from the preview returns to the mode you came from")
        let html = store.ebookPage(p, paper: .night, fontSize: 18, spread: true)
        XCTAssertTrue(html.contains("<em>birds</em>") || html.contains("<i>birds</i>"))
        XCTAssertTrue(html.contains("class=\"box\""))
        XCTAssertTrue(html.contains("#151515"))
    }
}

extension URL {
    func creatingParent() -> URL {
        try? FileManager.default.createDirectory(at: deletingLastPathComponent(), withIntermediateDirectories: true)
        return self
    }
}

final class POVTests: XCTestCase {
    func testMainNarrationPOV() {
        XCTAssertFalse(Canon.isThirdPerson("First person, past tense, narrated by Kesh. Interludes and any side POVs are in close third, past."))
        XCTAssertTrue(Canon.isThirdPerson("Close third, past tense."))
        XCTAssertFalse(Canon.isThirdPerson("First person, present."))
    }
}
