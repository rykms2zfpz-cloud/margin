import XCTest
@testable import Margin

final class CoreTests: XCTestCase {
    var chapter: String { (try? TestNovel.chapterFiles().first) ?? "" }

    func testRendererStripsMarkersAndMapsBack() throws {
        let raw = "# One: Restless\n\n*Restless*, it said. **Very.**\n\n* * *\n\n> **[CODEX — Notice]**\n"
        let out = MarkdownRenderer.render(raw)
        let s = out.text.string
        XCTAssertFalse(s.contains("*"))
        XCTAssertTrue(s.contains("Restless, it said. Very."))
        let r = (s as NSString).range(of: "it said")
        let rawR = out.rawRange(fromRendered: r)
        XCTAssertEqual((raw as NSString).substring(with: rawR), "it said")
        XCTAssertEqual(out.renderedRange(fromRaw: rawR), r)
        // Selection across an italic marker maps back to raw text incl. marker
        let r2 = (s as NSString).range(of: "Restless, it")
        XCTAssertEqual((raw as NSString).substring(with: out.rawRange(fromRendered: r2)), "Restless*, it")
    }

    func testRealChapterRenders() throws {
        try TestNovel.requireNovel()
        let raw = try String(contentsOfFile: chapter, encoding: .utf8)
        let t0 = Date()
        let out = MarkdownRenderer.render(raw)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 1.0)
        XCTAssertEqual(out.map.count, out.text.length + 1)
        XCTAssertFalse(out.text.string.isEmpty)
    }

    func testAnchorSurvivesEdits() {
        let a = "The cold wind. The cold sea." as NSString
        let anc = Anchor.make(range: a.range(of: "cold sea"), in: a)
        let edited = "Today the cold wind blew. The cold sea." as NSString
        let r = anc.resolve(in: edited)!
        XCTAssertEqual(edited.substring(with: r), "cold sea")
    }

    func testRules() {
        let rule = Rule(id: "t", description: "", find: "\\bby the (Monday|Thursday)\\b", replace: "by $1", mode: .suggest)
        let text = "I'll be back by the Thursday. By the Monday, sure."
        let hits = RuleEngine.scan(rule, path: "x", text: text)
        XCTAssertEqual(hits.count, 2)
        XCTAssertEqual(hits[1].replacement, "By Monday")
        XCTAssertEqual(RuleEngine.apply(hits, to: text), "I'll be back by Thursday. By Monday, sure.")
    }

    func testSimilarUsesLemmas() {
        let texts = ["a": "She glanced at him. Then another glance. They were glancing."]
        let idx = ["a": Lemmatizer.tokens(texts["a"]!)]
        let hits = SimilarFinder.find(query: "glance", in: idx, texts: texts)
        XCTAssertGreaterThanOrEqual(hits.count, 2, "\(hits.map(\.context))")
    }

    func testEditLearner() {
        let p = EditLearner.pairs(old: "He began to run fast.\n\nShe stayed.", new: "He ran fast.\n\nShe stayed.")
        XCTAssertEqual(p.first?.0, "began to run")
        XCTAssertEqual(p.first?.1, "ran")
    }

    func testVoiceStats() throws {
        try TestNovel.requireNovel()
        let st = VoiceStats.compute(try String(contentsOfFile: chapter, encoding: .utf8))
        print("VOICE", st)
        XCTAssertGreaterThan(st.words, 1000)
    }
}
