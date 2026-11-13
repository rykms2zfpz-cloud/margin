import XCTest
@testable import Margin

@MainActor
final class PlanningTests: XCTestCase {
    func testOldRoadmapFilesStillLoadAndPlanRoundTrips() throws {
        let old = #"{"nodes":[{"id":"e1","kind":"event","title":"x"}],"links":[]}"#
        let m = try JSONDecoder().decode(Roadmap.self, from: Data(old.utf8))
        XCTAssertTrue(m.cards.isEmpty && m.chapters.isEmpty)
        var r = Roadmap()
        r.chapters["C/1.md"] = ChapterMeta(synopsis: "She wakes restless.", beat: "catalyst")
        r.cards = [PlanCard(title: "The trestle", synopsis: "A fight on the bridge.", order: 1)]
        let back = try JSONDecoder().decode(Roadmap.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back.chapters["C/1.md"]?.beat, "catalyst")
        XCTAssertEqual(back.cards.first?.title, "The trestle")
        // Claude-written cards may be minimal.
        let minimal = try JSONDecoder().decode(Roadmap.self, from: Data(#"{"cards":[{"id":"c1"}]}"#.utf8))
        XCTAssertEqual(minimal.cards.first?.title, "Untitled")
    }

    func testCardsReorderAndBeats() {
        UserDefaults.standard.set(true, forKey: "noAutoReconcile")
        let s = ProjectStore()
        let a = s.addCard(title: "A"), b = s.addCard(title: "B"), c = s.addCard(title: "C")
        s.moveCard(c, before: a)
        XCTAssertEqual(s.planCardsSorted.map(\.title), ["C", "A", "B"])
        s.setBeat(.card(b), "midpoint")
        XCTAssertEqual(s.items(onBeat: "midpoint"), [.card(b)])
        XCTAssertTrue(s.planDigest.contains("1. **C**"))
        XCTAssertTrue(BeatTemplate.all.allSatisfy { t in t.beats.map(\.at) == t.beats.map(\.at).sorted() })
        XCTAssertEqual(BeatTemplate.named("savethecat").beats.count, 15)
    }
}
