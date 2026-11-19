import XCTest
@testable import Margin

/// The continuity review: offline recommendations, snoozing, re-anchoring, and accepting every pick at once.
@MainActor
final class ContinuityAdvisorTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("margin-advisor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Chapters"), withIntermediateDirectories: true)
        let texts = [
            "# One\n\nMira ran through the gate and escaped the soldiers.\n",
            "# Two\n\nKael fell in the snow. He was dead before dawn.\n",
            "# Three\n\nTwo years earlier, the soldiers had ambushed the caravan at the pass.\n\nAt the funeral Mira remembered Kael laughing.\n",
        ]
        for (i, t) in ["One", "Two", "Three"].enumerated() {
            try texts[i].write(to: dir.appendingPathComponent("Chapters/Chapter 00\(i + 1) - \(t).md"), atomically: true, encoding: .utf8)
        }
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        UserDefaults.standard.removeObject(forKey: "lastProject")
    }

    func open() -> ProjectStore { let s = ProjectStore(); s.open(dir); return s }

    /// "ambush" (ch 3, told as a flashback) causes "escape" (ch 1).
    func orderStore() -> ProjectStore {
        let s = open(), ch = s.chapterPaths
        s.roadmap.nodes = [RoadNode(id: "ambush", kind: .event, title: "Ambush", chapter: ch[2], anchor: Anchor(quote: "ambushed the caravan", prefix: "", suffix: "", hint: 0), origin: "author", proposed: false),
                           RoadNode(id: "escape", kind: .event, title: "Escape", chapter: ch[0], origin: "author", proposed: false)]
        s.roadmap.links = [RoadLink(id: "w", from: "ambush", to: "escape", kind: .causes, origin: "author", proposed: false)]
        s.saveRoadmap()
        return s
    }

    func testFlashbackCueGivesAConfidentRecommendation() {
        let s = orderStore()
        let issue = s.blockingIssues.first { $0.id == "order-w" }!
        let rec = s.offlineRec(issue)
        XCTAssertEqual(rec?.fix, "flashback")
        XCTAssertEqual(rec?.unsure, false)
        XCTAssertTrue(rec?.why.contains("Two years earlier") ?? false, rec?.why ?? "")
    }

    func testNoCueLeavesItToClaude() throws {
        try "# Three\n\nThe soldiers ambushed the caravan at the pass.\n".write(to: dir.appendingPathComponent("Chapters/Chapter 003 - Three.md"), atomically: true, encoding: .utf8)
        let s = orderStore()
        XCTAssertNil(s.offlineRec(s.blockingIssues.first { $0.id == "order-w" }!))
    }

    func testRememberedCharacterIsNotTakingPart() {
        let s = open(), ch = s.chapterPaths
        s.roadmap.nodes = [
            RoadNode(id: "kael", kind: .character, title: "Kael", origin: "author", proposed: false),
            RoadNode(id: "fall", kind: .event, title: "Kael falls", chapter: ch[1], states: [StateChange(entity: "kael", key: "status", value: "dead")], origin: "author", proposed: false),
            RoadNode(id: "funeral", kind: .event, title: "Funeral", chapter: ch[2], anchor: Anchor(quote: "At the funeral", prefix: "", suffix: "", hint: 0), origin: "author", proposed: false),
        ]
        s.roadmap.links = [RoadLink(id: "k", from: "kael", to: "funeral", kind: .involves, origin: "author", proposed: false)]
        s.saveRoadmap()
        let issue = s.blockingIssues.first { $0.id.hasPrefix("status-") }!
        XCTAssertEqual(s.offlineRec(issue)?.fix, "notthere")
    }

    func testAcceptingRecommendationsClearsTheGate() {
        let s = orderStore()
        s.refreshRecs(askClaude: false)
        let picks = s.blockingIssues.compactMap { i in s.issueRecs[i.id].map { (issue: i.id, fix: $0.fix) } }
        XCTAssertEqual(picks.count, 1)
        XCTAssertEqual(s.applyReview(picks), 1)
        XCTAssertTrue(s.blockingIssues.isEmpty)
    }

    func testSnoozeHidesUntilTheNovelGrows() {
        let s = orderStore()
        s.ignoreIssue("order-w@2")       // 3 chapters > 2: shows again
        XCTAssertEqual(s.blockingIssues.count, 1)
        s.roadmap.ignored = ["order-w@5"]; s.saveRoadmap()
        XCTAssertTrue(s.blockingIssues.isEmpty)
    }

    func testRewordedPassageIsReanchored() {
        let s = open(), ch = s.chapterPaths
        s.roadmap.nodes = [RoadNode(id: "esc", kind: .event, title: "Escape", chapter: ch[0],
                                    anchor: Anchor(quote: "Mira ran through the old gate and escaped all the soldiers.", prefix: "", suffix: "", hint: 0),
                                    origin: "author", proposed: false)]
        s.saveRoadmap()
        guard let issue = s.blockingIssues.first(where: { $0.id == "anchor-esc" }) else { return XCTFail("expected an anchor issue") }
        XCTAssertEqual(s.offlineRec(issue)?.fix, "reanchor")
        s.applyReview([(issue: issue.id, fix: "reanchor")])
        XCTAssertFalse(s.blockingIssues.contains { $0.id == "anchor-esc" })
    }
}
