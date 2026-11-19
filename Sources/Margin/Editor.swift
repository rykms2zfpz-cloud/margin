import AppKit
import SwiftUI

// MARK: - Editor preferences (Margin › Settings…)

enum EditorPrefs {
    static var d: UserDefaults { .standard }
    static var fontSize: CGFloat { let v = d.double(forKey: "editorFontSize"); return v > 0 ? v : 18 }
    static var fontName: String { d.string(forKey: "editorFont") ?? "Iowan Old Style" }
    static var lineSpacing: CGFloat { let v = d.double(forKey: "editorLineSpacing"); return v > 0 ? v : 1 }
    static var lineWidth: CGFloat { let v = d.double(forKey: "editorLineWidth"); return v > 0 ? v : 760 }
    static var spellCheck: Bool { d.object(forKey: "editorSpell") as? Bool ?? true }
    static var grammarCheck: Bool { d.object(forKey: "editorGrammar") as? Bool ?? true }
    static var smartQuotes: Bool { d.bool(forKey: "editorSmartQuotes") }
    static var smartDashes: Bool { d.bool(forKey: "editorSmartDashes") }
    static var typewriter: Bool { d.bool(forKey: "editorTypewriter") }
    static var focusParagraph: Bool { d.bool(forKey: "editorFocusParagraph") }
    static var styleHighlights: Bool { d.object(forKey: "editorStyleHighlights") as? Bool ?? true }
    static var codexHighlights: Bool { d.object(forKey: "editorCodexHighlights") as? Bool ?? true }

    static func zoom(_ delta: CGFloat) {
        d.set(min(30, max(12, fontSize + delta)), forKey: "editorFontSize")
        NotificationCenter.default.post(name: .marginPrefsChanged, object: nil)
    }
    static let fonts = ["Iowan Old Style", "Georgia", "New York", "Palatino", "Charter", "Baskerville", "Avenir Next", "Helvetica Neue", "SF Pro Text"]
}

extension Notification.Name {
    static let marginPrefsChanged = Notification.Name("marginPrefsChanged")
    static let marginEditorCommand = Notification.Name("marginEditorCommand")
    static let marginOpenNotes = Notification.Name("marginOpenNotes")
    static let marginFlushEdits = Notification.Name("marginFlushEdits")
}

/// Commands the menus send to the active editor.
enum EditorCommand: String {
    case bold, italic, body, heading1, heading2, heading3, quote, bullet, sceneBreak, clearFormatting, emDash, ellipsis
    case find, findReplace, findNext, findPrevious, useSelectionForFind
    case readAloud, readFromStart, stopReading, print
}

struct EditorSettingsView: View {
    @AppStorage("editorFont") var font = "Iowan Old Style"
    @AppStorage("editorFontSize") var size = 18.0
    @AppStorage("editorLineSpacing") var spacing = 1.0
    @AppStorage("editorLineWidth") var width = 760.0
    @AppStorage("editorSpell") var spell = true
    @AppStorage("editorGrammar") var grammar = true
    @AppStorage("editorSmartQuotes") var quotes = false
    @AppStorage("editorSmartDashes") var dashes = false
    @AppStorage("editorTypewriter") var typewriter = false
    @AppStorage("editorFocusParagraph") var focus = false
    @AppStorage("editorStyleHighlights") var style = true
    @AppStorage("editorCodexHighlights") var codex = true
    @AppStorage("dailyWordGoal") var goal = 1500
    @AppStorage("noAutoReconcile") var noAutoReconcile = false
    @AppStorage("libraryFolder") var library = ""

    var body: some View {
        Form {
            Section("Text") {
                Picker("Font", selection: $font) { ForEach(EditorPrefs.fonts, id: \.self) { Text($0).tag($0) } }
                Slider(value: $size, in: 12...30, step: 1) { Text("Size \(Int(size)) pt") }
                Slider(value: $spacing, in: 0.6...2.2, step: 0.1) { Text(String(format: "Line spacing %.1f×", spacing)) }
                Slider(value: $width, in: 520...1100, step: 20) { Text("Line width \(Int(width)) pt") }
            }
            Section("Typing") {
                Toggle("Check spelling while typing", isOn: $spell)
                Toggle("Check grammar while typing", isOn: $grammar)
                Toggle("Smart quotes (“ ” ‘ ’)", isOn: $quotes)
                Toggle("Smart dashes (-- → —)", isOn: $dashes)
            }
            Section("Focus") {
                Toggle("Typewriter scrolling (keep the line you're on centred)", isOn: $typewriter)
                Toggle("Dim everything except the current paragraph", isOn: $focus)
            }
            Section("Highlights") {
                Toggle("Style check highlights (echoes, filter words, …)", isOn: $style)
                Toggle("Roadmap names (characters, places, items)", isOn: $codex)
            }
            Section("Saving") {
                HStack {
                    Text("Novels folder")
                    Spacer()
                    Text(library).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    Button("Change…") { if let u = Library.choose() { library = u.path } }
                }
                Text("Margin saves automatically and keeps a crash-safe copy of every edit.").foregroundStyle(.secondary)
                Toggle("When a chapter changed elsewhere while I edited, let Claude reconcile it automatically when I'm online", isOn: Binding(get: { !noAutoReconcile }, set: { noAutoReconcile = !$0 }))
            }
            Section("Goals") {
                Stepper("Daily word goal: \(goal)", value: $goal, in: 0...20000, step: 250)
            }
            UpdateSettingsSection()
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .padding(.vertical, 8)
        .onChange(of: font) { NotificationCenter.default.post(name: .marginPrefsChanged, object: nil) }
        .onChange(of: size) { NotificationCenter.default.post(name: .marginPrefsChanged, object: nil) }
        .onChange(of: spacing) { NotificationCenter.default.post(name: .marginPrefsChanged, object: nil) }
        .onChange(of: width) { NotificationCenter.default.post(name: .marginPrefsChanged, object: nil) }
        .onChange(of: spell) { NotificationCenter.default.post(name: .marginPrefsChanged, object: nil) }
        .onChange(of: grammar) { NotificationCenter.default.post(name: .marginPrefsChanged, object: nil) }
        .onChange(of: quotes) { NotificationCenter.default.post(name: .marginPrefsChanged, object: nil) }
        .onChange(of: dashes) { NotificationCenter.default.post(name: .marginPrefsChanged, object: nil) }
        .onChange(of: style) { NotificationCenter.default.post(name: .marginPrefsChanged, object: nil) }
        .onChange(of: codex) { NotificationCenter.default.post(name: .marginPrefsChanged, object: nil) }
    }
}

// MARK: - Formatted text → Markdown

/// Turns what the author edits in Write mode back into the chapter's Markdown. Paragraphs whose content
/// didn't change are written back exactly as they were in the file, so editing one sentence never
/// reformats the rest of the chapter.
enum MarkdownSerializer {
    struct Item { var type: String; var id: Int?; var md: String }

    static func markdown(from text: NSAttributedString, original: MarkdownRenderer.Output?, canonical: inout [Int: String]) -> String {
        let items = paragraphs(text)
        // Group consecutive quote lines into one block, like the file does.
        var groups: [Item] = []
        for it in items {
            if it.type == "quote", let last = groups.last, last.type == "quote" {
                groups[groups.count - 1].md += "\n" + it.md
                if groups[groups.count - 1].id == nil { groups[groups.count - 1].id = it.id }
            } else {
                groups.append(it)
            }
        }
        var out = original?.lead ?? ""
        var used = Set<Int>()
        for (i, g) in groups.enumerated() {
            var md = g.md
            var gap = i == groups.count - 1 ? "\n" : "\n\n"
            if let id = g.id, let o = original, id < o.blocks.count, !used.contains(id) {
                used.insert(id)
                let canon = canonical[id] ?? {
                    let c = paragraphs(MarkdownRenderer.render(o.blocks[id].raw, fontSize: 18).text).map(\.md).joined(separator: "\n")
                    canonical[id] = c
                    return c
                }()
                if canon == md { md = o.blocks[id].raw }
                if !o.blocks[id].gap.isEmpty || i == groups.count - 1 { gap = o.blocks[id].gap }
                // The original spacing only holds if the original next block still follows; otherwise a blank line.
                if i < groups.count - 1, groups[i + 1].id != id + 1, gap.filter({ $0 == "\n" }).count < 2 { gap = "\n\n" }
            }
            out += md + gap
        }
        return out
    }

    static func paragraphs(_ text: NSAttributedString) -> [Item] {
        let ns = text.string as NSString
        var items: [Item] = []
        var loc = 0
        while loc < ns.length {
            let pr = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            loc = NSMaxRange(pr)
            var content = pr
            while content.length > 0, let last = ns.substring(with: NSRange(location: NSMaxRange(content) - 1, length: 1)).unicodeScalars.first,
                  CharacterSet.newlines.contains(last) { content.length -= 1 }
            let probe = pr.location < text.length ? pr.location : max(0, text.length - 1)
            let type = (text.attribute(.marginBlock, at: probe, effectiveRange: nil) as? String) ?? "body"
            let id = text.attribute(.marginBlockID, at: probe, effectiveRange: nil) as? Int
            let str = ns.substring(with: content)
            if type == "spacer" { continue }
            switch type {
            case "scene":
                let rest = str.replacingOccurrences(of: "✦", with: "").trimmingCharacters(in: .whitespaces)
                if rest.isEmpty { items.append(Item(type: "scene", id: id, md: "* * *")) }
                else { items.append(Item(type: "body", id: nil, md: escapeStart(inline(text, content, headingBold: false).trimmingCharacters(in: .whitespaces)))) }
            case "quote":
                let md = inline(text, content, headingBold: false)
                items.append(Item(type: "quote", id: id, md: md.trimmingCharacters(in: .whitespaces).isEmpty ? ">" : "> " + md))
            case "h1", "h2", "h3":
                let md = inline(text, content, headingBold: true).trimmingCharacters(in: .whitespaces)
                if md.isEmpty { continue }
                items.append(Item(type: type, id: id, md: String(repeating: "#", count: Int(type.dropFirst()) ?? 1) + " " + md))
            case "bullet":
                var r = content
                if str.hasPrefix(MarkdownRenderer.bulletPrefix) { r.location += 3; r.length -= 3 }
                else if str.hasPrefix("•") { r.location += 1; r.length -= 1 }
                let md = inline(text, r, headingBold: false).trimmingCharacters(in: .whitespaces)
                if md.isEmpty { continue }
                items.append(Item(type: "bullet", id: id, md: "- " + md))
            default:
                let md = inline(text, content, headingBold: false)
                if md.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                items.append(Item(type: "body", id: id, md: escapeStart(md)))
            }
        }
        return items
    }

    /// Bold and italic come from the font; the renderer toggles on `*` / `**` / `***`, so we emit toggles.
    static func inline(_ text: NSAttributedString, _ r: NSRange, headingBold: Bool) -> String {
        guard r.length > 0 else { return "" }
        var out = ""
        var bold = false, italic = false
        let fm = NSFontManager.shared
        text.enumerateAttribute(.font, in: r) { v, range, _ in
            let traits = (v as? NSFont).map { fm.traits(of: $0) } ?? []
            let b = headingBold ? false : traits.contains(.boldFontMask)
            let i = traits.contains(.italicFontMask)
            var s = (text.string as NSString).substring(with: range)
            s = s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "*", with: "\\*")
            if s.isEmpty { return }
            // Keep markers tight around words: spaces go outside the toggles.
            let lead = String(s.prefix { $0 == " " }), trail = s.count > lead.count ? String(s.reversed().prefix { $0 == " " }) : ""
            let core = String(s.dropFirst(lead.count).dropLast(trail.count))
            if !core.isEmpty {
                // Closing markers hug the previous word, opening markers the next one: "**bold** and".
                out += toggles(bold && !b, italic && !i) + lead + toggles(b && !bold, i && !italic) + core
                bold = b; italic = i
            } else {
                out += lead
            }
            out += trail
        }
        // Close markers before trailing spaces.
        let trailing = String(out.reversed().prefix { $0 == " " })
        out = String(out.dropLast(trailing.count)) + toggles(bold, italic) + trailing
        return out
    }

    static func toggles(_ b: Bool, _ i: Bool) -> String { b && i ? "***" : (b ? "**" : (i ? "*" : "")) }

    static func escapeStart(_ s: String) -> String {
        let t = s.drop { $0 == " " }
        if t.hasPrefix("#") || t.hasPrefix(">") || t.hasPrefix("- ") || MarkdownRenderer.sceneMarkers.contains(String(t)) { return "\\" + t }
        return s
    }
}

// MARK: - Track changes (compare versions)

enum DiffRenderer {
    /// Word-level comparison of two chapter versions, rendered as one text: removed words struck through in red,
    /// added words highlighted in green.
    static func attributed(old: String, new: String, fontSize: CGFloat = 16) -> (text: NSAttributedString, added: Int, removed: Int) {
        // Words, with punctuation and spaces as their own tokens, so "blew." → "blew hard." is one added word.
        func words(_ s: String) -> [String] {
            var out: [String] = []
            var cur = ""
            for ch in MarkdownRenderer.plain(s) {
                if ch.isLetter || ch.isNumber || ch == "'" || ch == "’" { cur.append(ch) }
                else { if !cur.isEmpty { out.append(cur); cur = "" }; out.append(String(ch)) }
            }
            if !cur.isEmpty { out.append(cur) }
            return out
        }
        let a = words(old), b = words(new)
        let base: [NSAttributedString.Key: Any] = [.font: Theme.readerFont(size: fontSize), .foregroundColor: Theme.nsText, .paragraphStyle: MarkdownRenderer.para()]
        let out = NSMutableAttributedString()
        guard a.count + b.count < 120_000 else { return (NSAttributedString(string: "Too large to compare.", attributes: base), 0, 0) }
        let diff = b.difference(from: a).inferringMoves()
        var removedAt: [Int: Bool] = [:], insertedAt: [Int: Bool] = [:]
        for c in diff { switch c { case .remove(let o, _, _): removedAt[o] = true; case .insert(let o, _, _): insertedAt[o] = true } }
        var i = 0, j = 0, added = 0, removed = 0
        while i < a.count || j < b.count {
            if i < a.count, removedAt[i] == true {
                if a[i].first?.isLetter == true || a[i].first?.isNumber == true { removed += 1 }
                out.append(NSAttributedString(string: a[i], attributes: base.merging([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: Theme.nsStrike,
                                                                                     .foregroundColor: Theme.nsStrike, .backgroundColor: Theme.nsStrike.withAlphaComponent(0.12)]) { _, x in x }))
                i += 1
            } else if j < b.count, insertedAt[j] == true {
                if b[j].first?.isLetter == true || b[j].first?.isNumber == true { added += 1 }
                out.append(NSAttributedString(string: b[j], attributes: base.merging([.foregroundColor: NSColor(hex: 0x89D185),
                                                                                     .backgroundColor: NSColor(hex: 0x89D185).withAlphaComponent(0.15)]) { _, x in x }))
                j += 1
            } else {
                if j < b.count { out.append(NSAttributedString(string: b[j], attributes: base)) }
                i += 1; j += 1
            }
        }
        return (out, added, removed)
    }
}

struct DiffTextView: NSViewRepresentable {
    let text: NSAttributedString
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSTextView.scrollableTextView()
        let tv = s.documentView as! NSTextView
        tv.isEditable = false
        tv.drawsBackground = true
        tv.backgroundColor = Theme.nsEditorBG
        tv.textContainerInset = NSSize(width: 40, height: 30)
        s.drawsBackground = true
        s.backgroundColor = Theme.nsEditorBG
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        (s.documentView as? NSTextView)?.textStorage?.setAttributedString(text)
    }
}

// MARK: - Print / PDF

enum ChapterPrinter {
    @MainActor static func print(_ raw: String, title: String) {
        let r = MarkdownRenderer.render(raw, fontSize: 12)
        let t = NSMutableAttributedString(attributedString: r.text)
        t.addAttribute(.foregroundColor, value: NSColor.black, range: NSRange(location: 0, length: t.length))
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.topMargin = 54; info.bottomMargin = 54; info.leftMargin = 64; info.rightMargin = 64
        info.isVerticallyCentered = false
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        tv.textStorage?.setAttributedString(t)
        tv.backgroundColor = .white
        tv.sizeToFit()
        let op = NSPrintOperation(view: tv, printInfo: info)
        op.jobTitle = title
        op.run()
    }
}
