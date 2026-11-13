import XCTest
@testable import Margin

final class ProofreadTests: XCTestCase {
    func testReadsTypedMarksAndHandwritingFromRealPDF() throws {
        let pdf = ProcessInfo.processInfo.environment["MARGIN_TEST_PDF"] ?? ""
        try XCTSkipIf(pdf.isEmpty || !FileManager.default.fileExists(atPath: pdf), "Set MARGIN_TEST_PDF to a marked-up proofreading PDF")
        let url = URL(fileURLWithPath: pdf)
        let marks = PDFProofreading.extract(url)
        let strikes = marks.filter { $0.kind == .strike }, hand = marks.filter { $0.kind == .handwriting }
        print("MARKS strikes=\(strikes.count) notes=\(marks.filter { $0.kind == .note }.count) handwriting=\(hand.count)")
        for h in hand.prefix(40) { print("HAND p\(h.page): \(h.note)") }
        for (f, t) in PDFProofreading.replacements(marks) { print("PAIR \(f) -> \(t)") }
        XCTAssertFalse(marks.isEmpty, "expected annotations in the PDF")
    }
}
