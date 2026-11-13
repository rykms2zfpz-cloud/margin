import XCTest
import AppKit
@testable import Margin

final class EditorTests: XCTestCase {
    var novel: String { TestNovel.chapterFolder }

    func serialize(_ t: NSAttributedString, _ o: MarkdownRenderer.Output?) -> String {
        var c: [Int: String] = [:]
        return MarkdownSerializer.markdown(from: t, original: o, canonical: &c)
    }

    /// Opening a chapter in Write mode and saving without changes must give back the exact same file.
    func testEveryRealChapterRoundTripsByteForByte() throws {
        try TestNovel.requireNovel()
        let files = try FileManager.default.contentsOfDirectory(atPath: novel).filter { $0.hasSuffix(".md") }.sorted()
        XCTAssertGreaterThan(files.count, 10)
        var semanticFailures: [String] = []
        for f in files {
            let raw = try String(contentsOfFile: "\(novel)/\(f)", encoding: .utf8)
            let out = MarkdownRenderer.render(raw)
            XCTAssertEqual(serialize(out.text, out), raw, f)
            // Without the original (worst case), the rewritten Markdown must still render to the same text.
            let md = serialize(out.text, nil)
            if MarkdownRenderer.render(md).text.string != out.text.string { semanticFailures.append(f) }
        }
        XCTAssertEqual(semanticFailures, [], "Fresh serialization changed what readers see")
    }

    /// Editing one word only changes that paragraph in the file.
    func testEditTouchesOnlyItsParagraph() throws {
        let raw = "# One: Restless\n\nFirst *paragraph* here.\n\n* * *\n\n> **[CODEX — Notice]**\n>\n> Host: Ada\n\nSecond   paragraph, oddly  spaced.\n"
        let out = MarkdownRenderer.render(raw)
        let t = NSMutableAttributedString(attributedString: out.text)
        let r = (t.string as NSString).range(of: "here")
        t.replaceCharacters(in: r, with: "there")
        let md = serialize(t, out)
        XCTAssertEqual(md, raw.replacingOccurrences(of: "here.", with: "there."))
    }

    func testFormattingRoundTrip() {
        let raw = "Plain **bold** and *italic* and ***both*** text, a \\* star.\n"
        let out = MarkdownRenderer.render(raw)
        let md = serialize(out.text, nil)
        XCTAssertEqual(MarkdownRenderer.render(md).text.string, out.text.string)
        XCTAssertTrue(md.contains("**bold**") && md.contains("*italic*") && md.contains("\\*"), md)
        // Make a word bold in the editor.
        let t = NSMutableAttributedString(attributedString: out.text)
        let r = (t.string as NSString).range(of: "Plain")
        let f = t.attribute(.font, at: r.location, effectiveRange: nil) as! NSFont
        t.addAttribute(.font, value: NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask), range: r)
        XCTAssertTrue(serialize(t, out).hasPrefix("**Plain bold** and"), serialize(t, out))
    }

    func testNewParagraphsAndBlocks() {
        let out = MarkdownRenderer.render("Hello.\n")
        let t = NSMutableAttributedString(attributedString: out.text)
        t.append(NSAttributedString(string: "A heading\n", attributes: MarkdownRenderer.attributes(block: "h2", fontSize: 18)))
        t.append(NSAttributedString(string: MarkdownRenderer.sceneGlyph + "\n", attributes: MarkdownRenderer.attributes(block: "scene", fontSize: 18)))
        t.append(NSAttributedString(string: "Status: open\n", attributes: MarkdownRenderer.attributes(block: "quote", fontSize: 18)))
        t.append(NSAttributedString(string: MarkdownRenderer.bulletPrefix + "item\n", attributes: MarkdownRenderer.attributes(block: "bullet", fontSize: 18)))
        t.append(NSAttributedString(string: "# not a heading\n", attributes: MarkdownRenderer.attributes(block: "body", fontSize: 18)))
        XCTAssertEqual(serialize(t, out), "Hello.\n\n## A heading\n\n* * *\n\n> Status: open\n\n- item\n\n\\# not a heading\n")
    }

    func testStyleBaselineFindsAndLearns() throws {
        let b = try XCTUnwrap(StyleEngine.loadBaseline())
        XCTAssertGreaterThan(b.checks.count, 15)
        let text = "Suddenly I felt the the cold. She nodded her head. \"Fine,\" she smiled. He was very tired - so tired... I began to run."
        let hits = StyleEngine.scan(text, checks: b.checks)
        let ids = Set(hits.map(\.check))
        for id in ["suddenly", "filter-words", "repeated-word", "redundancies", "action-tags", "weak-intensifiers", "spaced-hyphen", "three-dots", "started-to"] {
            XCTAssertTrue(ids.contains(id), "missing \(id) in \(ids)")
        }
        XCTAssertEqual(hits.first { $0.check == "repeated-word" }?.replacement, "the")
        let fixed = "I felt the cold. She nodded. \"Fine,\" she smiled. He was very tired — so tired… I ran."
        let f = StyleEngine.fixedCounts(old: hits, new: StyleEngine.scan(fixed, checks: b.checks))
        XCTAssertEqual(f["repeated-word"], 1); XCTAssertEqual(f["redundancies"], 1); XCTAssertNil(f["filter-words"])
        // Learning: ignoring a check many times pushes it below the display threshold.
        let c = b.checks.first { $0.id == "passive" }!
        var proj = StyleLearning(); proj.stats["passive"] = StyleStat(fixed: 0, ignored: 12)
        XCTAssertFalse(StyleEngine.isActive(c, global: StyleLearning(), project: proj))
        var g = StyleLearning(); g.stats["passive"] = StyleStat(fixed: 20, ignored: 0)
        XCTAssertGreaterThan(StyleEngine.weight(c, global: g, project: StyleLearning()), 0.8)
    }

    func testProselintPairsOfferFixes() throws {
        let b = try XCTUnwrap(StyleEngine.loadBaseline())
        let hits = StyleEngine.scan("It was adequate enough. The consensus held.", checks: b.checks.filter { $0.id == "redundant-pairs" })
        XCTAssertEqual(hits.first?.replacement, "adequate", "\(hits)")
        XCTAssertGreaterThan(b.checks.first { $0.id == "stock-phrases" }?.phrases?.count ?? 0, 500)
    }

    func testEchoesIgnoreNamesAndStopWords() {
        let hits = StyleEngine.echoes("The silver blade caught the light. Bran lifted the silver chalice. Bran smiled.", window: 40, names: ["kael"], check: "echo")
        XCTAssertEqual(hits.map(\.matched), ["silver"])
    }

    func testSearchReplaceWithRegexTemplate() throws {
        var o = SearchOptions(); o.regex = true
        let re = try XCTUnwrap(ProjectSearch.regex("(\\w+) of the night", o))
        let t = "Dark of the night. dead of the night"
        let hits = ProjectSearch.find(re, path: "x", text: t)
        XCTAssertEqual(hits.count, 2)
        XCTAssertEqual(ProjectSearch.replace(hits, in: t, with: "$1 night", re: re, regexMode: true), "Dark night. dead night")
    }

    func testDiffMarksChanges() {
        let r = DiffRenderer.attributed(old: "The cold wind blew.", new: "The bitter wind blew hard.")
        XCTAssertEqual(r.added, 2); XCTAssertEqual(r.removed, 1)
    }

    func testEPUBIsValidZip() throws {
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("margin-test.epub")
        try EPUBBuilder.write(.init(title: "T & T", author: "A", chapters: [("One", EPUBBuilder.xhtml("<p>Hi<br>there</p>", title: "One"))], cover: nil), to: dest)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip"); p.arguments = ["-l", dest.path]
        let pipe = Pipe(); p.standardOutput = pipe; try p.run(); p.waitUntilExit()
        let list = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(p.terminationStatus, 0)
        let firstEntry = list.components(separatedBy: "\n").first { $0.contains("mimetype") || $0.contains("META-INF") || $0.contains("OEBPS") }
        XCTAssertTrue(firstEntry?.contains("mimetype") ?? false, "mimetype must be the first entry")
        XCTAssertTrue(list.contains("OEBPS/ch0001.xhtml") && list.contains("OEBPS/nav.xhtml"))
    }
}

final class StyleNoiseTests: XCTestCase {
    /// The baseline must stay usable on real prose: a handful of flags per hundred words, not a wall of underlines.
    func testFlagDensityOnRealChapters() throws {
        try TestNovel.requireNovel()
        let dir = TestNovel.chapterFolder
        let b = try XCTUnwrap(StyleEngine.loadBaseline())
        let files = try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".md") }.sorted().prefix(10)
        var total = 0, words = 0
        var byCheck: [String: Int] = [:]
        for f in files {
            let t = try String(contentsOfFile: "\(dir)/\(f)", encoding: .utf8)
            let hits = StyleEngine.scan(t, checks: b.checks)
            total += hits.count; words += wordCount(t)
            for h in hits { byCheck[h.check, default: 0] += 1 }
        }
        print("STYLE DENSITY", String(format: "%.2f per 100 words", Double(total) * 100 / Double(words)), byCheck.sorted { $0.value > $1.value })
        XCTAssertLessThan(Double(total) * 100 / Double(words), 3.0)
    }
}
