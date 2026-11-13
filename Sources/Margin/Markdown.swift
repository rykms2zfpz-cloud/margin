import AppKit

extension NSAttributedString.Key {
    /// Block type of a rendered paragraph: body, h1–h3, quote, bullet, scene, spacer.
    static let marginBlock = NSAttributedString.Key("marginBlock")
    /// Index of the raw block the paragraph was rendered from (for byte-exact write-back).
    static let marginBlockID = NSAttributedString.Key("marginBlockID")
}

/// Renders chapter Markdown the way a reader sees it, while keeping a map from every
/// rendered character back to its position in the raw file (so selections and
/// annotations always point at the real source text).
enum MarkdownRenderer {
    struct Output {
        let text: NSAttributedString
        /// map[i] = raw UTF-16 index of rendered UTF-16 index i. Has one extra sentinel entry.
        let map: [Int]
        /// The raw source of every block (paragraph, heading, quote group…) and the whitespace after it,
        /// so the editor can write untouched paragraphs back byte for byte.
        var blocks: [RawBlock] = []
        var lead = ""

        func rawRange(fromRendered r: NSRange) -> NSRange {
            guard !map.isEmpty else { return r }
            let s = map[min(r.location, map.count - 1)]
            if r.length == 0 { return NSRange(location: s, length: 0) }
            let lastIdx = min(NSMaxRange(r) - 1, map.count - 1)
            let e = map[lastIdx] + 1
            return NSRange(location: s, length: max(0, e - s))
        }

        func renderedRange(fromRaw r: NSRange) -> NSRange {
            let s = lowerBound(r.location)
            let e = lowerBound(NSMaxRange(r))
            return NSRange(location: s, length: max(0, e - s))
        }

        private func lowerBound(_ raw: Int) -> Int {
            var lo = 0, hi = map.count - 1
            while lo < hi {
                let mid = (lo + hi) / 2
                if map[mid] < raw { lo = mid + 1 } else { hi = mid }
            }
            return min(lo, text.length)
        }
    }

    struct RawBlock { var raw: String; var gap: String }

    private static let star: unichar = 42      // *
    private static let backslash: unichar = 92
    private static let gt: unichar = 62        // >
    private static let hash: unichar = 35

    static func render(_ raw: String, fontSize: CGFloat = 18) -> Output {
        let ns = raw as NSString
        let out = NSMutableAttributedString()
        var map: [Int] = []
        map.reserveCapacity(ns.length + 1)

        var buf: [unichar] = []
        var curBlock: [NSAttributedString.Key: Any] = [.marginBlock: "body"]
        var bufBlock = curBlock
        var blockRanges: [(start: Int, end: Int)] = []
        func beginBlock(_ type: String, start: Int, end: Int, continuing: Bool = false) {
            if continuing, !blockRanges.isEmpty { blockRanges[blockRanges.count - 1].end = end }
            else { blockRanges.append((start, end)) }
            curBlock = [.marginBlock: type, .marginBlockID: blockRanges.count - 1]
        }
        var bufAttrs: [NSAttributedString.Key: Any] = [:]
        var bufKey = -1
        var keyCounter = 0
        func newKey() -> Int { keyCounter += 1; return keyCounter }

        func flush() {
            guard !buf.isEmpty else { return }
            out.append(NSAttributedString(string: String(utf16CodeUnits: buf, count: buf.count), attributes: bufAttrs.merging(bufBlock) { _, b in b }))
            buf.removeAll(keepingCapacity: true)
        }
        func emit(_ c: unichar, raw: Int, attrs: [NSAttributedString.Key: Any], key: Int) {
            if !buf.isEmpty && bufKey != key { flush() }
            if buf.isEmpty { bufAttrs = attrs; bufKey = key; bufBlock = curBlock }
            buf.append(c)
            map.append(raw)
        }
        func emitString(_ s: String, raw: Int, attrs: [NSAttributedString.Key: Any]) {
            let k = newKey()
            for u in s.utf16 { emit(u, raw: raw, attrs: attrs, key: k) }
        }

        let base = Theme.readerFont(size: fontSize)
        let bodyStyle = para()
        let quoteStyle = para(spacing: 2, indent: 28)
        let centerStyle = para(spacing: 18, align: .center)

        func font(_ f: NSFont, bold: Bool, italic: Bool) -> NSFont {
            var f = f
            let fm = NSFontManager.shared
            if bold { f = fm.convert(f, toHaveTrait: .boldFontMask) }
            if italic { f = fm.convert(f, toHaveTrait: .italicFontMask) }
            return f
        }

        func inline(_ range: NSRange, baseFont: NSFont, color: NSColor, style: NSParagraphStyle) {
            var i = range.location
            let end = NSMaxRange(range)
            var bold = false, italic = false
            var attrs: [NSAttributedString.Key: Any] = [:]
            var key = 0
            func refresh() {
                attrs = [.font: font(baseFont, bold: bold, italic: italic), .foregroundColor: color, .paragraphStyle: style]
                key = newKey()
            }
            refresh()
            while i < end {
                let c = ns.character(at: i)
                if c == backslash, i + 1 < end {
                    emit(ns.character(at: i + 1), raw: i + 1, attrs: attrs, key: key)
                    i += 2; continue
                }
                if c == star {
                    var n = 0
                    while i + n < end, ns.character(at: i + n) == star { n += 1 }
                    let used = min(n, 3)
                    if used == 3 { bold.toggle(); italic.toggle() }
                    else if used == 2 { bold.toggle() }
                    else { italic.toggle() }
                    refresh()
                    i += used; continue
                }
                emit(c, raw: i, attrs: attrs, key: key)
                i += 1
            }
        }

        var lineStart = 0
        var prevWasQuote = false
        while lineStart < ns.length {
            var lineEnd = 0, contentsEnd = 0
            ns.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: lineStart, length: 0))
            let lineRange = NSRange(location: lineStart, length: contentsEnd - lineStart)
            let line = ns.substring(with: lineRange)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let newlineAttrs: [NSAttributedString.Key: Any] = [.font: base, .paragraphStyle: bodyStyle]

            // leading whitespace offset
            var lead = 0
            while lead < lineRange.length, ns.character(at: lineStart + lead) == 32 { lead += 1 }
            let contentStart = lineStart + lead

            if trimmed.isEmpty {
                if prevWasQuote { prevWasQuote = false; curBlock = [.marginBlock: "spacer"]; emitString("\n", raw: contentsEnd, attrs: [.font: NSFont.systemFont(ofSize: 6), .paragraphStyle: para(spacing: 6)]) }
            } else if sceneMarkers.contains(trimmed) {
                prevWasQuote = false
                beginBlock("scene", start: lineStart, end: contentsEnd)
                emitString("✦   ✦   ✦", raw: lineStart, attrs: [.font: base, .foregroundColor: Theme.nsDim, .paragraphStyle: centerStyle])
                emitString("\n", raw: contentsEnd, attrs: newlineAttrs)
            } else if ns.character(at: contentStart) == hash {
                prevWasQuote = false
                var level = 0
                while contentStart + level < contentsEnd, ns.character(at: contentStart + level) == hash { level += 1 }
                var textStart = contentStart + level
                if textStart < contentsEnd, ns.character(at: textStart) == 32 { textStart += 1 }
                beginBlock("h\(min(level, 3))", start: lineStart, end: contentsEnd)
                let hf = headingFont(level, fontSize)
                let hs = headingStyle(level)
                inline(NSRange(location: textStart, length: contentsEnd - textStart), baseFont: hf, color: Theme.nsHeading, style: hs)
                emitString("\n", raw: contentsEnd, attrs: [.font: hf, .paragraphStyle: hs])
            } else if ns.character(at: contentStart) == gt {
                // Blockquote (used for Codex windows): teal, indented, slightly smaller.
                beginBlock("quote", start: lineStart, end: contentsEnd, continuing: prevWasQuote)
                var textStart = contentStart + 1
                if textStart < contentsEnd, ns.character(at: textStart) == 32 { textStart += 1 }
                let qf = Theme.readerFont(size: fontSize * 0.92)
                if textStart >= contentsEnd {
                    emitString(" ", raw: contentStart, attrs: [.font: qf, .paragraphStyle: quoteStyle])
                } else {
                    inline(NSRange(location: textStart, length: contentsEnd - textStart), baseFont: qf, color: Theme.nsCodex, style: quoteStyle)
                }
                emitString("\n", raw: contentsEnd, attrs: [.font: qf, .paragraphStyle: quoteStyle])
                prevWasQuote = true
            } else if trimmed.hasPrefix("- ") || (trimmed.hasPrefix("* ") && !trimmed.hasPrefix("* *")) {
                prevWasQuote = false
                beginBlock("bullet", start: lineStart, end: contentsEnd)
                let ls = para(spacing: 4, indent: 20)
                emitString("•  ", raw: contentStart, attrs: [.font: base, .foregroundColor: Theme.nsDim, .paragraphStyle: ls])
                inline(NSRange(location: contentStart + 2, length: contentsEnd - contentStart - 2), baseFont: base, color: Theme.nsText, style: ls)
                emitString("\n", raw: contentsEnd, attrs: newlineAttrs)
            } else {
                prevWasQuote = false
                beginBlock("body", start: lineStart, end: contentsEnd)
                inline(NSRange(location: contentStart, length: contentsEnd - contentStart), baseFont: base, color: Theme.nsText, style: bodyStyle)
                emitString("\n", raw: contentsEnd, attrs: newlineAttrs)
            }
            lineStart = lineEnd
        }
        flush()
        map.append(ns.length)
        var o = Output(text: out, map: map)
        o.lead = blockRanges.first.map { ns.substring(to: $0.start) } ?? raw
        for (i, b) in blockRanges.enumerated() {
            let next = i + 1 < blockRanges.count ? blockRanges[i + 1].start : ns.length
            o.blocks.append(RawBlock(raw: ns.substring(with: NSRange(location: b.start, length: b.end - b.start)),
                                     gap: ns.substring(with: NSRange(location: b.end, length: next - b.end))))
        }
        return o
    }

    static let sceneMarkers: Set<String> = ["* * *", "***", "---", "⁂", "* * * *", "___"]
    static let sceneGlyph = "✦   ✦   ✦"
    static let bulletPrefix = "•  "

    static func para(spacing: CGFloat = 12, align: NSTextAlignment = .left, indent: CGFloat = 0) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 5 * EditorPrefs.lineSpacing
        p.paragraphSpacing = spacing
        p.alignment = align
        p.headIndent = indent
        p.firstLineHeadIndent = indent
        p.tailIndent = indent > 0 ? -indent : 0
        return p
    }
    static func headingFont(_ level: Int, _ fontSize: CGFloat) -> NSFont {
        let size: CGFloat = level == 1 ? fontSize * 1.6 : (level == 2 ? fontSize * 1.3 : fontSize * 1.12)
        return NSFontManager.shared.convert(Theme.readerFont(size: size), toHaveTrait: .boldFontMask)
    }
    static func headingStyle(_ level: Int) -> NSParagraphStyle { para(spacing: level == 1 ? 26 : 14, align: level == 1 ? .center : .left) }

    /// Plain (not bold, not italic) attributes of a block type — used by the editor for new text and block changes.
    static func attributes(block: String, fontSize: CGFloat) -> [NSAttributedString.Key: Any] {
        switch block {
        case "h1", "h2", "h3":
            let l = Int(block.dropFirst()) ?? 1
            return [.font: headingFont(l, fontSize), .foregroundColor: Theme.nsHeading, .paragraphStyle: headingStyle(l), .marginBlock: block]
        case "quote":
            return [.font: Theme.readerFont(size: fontSize * 0.92), .foregroundColor: Theme.nsCodex, .paragraphStyle: para(spacing: 2, indent: 28), .marginBlock: block]
        case "scene":
            return [.font: Theme.readerFont(size: fontSize), .foregroundColor: Theme.nsDim, .paragraphStyle: para(spacing: 18, align: .center), .marginBlock: block]
        case "bullet":
            return [.font: Theme.readerFont(size: fontSize), .foregroundColor: Theme.nsText, .paragraphStyle: para(spacing: 4, indent: 20), .marginBlock: block]
        default:
            return [.font: Theme.readerFont(size: fontSize), .foregroundColor: Theme.nsText, .paragraphStyle: para(), .marginBlock: "body"]
        }
    }

    /// Plain text with markdown markers removed (for statistics).
    static func plain(_ raw: String) -> String {
        render(raw).text.string
    }
}
