import AppKit
import Compression

// History v2, shared with Inkwright (Windows). The format is described in .margin/history/v2/README.md and in
// Inkwright's docs/adr/003-history-v2-logs.md:
//
//   .margin/history/v2/objects/ab/<sha256>.gz   one gzip file per distinct text (named by the SHA-256 of its UTF-8)
//   .margin/history/v2/log/<device>.jsonl       one append-only log per app and computer
//
// Each app/computer appends only to its own log, so Margin and Inkwright (or two Macs through iCloud) never write
// the same file and can't erase each other's steps, which the old shared history/index.json did. A log line is
// {"op":"version",…} (a second line with the same id updates that step) or {"op":"move","from","to"} (rename or
// delete). Lines are applied in order of "at"; unknown ops and damaged lines are skipped. Nothing is ever deleted.

// MARK: - gzip (RFC 1952) around Apple's DEFLATE

/// Apple's COMPRESSION_ZLIB is "the raw DEFLATE format as described in RFC 1951" (developer.apple.com,
/// Compression › COMPRESSION_ZLIB), so the gzip header, CRC-32 and length are added here. Node's zlib.gunzipSync
/// (Inkwright) reads the result, and this reads Node's zlib.gzipSync output.
enum Gzip {
    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }

    private static func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)] }
    private static func readLE32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }

    static func compress(_ data: Data) -> Data? {
        let src = [UInt8](data)
        var deflated: [UInt8]
        if src.isEmpty {
            deflated = [0x03, 0x00]   // an empty final fixed-Huffman block
        } else {
            let cap = src.count + src.count / 2 + 1024
            deflated = [UInt8](repeating: 0, count: cap)
            let n = deflated.withUnsafeMutableBufferPointer { dst in
                src.withUnsafeBufferPointer { s in
                    compression_encode_buffer(dst.baseAddress!, cap, s.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard n > 0 else { return nil }
            deflated.removeSubrange(n...)
        }
        let header: [UInt8] = [0x1F, 0x8B, 0x08, 0x00, 0, 0, 0, 0, 0x00, 0x03]   // deflate, no flags, no mtime, Unix
        return Data(header + deflated + le32(crc32(src)) + le32(UInt32(truncatingIfNeeded: src.count)))
    }

    /// nil when the data is not a valid gzip stream or its CRC/length don't match.
    static func decompress(_ data: Data) -> Data? {
        let b = [UInt8](data)
        guard b.count >= 18, b[0] == 0x1F, b[1] == 0x8B, b[2] == 0x08 else { return nil }
        let flags = b[3]
        var pos = 10
        if flags & 0x04 != 0 {   // FEXTRA
            guard pos + 2 <= b.count else { return nil }
            pos += 2 + Int(b[pos]) + Int(b[pos + 1]) << 8
        }
        for bit: UInt8 in [0x08, 0x10] where flags & bit != 0 {   // FNAME, FCOMMENT: zero-terminated
            while pos < b.count, b[pos] != 0 { pos += 1 }
            pos += 1
        }
        if flags & 0x02 != 0 { pos += 2 }   // FHCRC
        let end = b.count - 8
        guard pos <= end else { return nil }
        let crc = readLE32(b, end)
        let size = Int(readLE32(b, end + 4))
        if size == 0 { return crc == 0 ? Data() : nil }
        let deflated = Array(b[pos..<end])
        guard !deflated.isEmpty else { return nil }
        var out = [UInt8](repeating: 0, count: size)
        let n = out.withUnsafeMutableBufferPointer { dst in
            deflated.withUnsafeBufferPointer { s in
                compression_decode_buffer(dst.baseAddress!, size, s.baseAddress!, deflated.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n == size, crc32(out) == crc else { return nil }
        return Data(out)
    }
}

// MARK: - Events

enum HistoryEvent: Equatable {
    case version(at: String, Version)
    case move(at: String, from: String, to: String)

    var at: String {
        switch self { case .version(let at, _), .move(let at, _, _): return at }
    }
}

enum HistoryV2Format {
    /// "2026-12-05T20:01:37.123Z", the same as JavaScript's toISOString(), so "at" strings sort the same everywhere.
    static func stamp(_ d: Date) -> String { withMillis.string(from: d) }
    static func date(_ s: String) -> Date? { withMillis.date(from: s) ?? plain.date(from: s) }

    private static let withMillis: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let plain = ISO8601DateFormatter()

    private static func isHash(_ s: String) -> Bool {
        s.count == 64 && s.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    /// One log line → an event, or nil for anything damaged, incomplete or unknown (never throws).
    static func parse(_ line: String) -> HistoryEvent? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let op = o["op"] as? String, let at = o["at"] as? String else { return nil }
        switch op {
        case "version":
            guard let id = o["id"] as? String, !id.isEmpty, let path = o["path"] as? String, !path.isEmpty,
                  let dateS = o["date"] as? String, let date = Self.date(dateS),
                  let kind = o["kind"] as? String, let summary = o["summary"] as? String,
                  let hash = o["hash"] as? String, isHash(hash),
                  let added = (o["wordsAdded"] as? NSNumber)?.intValue, let removed = (o["wordsRemoved"] as? NSNumber)?.intValue
            else { return nil }
            return .version(at: at, Version(id: id, path: path, date: date, kind: kind, summary: summary, file: nil, hash: hash,
                                            wordsAdded: added, wordsRemoved: removed))
        case "move":
            guard let from = o["from"] as? String, !from.isEmpty, let to = o["to"] as? String, !to.isEmpty else { return nil }
            return .move(at: at, from: from, to: to)
        default:
            return nil   // an op from a newer app version
        }
    }

    static func line(_ e: HistoryEvent) -> String {
        var o: [String: Any]
        switch e {
        case .version(let at, let v):
            o = ["op": "version", "at": at, "id": v.id, "path": v.path, "date": stamp(v.date), "kind": v.kind,
                 "summary": v.summary, "hash": v.hash, "wordsAdded": v.wordsAdded, "wordsRemoved": v.wordsRemoved]
        case .move(let at, let from, let to):
            o = ["op": "move", "at": at, "from": from, "to": to]
        }
        let d = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: d, as: UTF8.self)
    }

    /// All logs → the versions, oldest first. The same rules as Inkwright's fold(): order by "at", then log name,
    /// then line; the same id again updates the step but keeps its first date; a move re-labels every step so far.
    static func fold(_ logs: [(log: String, events: [HistoryEvent])]) -> [Version] {
        var all: [(e: HistoryEvent, log: String, i: Int)] = []
        for l in logs { for (i, e) in l.events.enumerated() { all.append((e, l.log, i)) } }
        all.sort { a, b in
            if a.e.at != b.e.at { return a.e.at < b.e.at }
            if a.log != b.log { return a.log < b.log }
            return a.i < b.i
        }
        var byId: [String: Version] = [:]
        var order: [String] = []
        for item in all {
            switch item.e {
            case .version(_, var v):
                if let prev = byId[v.id] { v.date = prev.date } else { order.append(v.id) }
                byId[v.id] = v
            case .move(_, let from, let to):
                for id in order where byId[id]?.path == from { byId[id]?.path = to }
            }
        }
        return order.enumerated().compactMap { i, id in byId[id].map { (i, $0) } }
            .sorted { a, b in a.1.date != b.1.date ? a.1.date < b.1.date : a.0 < b.0 }
            .map { $0.1 }
    }
}

// MARK: - The store

final class HistoryV2 {
    let marginDir: URL
    let device: String
    private let fm = FileManager.default

    init(marginDir: URL, device: String = HistoryV2.deviceId(app: "margin")) {
        self.marginDir = marginDir
        self.device = device
    }

    /// "margin-3f2a9c01b7de": this app on this computer (the computer name is hashed).
    static func deviceId(app: String) -> String {
        "\(app)-\(sha(computerName).prefix(12))"
    }
    /// Looked up once: Host.current() can be slow.
    static let computerName: String = Host.current().localizedName ?? ProcessInfo.processInfo.hostName

    var root: URL { marginDir.appendingPathComponent("history/v2", isDirectory: true) }
    var logDir: URL { root.appendingPathComponent("log", isDirectory: true) }
    var logURL: URL { logDir.appendingPathComponent("\(device).jsonl") }
    func objectURL(_ hash: String) -> URL { root.appendingPathComponent("objects/\(hash.prefix(2))/\(hash).gz") }

    func logFiles() -> [URL] {
        ((try? fm.contentsOfDirectory(at: logDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jsonl" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Changes whenever any log changes (to reload history written by Inkwright or another Mac).
    var signature: String {
        logFiles().map { u -> String in
            let a = try? fm.attributesOfItem(atPath: u.path)
            let size = (a?[.size] as? NSNumber)?.intValue ?? 0
            let m = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(u.lastPathComponent):\(size):\(m)"
        }.joined(separator: "|")
    }

    func versions() -> [Version] {
        let logs = logFiles().map { u -> (log: String, events: [HistoryEvent]) in
            let text = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
            return (u.lastPathComponent, text.split(separator: "\n", omittingEmptySubsequences: true).compactMap { HistoryV2Format.parse(String($0)) })
        }
        return HistoryV2Format.fold(logs)
    }

    /// The text of a step, or nil when its object is missing or damaged (checked against the hash).
    func text(hash: String) -> String? {
        guard let gz = try? Data(contentsOf: objectURL(hash)), let raw = Gzip.decompress(gz),
              let s = String(data: raw, encoding: .utf8), sha(s) == hash else { return nil }
        return s
    }

    /// Stores a text once and returns its hash (a damaged copy is replaced).
    @discardableResult
    func putObject(_ text: String) -> String? {
        let hash = sha(text)
        if self.text(hash: hash) != nil { return hash }
        guard let gz = Gzip.compress(Data(text.utf8)) else { return nil }
        let u = objectURL(hash)
        do {
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try gz.write(to: u, options: .atomic)
            return hash
        } catch { return nil }
    }

    /// Appends one event to this device's log, starting on a fresh line even after a torn last line.
    @discardableResult
    func append(_ e: HistoryEvent) -> Bool {
        do {
            try fm.createDirectory(at: logDir, withIntermediateDirectories: true)
            let u = logURL
            if !fm.fileExists(atPath: u.path) { fm.createFile(atPath: u.path, contents: nil) }
            let h = try FileHandle(forUpdating: u)
            defer { try? h.close() }
            let end = try h.seekToEnd()
            var prefix = ""
            if end > 0 {
                try h.seek(toOffset: end - 1)
                if try h.read(upToCount: 1) != Data([0x0A]) { prefix = "\n" }
                _ = try h.seekToEnd()
            }
            try h.write(contentsOf: Data((prefix + HistoryV2Format.line(e) + "\n").utf8))
            try h.synchronize()
            return true
        } catch { return false }
    }

    /// Records a step. Pass the id (and first date) of an existing step to update it (autosave coalescing).
    @discardableResult
    func add(id: String? = nil, path: String, text: String, kind: String, summary: String,
             added: Int, removed: Int, date: Date? = nil) -> Version? {
        guard let hash = putObject(text) else { return nil }
        let now = Date()
        let v = Version(id: id ?? UUID().uuidString, path: path, date: date ?? now, kind: kind, summary: summary,
                        file: nil, hash: hash, wordsAdded: added, wordsRemoved: removed)
        return append(.version(at: HistoryV2Format.stamp(now), v)) ? v : nil
    }

    /// Every step of each old path belongs to the new path from now on. Swaps (a→b, b→a) go through a temporary
    /// name so no two chapters' steps get mixed.
    func move(_ map: [String: String]) {
        let pairs = map.filter { $0.key != $0.value }.sorted { $0.key < $1.key }
        guard !pairs.isEmpty else { return }
        let at = HistoryV2Format.stamp(Date())
        let sources = Set(pairs.map(\.key))
        if pairs.contains(where: { sources.contains($0.value) }) {
            let token = UUID().uuidString
            for (from, _) in pairs { append(.move(at: at, from: from, to: ".moving-\(token)/\(from)")) }
            for (from, to) in pairs { append(.move(at: at, from: ".moving-\(token)/\(from)", to: to)) }
        } else {
            for (from, to) in pairs { append(.move(at: at, from: from, to: to)) }
        }
    }

    /// Imports history v1 (history/index.json + one .md per step), written by Margin ≤ 0.7 and Inkwright ≤ 0.2.
    /// Safe to run on every open: steps already imported (same id) are skipped. The v1 files are never changed;
    /// the index is copied once to index.v1-backup.json.
    @discardableResult
    func importLegacy() -> Int {
        let legacy = marginDir.appendingPathComponent("history", isDirectory: true)
        let index = legacy.appendingPathComponent("index.json")
        guard let data = try? Data(contentsOf: index),
              let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return 0 }
        let backup = legacy.appendingPathComponent("index.v1-backup.json")
        if !fm.fileExists(atPath: backup.path) { try? fm.copyItem(at: index, to: backup) }
        var have = Set(versions().map(\.id))
        var imported = 0
        for o in list {
            guard let id = o["id"] as? String, !id.isEmpty, !have.contains(id),
                  let path = o["path"] as? String, let file = o["file"] as? String,
                  let dateS = o["date"] as? String, let date = HistoryV2Format.date(dateS),
                  let text = try? String(contentsOf: legacy.appendingPathComponent(file), encoding: .utf8),
                  let hash = putObject(text) else { continue }
            let v = Version(id: id, path: path, date: date, kind: o["kind"] as? String ?? "edit", summary: o["summary"] as? String ?? "",
                            file: nil, hash: hash, wordsAdded: (o["wordsAdded"] as? NSNumber)?.intValue ?? 0,
                            wordsRemoved: (o["wordsRemoved"] as? NSNumber)?.intValue ?? 0)
            // "at" = the step's own time, so later renames (move events) apply to it in the right order.
            if append(.version(at: HistoryV2Format.stamp(date), v)) { have.insert(id); imported += 1 }
        }
        return imported
    }

    static let readme = """
    # History (version 2)

    Every saved version of every file in this novel, shared by Inkwright (Windows) and Margin (Mac).

    - objects/ab/<sha256>.gz: one gzip file per distinct text; the name is the SHA-256 of the UTF-8 text.
    - log/<app>-<computer>.jsonl: one append-only log per app and computer. Each line is one JSON event:
      {"op":"version","at","id","path","date","kind","summary","hash","wordsAdded","wordsRemoved"} adds a step
      (a second line with the same id updates it), {"op":"move","at","from","to"} moves the steps of a renamed or
      deleted file. Apply events in order of "at". Skip lines you can't read and ops you don't know.

    Nothing here is ever deleted. The old format (../index.json and the folders next to it) is kept as it was.

    """

    func writeReadme() {
        let u = root.appendingPathComponent("README.md")
        guard !fm.fileExists(atPath: u.path) else { return }
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? Self.readme.write(to: u, atomically: true, encoding: .utf8)
    }
}

// MARK: - "Also open elsewhere" locks (.margin/locks/<device>.json, the same files Inkwright writes)

enum NovelLock {
    static let staleAfter: TimeInterval = 120
    static let heartbeat: TimeInterval = 30

    static func dir(_ marginDir: URL) -> URL { marginDir.appendingPathComponent("locks", isDirectory: true) }

    static func touch(_ marginDir: URL, device: String, app: String, started: String) {
        let o: [String: Any] = ["app": app, "device": device, "host": HistoryV2.computerName,
                                "pid": Int(ProcessInfo.processInfo.processIdentifier), "started": started,
                                "heartbeat": HistoryV2Format.stamp(Date())]
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: dir(marginDir), withIntermediateDirectories: true)
        try? d.write(to: dir(marginDir).appendingPathComponent("\(device).json"), options: .atomic)
    }

    /// Other apps/computers with a fresh heartbeat, as "Inkwright on DESKTOP-AB12".
    static func others(_ marginDir: URL, device: String, now: Date = Date()) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir(marginDir), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" && $0.lastPathComponent != "\(device).json" }.compactMap { u in
            guard let d = try? Data(contentsOf: u), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let app = o["app"] as? String, let host = o["host"] as? String,
                  let beat = (o["heartbeat"] as? String).flatMap(HistoryV2Format.date),
                  now.timeIntervalSince(beat) < staleAfter else { return nil }
            return "\(app) on \(host)"
        }.sorted()
    }

    static func release(_ marginDir: URL, device: String) {
        try? FileManager.default.removeItem(at: dir(marginDir).appendingPathComponent("\(device).json"))
    }
}

// MARK: - ProjectStore glue

extension ProjectStore {
    var history: HistoryV2? { marginDir.map { HistoryV2(marginDir: $0) } }

    /// Picks up steps Inkwright or another Mac appended to their own logs.
    func reloadHistoryIfChanged() {
        guard let history else { return }
        let s = history.signature
        guard s != historySignature else { return }
        versions = history.versions()
        historySignature = s
    }

    /// Writes this Mac's lock and refreshes it every 30 s, so Inkwright can say "also open in Margin on …" (and Margin
    /// says the same about Inkwright). A lock only warns; it never stops anyone from working.
    func startLock() {
        stopLock()
        guard marginDir != nil else { return }
        lockStarted = HistoryV2Format.stamp(Date())
        lockOthers = []
        beatLock()
        lockTimer = Timer.scheduledTimer(withTimeInterval: NovelLock.heartbeat, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.beatLock() }
        }
        if lockQuitObserver == nil {
            lockQuitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopLock() }
            }
        }
    }

    func beatLock() {
        guard let marginDir else { return }
        let device = HistoryV2.deviceId(app: "margin")
        NovelLock.touch(marginDir, device: device, app: "Margin", started: lockStarted)
        let others = NovelLock.others(marginDir, device: device)
        if !others.isEmpty, others != lockOthers {
            toast = "This novel is also open in \(others.joined(separator: " and ")). Both apps keep every version in History, but it's easiest to write in one app at a time."
        }
        lockOthers = others
    }

    func stopLock() {
        lockTimer?.invalidate(); lockTimer = nil
        if let marginDir { NovelLock.release(marginDir, device: HistoryV2.deviceId(app: "margin")) }
    }
}
