import XCTest
@testable import Margin

final class FeatureTests: XCTestCase {
    var novel: String { TestNovel.chapterFolder }

    func testExportMatchesPlatformFormat() {
        let raw = "# One: Restless\n\n*Restless*, it said. **Very.**\n\n* * *\n\n> **[CODEX — Notice]**\n>\n> **Host:** Ada\n> **Tier:** 1\n>\n> *Unstable.*\n\nAfter."
        let c = PlatformExporter.convert(raw, settings: ExportSettings())
        XCTAssertEqual(c.title, "One: Restless")
        XCTAssertTrue(c.html.contains("<p><em>Restless</em>, it said. <strong>Very.</strong></p>"), c.html)
        XCTAssertTrue(c.html.contains("<p style=\"text-align:center;\">* * *</p>"))
        XCTAssertTrue(c.html.contains("<table border=\"1\""))
        XCTAssertTrue(c.html.contains("<p><strong>Host:</strong> Ada<br><strong>Tier:</strong> 1</p>"), c.html)
        XCTAssertTrue(c.html.contains("<p><em>Unstable.</em></p></td>"))
        XCTAssertFalse(c.html.contains("One: Restless"))
    }

    func testVoiceProfileAndDrift() throws {
        try TestNovel.requireNovel()
        let files = try TestNovel.chapterFiles()
        try XCTSkipIf(files.count < 5, "needs at least 5 chapters")
        let chapters = files[1...3].map { URL(fileURLWithPath: $0) }
        let t0 = Date()
        let p = VoiceAnalyzer.profile(name: "test", sources: chapters)
        print("PROFILE", p.pov, p.tense, p.spelling, p.words, String(format: "%.1fs", Date().timeIntervalSince(t0)))
        for m in p.metrics { print("  ", m.label, String(format: "%.2f", m.value)) }
        XCTAssertFalse(p.pov.isEmpty)
        let own = try String(contentsOfFile: files[4], encoding: .utf8)
        let d = VoiceAnalyzer.drift(path: "4", raw: own, against: p)
        print("DRIFT same author", d.score, d.rows.filter { !$0.ok }.map(\.label))
        XCTAssertGreaterThan(d.score, 70)
        let third = String(repeating: "He walked to the window and he looked out at the sea, which was grey and endless, and he thought about her for a long time while the rain fell softly on the glass and the lamps were lit one by one along the harbour wall. ", count: 60)
        let d2 = VoiceAnalyzer.drift(path: "x", raw: third, against: p)
        print("DRIFT other", d2.score, d2.povMismatch ?? "")
        XCTAssertLessThan(d2.score, d.score)
        XCTAssertNotNil(d2.povMismatch)
    }

    func testEpubReading() throws {
        try TestNovel.requireNovel()
        let dir = (novel as NSString).deletingLastPathComponent + "/Reference Material"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: dir), "no Reference Material folder next to the chapters")
        guard let f = try FileManager.default.contentsOfDirectory(atPath: dir).first(where: { $0.hasSuffix(".epub") }) else { return }
        let t = VoiceAnalyzer.readSource(URL(fileURLWithPath: "\(dir)/\(f)"))
        print("EPUB chars", t.count)
        XCTAssertGreaterThan(t.count, 10_000)
        XCTAssertFalse(t.contains("<p"))
    }
}
