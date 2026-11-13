import Foundation
import AppKit

// MARK: - Book settings & themes
//
// Print and e-book layout, Vellum/Atticus-style: one set of book settings drives both a print-ready PDF
// (trim size, mirrored margins with a KDP-sized gutter, justified + hyphenated text, chapters opening on the
// right, drop caps, small-caps lead-ins, running heads, page numbers, ornamental scene breaks, boxed system
// windows, front and back matter, contents with page numbers) and a matching EPUB.

struct BookSettings: Codable, Equatable {
    var title = ""
    var subtitle = ""
    var author = ""
    var publisher = ""
    var year = Calendar.current.component(.year, from: Date())
    var isbnPrint = ""
    var isbnEbook = ""
    var copyrightExtra = "This is a work of fiction. Names, characters, places and incidents are products of the author's imagination or are used fictitiously."
    var dedication = ""
    var epigraph = ""
    var epigraphSource = ""
    var includeTOC = true
    var firstChapter: String?          // chapter paths (nil = first / last)
    var lastChapter: String?
    var includeSideChapters = true
    var authorNotePath: String?        // a reference file used as back matter
    var aboutAuthor = ""
    var alsoBy = ""
    var theme = "classic"
    var trim = "5x8"
    var fontSize: Double = 11
    var dropCaps = true
    var smallCapsLead = true
    var startOnRight = true
    var runningHeads = true
    var numberStyle = "words"          // words, numerals, none
}

struct BookTheme: Identifiable, Hashable {
    let id: String
    let name: String
    let about: String
    let body: String
    let heading: String
    let ornament: String
    let headingStyle: String           // centered, left, ornate, serial
    let dropLines: Int

    static let all: [BookTheme] = [
        BookTheme(id: "classic", name: "Classic", about: "Baskerville, centred chapter openings, fleuron scene breaks. Literary fiction look.",
                  body: "Baskerville", heading: "Baskerville", ornament: "❦", headingStyle: "centered", dropLines: 3),
        BookTheme(id: "fantasy", name: "Fantasy", about: "Hoefler Text with ornate star dividers and a tall drop cap. Epic/portal fantasy look.",
                  body: "Hoefler Text", heading: "Hoefler Text", ornament: "✦", headingStyle: "ornate", dropLines: 4),
        BookTheme(id: "modern", name: "Modern", about: "Charter body, bold left-aligned Avenir headings, dot scene breaks. Thriller/contemporary look.",
                  body: "Charter", heading: "Avenir Next", ornament: "•  •  •", headingStyle: "left", dropLines: 0),
        BookTheme(id: "serial", name: "Web serial", about: "Iowan Old Style, compact headings, crisp system-window boxes. Made for LitRPG and progression fantasy.",
                  body: "Iowan Old Style", heading: "Avenir Next", ornament: "◆", headingStyle: "serial", dropLines: 2),
    ]
    static func named(_ id: String) -> BookTheme { all.first { $0.id == id } ?? all[0] }
}

struct TrimSize: Identifiable, Hashable {
    let id: String; let name: String; let width: Double; let height: Double   // inches
    static let all: [TrimSize] = [
        TrimSize(id: "5x8", name: "5 × 8 in (trade paperback)", width: 5, height: 8),
        TrimSize(id: "5.25x8", name: "5.25 × 8 in", width: 5.25, height: 8),
        TrimSize(id: "5.5x8.5", name: "5.5 × 8.5 in", width: 5.5, height: 8.5),
        TrimSize(id: "6x9", name: "6 × 9 in", width: 6, height: 9),
        TrimSize(id: "a5", name: "A5 (148 × 210 mm)", width: 5.83, height: 8.27),
        TrimSize(id: "4.25x6.87", name: "4.25 × 6.87 in (mass market)", width: 4.25, height: 6.87),
    ]
    static func named(_ id: String) -> TrimSize { all.first { $0.id == id } ?? all[0] }
}

// MARK: - Chapter Markdown → book blocks

struct BookChapter {
    var path: String
    var label: String?        // "Chapter One", "Prologue", "Side Three"
    var title: String         // "Restless"
    var blocks: [Block]
    enum Block: Equatable { case para(String), subheading(String), scene, box([String]), bullet(String) }
    var tocName: String { [label, title.isEmpty ? nil : title].compactMap { $0 }.joined(separator: ": ") }
}

enum BookText {
    static let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
                       "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    static let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]

    static func words(_ n: Int) -> String {
        if n < 20 { return ones[max(0, n)].capitalized }
        if n < 100 { return (tens[n / 10] + (n % 10 > 0 ? "-" + ones[n % 10] : "")).capitalized }
        if n < 1000 { return ones[n / 100].capitalized + " Hundred" + (n % 100 > 0 ? " and " + words(n % 100) : "") }
        return String(n)
    }

    /// "Forty-Six" → 46, "12" → 12, otherwise nil.
    static func number(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        if let n = Int(t) { return n }
        var total = 0, found = false
        for part in t.split(whereSeparator: { $0 == "-" || $0 == " " }).map(String.init) {
            if let i = ones.firstIndex(of: part) { total += i; found = true }
            else if let i = tens.firstIndex(of: part), i >= 2 { total += i * 10; found = true }
            else if part == "hundred" { total = max(1, total) * 100; found = true }
            else if part == "and" { continue }
            else { return nil }
        }
        return found ? total : nil
    }

    static func parse(_ raw: String, path: String, numberStyle: String) -> BookChapter {
        var heading = ""
        var blocks: [BookChapter.Block] = []
        var quote: [String]? = nil
        func flushQuote() { if let q = quote { blocks.append(.box(q)); quote = nil } }
        for line in raw.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix(">") {
                let body = String(t.dropFirst()).trimmingCharacters(in: .whitespaces)
                if quote == nil { quote = [] }
                quote!.append(body)
                continue
            }
            flushQuote()
            if t.isEmpty { continue }
            if t.hasPrefix("# "), heading.isEmpty { heading = String(t.dropFirst(2)); continue }
            if t.hasPrefix("#") { blocks.append(.subheading(t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))); continue }
            if MarkdownRenderer.sceneMarkers.contains(t) { if blocks.last != .scene && !blocks.isEmpty { blocks.append(.scene) }; continue }
            if t.hasPrefix("- ") || (t.hasPrefix("* ") && !t.hasPrefix("* *")) { blocks.append(.bullet(String(t.dropFirst(2)))); continue }
            blocks.append(.para(t))
        }
        flushQuote()
        while blocks.last == .scene { blocks.removeLast() }
        // "One: Restless" → Chapter One · Restless. "Side Five – Wren: The Call" → Side Five – Wren · The Call.
        var label: String? = nil
        var title = heading
        if let c = heading.firstIndex(of: ":") {
            label = String(heading[..<c]).trimmingCharacters(in: .whitespaces)
            title = String(heading[heading.index(after: c)...]).trimmingCharacters(in: .whitespaces)
        }
        if let l = label, let n = number(l) {
            label = numberStyle == "none" ? nil : "Chapter " + (numberStyle == "numerals" ? String(n) : words(n))
        }
        title = plain(title)
        return BookChapter(path: path, label: label.map(plain), title: title, blocks: blocks)
    }

    static func plain(_ s: String) -> String { s.replacingOccurrences(of: "\\*", with: "\u{1}").replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "\u{1}", with: "*") }

    /// *italic*, **bold** toggles (same rules as the editor) → styled runs.
    static func runs(_ s: String) -> [(text: String, bold: Bool, italic: Bool)] {
        var out: [(String, Bool, Bool)] = []
        var cur = "", bold = false, italic = false
        let chars = Array(s)
        var i = 0
        func flush() { if !cur.isEmpty { out.append((cur, bold, italic)); cur = "" } }
        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count { cur.append(chars[i + 1]); i += 2; continue }
            if c == "*" {
                var n = 0
                while i + n < chars.count, chars[i + n] == "*" { n += 1 }
                flush()
                let used = min(n, 3)
                if used == 3 { bold.toggle(); italic.toggle() } else if used == 2 { bold.toggle() } else { italic.toggle() }
                i += used; continue
            }
            cur.append(c); i += 1
        }
        flush()
        return out
    }

    static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func html(_ s: String) -> String {
        runs(s).map { r in
            var t = escapeHTML(r.text)
            if r.italic { t = "<em>\(t)</em>" }
            if r.bold { t = "<strong>\(t)</strong>" }
            return t
        }.joined()
    }
}

extension NSAttributedString.Key { static let bookBox = NSAttributedString.Key("marginBookBox") }

// MARK: - Print layout

struct PrintResult {
    var pages: Int
    var gutterInches: Double
    var toc: [(String, Int)]
    var seconds: Double
}

final class PrintBook {
    let s: BookSettings
    let theme: BookTheme
    let trim: TrimSize
    let chapters: [BookChapter]
    let backMatter: [BookChapter]

    var pageW: CGFloat { trim.width * 72 }
    var pageH: CGFloat { trim.height * 72 }
    let top: CGFloat = 0.75 * 72, bottom: CGFloat = 0.75 * 72, outside: CGFloat = 0.55 * 72
    var gutter: CGFloat = 0.5 * 72
    var inside: CGFloat { max(0.7 * 72, gutter + 0.25 * 72) }
    var textW: CGFloat { pageW - inside - outside }
    var textH: CGFloat { pageH - top - bottom }
    var size: CGFloat { CGFloat(s.fontSize) }
    var leading: CGFloat { (size * 1.38).rounded() }

    init(settings: BookSettings, chapters: [BookChapter], backMatter: [BookChapter]) {
        s = settings; theme = BookTheme.named(settings.theme); trim = TrimSize.named(settings.trim)
        self.chapters = chapters; self.backMatter = backMatter
    }

    /// KDP's minimum inside margin by page count.
    static func kdpGutter(pages: Int) -> Double {
        switch pages { case ..<151: return 0.375; case ..<301: return 0.5; case ..<501: return 0.625; case ..<701: return 0.75; default: return 0.875 }
    }

    // Fonts
    func font(_ name: String, _ sz: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        var f = NSFont(name: name, size: sz) ?? NSFont(name: "Georgia", size: sz) ?? .systemFont(ofSize: sz)
        let fm = NSFontManager.shared
        if bold { f = fm.convert(f, toHaveTrait: .boldFontMask) }
        if italic { f = fm.convert(f, toHaveTrait: .italicFontMask) }
        return f
    }

    func paraStyle(indent: CGFloat, align: NSTextAlignment = .justified, before: CGFloat = 0, after: CGFloat = 0) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.alignment = align
        p.firstLineHeadIndent = indent
        p.minimumLineHeight = leading
        p.maximumLineHeight = leading
        p.paragraphSpacingBefore = before
        p.paragraphSpacing = after
        p.hyphenationFactor = align == .justified ? 0.9 : 0
        return p
    }

    func styled(_ s: String, size sz: CGFloat, style: NSParagraphStyle, fontName: String? = nil, extra: [NSAttributedString.Key: Any] = [:]) -> NSMutableAttributedString {
        let out = NSMutableAttributedString()
        for r in BookText.runs(s) {
            var a: [NSAttributedString.Key: Any] = [.font: font(fontName ?? theme.body, sz, bold: r.bold, italic: r.italic), .foregroundColor: NSColor.black, .paragraphStyle: style]
            a.merge(extra) { _, b in b }
            out.append(NSAttributedString(string: r.text, attributes: a))
        }
        return out
    }

    /// The body text of a chapter, plus the drop-cap letter that will be drawn by hand (if any).
    func body(_ c: BookChapter, ornaments: Bool = true) -> (NSAttributedString, String?) {
        let out = NSMutableAttributedString()
        var first = true
        var drop: String?
        var dropDone = false
        let indent = (size * 1.4).rounded()
        for b in c.blocks {
            switch b {
            case .para(var t):
                let style = paraStyle(indent: first ? 0 : indent)
                var lead = ""
                if first {
                    // Drop cap: only when the paragraph starts with a letter (dialogue openings get a small-caps lead-in only).
                    if s.dropCaps, theme.dropLines > 0, !dropDone, let f = t.first, f.isLetter {
                        drop = String(f); t.removeFirst()
                    }
                    dropDone = true
                    if s.smallCapsLead {
                        let plainT = BookText.plain(t)
                        if !t.hasPrefix("*") {
                            let words = plainT.split(separator: " ", omittingEmptySubsequences: false)
                            let n = min(words.count, words.count > 4 ? (drop == nil ? 3 : 3) : words.count)
                            lead = words.prefix(n).joined(separator: " ")
                            t = String(t.dropFirst(min(t.count, lead.count)))
                        }
                    }
                }
                let p = NSMutableAttributedString()
                if !lead.isEmpty {
                    p.append(NSAttributedString(string: lead.uppercased(), attributes: [.font: font(theme.body, size * 0.82), .kern: size * 0.06,
                                                                                        .foregroundColor: NSColor.black, .paragraphStyle: style]))
                }
                p.append(styled(t, size: size, style: style))
                p.append(NSAttributedString(string: "\n", attributes: [.font: font(theme.body, size), .paragraphStyle: style]))
                out.append(p)
                first = false
            case .scene:
                let st = paraStyle(indent: 0, align: .center, before: leading * 0.5, after: leading * 0.5)
                out.append(NSAttributedString(string: (ornaments ? theme.ornament : "* * *") + "\n", attributes: [.font: font(theme.body, size), .foregroundColor: NSColor.darkGray, .paragraphStyle: st]))
                first = true
            case .subheading(let t):
                let st = paraStyle(indent: 0, align: .center, before: leading, after: leading * 0.5)
                out.append(styled(t.uppercased() + "\n", size: size * 0.9, style: st, extra: [.kern: size * 0.08]))
                first = true
            case .bullet(let t):
                let st = paraStyle(indent: 0, align: .left)
                st.headIndent = size * 1.4
                st.tabStops = [NSTextTab(textAlignment: .left, location: size * 1.4)]
                out.append(styled("•\t" + t + "\n", size: size, style: st))
            case .box(let lines):
                // A bordered box (system windows, letters, Codex records): indented here, border drawn per page,
                // so a long box can continue onto the next page.
                boxCounter += 1
                let content = lines.isEmpty ? [""] : lines
                let pad = (size * 0.75).rounded()
                for (li, line) in content.enumerated() {
                    let st = paraStyle(indent: pad, align: .left,
                                       before: li == 0 ? (leading * 0.8).rounded() : 0, after: li == content.count - 1 ? (leading * 0.8).rounded() : 0)
                    st.headIndent = pad; st.tailIndent = -pad
                    st.minimumLineHeight = (leading * 0.92).rounded(); st.maximumLineHeight = st.minimumLineHeight
                    out.append(styled((line.isEmpty ? " " : line) + "\n", size: size * 0.9, style: st, extra: [.bookBox: boxCounter]))
                }
                first = true
            }
        }
        return (out, drop)
    }

    // Pages
    enum Page {
        case blank
        case title, copyright, dedication
        case toc(Int)                              // index into tocPages
        case text(chapter: Int, container: Int, opening: Bool, back: Bool)
    }

    struct Laid {
        let chapter: BookChapter
        let storage: NSTextStorage
        let lm: NSLayoutManager
        var containers: [NSTextContainer]
        let drop: String?
    }

    var laid: [Laid] = []
    var boxCounter = 0

    /// Borders (and the web-serial shading) around boxed paragraphs on one page.
    func drawBoxes(_ lm: NSLayoutManager, _ tc: NSTextContainer, glyphs: NSRange, origin: NSPoint) {
        guard let storage = lm.textStorage else { return }
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var rects: [Int: NSRect] = [:]
        storage.enumerateAttribute(.bookBox, in: chars) { v, r, _ in
            guard let id = v as? Int else { return }
            let g = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            var u = NSRect.null
            lm.enumerateLineFragments(forGlyphRange: NSIntersectionRange(g, glyphs)) { _, used, _, _, _ in u = u.union(used) }
            if !u.isNull { rects[id] = (rects[id] ?? .null).union(u) }
        }
        for (_, r) in rects {
            let box = NSRect(x: origin.x, y: origin.y + r.minY - size * 0.45, width: textW, height: r.height + size * 0.9)
            if theme.headingStyle == "serial" { NSColor(white: 0.94, alpha: 1).setFill(); box.fill() }
            NSColor(white: 0.3, alpha: 1).setStroke()
            let path = NSBezierPath(rect: box.insetBy(dx: 0.3, dy: 0.3)); path.lineWidth = 0.6; path.stroke()
        }
    }
    var pages: [Page] = []
    var tocStorage: NSTextStorage?
    var tocLM: NSLayoutManager?
    var tocContainers: [NSTextContainer] = []
    var firstNumberedPage = 0
    var tocEntries: [(String, Int)] = []

    var sink: CGFloat { (textH * 0.3).rounded() }

    func layoutChapter(_ c: BookChapter) -> Laid {
        let (attr, drop) = body(c)
        let storage = NSTextStorage(attributedString: attr)
        let lm = NSLayoutManager()
        lm.usesFontLeading = false
        storage.addLayoutManager(lm)
        var containers: [NSTextContainer] = []
        var first = true
        while true {
            let h = first ? textH - sink : textH
            let tc = NSTextContainer(size: NSSize(width: textW, height: h))
            tc.lineFragmentPadding = 0
            if first, let d = drop {
                let f = dropFont(d)
                var chars = Array(d.utf16); var glyph = CGGlyph()
                let gw: CGFloat = CTFontGetGlyphsForCharacters(f as CTFont, &chars, &glyph, 1)
                    ? { let p = NSBezierPath(); p.move(to: .zero); p.append(withCGGlyph: glyph, in: f); return p.bounds.width }()
                    : NSAttributedString(string: d, attributes: [.font: f]).size().width
                let dropW = gw + size * 0.45
                tc.exclusionPaths = [NSBezierPath(rect: NSRect(x: 0, y: 0, width: dropW, height: leading * CGFloat(theme.dropLines) - 2))]
            }
            lm.addTextContainer(tc)
            containers.append(tc)
            let r = lm.glyphRange(for: tc)
            if NSMaxRange(r) >= lm.numberOfGlyphs || (r.length == 0 && !first) { break }
            if containers.count > 400 { break }   // a single chapter never needs more pages; guards against layout loops
            first = false
        }
        // Drop trailing empty containers.
        while containers.count > 1, lm.glyphRange(for: containers.last!).length == 0 { containers.removeLast() }
        return Laid(chapter: c, storage: storage, lm: lm, containers: containers, drop: drop)
    }

    func dropFont(_ d: String) -> NSFont {
        let probe = font(theme.heading, 100)
        let target = leading * CGFloat(max(1, theme.dropLines) - 1) + font(theme.body, size).capHeight
        return font(theme.heading, 100 * target / max(1, probe.capHeight))
    }

    func paginate() {
        pages = []
        func addRecto() { if pages.count % 2 == 1 { pages.append(.blank) } }   // pages[0] is page 1 (a right-hand page)
        pages.append(.title)
        pages.append(.copyright)
        if !s.dedication.isEmpty || !s.epigraph.isEmpty { pages.append(.dedication) }
        if s.includeTOC {
            addRecto()
            for i in tocContainers.indices { pages.append(.toc(i)) }
        }
        tocEntries = []
        for (ci, l) in laid.enumerated() {
            let back = ci >= chapters.count
            if s.startOnRight { addRecto() }
            if firstNumberedPage == 0 && !back { firstNumberedPage = pages.count }
            tocEntries.append((l.chapter.tocName, pages.count - firstNumberedPage + 1))
            for k in l.containers.indices { pages.append(.text(chapter: ci, container: k, opening: k == 0, back: back)) }
        }
    }

    func buildTOC() {
        let st = paraStyle(indent: 0, align: .left, after: leading * 0.15)
        st.tabStops = [NSTextTab(textAlignment: .right, location: textW)]
        st.headIndent = size; st.tailIndent = -size * 2.2
        let a = NSMutableAttributedString()
        for (name, page) in tocEntries {
            a.append(NSAttributedString(string: "\(name)\t\(page)\n", attributes: [.font: font(theme.body, size * 0.95), .foregroundColor: NSColor.black, .paragraphStyle: st]))
        }
        let storage = NSTextStorage(attributedString: a)
        let lm = NSLayoutManager()
        storage.addLayoutManager(lm)
        var cs: [NSTextContainer] = []
        while true {
            let tc = NSTextContainer(size: NSSize(width: textW, height: cs.isEmpty ? textH - sink * 0.6 : textH))
            tc.lineFragmentPadding = 0
            lm.addTextContainer(tc); cs.append(tc)
            if NSMaxRange(lm.glyphRange(for: tc)) >= lm.numberOfGlyphs || cs.count > 40 { break }
        }
        tocStorage = storage; tocLM = lm; tocContainers = cs
    }

    /// Lays out the whole book. Two passes: the gutter depends on the page count, and the contents' page numbers on the layout.
    func layout() {
        gutter = PrintBook.kdpGutter(pages: 300) * 72
        for pass in 0..<2 {
            laid = (chapters + backMatter).map(layoutChapter)
            tocEntries = (chapters + backMatter).map { ($0.tocName, 0) }
            buildTOC()
            firstNumberedPage = 0
            paginate()
            buildTOC()          // now with real page numbers (same length, so pagination holds)
            let needed = PrintBook.kdpGutter(pages: pages.count) * 72
            if pass == 0 && abs(needed - gutter) > 0.5 { gutter = needed } else { break }
        }
    }

    // Drawing
    func render(to url: URL) -> Bool {
        var box = CGRect(x: 0, y: 0, width: pageW, height: pageH)
        let meta: [CFString: Any] = [kCGPDFContextTitle: s.title, kCGPDFContextAuthor: s.author, kCGPDFContextCreator: "Margin"]
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, meta as CFDictionary) else { return false }
        for (i, p) in pages.enumerated() {
            ctx.beginPDFPage(nil)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: pageH); ctx.scaleBy(x: 1, y: -1)
            let g = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = g
            draw(p, physical: i + 1)
            NSGraphicsContext.restoreGraphicsState()
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return true
    }

    func left(_ physical: Int) -> CGFloat { physical % 2 == 1 ? inside : outside }   // odd = right-hand page: gutter on the left

    func centered(_ a: NSAttributedString, y: CGFloat, physical: Int) -> CGFloat {
        let r = a.boundingRect(with: NSSize(width: textW, height: 10000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        a.draw(with: NSRect(x: left(physical), y: y, width: textW, height: r.height + 4), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return y + r.height
    }

    func centerText(_ t: String, font f: NSFont, color: NSColor = .black, kern: CGFloat = 0) -> NSAttributedString {
        let p = NSMutableParagraphStyle(); p.alignment = .center
        return NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: color, .paragraphStyle: p, .kern: kern])
    }

    func draw(_ p: Page, physical: Int) {
        let x = left(physical)
        switch p {
        case .blank: break
        case .title:
            var y = pageH * 0.28
            y = centered(centerText(s.title.isEmpty ? "Untitled" : s.title, font: font(theme.heading, size * 2.6, bold: theme.headingStyle == "left" || theme.headingStyle == "serial")), y: y, physical: physical) + size
            if !s.subtitle.isEmpty { y = centered(centerText(s.subtitle, font: font(theme.body, size * 1.25, italic: true)), y: y, physical: physical) + size }
            _ = centered(centerText(theme.ornament, font: font(theme.body, size * 1.2), color: .darkGray), y: y + size, physical: physical)
            _ = centered(centerText(s.author.uppercased(), font: font(theme.heading, size * 1.1), kern: size * 0.15), y: pageH * 0.62, physical: physical)
            if !s.publisher.isEmpty { _ = centered(centerText(s.publisher, font: font(theme.body, size * 0.85)), y: pageH - bottom - size * 2, physical: physical) }
        case .copyright:
            var lines = ["Copyright © \(s.year) \(s.author)", "", "All rights reserved. No part of this book may be reproduced in any form without written permission from the author, except for brief quotations in reviews."]
            if !s.copyrightExtra.isEmpty { lines += ["", s.copyrightExtra] }
            if !s.isbnPrint.isEmpty { lines += ["", "ISBN \(s.isbnPrint) (paperback)"] }
            if !s.isbnEbook.isEmpty { lines.append("ISBN \(s.isbnEbook) (ebook)") }
            if !s.publisher.isEmpty { lines += ["", "Published by \(s.publisher)"] }
            let st = NSMutableParagraphStyle(); st.alignment = .left; st.paragraphSpacing = 0; st.lineSpacing = 1.5
            let a = NSAttributedString(string: lines.joined(separator: "\n"), attributes: [.font: font(theme.body, size * 0.78), .foregroundColor: NSColor.black, .paragraphStyle: st])
            let r = a.boundingRect(with: NSSize(width: textW, height: 10000), options: [.usesLineFragmentOrigin])
            a.draw(with: NSRect(x: x, y: pageH - bottom - r.height, width: textW, height: r.height + 4), options: [.usesLineFragmentOrigin])
        case .dedication:
            var y = pageH * 0.3
            if !s.dedication.isEmpty { y = centered(centerText(s.dedication, font: font(theme.body, size * 1.05, italic: true)), y: y, physical: physical) + size * 3 }
            if !s.epigraph.isEmpty {
                y = centered(centerText(s.epigraph, font: font(theme.body, size, italic: true)), y: y, physical: physical) + size * 0.8
                if !s.epigraphSource.isEmpty { _ = centered(centerText("— " + s.epigraphSource, font: font(theme.body, size * 0.9)), y: y, physical: physical) }
            }
        case .toc(let i):
            if i == 0 { drawHeading(BookChapter(path: "", label: nil, title: "Contents", blocks: []), physical: physical, small: true) }
            guard let lm = tocLM, i < tocContainers.count else { break }
            let r = lm.glyphRange(for: tocContainers[i])
            let origin = NSPoint(x: x, y: top + (i == 0 ? sink * 0.6 : 0))
            lm.drawGlyphs(forGlyphRange: r, at: origin)
        case let .text(ci, k, opening, back):
            let l = laid[ci]
            let origin = NSPoint(x: x, y: top + (opening ? sink : 0))
            if opening { drawHeading(l.chapter, physical: physical, small: back) }
            let r = l.lm.glyphRange(for: l.containers[k])
            drawBoxes(l.lm, l.containers[k], glyphs: r, origin: origin)
            l.lm.drawGlyphs(forGlyphRange: r, at: origin)
            if opening, let d = l.drop { drawDropCap(d, lm: l.lm, glyphs: r, origin: origin) }
            // Running heads and folios (none on chapter openings).
            let number = physical - firstNumberedPage
            if number >= 1 {
                let folio = centerText(String(number), font: font(theme.body, size * 0.85))
                _ = centered(folio, y: pageH - bottom + size * 1.6, physical: physical)
                if s.runningHeads && !opening {
                    let head = physical % 2 == 0 ? (s.author.isEmpty ? s.title : s.author) : (l.chapter.title.isEmpty ? (l.chapter.label ?? s.title) : l.chapter.title)
                    _ = centered(centerText(head.uppercased(), font: font(theme.body, size * 0.72), color: .darkGray, kern: size * 0.12), y: top - size * 2.4, physical: physical)
                }
            }
        }
    }

    /// Draws the drop letter as an outline, from the cap height of the first line to the baseline of line N,
    /// measured on the lines TextKit actually set.
    func drawDropCap(_ d: String, lm: NSLayoutManager, glyphs: NSRange, origin: NSPoint) {
        var baselines: [CGFloat] = []
        lm.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, g, stop in
            baselines.append(rect.minY + lm.location(forGlyphAt: g.location).y)
            if baselines.count >= self.theme.dropLines { stop.pointee = true }
        }
        guard let firstBase = baselines.first, let lastBase = baselines.last else { return }
        let body = font(theme.body, size)
        let capTop = firstBase - body.capHeight
        let probe = font(theme.heading, 100)
        let f = font(theme.heading, 100 * (lastBase - capTop) / max(1, probe.capHeight))
        var chars = Array(d.utf16)
        var glyph = CGGlyph()
        guard CTFontGetGlyphsForCharacters(f as CTFont, &chars, &glyph, 1) else { return }
        let path = NSBezierPath()
        path.move(to: .zero)
        path.append(withCGGlyph: glyph, in: f)
        let minX = path.bounds.minX
        var t = AffineTransform()
        t.translate(x: origin.x - minX, y: origin.y + lastBase)
        t.scale(x: 1, y: -1)
        path.transform(using: t)
        NSColor.black.setFill()
        path.fill()
    }

    func drawHeading(_ c: BookChapter, physical: Int, small: Bool) {
        let x = left(physical)
        var y = top + sink * 0.18
        switch theme.headingStyle {
        case "left", "serial":
            let lf = font(theme.heading, size * (theme.headingStyle == "left" ? 0.9 : 0.85), bold: true)
            if let label = c.label {
                NSAttributedString(string: label.uppercased(), attributes: [.font: lf, .foregroundColor: NSColor.darkGray, .kern: size * 0.12]).draw(at: NSPoint(x: x, y: y))
                y += lf.ascender - lf.descender + size * 0.4
            }
            let tf = font(theme.heading, size * (small ? 1.5 : 1.9), bold: true)
            let t = NSAttributedString(string: c.title.isEmpty ? (c.label ?? "") : c.title, attributes: [.font: tf, .foregroundColor: NSColor.black])
            let r = t.boundingRect(with: NSSize(width: textW, height: 1000), options: [.usesLineFragmentOrigin])
            t.draw(with: NSRect(x: x, y: y, width: textW, height: r.height + 2), options: [.usesLineFragmentOrigin])
            y += r.height + size * 0.6
            NSColor.black.setFill()
            NSRect(x: x, y: y, width: theme.headingStyle == "serial" ? textW : size * 3, height: theme.headingStyle == "serial" ? 0.6 : 1.5).fill()
        default:
            if theme.headingStyle == "ornate" { y = centered(centerText("✦  ✦  ✦", font: font(theme.body, size * 0.8), color: .darkGray), y: y, physical: physical) + size * 0.8 }
            if let label = c.label {
                y = centered(centerText(label.uppercased(), font: font(theme.heading, size * 0.9), kern: size * 0.2), y: y, physical: physical) + size * 0.7
            }
            let title = c.title.isEmpty ? "" : c.title
            if !title.isEmpty {
                y = centered(centerText(title, font: font(theme.heading, size * (small ? 1.5 : 1.75), italic: theme.headingStyle == "centered")), y: y, physical: physical) + size * 0.5
            }
            if theme.headingStyle == "ornate" { _ = centered(centerText("❧", font: font(theme.body, size * 1.1), color: .darkGray), y: y, physical: physical) }
        }
    }

    func result(seconds: Double) -> PrintResult {
        PrintResult(pages: pages.count, gutterInches: gutter / 72, toc: tocEntries, seconds: seconds)
    }
}

// MARK: - EPUB (themed)

enum BookEPUB {
    static func css(_ t: BookTheme) -> String {
        let serif = "\"\(t.body)\", Georgia, serif"
        let head = t.headingStyle == "left" || t.headingStyle == "serial" ? "\"\(t.heading)\", \"Helvetica Neue\", sans-serif" : "\"\(t.heading)\", Georgia, serif"
        let align = t.headingStyle == "left" || t.headingStyle == "serial" ? "left" : "center"
        return """
        body { font-family: \(serif); line-height: 1.45; margin: 0 4%; }
        p { margin: 0; text-indent: 1.4em; text-align: justify; -webkit-hyphens: auto; hyphens: auto; orphans: 2; widows: 2; }
        p.first { text-indent: 0; }
        span.lead { font-variant: small-caps; letter-spacing: 0.04em; }
        span.drop { float: left; font-family: \(head); font-size: \(t.dropLines >= 4 ? "4.1" : "3.15")em; line-height: 0.82; margin: 0.06em 0.08em 0 0; }
        header.chapter { margin: 2.6em 0 2.2em; text-align: \(align); page-break-before: always; }
        header.chapter .label { font-family: \(head); font-size: 0.85em; letter-spacing: 0.18em; text-transform: uppercase; color: #555; margin: 0 0 0.6em; }
        header.chapter h1 { font-family: \(head); font-size: 1.6em; font-weight: \(t.headingStyle == "left" || t.headingStyle == "serial" ? "bold" : "normal"); font-style: \(t.headingStyle == "centered" ? "italic" : "normal"); margin: 0; }
        \(t.headingStyle == "ornate" ? "header.chapter .orn { color: #777; letter-spacing: 0.4em; margin-bottom: 0.8em; }" : "")
        div.scene { text-align: center; margin: 1em 0; color: #555; }
        div.box { border: 1px solid #777; padding: 0.6em 0.9em; margin: 1em 0; \(t.headingStyle == "serial" ? "background: #f2f2f2;" : "") }
        div.box p { text-indent: 0; text-align: left; font-size: 0.93em; }
        ul { margin: 0.6em 0 0.6em 1.2em; padding: 0; }
        h2.sub { font-size: 0.95em; text-align: center; letter-spacing: 0.1em; text-transform: uppercase; margin: 1.2em 0 0.6em; }
        .front { text-align: center; margin-top: 30%; }
        .front h1 { font-family: \(head); font-size: 2em; margin-bottom: 0.4em; }
        .front .sub { font-style: italic; margin-bottom: 2em; }
        .front .author { letter-spacing: 0.15em; text-transform: uppercase; }
        .copyright p { text-indent: 0; text-align: left; font-size: 0.8em; margin-bottom: 0.8em; }
        .dedication { text-align: center; font-style: italic; margin-top: 35%; }
        nav ol { list-style: none; padding: 0; } nav li { margin: 0.35em 0; }
        """
    }

    static func chapterHTML(_ c: BookChapter, theme: BookTheme, s: BookSettings) -> String {
        var h = "<header class=\"chapter\">"
        if theme.headingStyle == "ornate" { h += "<div class=\"orn\">\(theme.ornament) \(theme.ornament) \(theme.ornament)</div>" }
        if let l = c.label { h += "<p class=\"label\">\(BookText.escapeHTML(l))</p>" }
        h += "<h1>\(BookText.escapeHTML(c.title.isEmpty ? (c.label ?? "") : c.title))</h1></header>\n"
        var first = true
        var dropDone = false
        for b in c.blocks {
            switch b {
            case .para(var t):
                if first {
                    var lead = ""
                    var drop = ""
                    if s.dropCaps, theme.dropLines > 0, !dropDone, let f = t.first, f.isLetter { drop = String(f); t.removeFirst() }
                    dropDone = true
                    if s.smallCapsLead, !t.hasPrefix("*") {
                        let words = t.split(separator: " ", omittingEmptySubsequences: false)
                        lead = words.prefix(min(3, words.count)).joined(separator: " ")
                        t = String(t.dropFirst(min(t.count, lead.count)))
                    }
                    h += "<p class=\"first\">" + (drop.isEmpty ? "" : "<span class=\"drop\">\(BookText.escapeHTML(drop))</span>")
                        + (lead.isEmpty ? "" : "<span class=\"lead\">\(BookText.html(lead))</span>") + BookText.html(t) + "</p>\n"
                    first = false
                } else {
                    h += "<p>\(BookText.html(t))</p>\n"
                }
            case .scene: h += "<div class=\"scene\">\(theme.ornament)</div>\n"; first = true
            case .subheading(let t): h += "<h2 class=\"sub\">\(BookText.html(t))</h2>\n"; first = true
            case .bullet(let t): h += "<ul><li>\(BookText.html(t))</li></ul>\n"
            case .box(let lines):
                h += "<div class=\"box\">" + lines.map { $0.isEmpty ? "<p>&#160;</p>" : "<p>\(BookText.html($0))</p>" }.joined() + "</div>\n"
                first = true
            }
        }
        return h
    }

    static func page(_ title: String, _ body: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="en">
        <head><title>\(BookText.escapeHTML(title))</title><link rel="stylesheet" type="text/css" href="style.css"/></head>
        <body>
        \(body)
        </body></html>
        """
    }

    static func write(settings s: BookSettings, chapters: [BookChapter], back: [BookChapter], cover: URL?, to dest: URL) throws {
        let theme = BookTheme.named(s.theme)
        var pages: [(id: String, title: String, html: String, toc: Bool, type: String?)] = []
        var title = "<div class=\"front\"><h1>\(BookText.escapeHTML(s.title))</h1>"
        if !s.subtitle.isEmpty { title += "<p class=\"sub\">\(BookText.escapeHTML(s.subtitle))</p>" }
        title += "<p class=\"author\">\(BookText.escapeHTML(s.author))</p></div>"
        pages.append(("title", "Title Page", page(s.title, title), false, "titlepage"))
        var cp = "<div class=\"copyright\"><p>Copyright © \(s.year) \(BookText.escapeHTML(s.author))</p><p>All rights reserved.</p>"
        if !s.copyrightExtra.isEmpty { cp += "<p>\(BookText.escapeHTML(s.copyrightExtra))</p>" }
        if !s.isbnEbook.isEmpty { cp += "<p>ISBN \(BookText.escapeHTML(s.isbnEbook))</p>" }
        if !s.publisher.isEmpty { cp += "<p>Published by \(BookText.escapeHTML(s.publisher))</p>" }
        pages.append(("copyright", "Copyright", page("Copyright", cp + "</div>"), false, "copyright-page"))
        if !s.dedication.isEmpty || !s.epigraph.isEmpty {
            var d = "<div class=\"dedication\">"
            if !s.dedication.isEmpty { d += "<p>\(BookText.escapeHTML(s.dedication))</p>" }
            if !s.epigraph.isEmpty { d += "<p style=\"margin-top:3em\">\(BookText.escapeHTML(s.epigraph))</p>" + (s.epigraphSource.isEmpty ? "" : "<p>— \(BookText.escapeHTML(s.epigraphSource))</p>") }
            pages.append(("dedication", "Dedication", page("Dedication", d + "</div>"), false, "dedication"))
        }
        for (i, c) in chapters.enumerated() {
            pages.append((String(format: "ch%04d", i + 1), c.tocName, page(c.tocName, chapterHTML(c, theme: theme, s: s)), true, i == 0 ? "bodymatter" : nil))
        }
        for (i, c) in back.enumerated() {
            pages.append((String(format: "back%02d", i + 1), c.tocName, page(c.tocName, chapterHTML(c, theme: theme, s: s)), true, nil))
        }

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("margin-book-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        let oebps = dir.appendingPathComponent("OEBPS")
        try fm.createDirectory(at: dir.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        try fm.createDirectory(at: oebps, withIntermediateDirectories: true)
        try "application/epub+zip".write(to: dir.appendingPathComponent("mimetype"), atomically: true, encoding: .ascii)
        try """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
        """.write(to: dir.appendingPathComponent("META-INF/container.xml"), atomically: true, encoding: .utf8)
        try css(theme).write(to: oebps.appendingPathComponent("style.css"), atomically: true, encoding: .utf8)
        var manifest = "<item id=\"css\" href=\"style.css\" media-type=\"text/css\"/>\n<item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>\n"
        var spine = ""
        if let cover, let data = try? Data(contentsOf: cover) {
            let ext = cover.pathExtension.lowercased()
            try data.write(to: oebps.appendingPathComponent("cover.\(ext)"))
            manifest += "<item id=\"cover-image\" href=\"cover.\(ext)\" media-type=\"image/\(ext == "jpg" ? "jpeg" : ext)\" properties=\"cover-image\"/>\n"
            try page("Cover", "<div style=\"text-align:center\"><img src=\"cover.\(ext)\" alt=\"Cover\" style=\"max-width:100%;max-height:100%\"/></div>")
                .write(to: oebps.appendingPathComponent("cover.xhtml"), atomically: true, encoding: .utf8)
            manifest += "<item id=\"cover\" href=\"cover.xhtml\" media-type=\"application/xhtml+xml\"/>\n"
            spine += "<itemref idref=\"cover\" linear=\"no\"/>\n"
        }
        for p in pages {
            try p.html.write(to: oebps.appendingPathComponent("\(p.id).xhtml"), atomically: true, encoding: .utf8)
            manifest += "<item id=\"\(p.id)\" href=\"\(p.id).xhtml\" media-type=\"application/xhtml+xml\"/>\n"
            spine += "<itemref idref=\"\(p.id)\"/>\n"
            if p.id == "dedication" || (p.id == "copyright" && !pages.contains { $0.id == "dedication" }) { spine += "<itemref idref=\"nav\"/>\n" }
        }
        let toc = pages.filter(\.toc).map { "<li><a href=\"\($0.id).xhtml\">\(BookText.escapeHTML($0.title))</a></li>" }.joined(separator: "\n")
        let landmarks = pages.compactMap { p in p.type.map { "<li><a epub:type=\"\($0)\" href=\"\(p.id).xhtml\">\(BookText.escapeHTML(p.title))</a></li>" } }.joined()
        try page("Contents", "<nav epub:type=\"toc\" id=\"toc\"><h1>Contents</h1><ol>\(toc)</ol></nav><nav epub:type=\"landmarks\" hidden=\"\"><ol>\(landmarks)</ol></nav>")
            .write(to: oebps.appendingPathComponent("nav.xhtml"), atomically: true, encoding: .utf8)
        let iso = ISO8601DateFormatter().string(from: Date())
        try """
        <?xml version="1.0" encoding="utf-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid" xml:lang="en">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="uid">\(s.isbnEbook.isEmpty ? "urn:uuid:\(UUID().uuidString)" : "urn:isbn:\(s.isbnEbook.filter(\.isNumber))")</dc:identifier>
        <dc:title>\(BookText.escapeHTML(s.title))</dc:title>
        <dc:creator>\(BookText.escapeHTML(s.author))</dc:creator>
        <dc:language>en</dc:language>
        \(s.publisher.isEmpty ? "" : "<dc:publisher>\(BookText.escapeHTML(s.publisher))</dc:publisher>")
        <meta property="dcterms:modified">\(iso.prefix(19))Z</meta>
        </metadata>
        <manifest>
        \(manifest)</manifest>
        <spine>
        \(spine)</spine>
        </package>
        """.write(to: oebps.appendingPathComponent("content.opf"), atomically: true, encoding: .utf8)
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
