import XCTest
import AppKit
@testable import Margin

/// Fixes for bug classes other writing apps shipped in 2025–26 (Scrivener, Ulysses, Plottr release notes).
@MainActor
final class HardeningTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("margin-hard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Chapters"), withIntermediateDirectories: true)
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        UserDefaults.standard.removeObject(forKey: "lastProject")
    }

    /// Like Ulysses 39's "settings reset on launch": a .margin file Margin can't decode is kept, not overwritten.
    func testUndecodableJSONIsBackedUpBeforeDefaults() throws {
        try "# One\n\nText.\n".write(to: dir.appendingPathComponent("Chapters/Chapter 001 - One.md"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".margin"), withIntermediateDirectories: true)
        try "[{\"broken\": ".write(to: dir.appendingPathComponent(".margin/annotations.json"), atomically: true, encoding: .utf8)
        let store = ProjectStore(); store.open(dir)
        let kept = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent(".margin").path).filter { $0.hasPrefix("annotations.unreadable-") }
        XCTAssertEqual(kept.count, 1)
    }

    /// A chapter saved by another editor in Windows-1252 opens with its text instead of as an empty chapter.
    func testNonUTF8ChapterIsReadNotBlank() throws {
        let u = dir.appendingPathComponent("Chapters/Chapter 001 - One.md")
        try "# Café\n\nShe said “no”.\n".data(using: .windowsCP1252)!.write(to: u)
        let store = ProjectStore(); store.open(dir)
        XCTAssertTrue(store.text("Chapters/Chapter 001 - One.md").contains("Café"))
        XCTAssertFalse(store.isUnreadable("Chapters/Chapter 001 - One.md"))
    }

    /// AppleDouble files (`._Chapter.md` on external drives / Dropbox) are not chapters; evicted iCloud files are.
    func testHiddenFilesAndICloudPlaceholders() throws {
        try "# One\n".write(to: dir.appendingPathComponent("Chapters/Chapter 001 - One.md"), atomically: true, encoding: .utf8)
        try Data([0, 5, 22, 7]).write(to: dir.appendingPathComponent("Chapters/._Chapter 001 - One.md"))
        try Data().write(to: dir.appendingPathComponent("Chapters/.Chapter 002 - Two.md.icloud"))
        let store = ProjectStore(); store.open(dir)
        XCTAssertEqual(store.chapters.map(\.path), ["Chapters/Chapter 001 - One.md", "Chapters/Chapter 002 - Two.md"])
        // The evicted one is not blank-and-editable: it's waiting for iCloud, and a save is refused.
        XCTAssertNil(store.readDisk("Chapters/Chapter 002 - Two.md"))
        store.drafts["Chapters/Chapter 002 - Two.md"] = "Typed while offline."
        store.save("Chapters/Chapter 002 - Two.md")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Chapters/Chapter 002 - Two.md").path))
        XCTAssertEqual(store.drafts["Chapters/Chapter 002 - Two.md"], "Typed while offline.")
    }

    /// Like Plottr's "extra whitespace and newlines when pasting from Word": pasted rich text keeps only bold/italic.
    func testPasteFromWebKeepsItalicDropsJunk() {
        let store = ProjectStore()
        let pane = TextPane(store: store, path: "x.md", mode: .reader)
        let c = pane.makeCoordinator()
        let tv = MarginTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        tv.delegate = c; c.textView = tv
        tv.sanitizePaste = { c.sanitizedPaste($0) }
        let out = MarkdownRenderer.render("Start.\n")
        c.original = out; c.mapping = out
        tv.textStorage?.setAttributedString(out.text)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))

        let html = "<p style='font-family:Georgia;color:red'>  One <i>two</i>&nbsp;three.</p><p></p><p><a href='https://x'>Four</a>.</p><br><br>"
        let pasted = NSAttributedString(html: Data(html.utf8), documentAttributes: nil)!
        let pb = NSPasteboard(name: .init("margin-test-\(UUID().uuidString)"))
        pb.clearContents(); pb.writeObjects([pasted])
        XCTAssertTrue(tv.readSelection(from: pb, type: .rtf))
        c.flushPending()
        XCTAssertEqual(store.drafts["x.md"], "Start.\n\nOne *two* three.\n\nFour.\n")
        // Images can't go into a Markdown chapter.
        pb.clearContents(); pb.setData(Data([1, 2, 3]), forType: .png)
        XCTAssertFalse(tv.readSelection(from: pb, type: .png))
    }
}

@MainActor
final class UpdaterTests: XCTestCase {
    func testVersionOrdering() {
        XCTAssertTrue(Updater.isNewer("0.3.0", than: "0.2.0"))
        XCTAssertTrue(Updater.isNewer("0.10.0", than: "0.9.9"))
        XCTAssertTrue(Updater.isNewer("1.0", than: "0.99.1"))
        XCTAssertFalse(Updater.isNewer("0.3", than: "0.3.0"))
        XCTAssertFalse(Updater.isNewer("0.2.9", than: "0.3.0"))
    }
    func testDoesNotUpdateOutsideTheInstalledApp() {
        XCTAssertFalse(Updater.shared.canUpdate)   // the test runner is not Margin.app
    }
}

@MainActor
final class NovelRootTests: XCTestCase {
    /// Choosing the chapter folder opens the novel around it, so its notes and rules stay visible.
    func testChapterFolderOpensTheNovel() throws {
        let fm = FileManager.default
        let novel = fm.temporaryDirectory.appendingPathComponent("margin-root-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: novel); UserDefaults.standard.removeObject(forKey: "lastProject") }
        let chapters = novel.appendingPathComponent("v2 Chapters")
        try fm.createDirectory(at: chapters, withIntermediateDirectories: true)
        try fm.createDirectory(at: novel.appendingPathComponent(".margin"), withIntermediateDirectories: true)
        try "# One\n".write(to: chapters.appendingPathComponent("Chapter 001 - One.md"), atomically: true, encoding: .utf8)
        try "{\"chapterFolder\": \"v2 Chapters\"}".write(to: novel.appendingPathComponent(".margin/settings.json"), atomically: true, encoding: .utf8)
        // A stray .margin inside the chapter folder (README + first-seen copies only) doesn't count as a novel.
        try fm.createDirectory(at: chapters.appendingPathComponent(".margin/history"), withIntermediateDirectories: true)

        XCTAssertEqual(ProjectStore.novelRoot(for: chapters).standardizedFileURL.path, novel.standardizedFileURL.path)
        let store = ProjectStore(); store.open(chapters)
        XCTAssertEqual(store.root?.standardizedFileURL.path, novel.standardizedFileURL.path)
        XCTAssertEqual(store.chapters.map(\.path), ["v2 Chapters/Chapter 001 - One.md"])
        // A novel without Margin data above it opens as chosen.
        XCTAssertEqual(ProjectStore.novelRoot(for: novel).path, novel.path)
    }
}
