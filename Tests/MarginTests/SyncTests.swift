import XCTest
@testable import Margin

final class MergeTests: XCTestCase {
    let base = "# One\n\nFirst paragraph.\n\nSecond paragraph.\n\nThird paragraph.\n"
    func testNonOverlappingChangesMerge() {
        let mine = base.replacingOccurrences(of: "First paragraph.", with: "First paragraph, edited by the author.")
        let theirs = base.replacingOccurrences(of: "Third paragraph.", with: "Third paragraph, edited by Claude.")
        XCTAssertEqual(ThreeWayMerge.merge(base: base, mine: mine, theirs: theirs),
                       "# One\n\nFirst paragraph, edited by the author.\n\nSecond paragraph.\n\nThird paragraph, edited by Claude.\n")
    }
    func testInsertionsOnBothSidesMerge() {
        let mine = base + "\nA new ending.\n"
        let theirs = base.replacingOccurrences(of: "# One", with: "# One: Restless")
        XCTAssertEqual(ThreeWayMerge.merge(base: base, mine: mine, theirs: theirs), theirs + "\nA new ending.\n")
    }
    func testSameParagraphEditedDifferentlyIsAConflict() {
        let mine = base.replacingOccurrences(of: "Second paragraph.", with: "Second, mine.")
        let theirs = base.replacingOccurrences(of: "Second paragraph.", with: "Second, theirs.")
        XCTAssertNil(ThreeWayMerge.merge(base: base, mine: mine, theirs: theirs))
        XCTAssertEqual(ThreeWayMerge.merge(base: base, mine: mine, theirs: mine), mine)
    }
}

@MainActor
final class SafeSaveTests: XCTestCase {
    var dir: URL!
    let ch = "Chapters/Chapter 001 - One.md"
    let base = "# One\n\nFirst paragraph.\n\nSecond paragraph.\n\nThird paragraph.\n"

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("margin-sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Chapters"), withIntermediateDirectories: true)
        try base.write(to: dir.appendingPathComponent(ch), atomically: true, encoding: .utf8)
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        UserDefaults.standard.removeObject(forKey: "lastProject")
        UserDefaults.standard.set(true, forKey: "noAutoReconcile")
    }
    func file() -> String { (try? String(contentsOf: dir.appendingPathComponent(ch), encoding: .utf8)) ?? "" }
    func store() -> ProjectStore {
        UserDefaults.standard.set(true, forKey: "noAutoReconcile")   // no Claude in tests
        let s = ProjectStore(); s.open(dir); return s
    }

    func testOutsideChangeIsMergedNotOverwritten() throws {
        let s = store()
        s.updateDraft(ch, base.replacingOccurrences(of: "First paragraph.", with: "First, mine."))
        try base.replacingOccurrences(of: "Third paragraph.", with: "Third, Claude's.").write(to: dir.appendingPathComponent(ch), atomically: true, encoding: .utf8)
        s.save(ch)
        XCTAssertTrue(file().contains("First, mine.") && file().contains("Third, Claude's."), file())
        XCTAssertTrue(s.openConflicts.isEmpty)
    }

    func testOverlappingChangeIsParkedAndNothingIsLost() throws {
        let s = store()
        let mine = base.replacingOccurrences(of: "Second paragraph.", with: "Second, mine.")
        s.updateDraft(ch, mine)
        let theirs = base.replacingOccurrences(of: "Second paragraph.", with: "Second, Claude's.")
        try theirs.write(to: dir.appendingPathComponent(ch), atomically: true, encoding: .utf8)
        s.save(ch)
        XCTAssertEqual(file(), theirs, "the outside version stays on disk")
        XCTAssertEqual(s.openConflicts.count, 1)
        let c = s.openConflicts[0]
        XCTAssertEqual(s.conflictText(c, "mine"), mine)
        XCTAssertEqual(s.conflictText(c, "base"), base)
        XCTAssertTrue(s.versions.contains { $0.kind == "conflict" && s.versionText($0) == mine })
        s.resolve(c, keepMine: true)
        XCTAssertEqual(file(), mine)
        XCTAssertTrue(s.openConflicts.isEmpty)
    }

    /// A force-quit runs no code. The journal written ~1 s after typing is what saves the edit.
    func testJournalRecoversEditsAfterForceQuit() throws {
        var s: ProjectStore? = store()
        let mine = base.replacingOccurrences(of: "First paragraph.", with: "Typed just before the crash.")
        s!.drafts[ch] = mine
        s!.draftBase[ch] = DraftBase(hash: sha(base), text: base)
        s!.writeJournal(ch)            // what the 0.8 s timer does
        s = nil                        // "force-quit": no save happened
        XCTAssertEqual(file(), base)
        let again = store()            // next launch
        XCTAssertEqual(file(), mine)
        XCTAssertNil(again.drafts[ch])
        XCTAssertTrue(again.versions.contains { $0.summary.hasPrefix("Recovered unsaved edits") })
    }

    func testAutosavesCoalesceInHistory() {
        let s = store()
        for i in 1...4 { s.updateDraft(ch, base + "\nLine \(i).\n"); s.save(ch, autosave: true) }
        XCTAssertEqual(s.versions.filter { $0.path == ch && $0.kind == "edit" }.count, 1)
        XCTAssertTrue(file().hasSuffix("Line 4.\n"))
    }
}
