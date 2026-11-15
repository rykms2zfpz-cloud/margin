import SwiftUI
import AppKit
import AVFoundation

/// The editor. **Write** mode (`.reader`) shows the chapter formatted the way readers see it and is fully
/// editable like a word processor; edits are written back to the chapter's Markdown. **Markdown** mode
/// (`.source`) edits the raw file.
struct TextPane: NSViewRepresentable {
    @ObservedObject var store: ProjectStore
    let path: String
    let mode: ViewMode

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        // Built by hand (instead of NSTextView.scrollableTextView) so the editor is our subclass — it cleans up pasted
        // and dropped text — and uses TextKit 1 from the start, which the overlays and typewriter code rely on.
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        let tv = MarginTextView(usingTextLayoutManager: false)
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = tv
        tv.delegate = context.coordinator
        tv.sanitizePaste = { [weak coordinator = context.coordinator] in coordinator?.sanitizedPaste($0) }
        tv.store = store
        tv.isWriteMode = { [weak coordinator = context.coordinator] in coordinator?.isWrite ?? false }
        tv.drawsBackground = true
        tv.backgroundColor = Theme.nsEditorBG
        tv.insertionPointColor = .white
        tv.selectedTextAttributes = [.backgroundColor: Theme.nsSelection]
        tv.isRichText = true
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.usesFontPanel = false
        tv.textContainer?.lineFragmentPadding = 0
        scroll.drawsBackground = true
        scroll.backgroundColor = Theme.nsEditorBG
        scroll.scrollerStyle = .overlay
        context.coordinator.textView = tv
        context.coordinator.applyPrefs()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.sync()
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.flushPending()
        coordinator.stopReading()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, AVSpeechSynthesizerDelegate {
        var parent: TextPane
        weak var textView: NSTextView?
        /// The render the text view was loaded from: used to write untouched paragraphs back byte for byte.
        var original: MarkdownRenderer.Output?
        /// Render of the current draft: maps rendered positions to raw positions for notes and selections.
        var mapping: MarkdownRenderer.Output?
        var canonical: [Int: String] = [:]
        var shownKey = ""
        var overlayKey = -1
        var lastScroll: UUID?
        var suppress = false
        var prefsVersion = 0
        var pendingSerialize: DispatchWorkItem?
        let speech = AVSpeechSynthesizer()
        var speechBase = 0
        var observers: [NSObjectProtocol] = []

        init(_ p: TextPane) {
            parent = p
            super.init()
            speech.delegate = self
            observers.append(NotificationCenter.default.addObserver(forName: .marginPrefsChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.prefsChanged() }
            })
            // Synchronous (queue nil): Save and Close must see the latest edits.
            observers.append(NotificationCenter.default.addObserver(forName: .marginFlushEdits, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushPending() }
            })
            observers.append(NotificationCenter.default.addObserver(forName: .marginEditorCommand, object: nil, queue: .main) { [weak self] n in
                MainActor.assumeIsolated {
                    guard let self, let c = n.object as? EditorCommand, self.store.activePath == self.parent.path else { return }
                    self.perform(c)
                }
            })
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        var store: ProjectStore { parent.store }
        var isWrite: Bool { parent.mode == .reader }
        var fontSize: CGFloat { EditorPrefs.fontSize }

        func prefsChanged() {
            flushPending()
            prefsVersion += 1
            applyPrefs()
            sync()
        }

        func applyPrefs() {
            guard let tv = textView else { return }
            tv.isContinuousSpellCheckingEnabled = EditorPrefs.spellCheck
            tv.isGrammarCheckingEnabled = EditorPrefs.grammarCheck
            tv.isAutomaticSpellingCorrectionEnabled = false
            // Check against the novel's own spelling (US or British) and never underline its canon names.
            let checker = NSSpellChecker.shared
            if let v = store.spellingVariant, checker.availableLanguages.contains(v.language) {
                checker.automaticallyIdentifiesLanguages = false
                _ = checker.setLanguage(v.language)
            }
            let canonWords = store.spellingKeep.flatMap { [$0, $0.prefix(1).uppercased() + $0.dropFirst()] }
            if !canonWords.isEmpty { checker.setIgnoredWords(canonWords, inSpellDocumentWithTag: tv.spellCheckerDocumentTag) }
            tv.isAutomaticQuoteSubstitutionEnabled = EditorPrefs.smartQuotes
            tv.isAutomaticDashSubstitutionEnabled = EditorPrefs.smartDashes
            tv.isAutomaticTextReplacementEnabled = EditorPrefs.smartQuotes
            tv.smartInsertDeleteEnabled = false
            if #available(macOS 15.0, *) {
                // Writing Tools (Apple Intelligence) may only hand back plain text: rich results (tables, lists, links,
                // foreign fonts) can't be written back to the chapter's Markdown. Surrounding formatting is kept.
                tv.writingToolsBehavior = .complete
                tv.allowedWritingToolsResultOptions = [.plainText]
            }
        }

        /// Pasted or dropped text in Write mode: keeps bold and italic, drops everything else a web page, Word or
        /// Google Docs brings along (fonts, colours, links, images, empty lines between paragraphs, indentation),
        /// and takes the formatting of the paragraph it lands in. Markdown mode pastes plain text.
        func sanitizedPaste(_ src: NSAttributedString) -> NSAttributedString {
            var s = src.string
            for (a, b) in [("\r\n", "\n"), ("\r", "\n"), ("\u{2028}", "\n"), ("\u{2029}", "\n"), ("\u{00A0}", " "), ("\u{FFFC}", ""), ("\u{200B}", ""), ("\u{FEFF}", "")] {
                s = s.replacingOccurrences(of: a, with: b)
            }
            guard isWrite, let tv = textView else {
                return NSAttributedString(string: s, attributes: textView?.typingAttributes ?? sourceAttrs)
            }
            // Traits per character, taken from the source runs (same length as the normalised string is not
            // guaranteed, so map through the source string run by run).
            let fm = NSFontManager.shared
            let out = NSMutableAttributedString()
            let base = MarkdownRenderer.attributes(block: "body", fontSize: fontSize)
            src.enumerateAttributes(in: NSRange(location: 0, length: src.length)) { attrs, r, _ in
                let v = attrs[.font]
                let oblique = ((attrs[.obliqueness] as? NSNumber)?.doubleValue ?? 0) > 0.05   // fonts without an italic face
                var piece = (src.string as NSString).substring(with: r)
                for (a, b) in [("\r\n", "\n"), ("\r", "\n"), ("\u{2028}", "\n"), ("\u{2029}", "\n"), ("\u{00A0}", " "), ("\u{FFFC}", ""), ("\u{200B}", ""), ("\u{FEFF}", "")] {
                    piece = piece.replacingOccurrences(of: a, with: b)
                }
                var a = base
                if let f = v as? NSFont {
                    var nf = base[.font] as! NSFont
                    let t = fm.traits(of: f)
                    if t.contains(.boldFontMask) { nf = fm.convert(nf, toHaveTrait: .boldFontMask) }
                    if t.contains(.italicFontMask) || oblique { nf = fm.convert(nf, toHaveTrait: .italicFontMask) }
                    a[.font] = nf
                } else if oblique {
                    a[.font] = fm.convert(base[.font] as! NSFont, toHaveTrait: .italicFontMask)
                }
                out.append(NSAttributedString(string: piece, attributes: a))
            }
            // One newline between paragraphs (Write mode spaces paragraphs itself), no indentation, no trailing blank lines.
            if let re = try? NSRegularExpression(pattern: "[ \\t]*\\n[ \\t\\n]*") {
                for m in re.matches(in: out.string, range: NSRange(location: 0, length: out.length)).reversed() {
                    out.replaceCharacters(in: m.range, with: "\n")
                }
            }
            while out.length > 0, out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
            while out.length > 0, out.string.hasPrefix("\n") { out.deleteCharacters(in: NSRange(location: 0, length: 1)) }
            // The first pasted paragraph joins the paragraph it lands in; further ones are normal paragraphs
            // (or stay in the system window when pasted into one).
            let loc = tv.selectedRange().location
            var here = "body"
            if let ts = tv.textStorage, ts.length > 0, let b = ts.attribute(.marginBlock, at: min(loc, ts.length - 1), effectiveRange: nil) as? String { here = b }
            let firstBlock = here == "bullet" || here == "scene" ? "body" : here
            let restBlock = here == "quote" ? "quote" : "body"
            let ns = out.string as NSString
            var p = 0, index = 0
            while p < ns.length {
                let pr = ns.paragraphRange(for: NSRange(location: p, length: 0))
                let attrs = MarkdownRenderer.attributes(block: index == 0 ? firstBlock : restBlock, fontSize: fontSize)
                let baseFont = attrs[.font] as! NSFont
                out.enumerateAttribute(.font, in: pr) { v, sub, _ in
                    let t = (v as? NSFont).map { fm.traits(of: $0) } ?? []
                    var f = baseFont
                    if t.contains(.italicFontMask) { f = fm.convert(f, toHaveTrait: .italicFontMask) }
                    if t.contains(.boldFontMask), !(index == 0 ? firstBlock : restBlock).hasPrefix("h") { f = fm.convert(f, toHaveTrait: .boldFontMask) }
                    out.addAttribute(.font, value: f, range: sub)
                }
                for (k, v) in attrs where k != .font { out.addAttribute(k, value: v, range: pr) }
                p = NSMaxRange(pr); index += 1
            }
            return out
        }

        func sync() {
            guard let tv = textView else { return }
            let path = parent.path, mode = parent.mode
            let raw = store.text(path)
            let key = "\(path)|\(mode.rawValue)|\(sha(raw))|\(prefsVersion)"
            let viewW = tv.enclosingScrollView?.contentSize.width ?? 900
            let viewH = tv.enclosingScrollView?.contentSize.height ?? 700
            let width = max(480, min(EditorPrefs.lineWidth, viewW - 120))
            let inset = max(40, (viewW - width) / 2)
            tv.textContainerInset = NSSize(width: inset, height: EditorPrefs.typewriter ? max(48, viewH / 2) : 48)

            if store.isUnreadable(path), raw.isEmpty {
                if shownKey != key + "|unavailable" {
                    suppress = true
                    original = nil; mapping = nil
                    tv.textStorage?.setAttributedString(NSAttributedString(string: "Waiting for iCloud to download this chapter…\n\nMargin shows it as soon as it arrives. Nothing is saved over it in the meantime.",
                                                                           attributes: [.font: Theme.readerFont(size: fontSize), .foregroundColor: Theme.nsDim]))
                    tv.isEditable = false
                    suppress = false
                    shownKey = key + "|unavailable"
                }
                return
            }
            if key != shownKey {
                let wasSamePath = shownKey.hasPrefix(path + "|")
                let visible = tv.enclosingScrollView?.contentView.bounds.origin
                let sel = tv.selectedRange()
                suppress = true
                tv.isEditable = true
                if mode == .reader {
                    let out = MarkdownRenderer.render(raw, fontSize: fontSize)
                    original = out; mapping = out; canonical = [:]
                    tv.textStorage?.setAttributedString(out.text)
                    tv.typingAttributes = MarkdownRenderer.attributes(block: "body", fontSize: fontSize)
                } else {
                    original = nil; mapping = nil
                    tv.textStorage?.setAttributedString(NSAttributedString(string: raw, attributes: sourceAttrs))
                    tv.typingAttributes = sourceAttrs
                }
                suppress = false
                shownKey = key
                overlayKey = -1
                if wasSamePath, let v = visible {
                    tv.enclosingScrollView?.contentView.scroll(to: v)
                    if NSMaxRange(sel) <= tv.string.utf16.count { tv.setSelectedRange(sel) }
                } else { tv.scroll(.zero) }
            }
            if overlayKey != store.revision {
                overlayKey = store.revision
                applyOverlays(raw: raw)
            }
            if let req = store.scrollRequest, req.path == path, req.id != lastScroll {
                lastScroll = req.id
                let r = displayRange(req.range)
                DispatchQueue.main.async {
                    tv.scrollRangeToVisible(r)
                    tv.setSelectedRange(r)
                    tv.showFindIndicator(for: r)
                }
            }
        }

        var sourceAttrs: [NSAttributedString.Key: Any] {
            let p = NSMutableParagraphStyle(); p.lineSpacing = 4 * EditorPrefs.lineSpacing
            return [.font: Theme.sourceFont(size: max(11, fontSize - 4)), .foregroundColor: Theme.nsText, .paragraphStyle: p]
        }

        func displayRange(_ raw: NSRange) -> NSRange { mapping?.renderedRange(fromRaw: raw) ?? raw }
        func rawRange(_ shown: NSRange) -> NSRange { mapping?.rawRange(fromRendered: shown) ?? shown }

        func applyOverlays(raw: String) {
            guard let ts = textView?.textStorage else { return }
            let full = NSRange(location: 0, length: ts.length)
            ts.beginEditing()
            for k in [NSAttributedString.Key.strikethroughStyle, .strikethroughColor, .backgroundColor, .underlineStyle, .underlineColor, .toolTip] {
                ts.removeAttribute(k, range: full)
            }
            for o in store.overlays(for: parent.path, text: raw) {
                func r(_ x: NSRange) -> NSRange? {
                    let d = displayRange(x)
                    return NSMaxRange(d) <= ts.length && d.length > 0 ? d : nil
                }
                switch o {
                case let .strike(x, _):
                    if let d = r(x) {
                        ts.addAttributes([.strikethroughStyle: NSUnderlineStyle.thick.rawValue, .strikethroughColor: Theme.nsStrike,
                                          .backgroundColor: Theme.nsStrike.withAlphaComponent(0.14), .toolTip: "Struck — ⌘⇧X on it again to undo"], range: d)
                    }
                case let .note(x, id):
                    if let d = r(x) {
                        let body = store.annotations.first { $0.id == id }?.note ?? ""
                        ts.addAttributes([.backgroundColor: Theme.nsNote.withAlphaComponent(0.20), .underlineStyle: NSUnderlineStyle.single.rawValue,
                                          .underlineColor: Theme.nsNote, .toolTip: "Note: \(body)"], range: d)
                    }
                case let .similar(x):
                    if let d = r(x) { ts.addAttributes([.backgroundColor: Theme.nsSimilar.withAlphaComponent(0.32), .toolTip: "Similar to what you struck"], range: d) }
                case let .rule(x):
                    if let d = r(x) {
                        ts.addAttributes([.underlineStyle: NSUnderlineStyle.thick.rawValue, .underlineColor: Theme.nsRule, .toolTip: "Rule match — see Rules panel"], range: d)
                    }
                case let .learned(x):
                    if let d = r(x) {
                        ts.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue,
                                          .underlineColor: Theme.nsLearned, .toolTip: "You've cut this before"], range: d)
                    }
                case let .style(x, tip):
                    if let d = r(x), ts.attribute(.underlineStyle, at: d.location, effectiveRange: nil) == nil {
                        ts.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDash.rawValue,
                                          .underlineColor: NSColor(hex: 0xD7BA7D), .toolTip: tip], range: d)
                    }
                case let .codex(x, tip):
                    if let d = r(x), ts.attribute(.underlineStyle, at: d.location, effectiveRange: nil) == nil {
                        ts.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue,
                                          .underlineColor: Theme.nsCodex.withAlphaComponent(0.7), .toolTip: tip], range: d)
                    }
                case let .focus(x):
                    if let d = r(x) { ts.addAttribute(.backgroundColor, value: Theme.nsSelection, range: d) }
                case let .flag(x, tip):
                    if let d = r(x) {
                        ts.addAttributes([.backgroundColor: NSColor(hex: 0xFF8C00).withAlphaComponent(0.28), .underlineStyle: NSUnderlineStyle.thick.rawValue,
                                          .underlineColor: NSColor(hex: 0xFF8C00), .toolTip: tip], range: d)
                    }
                }
            }
            ts.endEditing()
            updateFocusDimming()
        }

        // MARK: Editing

        func textDidChange(_ notification: Notification) {
            guard !suppress, let tv = textView else { return }
            if isWrite {
                // Serialize after a short pause, so typing stays smooth in long chapters.
                pendingSerialize?.cancel()
                let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.serializeNow() } }
                pendingSerialize = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
            } else {
                store.updateDraft(parent.path, tv.string)
                shownKey = "\(parent.path)|\(parent.mode.rawValue)|\(sha(tv.string))|\(prefsVersion)"
            }
            if EditorPrefs.typewriter { scheduleCenter() }
        }

        func flushPending() {
            if pendingSerialize != nil { pendingSerialize?.cancel(); serializeNow() }
        }

        func serializeNow() {
            pendingSerialize = nil
            guard isWrite, let tv = textView, let ts = tv.textStorage else { return }
            let md = MarkdownSerializer.markdown(from: ts, original: original, canonical: &canonical)
            mapping = MarkdownRenderer.render(md, fontSize: fontSize)
            shownKey = "\(parent.path)|\(parent.mode.rawValue)|\(sha(md))|\(prefsVersion)"
            store.updateDraft(parent.path, md)
        }

        /// Return in a heading continues with a normal paragraph; in a list it starts a new bullet
        /// (or ends the list on an empty bullet) — like a word processor.
        func textView(_ textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            guard isWrite, sel == #selector(NSResponder.insertNewline(_:)), let ts = textView.textStorage else { return false }
            let loc = textView.selectedRange().location
            let probe = max(0, min(loc, ts.length) - (loc > 0 && loc == ts.length ? 1 : 0))
            guard ts.length > 0, probe < ts.length else { return false }
            let block = ts.attribute(.marginBlock, at: probe, effectiveRange: nil) as? String ?? "body"
            let para = (ts.string as NSString).paragraphRange(for: NSRange(location: probe, length: 0))
            let paraText = (ts.string as NSString).substring(with: para).trimmingCharacters(in: .newlines)
            switch block {
            case "h1", "h2", "h3", "scene":
                insert("\n", block: "body", in: textView)
                return true
            case "bullet":
                if paraText.trimmingCharacters(in: .whitespaces) == "•" || paraText == MarkdownRenderer.bulletPrefix.trimmingCharacters(in: .whitespaces) || paraText == MarkdownRenderer.bulletPrefix {
                    setBlock("body", in: textView)
                } else {
                    insert("\n" + MarkdownRenderer.bulletPrefix, block: "bullet", in: textView)
                }
                return true
            default:
                return false
            }
        }

        func insert(_ s: String, block: String, in tv: NSTextView) {
            let r = tv.selectedRange()
            let attrs = MarkdownRenderer.attributes(block: block, fontSize: fontSize)
            if tv.shouldChangeText(in: r, replacementString: s) {
                tv.textStorage?.replaceCharacters(in: r, with: NSAttributedString(string: s, attributes: attrs))
                tv.didChangeText()
                tv.setSelectedRange(NSRange(location: r.location + (s as NSString).length, length: 0))
            }
            tv.typingAttributes = attrs
        }

        // MARK: Formatting

        func perform(_ c: EditorCommand) {
            guard let tv = textView else { return }
            switch c {
            case .find, .findReplace, .findNext, .findPrevious, .useSelectionForFind:
                let action: NSTextFinder.Action = [.find: .showFindInterface, .findReplace: .showReplaceInterface, .findNext: .nextMatch,
                                                   .findPrevious: .previousMatch, .useSelectionForFind: .setSearchString][c]!
                let item = NSMenuItem(); item.tag = action.rawValue
                tv.window?.makeFirstResponder(tv)
                tv.performTextFinderAction(item)
                return
            case .readAloud: readAloud(); return
            case .stopReading: stopReading(); return
            case .print:
                flushPending()
                ChapterPrinter.print(store.text(parent.path), title: store.displayName(parent.path)); return
            default: break
            }
            guard isWrite else {
                // Markdown mode: wrap or prefix the raw text.
                switch c {
                case .bold: wrapRaw("**", tv)
                case .italic: wrapRaw("*", tv)
                case .heading1: prefixRaw("# ", tv)
                case .heading2: prefixRaw("## ", tv)
                case .heading3: prefixRaw("### ", tv)
                case .quote: prefixRaw("> ", tv)
                case .bullet: prefixRaw("- ", tv)
                case .sceneBreak: tv.insertText("\n\n* * *\n\n", replacementRange: tv.selectedRange())
                case .emDash: tv.insertText("—", replacementRange: tv.selectedRange())
                case .ellipsis: tv.insertText("…", replacementRange: tv.selectedRange())
                default: break
                }
                return
            }
            switch c {
            case .bold: toggleTrait(.boldFontMask, tv)
            case .italic: toggleTrait(.italicFontMask, tv)
            case .body: setBlock("body", in: tv)
            case .heading1: setBlock("h1", in: tv)
            case .heading2: setBlock("h2", in: tv)
            case .heading3: setBlock("h3", in: tv)
            case .quote: setBlock("quote", in: tv)
            case .bullet: setBlock("bullet", in: tv)
            case .sceneBreak:
                let r = tv.selectedRange()
                let ns = tv.string as NSString
                let atStart = r.location == 0 || ns.substring(with: NSRange(location: r.location - 1, length: 1)) == "\n"
                let attrs = MarkdownRenderer.attributes(block: "scene", fontSize: fontSize)
                let s = NSMutableAttributedString(string: (atStart ? "" : "\n") + MarkdownRenderer.sceneGlyph + "\n", attributes: attrs)
                if tv.shouldChangeText(in: r, replacementString: s.string) {
                    tv.textStorage?.replaceCharacters(in: r, with: s)
                    tv.didChangeText()
                }
                tv.typingAttributes = MarkdownRenderer.attributes(block: "body", fontSize: fontSize)
            case .clearFormatting:
                let r = tv.selectedRange()
                guard r.length > 0, let ts = tv.textStorage else { return }
                if tv.shouldChangeText(in: r, replacementString: nil) {
                    ts.enumerateAttribute(.font, in: r) { v, sub, _ in
                        if let f = v as? NSFont { ts.addAttribute(.font, value: NSFontManager.shared.convert(NSFontManager.shared.convert(f, toNotHaveTrait: .boldFontMask), toNotHaveTrait: .italicFontMask), range: sub) }
                    }
                    tv.didChangeText()
                }
            case .emDash: tv.insertText("—", replacementRange: tv.selectedRange())
            case .ellipsis: tv.insertText("…", replacementRange: tv.selectedRange())
            default: break
            }
        }

        func wrapRaw(_ m: String, _ tv: NSTextView) {
            let r = tv.selectedRange()
            let s = (tv.string as NSString).substring(with: r)
            tv.insertText(m + s + m, replacementRange: r)
        }

        func prefixRaw(_ p: String, _ tv: NSTextView) {
            let ns = tv.string as NSString
            let para = ns.paragraphRange(for: tv.selectedRange())
            tv.insertText(p, replacementRange: NSRange(location: para.location, length: 0))
        }

        func toggleTrait(_ trait: NSFontTraitMask, _ tv: NSTextView) {
            let r = tv.selectedRange()
            let fm = NSFontManager.shared
            guard let ts = tv.textStorage else { return }
            if r.length == 0 {
                if let f = tv.typingAttributes[.font] as? NSFont {
                    tv.typingAttributes[.font] = fm.traits(of: f).contains(trait) ? fm.convert(f, toNotHaveTrait: trait) : fm.convert(f, toHaveTrait: trait)
                }
                return
            }
            var all = true
            ts.enumerateAttribute(.font, in: r) { v, _, stop in
                if let f = v as? NSFont, !fm.traits(of: f).contains(trait) { all = false; stop.pointee = true }
            }
            guard tv.shouldChangeText(in: r, replacementString: nil) else { return }
            ts.beginEditing()
            ts.enumerateAttribute(.font, in: r) { v, sub, _ in
                guard let f = v as? NSFont else { return }
                ts.addAttribute(.font, value: all ? fm.convert(f, toNotHaveTrait: trait) : fm.convert(f, toHaveTrait: trait), range: sub)
            }
            ts.endEditing()
            tv.didChangeText()
        }

        /// Turns the paragraphs under the selection into another block type, keeping bold/italic.
        func setBlock(_ block: String, in tv: NSTextView) {
            guard let ts = tv.textStorage else { return }
            let ns = tv.string as NSString
            var r = ns.paragraphRange(for: tv.selectedRange())
            if r.length == 0 && ts.length == 0 {
                tv.typingAttributes = MarkdownRenderer.attributes(block: block, fontSize: fontSize); return
            }
            guard tv.shouldChangeText(in: r, replacementString: nil) else { return }
            let fm = NSFontManager.shared
            let attrs = MarkdownRenderer.attributes(block: block, fontSize: fontSize)
            let baseFont = attrs[.font] as! NSFont
            ts.beginEditing()
            // Remove / add bullet prefixes paragraph by paragraph (from the end, so ranges stay valid).
            var paras: [NSRange] = []
            var loc = r.location
            while loc < NSMaxRange(r) { let p = (ts.string as NSString).paragraphRange(for: NSRange(location: loc, length: 0)); paras.append(p); loc = NSMaxRange(p); if p.length == 0 { break } }
            var delta = 0
            for p in paras.reversed() {
                let text = (ts.string as NSString).substring(with: p)
                if block != "bullet", text.hasPrefix(MarkdownRenderer.bulletPrefix) {
                    ts.replaceCharacters(in: NSRange(location: p.location, length: 3), with: ""); delta -= 3
                } else if block == "bullet", !text.hasPrefix(MarkdownRenderer.bulletPrefix) {
                    ts.replaceCharacters(in: NSRange(location: p.location, length: 0), with: NSAttributedString(string: MarkdownRenderer.bulletPrefix, attributes: attrs)); delta += 3
                }
            }
            r.length = max(0, r.length + delta)
            let id = r.location < ts.length ? ts.attribute(.marginBlockID, at: r.location, effectiveRange: nil) : nil
            ts.enumerateAttribute(.font, in: r) { v, sub, _ in
                let old = (v as? NSFont).map { fm.traits(of: $0) } ?? []
                var f = baseFont
                if old.contains(.italicFontMask) { f = fm.convert(f, toHaveTrait: .italicFontMask) }
                if old.contains(.boldFontMask) && !block.hasPrefix("h") { f = fm.convert(f, toHaveTrait: .boldFontMask) }
                ts.addAttribute(.font, value: f, range: sub)
            }
            for (k, v) in attrs where k != .font { ts.addAttribute(k, value: v, range: r) }
            if let id { ts.addAttribute(.marginBlockID, value: id, range: r) }
            ts.endEditing()
            tv.didChangeText()
            tv.typingAttributes = attrs
        }

        // MARK: Selection, typewriter, focus

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !suppress, let tv = textView else { return }
            let sel = tv.selectedRange()
            let raw = rawRange(sel)
            let rawText = store.text(parent.path) as NSString
            if NSMaxRange(raw) <= rawText.length {
                let new = Selection(path: parent.path, range: raw, text: rawText.substring(with: raw))
                if store.selection != new { DispatchQueue.main.async { self.store.selection = new } }
            }
            let words = sel.length > 0 ? wordCount((tv.string as NSString).substring(with: sel)) : 0
            if store.selectionWords != words { DispatchQueue.main.async { self.store.selectionWords = words } }
            // Word-processor behaviour: typing after a heading/scene break keeps the paragraph's own style.
            if isWrite, sel.length == 0, let ts = tv.textStorage, ts.length > 0 {
                let probe = min(max(0, sel.location - 1), ts.length - 1)
                if (ts.string as NSString).character(at: probe) == 10, sel.location < ts.length {
                    tv.typingAttributes = ts.attributes(at: sel.location, effectiveRange: nil)
                }
            }
            // Not while selecting with the mouse or extending a selection: the page would jump under the pointer.
            if EditorPrefs.typewriter, sel.length == 0, NSEvent.pressedMouseButtons == 0 { scheduleCenter() }
            updateFocusDimming()
        }

        var centerQueued = false
        var dimmed = false
        /// One centring per run-loop pass — typing used to centre twice per keystroke (text change + selection change).
        func scheduleCenter() {
            guard !centerQueued else { return }
            centerQueued = true
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.centerQueued = false; self?.centerCaret() }
            }
        }

        func centerCaret() {
            guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer, let clip = tv.enclosingScrollView?.contentView else { return }
            guard (tv.string as NSString).length > 0 else { return }
            let loc = min(tv.selectedRange().location, (tv.string as NSString).length)
            let g = lm.glyphIndexForCharacter(at: max(0, loc - (loc == (tv.string as NSString).length && loc > 0 ? 1 : 0)))
            let rect = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc)
            let y = rect.midY + tv.textContainerOrigin.y - clip.bounds.height / 2
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: max(0, y)))
            tv.enclosingScrollView?.reflectScrolledClipView(clip)
        }

        func updateFocusDimming() {
            guard let tv = textView, let lm = tv.layoutManager else { return }
            let full = NSRange(location: 0, length: (tv.string as NSString).length)
            // Skip the whole-chapter pass on every caret move when focus dimming is off and nothing is dimmed.
            guard EditorPrefs.focusParagraph || dimmed else { return }
            lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
            dimmed = false
            guard EditorPrefs.focusParagraph, full.length > 0 else { return }
            dimmed = true
            let cur = (tv.string as NSString).paragraphRange(for: tv.selectedRange())
            lm.addTemporaryAttribute(.foregroundColor, value: Theme.nsDim.withAlphaComponent(0.55), forCharacterRange: NSRange(location: 0, length: cur.location))
            lm.addTemporaryAttribute(.foregroundColor, value: Theme.nsDim.withAlphaComponent(0.55), forCharacterRange: NSRange(location: NSMaxRange(cur), length: full.length - NSMaxRange(cur)))
        }

        // MARK: Read aloud

        func readAloud() {
            guard let tv = textView else { return }
            if speech.isSpeaking { stopReading(); return }
            let ns = tv.string as NSString
            var r = tv.selectedRange()
            if r.length == 0 { r = NSRange(location: r.location, length: ns.length - r.location) }
            if r.length == 0 { r = NSRange(location: 0, length: ns.length) }
            speechBase = r.location
            let u = AVSpeechUtterance(string: ns.substring(with: r).replacingOccurrences(of: MarkdownRenderer.sceneGlyph, with: "."))
            u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.95
            if let v = AVSpeechSynthesisVoice(language: Locale.current.language.languageCode?.identifier == "en" ? Locale.current.identifier.replacingOccurrences(of: "_", with: "-") : "en-US") { u.voice = v }
            speech.speak(u)
            store.toast = "Reading aloud — Proofread › Read Aloud again (⌥⌘R) stops."
        }

        func stopReading() {
            if speech.isSpeaking { speech.stopSpeaking(at: .immediate) }
            if let lm = textView?.layoutManager { lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: (textView!.string as NSString).length)) }
        }

        nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeakRangeOfSpeechString r: NSRange, utterance: AVSpeechUtterance) {
            Task { @MainActor in
                guard let tv = self.textView, let lm = tv.layoutManager else { return }
                let full = NSRange(location: 0, length: (tv.string as NSString).length)
                lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
                let shown = NSRange(location: self.speechBase + r.location, length: r.length)
                guard NSMaxRange(shown) <= full.length else { return }
                lm.addTemporaryAttribute(.backgroundColor, value: Theme.nsSelection, forCharacterRange: shown)
                tv.scrollRangeToVisible(shown)
            }
        }

        nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            Task { @MainActor in self.stopReading() }
        }
    }
}


/// The editor's text view: pasted and dropped text goes through the coordinator's clean-up first.
final class MarginTextView: NSTextView {
    var sanitizePaste: ((NSAttributedString) -> NSAttributedString?)?
    weak var store: ProjectStore?
    var isWriteMode: () -> Bool = { false }

    // MARK: Right-click: every Margin action, with its shortcut shown as a reminder

    override func menu(for event: NSEvent) -> NSMenu? {
        let system = super.menu(for: event) ?? NSMenu()
        guard let store else { return system }
        let hasSel = selectedRange().length > 0
        let m = NSMenu()
        func item(_ title: String, _ key: String, _ mods: NSEvent.ModifierFlags, enabled: Bool = true, _ run: @escaping () -> Void) -> NSMenuItem {
            let i = ActionMenuItem(title: title, keyEquivalent: key, run: run)
            i.keyEquivalentModifierMask = mods
            i.isEnabled = enabled
            return i
        }
        m.autoenablesItems = false
        m.addItem(item("Strike Through", "x", [.command, .shift], enabled: hasSel) { store.toggleStrike() })
        m.addItem(item("Add Note…", "n", [.command, .shift], enabled: hasSel) { store.beginNote() })
        m.addItem(item("Find Similar Spots", "f", [.command, .shift], enabled: hasSel) { store.findSimilarFromSelection() })
        m.addItem(item("Add to Story Roadmap", "m", [.command, .shift], enabled: hasSel) { store.addSelectionToRoadmap() })
        m.addItem(.separator())
        m.addItem(item("Open Notes Window", "p", [.command, .shift]) { openNotesWindow() })
        m.addItem(item("Send Open Items to Claude Inbox", "i", [.command, .shift]) { store.exportInbox() })
        m.addItem(.separator())

        let format = NSMenu()
        format.autoenablesItems = false
        format.addItem(item("Bold", "b", [.command]) { cmd(.bold) })
        format.addItem(item("Italic", "i", [.command]) { cmd(.italic) })
        if isWriteMode() { format.addItem(item("Normal Text", "0", [.command, .control]) { cmd(.body) }) }
        format.addItem(item("Chapter Title", "1", [.command, .control]) { cmd(.heading1) })
        format.addItem(item("Heading", "2", [.command, .control]) { cmd(.heading2) })
        format.addItem(item("Subheading", "3", [.command, .control]) { cmd(.heading3) })
        format.addItem(item("System Window / Letter (boxed)", "q", [.command, .control]) { cmd(.quote) })
        format.addItem(item("Bulleted List", "l", [.command, .control]) { cmd(.bullet) })
        format.addItem(.separator())
        format.addItem(item("Insert Scene Break", "\r", [.command, .shift]) { cmd(.sceneBreak) })
        format.addItem(item("Insert Em Dash —", "-", [.command, .option]) { cmd(.emDash) })
        format.addItem(item("Insert Ellipsis …", "", []) { cmd(.ellipsis) })
        if isWriteMode() { format.addItem(item("Clear Formatting", "", [], enabled: hasSel) { cmd(.clearFormatting) }) }
        let f = NSMenuItem(title: "Format", action: nil, keyEquivalent: "")
        f.submenu = format
        m.addItem(f)
        m.addItem(item("Toggle Write / Markdown", "e", [.command]) { store.toggleMode() })
        m.addItem(item("Read Aloud / Stop", "r", [.command, .option]) { cmd(.readAloud) })

        // Then the system's own items (cut, copy, paste, spelling suggestions…), minus the ones that clash with ours.
        let skip: Set<String> = ["Font", "Format", "Speech", "Layout Orientation", "Substitutions", "Transformations"]
        let rest = system.items.filter { !skip.contains($0.title) }
        if !rest.isEmpty {
            m.addItem(.separator())
            for i in rest { system.removeItem(i); m.addItem(i) }
        }
        return m
    }

    // MARK: Why is this highlighted? — a bubble on hover, at once (macOS tooltips come late or not at all in text views).
    private var hoverArea: NSTrackingArea?
    private lazy var bubbleLabel: NSTextField = {
        let f = NSTextField(wrappingLabelWithString: "")
        f.font = .systemFont(ofSize: 12); f.textColor = .white; f.drawsBackground = false
        f.isBezeled = false; f.isEditable = false; f.isSelectable = false; f.maximumNumberOfLines = 0
        return f
    }()
    private lazy var bubble: NSView = {
        let v = NSView()
        v.wantsLayer = true; v.layer?.backgroundColor = NSColor(white: 0.16, alpha: 0.97).cgColor; v.layer?.cornerRadius = 8
        v.layer?.borderColor = NSColor(white: 1, alpha: 0.08).cgColor; v.layer?.borderWidth = 1
        v.shadow = { let s = NSShadow(); s.shadowBlurRadius = 10; s.shadowColor = NSColor(white: 0, alpha: 0.4); return s }()
        v.addSubview(bubbleLabel); v.isHidden = true
        return v
    }()

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = hoverArea { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: visibleRect, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(a); hoverArea = a
    }

    override func mouseMoved(with e: NSEvent) {
        super.mouseMoved(with: e)
        let p = convert(e.locationInWindow, from: nil)
        guard let lm = layoutManager, let tc = textContainer, let ts = textStorage, ts.length > 0 else { hideBubble(); return }
        let inContainer = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        var frac: CGFloat = 0
        let g = lm.glyphIndex(for: inContainer, in: tc, fractionOfDistanceThroughGlyph: &frac)
        let glyphRect = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc)
        let i = lm.characterIndexForGlyph(at: g)
        guard glyphRect.contains(inContainer), i < ts.length, let tip = ts.attribute(.toolTip, at: i, effectiveRange: nil) as? String, !tip.isEmpty else { hideBubble(); return }
        if bubble.superview !== self { addSubview(bubble) }
        bubbleLabel.stringValue = tip
        bubbleLabel.preferredMaxLayoutWidth = 300
        let size = bubbleLabel.fittingSize
        bubbleLabel.frame = NSRect(x: 10, y: 6, width: size.width, height: size.height)
        bubble.frame = NSRect(x: min(p.x + 12, bounds.maxX - size.width - 32), y: p.y + 18, width: size.width + 20, height: size.height + 12)
        bubble.isHidden = false
    }

    override func mouseExited(with e: NSEvent) { super.mouseExited(with: e); hideBubble() }
    override func keyDown(with e: NSEvent) { hideBubble(); super.keyDown(with: e) }
    private func hideBubble() { if !bubble.isHidden { bubble.isHidden = true } }

    private static let textTypes: Set<NSPasteboard.PasteboardType> = [.rtf, .rtfd, .html, .string, .init("public.utf8-plain-text"), .init("Apple Web Archive pasteboard type"), .init("com.apple.webarchive"), .init("NeXT Rich Text Format v1.0 pasteboard type")]

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard let sanitize = sanitizePaste else { return super.readSelection(from: pboard, type: type) }
        // Images and files can't live in a Markdown chapter: refuse them instead of inserting an invisible attachment.
        guard Self.textTypes.contains(type) else { return false }
        let src: NSAttributedString
        if let a = pboard.readObjects(forClasses: [NSAttributedString.self])?.first as? NSAttributedString { src = a }
        else if let s = pboard.string(forType: .string) { src = NSAttributedString(string: s) }
        else { return false }
        guard let clean = sanitize(src) else { return false }
        let r = rangeForUserTextChange
        guard r.location != NSNotFound, shouldChangeText(in: r, replacementString: clean.string) else { return false }
        textStorage?.replaceCharacters(in: r, with: clean)
        didChangeText()
        setSelectedRange(NSRange(location: r.location + clean.length, length: 0))
        scrollRangeToVisible(selectedRange())
        return true
    }
}

/// A menu item that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, keyEquivalent: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: keyEquivalent)
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() { run() }
}
