import XCTest
@testable import Margin

final class RoadmapTests: XCTestCase {
    let chapters = ["C/Chapter 001 - One.md", "C/Chapter 002 - Two.md", "C/Chapter 003 - Three.md"]

    func node(_ id: String, _ kind: RoadNodeKind, _ ch: Int?, states: [StateChange]? = nil, status: String? = nil) -> RoadNode {
        RoadNode(id: id, kind: kind, title: id, chapter: ch.map { chapters[$0] }, status: status, states: states, origin: "author", proposed: false)
    }
    func link(_ f: String, _ t: String, _ k: RoadLinkKind, proposed: Bool = false) -> RoadLink {
        RoadLink(id: "\(f)>\(t)", from: f, to: t, kind: k, origin: "author", proposed: proposed)
    }
    func check(_ m: Roadmap, texts: [String: String] = [:], settings: RoadmapChecker.Settings = .init()) -> [RoadIssue] {
        RoadmapChecker.check(m, chapters: chapters, texts: { texts[$0] ?? "" }, settings: settings)
    }

    func testSameChapterPassageOrderIsNotStoryOrder() {
        // A flashback inside one chapter: the cause is quoted further down the page than its effect.
        var m = Roadmap()
        var cause = node("flashback", .event, 0); cause.anchor = Anchor(quote: "x", prefix: "", suffix: "", hint: 5000)
        var effect = node("rite", .event, 0); effect.anchor = Anchor(quote: "y", prefix: "", suffix: "", hint: 100)
        m.nodes = [cause, effect]
        m.links = [link("flashback", "rite", .causes)]
        XCTAssertFalse(check(m).contains { $0.id.hasPrefix("order-") })
        // A flashback with a small order and an unordered present-day event in the same chapter: not comparable.
        m.nodes[0].order = 0.2
        XCTAssertFalse(check(m).contains { $0.id.hasPrefix("order-") })
        // Explicit story orders on both still count.
        m.nodes[0].order = 0.9; m.nodes[1].order = 0.5
        XCTAssertTrue(check(m).contains { $0.id.hasPrefix("order-") && $0.link == "flashback>rite" })
    }

    func testIgnoredIssuesStayHidden() {
        var m = Roadmap()
        m.nodes = [node("ambush", .event, 2), node("escape", .event, 0)]
        m.links = [link("ambush", "escape", .causes)]
        let id = check(m).first { $0.id.hasPrefix("order-") }!.id
        m.ignored = [id]
        XCTAssertFalse(check(m).contains { $0.id == id })
    }

    func testEffectBeforeCauseIsFlaggedUnlessFlashback() {
        var m = Roadmap()
        m.nodes = [node("ambush", .event, 2), node("escape", .event, 0)]
        m.links = [link("ambush", "escape", .causes)]
        XCTAssertTrue(check(m).contains { $0.id.hasPrefix("order-") && $0.severity == .error })
        m.nodes[0].order = -0.5   // the ambush is a flashback that really happened before chapter 1
        XCTAssertFalse(check(m).contains { $0.id.hasPrefix("order-") })
    }

    func testDeadCharacterTakingPartIsFlagged() {
        var m = Roadmap()
        m.nodes = [node("bran", .character, nil), node("duel", .event, 0, states: [StateChange(entity: "bran", key: "status", value: "dead")]),
                   node("feast", .event, 2)]
        m.links = [link("bran", "duel", .involves), link("bran", "feast", .involves), link("duel", "feast", .causes)]
        let issues = check(m)
        XCTAssertEqual(issues.filter { $0.id.hasPrefix("status-") }.count, 1, "\(issues)")
        XCTAssertTrue(issues.first { $0.id.hasPrefix("status-") }!.nodes.contains("feast"))
        // A later event that brings him back clears it.
        m.nodes.append(node("revival", .event, 1, states: [StateChange(entity: "bran", key: "status", value: "alive")]))
        XCTAssertFalse(check(m).contains { $0.id.hasPrefix("status-") })
    }

    func testProposedItemsAreNotTrustedByTheChecker() {
        var m = Roadmap()
        m.nodes = [node("ambush", .event, 2), node("escape", .event, 0)]
        m.links = [link("ambush", "escape", .causes, proposed: true)]
        XCTAssertFalse(check(m).contains { $0.id.hasPrefix("order-") })
    }

    func testOpenSetupsAndPayoffOrder() {
        var m = Roadmap()
        m.nodes = [node("gun", .event, 2), node("thread", .thread, nil, status: "open"), node("shot", .event, 0)]
        m.links = [link("gun", "thread", .plants), link("thread", "shot", .paysOff)]
        XCTAssertTrue(check(m).contains { $0.id.hasPrefix("payoff-") })
        m.links.removeLast()
        var s = RoadmapChecker.Settings(); s.threadWarnAfter = 0
        XCTAssertTrue(check(m, settings: s).contains { $0.id.hasPrefix("thread-") && $0.forClaude })
        m.nodes[1].status = "dropped"
        XCTAssertFalse(check(m, settings: s).contains { $0.id.hasPrefix("thread-") })
    }

    func testChangedPassageIsFlagged() {
        var m = Roadmap()
        let text = "Ada drew the blade and cut the rope." as NSString
        var n = node("cut", .event, 1)
        n.anchor = Anchor.make(range: text.range(of: "cut the rope"), in: text)
        m.nodes = [n]
        XCTAssertFalse(check(m, texts: [chapters[1]: text as String]).contains { $0.id.hasPrefix("anchor-") })
        XCTAssertTrue(check(m, texts: [chapters[1]: "Ada sheathed the blade."]).contains { $0.id.hasPrefix("anchor-") })
    }

    func testUnseenNodesFromClaudeBecomeProposals() {
        var m = Roadmap()
        m.nodes = [node("old", .event, 0), RoadNode(id: "new", kind: .event, title: "new", proposed: false)]
        m.links = [link("old", "new", .causes)]
        m.markUnseenAsProposed(seen: ["old"])
        XCTAssertFalse(m.node("old")!.isProposed)
        XCTAssertTrue(m.node("new")!.isProposed, "Claude can't skip review by writing proposed: false")
        XCTAssertEqual(m.node("new")!.origin, "claude")
        XCTAssertTrue(m.links[0].isProposed)
    }

    func testAutoPlaceUsesChapterColumnsAndCastBand() {
        var m = Roadmap()
        m.nodes = [node("a", .event, 0), node("b", .event, 2), node("b2", .event, 2), node("bran", .character, 2)]
        RoadLayout.autoPlace(&m, chapters: chapters)
        XCTAssertEqual(m.node("a")!.x, 0)
        XCTAssertEqual(m.node("b")!.x, 2 * RoadLayout.column)
        XCTAssertGreaterThan(m.node("b2")!.y!, m.node("b")!.y! + RoadLayout.height(m.node("b")!) - 1)
        XCTAssertLessThan(m.node("bran")!.y!, 0)
    }

    func testMentionsAndDigest() {
        var m = Roadmap()
        var bran = node("bran", .character, nil); bran.title = "Bran"; bran.aliases = ["the Warden"]
        m.nodes = [bran, node("duel", .event, 1, states: [StateChange(entity: "bran", key: "status", value: "dead")]), node("t", .thread, nil, status: "open")]
        m.links = [link("bran", "duel", .involves), link("duel", "t", .plants)]
        let texts = [chapters[0]: "Bran laughed. The Warden waited.", chapters[2]: "Nobody spoke of Branen."]
        let men = RoadmapText.mentions(m, chapters: chapters, texts: { texts[$0] ?? "" })
        XCTAssertEqual(men["bran"], [0: 2])
        let md = RoadmapDigest.markdown(m, chapters: chapters, projectName: "Test", issues: [], name: { $0 })
        XCTAssertTrue(md.contains("**Bran** `bran` (character; aka the Warden) status=dead"), md)
        XCTAssertTrue(md.contains("## Open setups"))
        XCTAssertTrue(md.contains("`duel` **duel**"))
    }

    func testRoadmapJSONRoundTripsAndToleratesMissingFields() throws {
        let json = #"{"nodes":[{"id":"e1","kind":"event","title":"Ambush"}],"links":[{"id":"l1","from":"e1","to":"x","kind":"causes"}],"mapped":{}}"#
        var m = try JSONDecoder().decode(Roadmap.self, from: Data(json.utf8))
        m.prune()
        XCTAssertEqual(m.nodes.count, 1)
        XCTAssertTrue(m.links.isEmpty, "links to missing nodes are dropped")
    }
}
