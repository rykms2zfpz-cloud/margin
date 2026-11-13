import Foundation
import XCTest

/// Tests that run against a real novel read its location from the environment, so no personal path is ever
/// part of the code. Set MARGIN_TEST_NOVEL to a folder of chapter .md files (and optionally MARGIN_TEST_PDF
/// to a marked-up proofreading PDF); otherwise those tests are skipped.
enum TestNovel {
    static var chapterFolder: String { ProcessInfo.processInfo.environment["MARGIN_TEST_NOVEL"] ?? "" }
    static var available: Bool { !chapterFolder.isEmpty && FileManager.default.fileExists(atPath: chapterFolder) }
    static func chapterFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: chapterFolder).filter { $0.hasSuffix(".md") }.sorted().map { "\(chapterFolder)/\($0)" }
    }
    static func requireNovel() throws { try XCTSkipUnless(available, "Set MARGIN_TEST_NOVEL to a folder of chapters to run this test") }
}
