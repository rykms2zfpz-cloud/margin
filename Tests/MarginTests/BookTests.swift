import XCTest
import PDFKit
@testable import Margin

final class BookTests: XCTestCase {
    func testChapterHeadingsAndNumbers() {
        XCTAssertEqual(BookText.number("Forty-Six"), 46)
        XCTAssertEqual(BookText.words(46), "Forty-Six")
        let c = BookText.parse("# Forty-Six: The Trestle\n\nHe ran.\n\n* * *\n\n> **[CODEX]**\n> Host: Ada\n", path: "x", numberStyle: "words")
        XCTAssertEqual(c.label, "Chapter Forty-Six"); XCTAssertEqual(c.title, "The Trestle")
        XCTAssertEqual(c.blocks, [.para("He ran."), .scene, .box(["**[CODEX]**", "Host: Ada"])])
        XCTAssertEqual(BookText.parse("# Prologue: The Dial\n\nx", path: "x", numberStyle: "words").label, "Prologue")
        XCTAssertEqual(BookText.html("*Restless*, it said. **Very.**"), "<em>Restless</em>, it said. <strong>Very.</strong>")
        // Drop cap only on the chapter's first paragraph; text after a scene break keeps its first letter.
        var st = BookSettings(); st.theme = "classic"
        let ch = BookText.parse("# One: Restless\n\nMy father taught me.\n\n* * *\n\nI came to on my back.\n", path: "x", numberStyle: "words")
        let (text, drop) = PrintBook(settings: st, chapters: [ch], backMatter: []).body(ch)
        XCTAssertEqual(drop, "M")
        XCTAssertTrue(text.string.contains("I CAME TO") || text.string.contains("I CAME"), text.string)
        let html = BookEPUB.chapterHTML(ch, theme: .named("classic"), s: st)
        XCTAssertEqual(html.components(separatedBy: "class=\"drop\"").count, 2, html)
    }

    /// Builds the whole novel as print PDF + EPUB in every theme (only when the novel is on this Mac).
    func testFullNovelBuilds() throws {
        try TestNovel.requireNovel()
        let dir = TestNovel.chapterFolder
        let files = try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".md") }.sorted()
        let chapters = try files.map { BookText.parse(try String(contentsOfFile: "\(dir)/\($0)", encoding: .utf8), path: $0, numberStyle: "words") }
        let out = ProcessInfo.processInfo.environment["MARGIN_TEST_OUT"] ?? NSTemporaryDirectory()
        for theme in BookTheme.all {
            var s = BookSettings(); s.title = "Test Novel"; s.subtitle = "Book One"; s.author = "Test Author"
            s.dedication = "For everyone who reads at night."; s.theme = theme.id; s.aboutAuthor = "x"
            let t0 = Date()
            let b = PrintBook(settings: s, chapters: chapters, backMatter: [])
            b.layout()
            let url = URL(fileURLWithPath: out).appendingPathComponent("book-\(theme.id).pdf")
            XCTAssertTrue(b.render(to: url))
            let r = b.result(seconds: Date().timeIntervalSince(t0))
            let pdf = try XCTUnwrap(PDFDocument(url: url))
            print("BOOK \(theme.id): \(r.pages) pages, gutter \(r.gutterInches) in, \(String(format: "%.1f", r.seconds)) s, toc[3]=\(r.toc[min(3, r.toc.count - 1)])")
            XCTAssertEqual(pdf.pageCount, r.pages)
            XCTAssertEqual(pdf.page(at: 0)!.bounds(for: .mediaBox).width, 360, accuracy: 0.5)   // 5 in
            XCTAssertGreaterThan(r.pages, 200)
            // Every chapter starts on a right-hand (odd) page.
            for (_, page) in r.toc { XCTAssertEqual((page + b.firstNumberedPage) % 2, 1) }
            let epub = URL(fileURLWithPath: out).appendingPathComponent("book-\(theme.id).epub")
            try BookEPUB.write(settings: s, chapters: chapters, back: [], cover: nil, to: epub)
            XCTAssertTrue(FileManager.default.fileExists(atPath: epub.path))
        }
    }
}
