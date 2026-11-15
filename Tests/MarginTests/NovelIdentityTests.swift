import XCTest
@testable import Margin

@MainActor
final class NovelIdentityTests: XCTestCase {
    func tempLibrary() throws -> URL {
        let lib = FileManager.default.temporaryDirectory.appendingPathComponent("margin-rename-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
        return lib
    }

    func novel(_ lib: URL, _ name: String) throws -> URL {
        let dir = lib.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Chapters"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".margin"), withIntermediateDirectories: true)
        try "# One\n\nText.\n".write(to: dir.appendingPathComponent("Chapters/Chapter 001 - One.md"), atomically: true, encoding: .utf8)
        try "{}".write(to: dir.appendingPathComponent(".margin/settings.json"), atomically: true, encoding: .utf8)
        return dir
    }

    func testFolderNameIsSafe() {
        XCTAssertEqual(NovelIdentity.folderName("  The Ashen Crown: Book 1/2 "), "The Ashen Crown- Book 1-2")
        XCTAssertEqual(NovelIdentity.folderName("..hidden"), "hidden")
    }

    func testTitleRenamesFolderAndKeepsEverything() throws {
        let lib = try tempLibrary(); defer { try? FileManager.default.removeItem(at: lib) }
        let store = ProjectStore(); store.open(try novel(lib, "TBD"))
        store.setNovelTitle("The Ashen Crown")
        XCTAssertEqual(store.root?.lastPathComponent, "The Ashen Crown")
        XCTAssertFalse(FileManager.default.fileExists(atPath: lib.appendingPathComponent("TBD").path))
        XCTAssertEqual(store.chapters.count, 1)
        XCTAssertEqual(store.bookSettings.title, "The Ashen Crown")
        XCTAssertEqual(store.load(BookSettings.self, "book.json")?.title, "The Ashen Crown")
    }

    func testTakenNameKeepsFolder() throws {
        let lib = try tempLibrary(); defer { try? FileManager.default.removeItem(at: lib) }
        _ = try novel(lib, "Taken")
        let store = ProjectStore(); store.open(try novel(lib, "TBD"))
        store.setNovelTitle("Taken")
        XCTAssertEqual(store.root?.lastPathComponent, "TBD")
    }

    func testUnfinishedPlanningWaits() throws {
        let lib = try tempLibrary(); defer { try? FileManager.default.removeItem(at: lib) }
        let dir = try novel(lib, "TBD")
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try enc.encode(NovelSetup(title: "TBD")).write(to: dir.appendingPathComponent(".margin/setup.json"))
        let store = ProjectStore(); store.open(dir)
        store.setNovelTitle("Ghost Eater")
        XCTAssertEqual(store.root?.lastPathComponent, "TBD")
        XCTAssertEqual(store.setup?.title, "Ghost Eater")
    }
}

@MainActor
final class ChapterCardTests: XCTestCase {
    func testWrittenCardsAreDroppedAndPlanningDoesNotRebuildThem() throws {
        let lib = FileManager.default.temporaryDirectory.appendingPathComponent("margin-cards-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: lib) }
        let dir = lib.appendingPathComponent("TBD")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Chapters"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".margin"), withIntermediateDirectories: true)
        try "# Chapter 1: The Quiet End\n\nText.\n".write(to: dir.appendingPathComponent("Chapters/Chapter 001 - Chapter 1: The Quiet End.md"), atomically: true, encoding: .utf8)
        try "{}".write(to: dir.appendingPathComponent(".margin/settings.json"), atomically: true, encoding: .utf8)
        var s = NovelSetup(title: "TBD")
        s.upsert(list: "chapters", name: "Chapter 1: The Quiet End", rename: nil, fields: ["purpose": "a"])
        s.upsert(list: "chapters", name: "Chapter 2: Wet Darkness", rename: nil, fields: ["purpose": "b"])
        s.done = true
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try enc.encode(s).write(to: dir.appendingPathComponent(".margin/setup.json"))
        let store = ProjectStore(); store.open(dir)
        store.roadmap.cards = [PlanCard(id: "card-c2", title: "Chapter 2: Wet Darkness", origin: "planning")]
        store.saveRoadmap()
        store.setNovelTitle("Re-Wakebringer")              // saves the setup: must not bring chapter 1's card back
        XCTAssertEqual(store.root?.lastPathComponent, "Re-Wakebringer")
        XCTAssertEqual(store.roadmap.cards.map(\.title), ["Chapter 2: Wet Darkness"])
        XCTAssertTrue(store.nextChapterPath(title: store.planCardsSorted.first?.title).hasSuffix("Chapter 002 - Chapter 2: Wet Darkness.md"))
        store.roadmap.cards.insert(PlanCard(id: "card-c1", title: "Chapter 1: The Quiet End", origin: "planning"), at: 0)
        XCTAssertEqual(store.dropWrittenCards(), ["Chapter 1: The Quiet End"])
    }

    func testDeleteChapterGoesToTrashWithItsNotes() throws {
        let lib = FileManager.default.temporaryDirectory.appendingPathComponent("margin-del-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: lib) }
        let dir = lib.appendingPathComponent("Novel")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Chapters"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".margin"), withIntermediateDirectories: true)
        for n in 1...2 { try "# C\(n)\n\nText.\n".write(to: dir.appendingPathComponent("Chapters/Chapter 00\(n) - C\(n).md"), atomically: true, encoding: .utf8) }
        try "{}".write(to: dir.appendingPathComponent(".margin/settings.json"), atomically: true, encoding: .utf8)
        let store = ProjectStore(); store.open(dir)
        let p = "Chapters/Chapter 002 - C2.md"
        store.roadmap.nodes = [RoadNode(id: "e1", kind: .event, title: "x", summary: "", origin: "claude", proposed: false, created: Date())]
        store.roadmap.nodes[0].chapter = p
        store.saveRoadmap()
        store.deleteChapter(p)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(p).path))
        XCTAssertEqual(store.chapters.count, 1)
        XCTAssertTrue(store.roadmap.nodes.isEmpty)
    }
}
