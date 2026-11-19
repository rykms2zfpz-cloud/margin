import Foundation
import AppKit

// MARK: - New chapter

extension ProjectStore {
    /// Creates the next chapter file ("Chapter 079 - Untitled.md") in the chapter folder and opens it in Write mode.
    func newChapter() {
        guard let root else { toast = "Open a novel folder first."; return }
        let folder = chapters.first.map { ($0.path as NSString).deletingLastPathComponent } ?? settings.chapterFolder ?? "Chapters"
        let numbers = chapters.compactMap { c -> Int? in
            let name = (c.path as NSString).lastPathComponent
            guard let m = name.range(of: "\\d+", options: .regularExpression) else { return nil }
            return Int(name[m])
        }
        let n = (numbers.max() ?? 0) + 1
        let width = max(3, String(numbers.max() ?? 0).count)
        let num = String(format: "%0\(width)d", n)
        var rel = "\(folder)/Chapter \(num) - Untitled.md"
        var k = 2
        while FileManager.default.fileExists(atPath: root.appendingPathComponent(rel).path) { rel = "\(folder)/Chapter \(num) - Untitled \(k).md"; k += 1 }
        try? FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        do { try "# Untitled\n\n".write(to: root.appendingPathComponent(rel), atomically: true, encoding: .utf8) } catch {
            toast = "Could not create the chapter: \(error.localizedDescription)"; return
        }
        scanFiles()
        modes[rel] = .reader
        openTab(rel)
        toast = "Chapter \(n) created. Right-click it in the Explorer › Rename… when it has a title."
    }
}

// MARK: - Posting schedule, buffer, word goals

struct PostingSchedule: Codable {
    var days: [Int] = [2, 4, 6]             // Calendar weekdays: 1 = Sunday … 7 = Saturday
    var perDay = 1
    var posted: [String: Date] = [:]        // chapter path → when it went up
}

extension ProjectStore {
    var schedule: PostingSchedule {
        get { postingSchedule }
        set { postingSchedule = newValue; store(newValue, "schedule.json") }
    }

    func loadSchedule() { postingSchedule = load(PostingSchedule.self, "schedule.json") ?? PostingSchedule() }

    func markPosted(_ path: String, _ on: Bool = true) {
        var s = schedule
        s.posted[path] = on ? Date() : nil
        schedule = s
        toast = on ? "Marked as posted." : "Marked as not posted."
    }

    /// Chapters written but not posted yet — the buffer.
    var bufferChapters: [String] {
        let lastPosted = chapters.lastIndex { schedule.posted[$0.path] != nil } ?? -1
        return chapters.enumerated().filter { $0.offset > lastPosted }.map(\.element.path)
    }

    /// The posting date of each buffered chapter, following the schedule (from tomorrow).
    func plannedDates() -> [String: Date] {
        let s = schedule
        guard !s.days.isEmpty, s.perDay > 0 else { return [:] }
        var out: [String: Date] = [:]
        var queue = bufferChapters[...]
        let cal = Calendar.current
        var day = cal.startOfDay(for: Date())
        var guardDays = 0
        while !queue.isEmpty && guardDays < 3650 {
            day = cal.date(byAdding: .day, value: 1, to: day)!
            guardDays += 1
            if s.days.contains(cal.component(.weekday, from: day)) {
                for _ in 0..<s.perDay { if let p = queue.popFirst() { out[p] = day } }
            }
        }
        return out
    }

    /// Words added today, split into the author's own edits and changes made outside Margin (Claude).
    func wordsToday() -> (mine: Int, outside: Int) {
        let start = Calendar.current.startOfDay(for: Date())
        var mine = 0, outside = 0
        for v in versions where v.date >= start {
            let net = v.wordsAdded - v.wordsRemoved
            if v.kind == "edit" { mine += net } else if v.kind == "external" { outside += net }
        }
        return (mine, outside)
    }

    /// Consecutive days (ending today or yesterday) with words added.
    func writingStreak() -> Int {
        let cal = Calendar.current
        let days = Set(versions.filter { ($0.kind == "edit" || $0.kind == "external") && $0.wordsAdded > $0.wordsRemoved }.map { cal.startOfDay(for: $0.date) })
        var d = cal.startOfDay(for: Date())
        if !days.contains(d) { d = cal.date(byAdding: .day, value: -1, to: d)! }
        var n = 0
        while days.contains(d) { n += 1; d = cal.date(byAdding: .day, value: -1, to: d)! }
        return n
    }

    var dailyGoal: Int { UserDefaults.standard.object(forKey: "dailyWordGoal") as? Int ?? 1500 }
}

// MARK: - Search & replace across chapters

struct SearchHit: Identifiable, Hashable {
    let id = UUID()
    let path: String
    let range: NSRange
    let context: String
    let line: Int
}

struct SearchOptions: Equatable {
    var caseSensitive = false
    var wholeWord = false
    var regex = false
    var includeReferences = false
}

enum ProjectSearch {
    static func regex(_ q: String, _ o: SearchOptions) -> NSRegularExpression? {
        guard !q.isEmpty else { return nil }
        var p = o.regex ? q : NSRegularExpression.escapedPattern(for: q)
        if o.wholeWord { p = "\\b(?:\(p))\\b" }
        return try? NSRegularExpression(pattern: p, options: o.caseSensitive ? [] : [.caseInsensitive])
    }

    static func find(_ re: NSRegularExpression, path: String, text: String, limit: Int = 2000) -> [SearchHit] {
        let ns = text as NSString
        var out: [SearchHit] = []
        var line = 1, lastLoc = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).prefix(limit) where m.range.length > 0 {
            line += ns.substring(with: NSRange(location: lastLoc, length: m.range.location - lastLoc)).filter { $0 == "\n" }.count
            lastLoc = m.range.location
            out.append(SearchHit(path: path, range: m.range, context: contextSnippet(ns, m.range, radius: 50), line: line))
        }
        return out
    }

    /// Replaces the given matches (all in one file), last first so ranges stay valid. `$1` templates work in regex mode.
    static func replace(_ hits: [SearchHit], in text: String, with template: String, re: NSRegularExpression, regexMode: Bool) -> String {
        let m = NSMutableString(string: text)
        for h in hits.sorted(by: { $0.range.location > $1.range.location }) {
            guard NSMaxRange(h.range) <= m.length else { continue }
            let found = m.substring(with: h.range)
            let rep: String
            if regexMode, let match = re.firstMatch(in: found, range: NSRange(location: 0, length: (found as NSString).length)) {
                rep = re.replacementString(for: match, in: found, offset: 0, template: template)
            } else {
                rep = template
            }
            m.replaceCharacters(in: h.range, with: rep)
        }
        return m as String
    }
}

extension ProjectStore {
    func runSearch() {
        guard let re = ProjectSearch.regex(searchQuery, searchOptions) else { searchHits = []; return }
        let docs = searchOptions.includeReferences ? allDocs : chapters
        var hits: [SearchHit] = []
        for d in docs { hits += ProjectSearch.find(re, path: d.path, text: text(d.path)) }
        searchHits = hits
        revision += 1
    }

    func replace(_ hits: [SearchHit], with r: String) {
        guard let re = ProjectSearch.regex(searchQuery, searchOptions), !hits.isEmpty else { return }
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        for (p, hs) in Dictionary(grouping: hits, by: \.path) {
            let t = ProjectSearch.replace(hs, in: text(p), with: r, re: re, regexMode: searchOptions.regex)
            drafts[p] = nil
            commit(p, t, kind: "edit", summary: "Replaced \(hs.count)× “\(searchQuery)” with “\(r)”")
        }
        toast = "Replaced \(hits.count) match\(hits.count == 1 ? "" : "es") in \(Set(hits.map(\.path)).count) file(s) — each file got a history step."
        runSearch()
    }
}

// MARK: - EPUB export

enum EPUBBuilder {
    struct Book { var title: String; var author: String; var language = "en"; var chapters: [(title: String, xhtml: String)]; var cover: URL? }

    static func xhtml(_ body: String, title: String) -> String {
        let fixed = body.replacingOccurrences(of: "<br>", with: "<br/>").replacingOccurrences(of: "<hr>", with: "<hr/>")
        return """
        <?xml version="1.0" encoding="utf-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <head><title>\(PlatformExporter.escape(title))</title><link rel="stylesheet" type="text/css" href="style.css"/></head>
        <body><h1>\(PlatformExporter.escape(title))</h1>
        \(fixed)
        </body></html>
        """
    }

    /// Writes an EPUB 3 file. Uses the system `zip` (mimetype stored first, uncompressed, as the spec requires).
    static func write(_ b: Book, to dest: URL) throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("margin-epub-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        let oebps = dir.appendingPathComponent("OEBPS")
        try fm.createDirectory(at: dir.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        try fm.createDirectory(at: oebps, withIntermediateDirectories: true)
        try "application/epub+zip".write(to: dir.appendingPathComponent("mimetype"), atomically: true, encoding: .ascii)
        try """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """.write(to: dir.appendingPathComponent("META-INF/container.xml"), atomically: true, encoding: .utf8)
        try """
        body { font-family: serif; line-height: 1.5; margin: 0 5%; }
        h1 { text-align: center; margin: 2em 0 1.5em; font-size: 1.5em; }
        p { margin: 0 0 0.8em; text-indent: 0; }
        table { width: 100%; border-collapse: collapse; margin: 1em 0; }
        td { border: 1px solid #888; padding: 0.6em 0.9em; }
        """.write(to: oebps.appendingPathComponent("style.css"), atomically: true, encoding: .utf8)
        var manifest = "<item id=\"css\" href=\"style.css\" media-type=\"text/css\"/>\n<item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>\n"
        var spine = ""
        var nav = ""
        if let cover = b.cover, let data = try? Data(contentsOf: cover) {
            let ext = cover.pathExtension.lowercased()
            try data.write(to: oebps.appendingPathComponent("cover.\(ext)"))
            manifest += "<item id=\"cover-image\" href=\"cover.\(ext)\" media-type=\"image/\(ext == "jpg" ? "jpeg" : ext)\" properties=\"cover-image\"/>\n"
            try """
            <?xml version="1.0" encoding="utf-8"?><!DOCTYPE html><html xmlns="http://www.w3.org/1999/xhtml"><head><title>Cover</title></head>
            <body style="margin:0;text-align:center"><img src="cover.\(ext)" alt="Cover" style="max-width:100%;max-height:100%"/></body></html>
            """.write(to: oebps.appendingPathComponent("cover.xhtml"), atomically: true, encoding: .utf8)
            manifest += "<item id=\"cover\" href=\"cover.xhtml\" media-type=\"application/xhtml+xml\"/>\n"
            spine += "<itemref idref=\"cover\"/>\n"
        }
        for (i, c) in b.chapters.enumerated() {
            let f = String(format: "ch%04d.xhtml", i + 1)
            try c.xhtml.write(to: oebps.appendingPathComponent(f), atomically: true, encoding: .utf8)
            manifest += "<item id=\"c\(i + 1)\" href=\"\(f)\" media-type=\"application/xhtml+xml\"/>\n"
            spine += "<itemref idref=\"c\(i + 1)\"/>\n"
            nav += "<li><a href=\"\(f)\">\(PlatformExporter.escape(c.title))</a></li>\n"
        }
        let iso = ISO8601DateFormatter().string(from: Date())
        try """
        <?xml version="1.0" encoding="utf-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="uid">urn:uuid:\(UUID().uuidString)</dc:identifier>
        <dc:title>\(PlatformExporter.escape(b.title))</dc:title>
        <dc:creator>\(PlatformExporter.escape(b.author))</dc:creator>
        <dc:language>\(b.language)</dc:language>
        <meta property="dcterms:modified">\(iso.prefix(19))Z</meta>
        </metadata>
        <manifest>
        \(manifest)</manifest>
        <spine>
        \(spine)</spine>
        </package>
        """.write(to: oebps.appendingPathComponent("content.opf"), atomically: true, encoding: .utf8)
        try """
        <?xml version="1.0" encoding="utf-8"?><!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head>
        <body><nav epub:type="toc"><h1>Contents</h1><ol>
        \(nav)</ol></nav></body></html>
        """.write(to: oebps.appendingPathComponent("nav.xhtml"), atomically: true, encoding: .utf8)
        try? fm.removeItem(at: dest)
        for args in [["-X0", dest.path, "mimetype"], ["-rX9", dest.path, "META-INF", "OEBPS"]] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            p.arguments = ["-q"] + args
            p.currentDirectoryURL = dir
            try p.run(); p.waitUntilExit()
            if p.terminationStatus != 0 { throw NSError(domain: "Margin", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "zip failed"]) }
        }
    }
}

extension ProjectStore {
    func exportEPUB(_ paths: [String]? = nil) {
        if paths == nil { exportBookEPUB(); return }   // the themed book EPUB (Book panel settings)
        guard let root else { return }
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        let list = paths ?? chapters.map(\.path)
        guard !list.isEmpty else { toast = "No chapters to export."; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "epub")!]
        panel.nameFieldStringValue = "\(projectName).epub"
        panel.message = "Export \(list.count) chapters as an EPUB e-book (for Kindle, Apple Books, Patreon or a store)."
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        let author = UserDefaults.standard.string(forKey: "epubAuthor") ?? NSFullUserName()
        let settings = ExportSettings(platform: .generic, preNote: "", postNote: "")
        let cover = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))?
            .first { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) && $0.lastPathComponent.lowercased().contains("cover") }
        let chs = list.map { p -> (String, String) in
            let c = PlatformExporter.convert(text(p), settings: settings)
            let title = c.title.isEmpty ? displayName(p) : c.title
            return (title, EPUBBuilder.xhtml(c.html, title: title))
        }
        do {
            try EPUBBuilder.write(.init(title: projectName, author: author, chapters: chs.map { (title: $0.0, xhtml: $0.1) }, cover: cover), to: dest)
            toast = "EPUB saved: \(dest.lastPathComponent) (\(list.count) chapters\(cover != nil ? ", with cover" : ""))."
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        } catch {
            toast = "EPUB export failed: \(error.localizedDescription)"
        }
    }
}
