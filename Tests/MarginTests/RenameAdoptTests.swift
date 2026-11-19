import XCTest
@testable import Margin

final class ChapterNameTests: XCTestCase {
    func testParts() {
        XCTAssertEqual(ChapterName.parts("Chapter 015 - Chapter 15: Back Trail.md").lead, "Chapter 015 - Chapter 15: ")
        XCTAssertEqual(ChapterName.parts("Chapter 015 - Chapter 15: Back Trail.md").title, "Back Trail")
        XCTAssertEqual(ChapterName.parts("Chapter 079 - Untitled.md").lead, "Chapter 079 - ")
        XCTAssertEqual(ChapterName.parts("Chapter 003.md").lead, "Chapter 003 - ")
        XCTAssertEqual(ChapterName.parts("Story Bible.md").title, "Story Bible")
    }

    func testRetitle() {
        XCTAssertEqual(ChapterName.retitled("# Chapter 15: Back Trail\n\nText", old: "Back Trail", new: "Cold Trail"), "# Chapter 15: Cold Trail\n\nText")
        XCTAssertEqual(ChapterName.retitled("# Untitled\n\n", old: "Untitled", new: "Teeth"), "# Teeth\n\n")
        XCTAssertNil(ChapterName.retitled("# Something else\n\n", old: "Back Trail", new: "Cold Trail"))
        XCTAssertNil(ChapterName.retitled("No heading", old: "A", new: "B"))
    }

    func testPairRenames() {
        let m = ChapterName.pairRenames(vanished: ["C/Chapter 002 - A.md"], appeared: ["C/Chapter 002 - B.md"],
                                        vanishedHash: { _ in "x" }, appearedHash: { _ in "y" })
        XCTAssertEqual(m, ["C/Chapter 002 - A.md": "C/Chapter 002 - B.md"])
        let byHash = ChapterName.pairRenames(vanished: ["C/a.md", "C/b.md"], appeared: ["C/c.md", "C/d.md"],
                                             vanishedHash: { $0 == "C/a.md" ? "1" : "2" }, appearedHash: { $0 == "C/d.md" ? "1" : "3" })
        XCTAssertEqual(byHash, ["C/a.md": "C/d.md"])
        // Different chapter numbers and different text: not a rename.
        XCTAssertTrue(ChapterName.pairRenames(vanished: ["C/Chapter 002 - A.md"], appeared: ["C/Chapter 003 - A.md"],
                                              vanishedHash: { _ in "x" }, appearedHash: { _ in "y" }).isEmpty)
    }

    func testRewriteJSON() {
        let json = #"{"path" : "Chapters\/Chapter 001 - A.md", "other": "Chapters/Chapter 001 - A.md", "x": "Chapters/Chapter 001 - A.md.bak"}"#
        let out = ChapterName.rewrite(json, ["Chapters/Chapter 001 - A.md": "Chapters/Chapter 001 - B.md"], json: true)
        XCTAssertTrue(out.contains(#""Chapters\/Chapter 001 - B.md""#))
        XCTAssertTrue(out.contains(#""other": "Chapters/Chapter 001 - B.md""#))
        XCTAssertTrue(out.contains("A.md.bak"))
    }

    func testSpeakableKeepsLength() {
        let s = "# Title\n\n**Bold** and *it*.\n\n* * *\n\n> System: on"
        let out = NarratorVoices.speakable(s)
        XCTAssertEqual((out as NSString).length, (s as NSString).length)
        XCTAssertFalse(out.contains("*")); XCTAssertFalse(out.contains("#"))
        XCTAssertTrue(out.contains("Bold"))
    }

    func testAdoptTitles() {
        XCTAssertEqual(AdoptNormalizer.title(fileName: "Chapter 001 - Chapter 1: The Quiet End.md", text: "No heading"), "The Quiet End")
        XCTAssertEqual(AdoptNormalizer.title(fileName: "x.md", text: "# Chapter 4: The Beetle\n\nText"), "The Beetle")
        XCTAssertEqual(AdoptNormalizer.standardName(7, title: "Status / Check"), "Chapter 007 - Status - Check.md")
        XCTAssertEqual(AdoptNormalizer.standardName(10, title: "Side", suffix: "b"), "Chapter 010b - Side.md")
    }
}

@MainActor
final class RenameAdoptStoreTests: XCTestCase {
    func novel(setup: Bool) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("margin-ren-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: dir.appendingPathComponent("Chapters"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dir.appendingPathComponent(".margin"), withIntermediateDirectories: true)
        try "# Chapter 1: One\n\nAlpha beta gamma.\n".write(to: dir.appendingPathComponent("Chapters/Chapter 001 - Chapter 1: One.md"), atomically: true, encoding: .utf8)
        try "Second chapter text.\r\nMore.\r\n".write(to: dir.appendingPathComponent("Chapters/2 Two.md"), atomically: true, encoding: .utf8)
        if setup {
            var s = NovelSetup(title: "T"); s.done = true
            try JSONEncoder().encode(s).write(to: dir.appendingPathComponent(".margin/setup.json"))
        }
        return dir
    }

    func testRenameMovesNotesHistoryAndRoadmap() throws {
        let dir = try novel(setup: true); defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProjectStore(); store.open(dir)
        let old = "Chapters/Chapter 001 - Chapter 1: One.md"
        store.openTab(old)
        let ns = store.text(old) as NSString
        store.annotations.append(Annotation(path: old, kind: .note, anchor: Anchor.make(range: ns.range(of: "beta"), in: ns), note: "n"))
        store.saveAnnotations()
        store.addRoadNode(.event, title: "Something", chapter: old)
        store.markPosted(old)
        store.renameDoc(old, to: "The First", updateHeading: true)
        let new = "Chapters/Chapter 001 - Chapter 1: The First.md"
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent(new).path))
        XCTAssertTrue(store.chapters.contains { $0.path == new })
        XCTAssertEqual(store.annotations.first?.path, new)
        XCTAssertTrue(store.roadmap.nodes.contains { $0.chapter == new })
        XCTAssertNotNil(store.schedule.posted[new])
        XCTAssertTrue(store.versions(for: new).count >= 2)
        XCTAssertTrue(store.text(new).hasPrefix("# Chapter 1: The First"))
        XCTAssertEqual(store.activePath, new)
    }

    func testFinderRenameIsAdopted() throws {
        let dir = try novel(setup: true); defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProjectStore(); store.open(dir)
        let old = "Chapters/Chapter 001 - Chapter 1: One.md"
        store.openTab(old)
        let ns = store.text(old) as NSString
        store.annotations.append(Annotation(path: old, kind: .strike, anchor: Anchor.make(range: ns.range(of: "gamma"), in: ns)))
        store.saveAnnotations()
        try FileManager.default.moveItem(at: dir.appendingPathComponent(old), to: dir.appendingPathComponent("Chapters/Chapter 001 - Renamed.md"))
        store.refreshOnActivate()
        XCTAssertEqual(store.annotations.first?.path, "Chapters/Chapter 001 - Renamed.md")
        XCTAssertEqual(store.activePath, "Chapters/Chapter 001 - Renamed.md")
        XCTAssertFalse(store.text("Chapters/Chapter 001 - Renamed.md").isEmpty)
    }

    func testExistingNovelStartsAdoptedPlanning() throws {
        let dir = try novel(setup: false); defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProjectStore(); store.open(dir)
        XCTAssertEqual(store.setup?.adopted, true)
        XCTAssertEqual(store.setup?.chapterOffset, 2)
        let msg = store.adoptMessage(note: "Keep the ending.")
        XCTAssertTrue(msg.contains("[ADOPT]")); XCTAssertTrue(msg.contains("Alpha beta")); XCTAssertTrue(msg.contains("Keep the ending."))
        // Standardisation: the unnumbered-pattern file gets the standard name, a heading and Mac line breaks.
        let steps = store.adoptSteps
        XCTAssertTrue(steps.contains { if case .rename(_, let to) = $0.kind { return to == "Chapters/Chapter 002 - Two.md" }; return false })
        XCTAssertTrue(steps.contains { if case .lineEndings = $0.kind { return true }; return false })
        store.applyAdoptSteps(steps)
        // Already in the standard pattern: left alone.
        XCTAssertTrue(store.chapters.contains { $0.path == "Chapters/Chapter 001 - Chapter 1: One.md" })
        XCTAssertTrue(store.chapters.contains { $0.path == "Chapters/Chapter 002 - Two.md" })
        let two = store.text("Chapters/Chapter 002 - Two.md")
        XCTAssertTrue(two.hasPrefix("# Two")); XCTAssertFalse(two.contains("\r"))
        XCTAssertTrue(store.adoptSteps.isEmpty)
        // The author's documents aren't written while planning.
        store.saveSetup()
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Story Bible.md").path))
        store.pausePlanning(true)
        XCTAssertEqual(store.load(NovelSetup.self, "setup.json")?.paused, true)
    }
}
