import XCTest
@testable import Margin

/// The continuity popups: each fix really clears the problem, and the write gate sees what's left.
@MainActor
final class RoadmapFixTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("margin-fix-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Chapters"), withIntermediateDirectories: true)
        for (i, t) in ["One", "Two", "Three"].enumerated() {
            try "# \(t)\n\nText.\n".write(to: dir.appendingPathComponent("Chapters/Chapter 00\(i + 1) - \(t).md"), atomically: true, encoding: .utf8)
        }
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        UserDefaults.standard.removeObject(forKey: "lastProject")
    }

    /// "ambush" (ch 3) causes "escape" (ch 1): an effect-before-cause error.
    func store() -> ProjectStore {
        let s = ProjectStore(); s.open(dir)
        let ch = s.chapterPaths
        s.roadmap.nodes = [RoadNode(id: "ambush", kind: .event, title: "Ambush", chapter: ch[2], origin: "author", proposed: false),
                           RoadNode(id: "escape", kind: .event, title: "Escape", chapter: ch[0], origin: "author", proposed: false)]
        s.roadmap.links = [RoadLink(id: "w", from: "ambush", to: "escape", kind: .causes, origin: "author", proposed: false)]
        s.saveRoadmap()
        return s
    }

    func apply(_ fixID: String, _ s: ProjectStore) {
        let issue = s.blockingIssues.first { $0.id.hasPrefix("order-") }!
        s.fixes(for: issue).first { $0.id == fixID }!.apply()
    }

    func testEveryOrderFixClearsTheProblem() {
        for fix in ["flashback", "later", "reverse", "unwire", "ignore"] {
            let s = store()
            XCTAssertEqual(s.blockingIssues.count, 1, fix)
            apply(fix, s)
            XCTAssertTrue(s.blockingIssues.isEmpty, "\(fix) should clear the problem")
        }
    }

    func testIgnoreSurvivesReopening() {
        let s = store()
        apply("ignore", s)
        let again = ProjectStore(); again.open(dir)
        XCTAssertTrue(again.blockingIssues.isEmpty)
        XCTAssertEqual(again.roadmap.ignored.count, 1)
    }
}
