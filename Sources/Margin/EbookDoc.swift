import Foundation

// MARK: - The chapter as editable e-book blocks
//
// The e-book view is an editable web page. Every block on it (paragraph, system box, scene break, subheading,
// list item) carries the index of the block in the chapter's Markdown it came from. When the author types, the
// page sends back each block either as "unchanged" (Margin keeps the original Markdown byte for byte) or as new
// Markdown. Selections and marks travel as (block, offset in the block's visible text), which Margin maps to and
// from offsets in the Markdown file — so strikes, notes and canon flags work exactly as in Write mode.

struct EbookDoc {
    enum Kind: String { case para, box, scene, sub, bullet }
    struct Block {
        var kind: Kind
        var range: NSRange        // in the source
        var raw: String
    }

    let source: String
    var blocks: [Block] = []
    var headingRange: NSRange?    // the "# Title" line

    init(_ source: String) {
        self.source = source
        let ns = source as NSString
        var pos = 0
        var box: NSRange?
        func flushBox() {
            if let b = box { blocks.append(Block(kind: .box, range: b, raw: ns.substring(with: b))); box = nil }
        }
        while pos < ns.length {
            let full = ns.lineRange(for: NSRange(location: pos, length: 0))
            var line = full
            // Without the line break.
            while line.length > 0, [10, 13].contains(ns.character(at: NSMaxRange(line) - 1)) { line.length -= 1 }
            let t = ns.substring(with: line).trimmingCharacters(in: .whitespaces)
            pos = NSMaxRange(full)
            if t.isEmpty { flushBox(); continue }
            if t.hasPrefix(">") {
                box = box.map { NSRange(location: $0.location, length: NSMaxRange(line) - $0.location) } ?? line
                continue
            }
            flushBox()
            if t.hasPrefix("# "), headingRange == nil, blocks.isEmpty { headingRange = line; continue }
            let kind: Kind
            if MarkdownRenderer.sceneMarkers.contains(t) { kind = .scene }
            else if t.hasPrefix("#") { kind = .sub }
            else if t.hasPrefix("- ") || (t.hasPrefix("* ") && !t.hasPrefix("* *")) { kind = .bullet }
            else { kind = .para }
            blocks.append(Block(kind: kind, range: line, raw: ns.substring(with: line)))
        }
        flushBox()
    }

    // MARK: Visible text ↔ Markdown offsets

    /// For each offset in the block's visible text (UTF-16, as the page counts), the offset in the block's Markdown.
    /// One extra entry for the end.
    static func plainToRaw(_ raw: String, kind: Kind) -> [Int] {
        let u = Array(raw.utf16)
        var map: [Int] = []
        var i = 0
        func skipPrefix() {
            switch kind {
            case .box:
                while i < u.count, u[i] == 0x20 || u[i] == 0x09 { i += 1 }
                if i < u.count, u[i] == 0x3E { i += 1; if i < u.count, u[i] == 0x20 { i += 1 } }   // "> "
            case .sub:
                while i < u.count, u[i] == 0x23 { i += 1 }; if i < u.count, u[i] == 0x20 { i += 1 }
            case .bullet:
                while i < u.count, u[i] == 0x20 { i += 1 }; if i + 1 < u.count { i += 2 }
            default: break
            }
        }
        skipPrefix()
        while i < u.count {
            let c = u[i]
            if c == 0x5C, i + 1 < u.count { map.append(i + 1); i += 2; continue }   // \* → *
            if c == 0x2A { i += 1; continue }                                         // * markup
            if c == 0x0A, kind == .box { map.append(i); i += 1; skipPrefix(); continue }
            map.append(i); i += 1
        }
        map.append(u.count)
        return map
    }

    struct Point: Codable, Hashable { var b: Int; var o: Int }

    /// Source offset of a point on the page.
    /// `end`: the point ends a range — right after the previous visible character (before any closing markup).
    func sourceLocation(_ p: Point, end: Bool = false) -> Int? {
        guard blocks.indices.contains(p.b) else { return nil }
        let blk = blocks[p.b]
        let map = Self.plainToRaw(blk.raw, kind: blk.kind)
        let o = max(0, min(p.o, map.count - 1))
        if end, o > 0 { return blk.range.location + map[o - 1] + 1 }
        return blk.range.location + map[o]
    }

    /// The page point for a source offset (nil outside any block, e.g. in the heading).
    func point(at loc: Int, end: Bool = false) -> Point? {
        guard let b = blocks.firstIndex(where: { loc >= $0.range.location && loc <= NSMaxRange($0.range) }) else { return nil }
        let blk = blocks[b]
        let rel = loc - blk.range.location
        let map = Self.plainToRaw(blk.raw, kind: blk.kind)
        // First visible offset whose raw offset reaches `rel` (for an end, the last one not past it).
        if end { return Point(b: b, o: (map.dropLast().lastIndex { $0 < rel }).map { $0 + 1 } ?? 0) }
        return Point(b: b, o: map.firstIndex { $0 >= rel } ?? map.count - 1)
    }

    // MARK: Writing back

    /// One block as the page sends it back.
    struct Item: Codable { var b: Int?; var same: Bool?; var md: String }

    /// The new chapter text: unchanged blocks keep their exact Markdown and the spacing around them.
    func rebuild(_ items: [Item]) -> String {
        let ns = source as NSString
        let leadEnd = blocks.first?.range.location ?? ns.length
        var out = ns.substring(to: leadEnd)
        if blocks.isEmpty, let h = headingRange { out = ns.substring(to: NSMaxRange(h)) + "\n\n" }
        var used = Set<Int>()
        var prev: Int?      // index of the previous block if it was kept as it was
        var first = true
        for it in items {
            let md = it.md.trimmingCharacters(in: .whitespacesAndNewlines)
            let keep = it.same == true && it.b.map { blocks.indices.contains($0) && !used.contains($0) } == true
            if !keep && md.isEmpty { continue }
            let piece: String
            if keep, let b = it.b { used.insert(b); piece = blocks[b].raw } else { piece = md }
            if first {
                if !out.isEmpty && !out.hasSuffix("\n\n") { out += out.hasSuffix("\n") ? "\n" : "\n\n" }
            } else if keep, let p = prev, let b = it.b, b == p + 1 {
                out += ns.substring(with: NSRange(location: NSMaxRange(blocks[p].range), length: blocks[b].range.location - NSMaxRange(blocks[p].range)))
            } else {
                out += "\n\n"
            }
            out += piece
            prev = keep ? it.b : nil
            first = false
        }
        // The file's ending: as it was after the last block if that block is unchanged, else one line break.
        if let p = prev, p == blocks.count - 1 { out += ns.substring(from: NSMaxRange(blocks[p].range)) }
        else if !first { out += "\n" }
        return out
    }

    // MARK: Page HTML

    func html(theme: BookTheme, settings s: BookSettings, path: String) -> String {
        let c = BookText.parse(source, path: path, numberStyle: s.numberStyle)
        var h = "<header class=\"chapter\" contenteditable=\"false\">"
        if theme.headingStyle == "ornate" { h += "<div class=\"orn\">\(theme.ornament) \(theme.ornament) \(theme.ornament)</div>" }
        if let l = c.label { h += "<p class=\"label\">\(BookText.escapeHTML(l))</p>" }
        h += "<h1>\(BookText.escapeHTML(c.title.isEmpty ? (c.label ?? "") : c.title))</h1></header>\n"
        var first = true, dropDone = false
        for (i, b) in blocks.enumerated() {
            switch b.kind {
            case .para:
                var t = b.raw.trimmingCharacters(in: .whitespaces)
                if first {
                    var drop = "", lead = ""
                    // Drop cap and small-caps lead-in only where the first words carry no formatting.
                    if s.dropCaps, theme.dropLines > 0, !dropDone, let f = t.first, f.isLetter { drop = String(f); t.removeFirst() }
                    dropDone = true
                    if s.smallCapsLead, !t.prefix(60).contains("*"), !t.prefix(60).contains("\\") {
                        let words = t.split(separator: " ", omittingEmptySubsequences: false)
                        lead = words.prefix(min(3, words.count)).joined(separator: " ")
                        t = String(t.dropFirst(min(t.count, lead.count)))
                    }
                    h += "<p class=\"first\" data-b=\"\(i)\">" + (drop.isEmpty ? "" : "<span class=\"drop\">\(BookText.escapeHTML(drop))</span>")
                        + (lead.isEmpty ? "" : "<span class=\"lead\">\(BookText.escapeHTML(lead))</span>") + BookText.html(t) + "</p>\n"
                    first = false
                } else {
                    h += "<p data-b=\"\(i)\">\(BookText.html(t))</p>\n"
                }
            case .scene:
                h += "<div class=\"scene\" data-b=\"\(i)\" contenteditable=\"false\">\(theme.ornament)</div>\n"; first = true
            case .sub:
                h += "<h2 class=\"sub\" data-b=\"\(i)\">\(BookText.html(b.raw.drop { $0 == "#" || $0 == " " }.description))</h2>\n"; first = true
            case .bullet:
                h += "<ul data-b=\"\(i)\"><li>\(BookText.html(String(b.raw.trimmingCharacters(in: .whitespaces).dropFirst(2))))</li></ul>\n"
            case .box:
                let lines = b.raw.components(separatedBy: "\n").map { l -> String in
                    var t = l.trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix(">") { t.removeFirst(); if t.hasPrefix(" ") { t.removeFirst() } }
                    return t
                }
                h += "<div class=\"box\" data-b=\"\(i)\">" + lines.map { $0.isEmpty ? "<p><br></p>" : "<p>\(BookText.html($0))</p>" }.joined() + "</div>\n"
                first = true
            }
        }
        return h
    }
}
