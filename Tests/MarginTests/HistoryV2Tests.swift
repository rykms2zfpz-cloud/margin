import XCTest
@testable import Margin

/// History v2 is shared with Inkwright (Windows). The fixtures below were produced by Inkwright's own code
/// (Node zlib.gzipSync and its history log writer), so these tests prove Margin reads exactly what Inkwright writes.
final class HistoryV2Tests: XCTestCase {
    let inkwrightText = "# Kapitel 1\n\nÜber den Fluss — “quoted” 🙂\n"
    let inkwrightHash = "4d90f4e95e6daef95e1f0eab33a96af668f0ceff6948d40be77a233a2c0e2ab9"
    let inkwrightGzip = "H4sIAAAAAAAAClNW8E4syCxJzVEw5OI6PCcptUghJTVPwS2ntLhY4VHDFIVHDXMKS/NLUlMeNcxV+DB/ZhMXAGjU4p4zAAAA"
    let inkwrightLines = [
        #"{"op":"version","at":"2026-12-05T10:00:00.000Z","id":"A","path":"Chapters/Chapter 001 - Old.md","date":"2026-12-05T10:00:00.000Z","kind":"edit","summary":"Edited in Inkwright","hash":"4d90f4e95e6daef95e1f0eab33a96af668f0ceff6948d40be77a233a2c0e2ab9","wordsAdded":5,"wordsRemoved":0}"#,
        #"{"op":"move","at":"2026-12-05T10:05:00.000Z","from":"Chapters/Chapter 001 - Old.md","to":"Chapters/Chapter 001 - New.md"}"#,
    ]

    func tempMargin() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("margin-v2-\(UUID().uuidString)/.margin")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    // MARK: gzip

    func testReadsInkwrightGzip() throws {
        let gz = try XCTUnwrap(Data(base64Encoded: inkwrightGzip))
        let raw = try XCTUnwrap(Gzip.decompress(gz))
        XCTAssertEqual(String(data: raw, encoding: .utf8), inkwrightText)
        XCTAssertEqual(sha(inkwrightText), inkwrightHash)
    }

    func testGzipRoundTripAndStandardHeader() throws {
        for s in ["", "a", inkwrightText, String(repeating: "the same long paragraph again. ", count: 2000)] {
            let gz = try XCTUnwrap(Gzip.compress(Data(s.utf8)))
            XCTAssertEqual(Array(gz.prefix(3)), [0x1F, 0x8B, 0x08])
            XCTAssertEqual(Gzip.decompress(gz).map { String(decoding: $0, as: UTF8.self) }, s)
        }
        XCTAssertEqual(Gzip.crc32(Array("123456789".utf8)), 0xCBF4_3926)   // the standard CRC-32 check value
    }

    func testDamagedGzipIsRejected() throws {
        var b = [UInt8](try XCTUnwrap(Gzip.compress(Data(inkwrightText.utf8))))
        b[b.count - 9] ^= 0xFF
        XCTAssertNil(Gzip.decompress(Data(b)))
        XCTAssertNil(Gzip.decompress(Data("not gzip".utf8)))
    }

    // MARK: log format

    func testParsesInkwrightLogAndFoldsMoves() throws {
        let events = inkwrightLines.compactMap(HistoryV2Format.parse)
        XCTAssertEqual(events.count, 2)
        let v = HistoryV2Format.fold([("inkwright-x.jsonl", events)])
        XCTAssertEqual(v.count, 1)
        XCTAssertEqual(v[0].id, "A")
        XCTAssertEqual(v[0].path, "Chapters/Chapter 001 - New.md")
        XCTAssertEqual(v[0].hash, inkwrightHash)
        XCTAssertEqual(v[0].wordsAdded, 5)
    }

    func testWrittenLinesParseBackAndUseJavaScriptTimestamps() throws {
        let d = try XCTUnwrap(HistoryV2Format.date("2026-12-05T20:01:37.123Z"))
        XCTAssertEqual(HistoryV2Format.stamp(d), "2026-12-05T20:01:37.123Z")
        let v = Version(id: "X", path: "c.md", date: d, kind: "edit", summary: "s", file: nil, hash: inkwrightHash, wordsAdded: 1, wordsRemoved: 2)
        let line = HistoryV2Format.line(.version(at: "2026-12-05T20:01:37.123Z", v))
        XCTAssertEqual(HistoryV2Format.parse(line), .version(at: "2026-12-05T20:01:37.123Z", v))
        XCTAssertTrue(line.contains(#""date":"2026-12-05T20:01:37.123Z""#))
    }

    func testBadLinesAndUnknownOpsAreSkipped() {
        for bad in ["", "{", #"{"op":"teleport","at":"2026"}"#, #"{"op":"version","at":"x","id":"A"}"#,
                    #"{"op":"move","at":"x","from":"","to":"b"}"#, "[1,2]", "null"] {
            XCTAssertNil(HistoryV2Format.parse(bad), bad)
        }
    }

    func testFoldIgnoresLogOrderAndDuplicates() {
        let h = inkwrightHash
        func v(_ id: String, _ at: String, _ p: String) -> HistoryEvent {
            .version(at: at, Version(id: id, path: p, date: HistoryV2Format.date(at)!, kind: "edit", summary: "", file: nil, hash: h, wordsAdded: 0, wordsRemoved: 0))
        }
        let a: [HistoryEvent] = [v("1", "2026-01-01T00:00:01.000Z", "x.md"), .move(at: "2026-01-01T00:00:03.000Z", from: "x.md", to: "y.md")]
        let b: [HistoryEvent] = [v("2", "2026-01-01T00:00:02.000Z", "x.md"), v("1", "2026-01-01T00:00:04.000Z", "y.md")]
        let one = HistoryV2Format.fold([("inkwright.jsonl", a), ("margin.jsonl", b)])
        XCTAssertEqual(one, HistoryV2Format.fold([("margin.jsonl", b), ("inkwright.jsonl", a)]))
        XCTAssertEqual(one, HistoryV2Format.fold([("inkwright.jsonl", a + a), ("margin.jsonl", b + b)]))
        XCTAssertEqual(one.map(\.id), ["1", "2"])
        XCTAssertEqual(one[0].date, HistoryV2Format.date("2026-01-01T00:00:01.000Z"), "an update keeps the first date")
        XCTAssertEqual(one.map(\.path), ["y.md", "y.md"])
    }

    // MARK: store

    func testTwoAppsKeepEachOthersSteps() throws {
        let m = try tempMargin()
        let margin = HistoryV2(marginDir: m, device: "margin-test")
        let inkwright = HistoryV2(marginDir: m, device: "inkwright-test")
        margin.add(path: "c.md", text: "one", kind: "edit", summary: "Margin", added: 1, removed: 0)
        inkwright.add(path: "c.md", text: "one two", kind: "edit", summary: "Inkwright", added: 1, removed: 0)
        margin.add(path: "c.md", text: "one two three", kind: "edit", summary: "Margin again", added: 1, removed: 0)
        let all = HistoryV2(marginDir: m, device: "anyone").versions()
        XCTAssertEqual(all.map(\.summary), ["Margin", "Inkwright", "Margin again"])
        XCTAssertEqual(margin.text(hash: all[1].hash), "one two")
    }

    func testCoalescingUpdatesTheSameStep() throws {
        let h = HistoryV2(marginDir: try tempMargin(), device: "margin-test")
        let first = try XCTUnwrap(h.add(path: "c.md", text: "a", kind: "edit", summary: "Edited in Margin", added: 1, removed: 0))
        h.add(id: first.id, path: "c.md", text: "a b", kind: "edit", summary: "Edited in Margin", added: 2, removed: 0, date: first.date)
        let v = h.versions()
        XCTAssertEqual(v.count, 1)
        XCTAssertEqual(h.text(hash: v[0].hash), "a b")
        XCTAssertEqual(v[0].wordsAdded, 2)
    }

    func testTornLastLineCostsOnlyThatStep() throws {
        let h = HistoryV2(marginDir: try tempMargin(), device: "margin-test")
        h.add(path: "c.md", text: "a", kind: "edit", summary: "", added: 0, removed: 0)
        let handle = try FileHandle(forWritingTo: h.logURL)
        _ = try handle.seekToEnd(); try handle.write(contentsOf: Data(#"{"op":"version","at":"2026-12"#.utf8)); try handle.close()
        XCTAssertEqual(h.versions().count, 1)
        h.add(path: "c.md", text: "b", kind: "edit", summary: "", added: 0, removed: 0)
        XCTAssertEqual(h.versions().count, 2, "the next step starts on a fresh line")
    }

    func testSwapRenameDoesNotMixHistories() throws {
        let h = HistoryV2(marginDir: try tempMargin(), device: "margin-test")
        h.add(path: "a.md", text: "A", kind: "edit", summary: "", added: 0, removed: 0)
        h.add(path: "b.md", text: "B", kind: "edit", summary: "", added: 0, removed: 0)
        h.move(["a.md": "b.md", "b.md": "a.md"])
        let v = h.versions()
        XCTAssertEqual(v.first { h.text(hash: $0.hash) == "A" }?.path, "b.md")
        XCTAssertEqual(v.first { h.text(hash: $0.hash) == "B" }?.path, "a.md")
    }

    func testLegacyImportIsIdempotentAndLeavesV1Alone() throws {
        let m = try tempMargin()
        let legacy = m.appendingPathComponent("history")
        try FileManager.default.createDirectory(at: legacy.appendingPathComponent("Chapters__c.md"), withIntermediateDirectories: true)
        try "old text".write(to: legacy.appendingPathComponent("Chapters__c.md/1.md"), atomically: true, encoding: .utf8)
        let index = #"[{"id":"0C6E2A4B-1111-2222-3333-444455556666","path":"Chapters/c.md","date":"2026-11-01T09:00:00Z","kind":"edit","summary":"Edited in Margin","file":"Chapters__c.md/1.md","hash":"x","wordsAdded":2,"wordsRemoved":0}]"#
        try index.write(to: legacy.appendingPathComponent("index.json"), atomically: true, encoding: .utf8)
        let h = HistoryV2(marginDir: m, device: "margin-test")
        XCTAssertEqual(h.importLegacy(), 1)
        XCTAssertEqual(h.importLegacy(), 0, "nothing twice")
        XCTAssertEqual(HistoryV2(marginDir: m, device: "inkwright-test").importLegacy(), 0, "not by the other app either")
        let v = h.versions()
        XCTAssertEqual(v.count, 1)
        XCTAssertEqual(h.text(hash: v[0].hash), "old text")
        XCTAssertEqual(try String(contentsOf: legacy.appendingPathComponent("index.json"), encoding: .utf8), index)
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.appendingPathComponent("index.v1-backup.json").path))
    }

    // MARK: locks

    func testLocksReportOnlyFreshOtherApps() throws {
        let m = try tempMargin()
        NovelLock.touch(m, device: "margin-me", app: "Margin", started: "s")
        XCTAssertEqual(NovelLock.others(m, device: "margin-me"), [])
        let inkwright = #"{"app":"Inkwright","device":"inkwright-pc","host":"DESKTOP-AB12","pid":1,"started":"s","heartbeat":"\#(HistoryV2Format.stamp(Date()))"}"#
        try inkwright.write(to: NovelLock.dir(m).appendingPathComponent("inkwright-pc.json"), atomically: true, encoding: .utf8)
        try "{".write(to: NovelLock.dir(m).appendingPathComponent("broken.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(NovelLock.others(m, device: "margin-me"), ["Inkwright on DESKTOP-AB12"])
        XCTAssertEqual(NovelLock.others(m, device: "margin-me", now: Date().addingTimeInterval(NovelLock.staleAfter + 1)), [])
        NovelLock.release(m, device: "margin-me")
        XCTAssertFalse(FileManager.default.fileExists(atPath: NovelLock.dir(m).appendingPathComponent("margin-me.json").path))
    }
}
