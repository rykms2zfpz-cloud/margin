import XCTest
@testable import Margin

final class EbookTests: XCTestCase {
    let src = "# Chapter 1: The Quiet End\n\nThe *birds* went first.\n\nNot all at once.\n\n* * *\n\n> **[Kesh — Lv 412]**\n> HP 10\n\n## Later\n\n- one item\n\nLast line.\n"

    func items(_ d: EbookDoc) -> [EbookDoc.Item] { d.blocks.indices.map { .init(b: $0, same: true, md: "") } }

    func testUnchangedRoundTripIsByteForByte() {
        let d = EbookDoc(src)
        XCTAssertEqual(d.blocks.map(\.kind), [.para, .para, .scene, .box, .sub, .bullet, .para])
        XCTAssertEqual(d.rebuild(items(d)), src)
    }

    func testEditedParagraphAndSplit() {
        let d = EbookDoc(src)
        var it = items(d)
        it[1] = .init(b: 1, same: false, md: "Not all *at* once.")
        it.insert(.init(b: 1, same: false, md: "A new paragraph."), at: 2)   // Enter split: the clone carries the same b
        let out = d.rebuild(it)
        XCTAssertTrue(out.contains("The *birds* went first.\n\nNot all *at* once.\n\nA new paragraph.\n\n* * *"), out)
        XCTAssertTrue(out.hasSuffix("Last line.\n"))
        XCTAssertEqual(EbookDoc(out).blocks.count, 8)
    }

    func testDeletedParagraphDisappears() {
        let d = EbookDoc(src)
        var it = items(d); it[1] = .init(b: 1, same: false, md: "  ")
        XCTAssertFalse(d.rebuild(it).contains("Not all at once"))
    }

    func testOffsetsSkipMarkup() {
        let d = EbookDoc(src)
        let ns = src as NSString
        // "birds" is visible offset 4..9 in block 0; in the file it sits inside *…*.
        let s = d.sourceLocation(.init(b: 0, o: 4))!, e = d.sourceLocation(.init(b: 0, o: 9), end: true)!
        XCTAssertEqual(ns.substring(with: NSRange(location: s, length: e - s)), "birds")
        // Box: second line "HP 10" starts after "[Kesh — Lv 412]" + newline in the visible text.
        let line1 = "[Kesh — Lv 412]".utf16.count
        let h = d.sourceLocation(.init(b: 3, o: line1 + 1))!
        XCTAssertEqual(ns.substring(with: NSRange(location: h, length: 5)), "HP 10")
        // And back.
        let r = ns.range(of: "birds")
        XCTAssertEqual(d.point(at: r.location), .init(b: 0, o: 4))
        XCTAssertEqual(d.point(at: NSMaxRange(r), end: true), .init(b: 0, o: 9))
    }

    func testPageHTMLCarriesBlockIndices() {
        let h = EbookDoc(src).html(theme: BookTheme.named("classic"), settings: BookSettings(), path: "c.md")
        XCTAssertTrue(h.contains("data-b=\"0\""))
        XCTAssertTrue(h.contains("<div class=\"scene\" data-b=\"2\" contenteditable=\"false\">"))
        XCTAssertTrue(h.contains("<div class=\"box\" data-b=\"3\"><p><strong>[Kesh — Lv 412]</strong></p><p>HP 10</p></div>"))
        XCTAssertTrue(h.contains("contenteditable=\"false\""))
    }
}

import JavaScriptCore

@MainActor final class EbookScriptTests: XCTestCase {
    /// The page script must compile (a syntax error leaves the e-book view without pages, marks or editing).
    func testPageScriptCompiles() {
        for spread in [false, true] {
            let ctx = JSContext()!
            var err: String?
            ctx.exceptionHandler = { _, e in err = e?.toString() }
            let js = ProjectStore.ebookScript(spread: spread)
                .replacingOccurrences(of: "goFraction(START)", with: "goFraction(0)")
                .replacingOccurrences(of: "setMarks(MARKS)", with: "setMarks([{\"kind\":\"style\",\"a\":{\"b\":0,\"o\":0},\"z\":{\"b\":0,\"o\":3},\"note\":\"“x” → \\\"y\\\"\"}])")
            ctx.setObject(js, forKeyedSubscript: "src" as NSString)
            ctx.evaluateScript("new Function(src)")
            XCTAssertNil(err, "spread \(spread): \(err ?? "")")
        }
    }
}
