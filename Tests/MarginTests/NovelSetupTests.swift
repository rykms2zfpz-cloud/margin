import XCTest
@testable import Margin

@MainActor
final class NovelSetupTests: XCTestCase {
    func sample() -> NovelSetup {
        var s = NovelSetup(title: "Ghost Eater")
        s.set("core.logline", "A girl who eats ghosts must starve to save her city.")
        s.set("style.pov", "Close third person, past tense, British spelling")
        s.upsert(list: "characters", name: "Mira Vale", rename: nil, fields: ["role": "protagonist", "want": "to be full", "need": "to let go"])
        s.upsert(list: "characters", name: "The Warden", rename: nil, fields: ["role": "antagonist"])
        s.upsert(list: "terms", name: "Hollowing", rename: nil, fields: ["caps": "Hollowing", "meaning": "the hunger"])
        s.upsert(list: "arcs", name: "First Hunger", rename: nil, fields: ["question": "Will Mira eat her brother's ghost?", "climax": "Mira faces the Warden."])
        s.upsert(list: "chapters", name: "The Funeral", rename: nil, fields: ["pov": "Mira", "purpose": "Mira eats her first ghost", "beats": "1. funeral 2. hunger", "ending": "hook"])
        return s
    }

    func testRenderingFillsTemplatesAndBrief() throws {
        let store = ProjectStore()
        var s = sample()
        s.upsert(list: "threads", name: "Brother's ghost", rename: nil, fields: ["payoff": "Arc 1 climax"])
        let bible = SetupRender.render(.bible, template: try XCTUnwrap(store.templateText("Story Bible")), setup: s)
        XCTAssertTrue(bible.contains("- **Logline**: A girl who eats ghosts"))
        XCTAssertTrue(bible.contains("### Mira Vale"))
        XCTAssertFalse(bible.contains("### <Name>"))
        XCTAssertTrue(bible.contains("| Hollowing | Hollowing | the hunger | planning |"))
        XCTAssertTrue(bible.contains("- **POV & tense**: Close third"))
        let plan = SetupRender.render(.plan, template: try XCTUnwrap(store.templateText("Series Planning")), setup: s)
        XCTAssertTrue(plan.contains("### Arc 1 — First Hunger") && plan.contains("### Ch. 1 — The Funeral"))
        let brief = SetupRender.brief(s)
        XCTAssertTrue(brief.contains("**Mira Vale**") && brief.count < 4000)
    }

    func testPlanChecksCatchMistakes() {
        var s = sample()
        s.upsert(list: "cast", name: "Myra", rename: nil, fields: ["role": "friend"])                          // confusable with Mira
        s.upsert(list: "chapters", name: "The Market", rename: nil, fields: ["pov": "Tobias", "purpose": "x", "beats": "y", "ending": "z"])  // POV not in cast
        s.upsert(list: "threads", name: "The locked door", rename: nil, fields: ["payoff": "Arc 3"])           // only 1 arc
        s.set("targets.sentence", "20–8")                                                                       // backwards range
        let ids = s.issues.map(\.id)
        XCTAssertTrue(ids.contains { $0.hasPrefix("pov-The Market") })
        XCTAssertTrue(ids.contains { $0.hasPrefix("payoff-arc-") })
        XCTAssertTrue(ids.contains("target-targets.sentence"))
        XCTAssertTrue(ids.contains { $0.hasPrefix("confuse-") })
        // A warning the author keeps knowingly disappears; errors don't.
        let warn = s.issues.first { $0.severity == .warning }!
        s.accepted.append(warn.id)
        XCTAssertFalse(s.issues.contains { $0.id == warn.id })
        XCTAssertFalse(s.canFinish)
    }

    func testClaudeReplyAppliesAndFlagsBlock() throws {
        let store = ProjectStore()
        store.setup = NovelSetup(title: "T")
        let json = #"{"react":"Nice.","set":[{"key":"core.genre","value":"Dark fantasy"},{"key":"bogus","value":"x"}],"add":[{"list":"places","name":"Ashgate","fields":[{"key":"look","value":"Soot and bells"}]}],"next":{"topic":"spark","problem":"p","question":"q?","options":[{"title":"A","detail":"a"}]},"flags":[{"about":"core.genre","note":"Guessed dark — confirm?"}]}"#
        store.applySetupReply(try JSONDecoder().decode(SetupAI.Reply.self, from: Data(json.utf8)))
        let s = try XCTUnwrap(store.setup)
        XCTAssertEqual(s.value("core.genre"), "Dark fantasy")
        XCTAssertNil(s.values["bogus"])
        XCTAssertEqual(s.entries("places").first?.fields["look"], "Soot and bells")
        XCTAssertEqual(s.card?.question, "q?")
        XCTAssertTrue(s.issues.contains { $0.id.hasPrefix("cf-") && $0.severity == .error })
    }

    func testCanonScanFlagsTyposBannedAndPOV() {
        var c = Canon()
        c.names = ["Mira", "Warden", "Ashgate"]
        c.caps = ["hollowing": "Hollowing"]
        c.banned = ["suddenly"]
        c.thirdPerson = true
        c.flagNewNames = true
        let text = "Mira walked on. Later Mirra smiled at the hollowing, and suddenly I felt it. “I know,” she said."
        let msgs = Canon.scan(text, canon: c).map(\.message)
        XCTAssertTrue(msgs.contains { $0.contains("Mirra") && $0.contains("Mira") })
        XCTAssertTrue(msgs.contains { $0.contains("Hollowing") })
        XCTAssertTrue(msgs.contains { $0.contains("suddenly") })
        XCTAssertEqual(msgs.filter { $0.contains("POV") }.count, 1)   // the "I" in dialogue doesn't count
        // A new invented name is flagged once — unless an earlier chapter already established it.
        let t2 = "Mira met Quillon at dawn. Quillon smiled."
        XCTAssertEqual(Canon.scan(t2, canon: c).filter { $0.message.contains("Quillon") }.count, 1)
        XCTAssertTrue(Canon.scan(t2, canon: c, established: { $0 == "Quillon" }).isEmpty)
    }
}

@MainActor
final class NovelSetupFlowTests: XCTestCase {
    func testNewNovelPlansThenFinishesCoherently() throws {
        UserDefaults.standard.set(true, forKey: "noAutoReconcile")
        let lib = FileManager.default.temporaryDirectory.appendingPathComponent("margin-setup-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
        let oldLib = Library.folder
        Library.folder = lib
        defer { Library.folder = oldLib; try? FileManager.default.removeItem(at: lib) }

        let store = ProjectStore()
        store.startNewNovel(named: "Ghost Eater")
        let root = try XCTUnwrap(store.root)
        for sub in ["Chapters", "Reference Material", "Proofreading", "Upload"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(sub).path), sub)
        }
        XCTAssertEqual(store.settings.chapterFolder, "Chapters")
        var s = try XCTUnwrap(store.setup)
        XCTAssertFalse(s.done)

        // Fill everything the catalogue asks for.
        for f in SetupCatalog.fields { s.values[f.key] = "Decided \(f.title)." }
        s.values["targets.sentence"] = "10–16"; s.values["targets.oneliners"] = "30–45"
        s.values["targets.chapter"] = "2500–3500"; s.values["targets.dialogue"] = "35"
        s.values["world.power"] = "Eating a ghost costs one of her own memories."
        s.values["plan.turns"] = "Mira Vale and the Warden clash at Ashgate; Tomas Reed betrays her; the locked bell rings."
        func entry(_ l: String, _ name: String) -> SetupEntry {
            let list = SetupCatalog.list(l)!
            return SetupEntry(name: name, fields: Dictionary(uniqueKeysWithValues: list.fields.map { ($0.key, "x") }))
        }
        s.lists["characters"] = [entry("characters", "Mira Vale"), entry("characters", "The Warden")]
        s.lists["characters"]![0].fields["role"] = "protagonist"; s.lists["characters"]![1].fields["role"] = "antagonist"
        s.lists["cast"] = [entry("cast", "Tomas Reed"), entry("cast", "Old Henna")]
        s.lists["rules"] = [entry("rules", "Hunger rule"), entry("rules", "Pyre rule")]
        s.lists["places"] = [entry("places", "Ashgate"), entry("places", "The Pyres")]
        s.lists["threads"] = [entry("threads", "The locked bell"), entry("threads", "Henna's debt"), entry("threads", "The Warden's mask")]
        for i in s.lists["threads"]!.indices { s.lists["threads"]![i].fields["planted"] = "Ch. 1"; s.lists["threads"]![i].fields["payoff"] = "Arc 1 climax" }
        s.lists["arcs"] = [entry("arcs", "First Hunger")]
        s.lists["arcs"]![0].fields["climax"] = "Mira Vale faces the Warden at the Pyres; Old Henna pays her debt."
        s.lists["chapters"] = (1...5).map { entry("chapters", "Chapter \($0)") }
        for i in s.lists["chapters"]!.indices { s.lists["chapters"]![i].fields["pov"] = "Mira" }
        store.setup = s
        XCTAssertTrue(s.isComplete)
        XCTAssertEqual(s.issues.map(\.text), [])
        XCTAssertFalse(s.canFinish, "the coherence review must pass first")

        // A clean [REVIEW] reply marks it reviewed.
        store.lastSetupMessage = "[REVIEW]"
        store.applySetupReply(try JSONDecoder().decode(SetupAI.Reply.self, from: Data(#"{"react":"It holds.","next":{"topic":"format","problem":"p","question":"Anything to change?","options":[{"title":"No","detail":"Start writing"}]}}"#.utf8)))
        XCTAssertTrue(try XCTUnwrap(store.setup).canFinish)
        XCTAssertEqual(store.roadmap.nodes.filter { $0.origin == "planning" }.count, 11)
        XCTAssertEqual(store.roadmap.cards.count, 5)

        store.finishSetup()
        XCTAssertTrue(try XCTUnwrap(store.setup).done)
        XCTAssertTrue(store.roadmap.nodes.filter { $0.origin == "planning" }.allSatisfy { !$0.isProposed })
        let brief = try String(contentsOf: root.appendingPathComponent(".margin/brief.md"), encoding: .utf8)
        XCTAssertTrue(brief.contains("Mira Vale") && brief.contains("Hunger rule"))
        XCTAssertEqual(store.settings.sentenceMin, 10); XCTAssertEqual(store.settings.chapterMax, 3500)
        let bible = try String(contentsOf: root.appendingPathComponent("Story Bible.md"), encoding: .utf8)
        XCTAssertFalse(bible.contains("Open questions"))
        XCTAssertTrue(bible.contains("### Mira Vale"))

        // While writing: a typo of a canon name is flagged in the chapter.
        try "# One\n\nShe followed Mirra Vale into the smoke.".write(to: root.appendingPathComponent("Chapters/Chapter 001 - One.md"), atomically: true, encoding: .utf8)
        store.scanFiles()
        XCTAssertTrue(store.canonHits("Chapters/Chapter 001 - One.md").contains { $0.message.contains("Mirra") })
    }
}

@MainActor
final class CanonOnRealNovelTests: XCTestCase {
    /// Read-only: how noisy is the canon check on a real novel? (Runs only with MARGIN_TEST_NOVEL set.)
    func testCanonNoiseOnRealNovel() throws {
        guard let dir = ProcessInfo.processInfo.environment["MARGIN_TEST_NOVEL"] else { throw XCTSkip("set MARGIN_TEST_NOVEL") }
        let root = URL(fileURLWithPath: dir).deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent(".margin/roadmap.json"))
        let map = try JSONDecoder().decode(Roadmap.self, from: data)
        var c = Canon()
        c.names = Array(Set(map.nodes.filter { $0.kind.isEntity && !$0.isProposed }.flatMap(\.names)))
        let files = try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".md") }.sorted().prefix(15)
        var total = 0
        for f in files {
            let hits = Canon.scan(try String(contentsOfFile: dir + "/" + f, encoding: .utf8), canon: c)
            total += hits.count
            print("CANON \(f): \(hits.count) — " + hits.prefix(6).map(\.message).joined(separator: " | "))
        }
        print("CANON total \(total) in \(files.count) chapters, \(c.names.count) names")
    }
}

@MainActor
final class DeepPlanTests: XCTestCase {
    func testCompletePlanAddsTopicsAndChecksArcOrder() {
        var s = NovelSetup(title: "Long One")
        XCTAssertEqual(s.topics.count, 11)
        s.deep = true
        XCTAssertEqual(s.topics.count, 19)
        s.values["plan.arcCount"] = "4"
        XCTAssertEqual(s.minimum(SetupCatalog.list("arcs")!), 4)
        XCTAssertEqual(PlanCheck.arcNumbers("clues in Arc 1, arcs 2–3 and arc 5"), [1, 2, 3, 5])
        s.upsert(list: "characters", name: "Mira Vale", rename: nil, fields: ["role": "protagonist"])
        s.upsert(list: "characters", name: "Old Henna", rename: nil, fields: ["role": "mentor"])
        for (i, n) in ["Smoke", "Bells", "Ash", "Dawn"].enumerated() {
            s.upsert(list: "arcs", name: n, rename: nil, fields: ["question": "q", "goal": "g", "antagonist": "a", "climax": i == 3 ? "Old Henna leads the charge." : "c", "hook": "h"])
        }
        s.upsert(list: "mysteries", name: "The plague", rename: nil, fields: ["question": "Who?", "truth": "The Warden", "clues": "Arc 1, Arc 3", "reveal": "Arc 3"])
        s.upsert(list: "fates", name: "Henna's end", rename: nil, fields: ["who": "Old Henna", "arc": "Arc 2", "what": "dies holding the gate", "why": "w"])
        s.upsert(list: "fates", name: "Ghost", rename: nil, fields: ["who": "Tobias", "arc": "Arc 9", "what": "leaves", "why": "w"])
        s.upsert(list: "tiers", name: "Ember", rename: nil, fields: ["abilities": "a", "limit": "l", "arcs": "Arc 3"])
        s.upsert(list: "tiers", name: "Flame", rename: nil, fields: ["abilities": "a", "limit": "l", "arcs": "Arc 2"])
        let ids = Set(s.issues.map(\.id))
        XCTAssertTrue(ids.contains("my-late-The plague"))        // clue in the reveal arc
        XCTAssertTrue(ids.contains("fate-who-Ghost"))             // Tobias isn't in the cast
        XCTAssertTrue(ids.contains("fate-arc-Ghost"))             // Arc 9 doesn't exist
        XCTAssertTrue(ids.contains("fate-after-Henna's end-4"))   // dead in arc 2, leads in arc 4
        XCTAssertTrue(ids.contains("tier-order-Flame"))           // ladder goes backwards
        let plan = SetupRender.render(.plan, template: ProjectStore().templateText("Series Planning")!, setup: s)
        XCTAssertTrue(plan.contains("## 6. Complete series blueprint") && plan.contains("**The plague**"))
        XCTAssertTrue(SetupRender.brief(s).contains("truth = The Warden"))
    }
}
