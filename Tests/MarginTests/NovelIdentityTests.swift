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
