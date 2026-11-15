import SwiftUI
import WebKit

// MARK: - E-book view (third editor mode next to Write and Markdown)
//
// The open chapter as a reader sees it — on a phone, an e-reader or a tablet, or full screen like Apple Books with
// two pages side by side — paginated, in the book theme from the Book panel, on paper, sepia or night pages.
// It is also an editor: click into the text and type, ⌘B / ⌘I, select and strike (⌘⇧X) or note (⌘⇧N) exactly as in
// Write mode; edits go back into the chapter's Markdown (unchanged paragraphs byte for byte, see EbookDoc).
// Pages turn only with ← and →. ⌘E (Write ↔ Markdown) and ⌘⇧E (E-book on/off) switch modes and keep your place; ⌃⌘R reads full screen.

enum ReaderDevice: String, CaseIterable, Identifiable {
    case phone, ereader, tablet
    var id: String { rawValue }
    var label: String { self == .phone ? "Phone" : self == .ereader ? "E-reader" : "Tablet" }
    var icon: String { self == .phone ? "iphone" : self == .ereader ? "book.closed" : "ipad" }
    /// Width ÷ height of the screen.
    var aspect: CGFloat { self == .phone ? 0.46 : self == .ereader ? 0.72 : 0.76 }
    var maxHeight: CGFloat { self == .phone ? 760 : self == .ereader ? 820 : 900 }
    var bezel: CGFloat { self == .phone ? 12 : self == .ereader ? 26 : 18 }
}

enum ReaderPaper: String, CaseIterable, Identifiable {
    case paper, sepia, night
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var bg: String { self == .paper ? "#FDFCF8" : self == .sepia ? "#F4ECD8" : "#151515" }
    var fg: String { self == .paper ? "#1E1E1E" : self == .sepia ? "#3B2F20" : "#D8D4CC" }
    var dim: String { self == .paper ? "#666" : self == .sepia ? "#7A6A55" : "#8C8780" }
    var color: Color { Color(hex: UInt32(bg.dropFirst(), radix: 16) ?? 0xFDFCF8) }
}

extension ProjectStore {
    func setMode(_ m: ViewMode, for path: String? = nil) {
        guard let p = path ?? activePath, !isVirtual(p), mode(p) != m else { return }
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        if drafts[p] != nil { save(p) }
        if m == .preview, let sel = selection, sel.path == p {   // open the preview where the cursor is
            let len = max(1, (text(p) as NSString).length)
            readingFraction[p] = Double(sel.range.location) / Double(len)
        }
        let fraction = readingFraction[p] ?? 0
        if m != .preview { lastEditMode[p] = m; if readingFullscreen { readingFullscreen = false } }
        modes[p] = m
        revision += 1
        // Land on about the same place: the paragraph at the same share of the chapter.
        if m != .preview, fraction > 0.01 {
            let ns = text(p) as NSString
            let at = min(ns.length, Int(Double(ns.length) * fraction))
            let para = ns.paragraphRange(for: NSRange(location: at, length: 0))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.scrollRequest = ScrollRequest(path: p, range: NSRange(location: para.location, length: 0)) }
        }
    }

    /// ⌘⇧E and the toolbar: into the preview, or back to the mode you came from.
    func togglePreview() {
        guard let p = activePath, !isVirtual(p) else { return }
        setMode(mode(p) == .preview ? (lastEditMode[p] ?? .reader) : .preview)
    }

    /// ⌃⌘R: the open chapter full screen, like Apple Books. Again (or Esc) to leave.
    func toggleReadingFullscreen() {
        guard let p = activePath, chapters.contains(where: { $0.path == p }) || references.contains(where: { $0.path == p }) else {
            toast = "Open a chapter first."; return
        }
        if !readingFullscreen && mode(p) != .preview { setMode(.preview, for: p) }
        readingFullscreen.toggle()
        guard let w = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        let isFull = w.styleMask.contains(.fullScreen)
        if readingFullscreen && !isFull { enteredWindowFullscreen = true; w.toggleFullScreen(nil) }
        else if !readingFullscreen && isFull && enteredWindowFullscreen { enteredWindowFullscreen = false; w.toggleFullScreen(nil) }
    }

    /// The next or previous chapter when paging past the end of this one.
    func turnChapter(from path: String, _ dir: Int) {
        guard let i = chapters.firstIndex(where: { $0.path == path }) else { return }
        let j = i + dir
        guard chapters.indices.contains(j) else { toast = dir > 0 ? "That's the last chapter." : "That's the first chapter."; return }
        let next = chapters[j].path
        readingFraction[next] = dir > 0 ? 0 : 1
        modes[next] = .preview
        openTab(next)
    }

    // MARK: The page

    func ebookPage(_ path: String, paper: ReaderPaper, fontSize: Double, spread: Bool) -> String {
        let s = bookSettings
        let theme = BookTheme.named(s.theme)
        let body = EbookDoc(text(path)).html(theme: theme, settings: s, path: path)
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
        <style>
        \(BookEPUB.css(theme))
        :root { --m: \(spread ? "5vw" : "7vw"); }
        html, body { margin: 0; padding: 0; height: 100%; overflow: hidden; background: \(paper.bg); color: \(paper.fg);
          -webkit-font-smoothing: antialiased; }
        body { font-size: \(fontSize)px; }
        #book { box-sizing: border-box; height: 100vh; margin: 0 var(--m); padding: 7vh 0 9vh; outline: none;
          column-width: \(spread ? "calc(50vw - 2 * var(--m))" : "calc(100vw - 2 * var(--m))"); column-gap: calc(2 * var(--m)); column-fill: auto;
          transition: transform 0.28s cubic-bezier(.2,.7,.2,1); caret-color: \(paper == .night ? "#E8B04B" : "#B5651D"); }
        header.chapter { margin-top: 1.2em; page-break-before: auto; -webkit-user-select: none; }
        header.chapter .label, div.scene, header.chapter .orn { color: \(paper.dim); }
        div.scene { -webkit-user-select: none; }
        div.box { border-color: \(paper.dim); \(paper == .night ? "background: #1f1f1f;" : "") }
        h1, h2, header.chapter { break-after: avoid; }
        ::selection { background: \(paper == .night ? "rgba(232,176,75,.35)" : "rgba(181,101,29,.22)"); }
        ::highlight(m-strike) { text-decoration: line-through; text-decoration-color: #D9534F; color: #C0392B; }
        ::highlight(m-note) { background-color: \(paper == .night ? "rgba(232,176,75,.28)" : "rgba(255,196,0,.32)"); }
        ::highlight(m-flag) { background-color: rgba(255,140,0,.22); text-decoration: underline wavy #E8890C; }
        ::highlight(m-similar) { background-color: rgba(209,134,22,.25); }
        ::highlight(m-rule) { text-decoration: underline solid #2E9BDA; }
        ::highlight(m-learned) { text-decoration: underline dotted #A665A3; }
        ::highlight(m-style) { text-decoration: underline dashed #C9A45C; }
        ::highlight(m-codex) { text-decoration: underline dotted rgba(90,140,200,.7); }
        #foot { position: fixed; bottom: 2.6vh; left: 0; right: 0; display: flex; justify-content: \(spread ? "space-around" : "center");
          font: 11px -apple-system, sans-serif; color: \(paper.dim); -webkit-user-select: none; pointer-events: none; }
        #spine { position: fixed; top: 0; bottom: 0; left: calc(50vw - 30px); width: 60px; pointer-events: none;
          background: linear-gradient(90deg, rgba(0,0,0,0), rgba(0,0,0,\(paper == .night ? ".35" : ".07")) 50%, rgba(0,0,0,0)); display: \(spread ? "block" : "none"); }
        #bubble { position: fixed; max-width: 280px; padding: 7px 10px; border-radius: 8px; background: #2A2A2A; color: #EEE;
          font: 12px -apple-system, sans-serif; box-shadow: 0 4px 14px rgba(0,0,0,.35); display: none; pointer-events: none; z-index: 9; }
        </style></head><body><div id="book" contenteditable="true" spellcheck="true">\(body)</div><div id="spine"></div><div id="foot"></div><div id="bubble"></div>
        <script>\(Self.ebookScript(spread: spread))</script></body></html>
        """
    }

    static func ebookScript(spread: Bool) -> String {
        """
        const book = document.getElementById('book'), foot = document.getElementById('foot'), bubble = document.getElementById('bubble');
        const SPREAD = \(spread);
        let page = 0, canon = new Map(), dirty = false, saveT = null, selT = null, marks = [];
        const post = m => window.webkit.messageHandlers.margin.postMessage(m);
        document.execCommand('defaultParagraphSeparator', false, 'p');

        // ---- Pages: only ← and → turn them ----
        function pages() { return Math.max(1, Math.round(book.scrollWidth / window.innerWidth)); }
        function show(animate) {
          const n = pages(); page = Math.max(0, Math.min(page, n - 1));
          book.style.transition = animate === false ? 'none' : '';
          book.style.transform = 'translateX(' + (-page * window.innerWidth) + 'px)';
          if (SPREAD) foot.innerHTML = '<span>' + (2 * page + 1) + '</span><span>' + (2 * page + 2) + '</span>';
          else foot.textContent = (page + 1) + ' of ' + n;
          post({type: 'page', page: page, pages: n});
        }
        function turn(d) {
          const n = pages();
          if (page + d < 0 || page + d >= n) { flush(); post({type: 'edge', dir: d}); return; }
          page += d; show();
          const s = window.getSelection();
          if (s.rangeCount && s.isCollapsed && !caretVisible()) s.removeAllRanges();   // no typing on a page you can't see
        }
        function goFraction(f) { page = Math.min(pages() - 1, Math.floor(f * pages())); show(false); }
        document.addEventListener('keydown', e => {
          const plain = !e.metaKey && !e.altKey && !e.ctrlKey && !e.shiftKey;
          if (plain && (e.key === 'ArrowRight' || e.key === 'ArrowLeft')) { e.preventDefault(); turn(e.key === 'ArrowRight' ? 1 : -1); }
          else if (e.key === 'Escape') { post({type: 'exit'}); }
        }, true);
        // Nothing else moves the page: no scrolling, no swiping.
        const pin = () => { document.scrollingElement.scrollLeft = 0; document.scrollingElement.scrollTop = 0; document.body.scrollLeft = 0; };
        window.addEventListener('scroll', pin, true); document.addEventListener('wheel', e => e.preventDefault(), {passive: false});
        window.addEventListener('resize', () => show(false));

        // ---- The caret's page follows typing ----
        function caretRect() {
          const s = window.getSelection(); if (!s.rangeCount) return null;
          const r = s.getRangeAt(0).cloneRange(); r.collapse(false);
          let rect = r.getClientRects()[0];
          if (!rect) { const el = r.startContainer.nodeType === 1 ? r.startContainer : r.startContainer.parentElement; rect = el && el.getBoundingClientRect(); }
          return rect;
        }
        function caretVisible() { const r = caretRect(); return !r || (r.left >= -2 && r.left < window.innerWidth); }
        function follow() {
          const r = caretRect(); if (!r || (r.width === 0 && r.height === 0)) return;
          if (r.left < -2 || r.left >= window.innerWidth) { page += Math.floor(r.left / window.innerWidth); show(); }
        }

        // ---- Page → Markdown ----
        function wrap(inner, m) {
          const a = inner.match(/^\\s*/)[0], b = inner.match(/\\s*$/)[0], core = inner.trim();
          return core ? a + m + core + m + b : inner;
        }
        function inl(node) {
          let s = '';
          for (const n of node.childNodes) {
            if (n.nodeType === 3) s += n.data.replace(/\\u00a0/g, ' ').replace(/([*\\\\])/g, '\\\\$1');
            else if (n.nodeName === 'BR') s += ' ';
            else if (n.nodeType === 1) {
              const t = n.nodeName, inner = inl(n);
              if (t === 'EM' || t === 'I') s += wrap(inner, '*');
              else if (t === 'STRONG' || t === 'B') s += wrap(inner, '**');
              else s += inner;
            }
          }
          return s;
        }
        function ser(el) {
          if (el.classList.contains('scene')) return '* * *';
          if (el.classList.contains('box')) return [...el.children].map(p => { const t = inl(p).trim(); return t ? '> ' + t : '>'; }).join('\\n');
          if (el.tagName === 'H2') return '## ' + inl(el).trim();
          if (el.tagName === 'UL') return '- ' + inl(el).trim();
          return inl(el).trim();
        }
        function normalize() {
          for (const n of [...book.childNodes]) {
            if (n.nodeType === 3) { if (n.data.trim()) { const p = document.createElement('p'); n.replaceWith(p); p.appendChild(n); } else n.remove(); }
            else if (n.nodeType === 1 && n.tagName === 'UL' && n.children.length > 1) {
              const lis = [...n.children].slice(1); let after = n;
              for (const li of lis) { const u = document.createElement('ul'); u.appendChild(li); after.after(u); after = u; }
            }
          }
        }
        function blocks() { return [...book.children].filter(e => e.tagName !== 'HEADER'); }
        function snapshot() { canon = new Map(); for (const e of blocks()) canon.set(e, ser(e)); }
        function save() {
          clearTimeout(saveT); if (!dirty) return; dirty = false;
          normalize();
          const els = blocks();
          const items = els.map(e => { const md = ser(e); return {b: e.dataset.b === undefined ? null : +e.dataset.b, same: canon.get(e) === md && e.dataset.b !== undefined, md}; });
          let k = 0;
          els.forEach((e, i) => { if (items[i].same || items[i].md.trim()) e.dataset.b = k++; else delete e.dataset.b; });
          post({type: 'edit', items, count: k});
          snapshot();
        }
        function flush() { if (dirty) save(); }
        book.addEventListener('input', () => { dirty = true; clearTimeout(saveT); saveT = setTimeout(save, 450); follow(); });
        book.addEventListener('paste', e => {
          e.preventDefault();
          const parts = (e.clipboardData.getData('text/plain') || '').split(/\\r?\\n\\s*\\r?\\n/).map(s => s.replace(/\\s*\\r?\\n\\s*/g, ' '));
          parts.forEach((t, i) => { if (i) document.execCommand('insertParagraph'); document.execCommand('insertText', false, t); });
        });
        book.addEventListener('drop', e => e.preventDefault()); book.addEventListener('dragover', e => e.preventDefault());

        // ---- Selection ↔ (block, offset) ----
        function pt(node, off) {
          let el = node.nodeType === 1 ? node : node.parentElement;
          if (el === book) { const c = book.childNodes[Math.min(off, book.childNodes.length - 1)]; if (!c) return null; node = c; off = 0; el = c.nodeType === 1 ? c : c.parentElement; }
          const blk = el && el.closest('[data-b]'); if (!blk || blk.parentElement !== book) return null;
          const r = document.createRange();
          if (blk.classList.contains('box')) {
            const line = el.closest('.box > p'), lines = [...blk.children]; let i = Math.max(0, lines.indexOf(line)), o = 0;
            for (let k = 0; k < i; k++) o += lines[k].textContent.length + 1;
            if (!line) return {b: +blk.dataset.b, o};
            r.setStart(line, 0); r.setEnd(node, off); return {b: +blk.dataset.b, o: o + r.toString().length};
          }
          r.setStart(blk, 0); r.setEnd(node, off); return {b: +blk.dataset.b, o: r.toString().length};
        }
        function domAt(p) {
          const blk = book.querySelector('[data-b="' + p.b + '"]'); if (!blk) return null;
          let root = blk, o = p.o;
          if (blk.classList.contains('box')) {
            for (const line of blk.children) { const l = line.textContent.length; if (o <= l) { root = line; break; } o -= l + 1; root = line; }
          }
          const w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT); let n, last = null;
          while ((n = w.nextNode())) { if (o <= n.data.length) return {node: n, offset: o}; o -= n.data.length; last = n; }
          return last ? {node: last, offset: last.data.length} : {node: root, offset: 0};
        }
        document.addEventListener('selectionchange', () => {
          clearTimeout(selT);
          selT = setTimeout(() => {
            const s = window.getSelection(); if (!s.rangeCount) { post({type: 'sel', none: true}); return; }
            flush();
            const r = s.getRangeAt(0), a = pt(r.startContainer, r.startOffset), z = pt(r.endContainer, r.endOffset);
            if (!a || !z) return;
            post({type: 'sel', a, z, text: s.toString()});
          }, 120);
        });

        // ---- Strikes, notes, canon flags ----
        function setMarks(list) {
          marks = list;
          if (!window.CSS || !CSS.highlights) return;
          const g = {strike: [], note: [], flag: [], similar: [], rule: [], learned: [], style: [], codex: []};
          for (const m of list) {
            const a = domAt(m.a), z = domAt(m.z); if (!a || !z) continue;
            const r = document.createRange();
            try { r.setStart(a.node, a.offset); r.setEnd(z.node, z.offset); } catch (e) { continue; }
            m.range = r; (g[m.kind] || g.flag).push(r);
          }
          for (const k in g) CSS.highlights.set('m-' + k, new Highlight(...g[k]));
        }
        document.addEventListener('mousemove', e => {
          const c = document.caretRangeFromPoint && document.caretRangeFromPoint(e.clientX, e.clientY);
          const hits = c ? marks.filter(m => m.note && m.range && m.range.isPointInRange(c.startContainer, c.startOffset)
                                                && !(m.range.endContainer === c.startContainer && m.range.endOffset === c.startOffset)) : [];
          if (!hits.length) { bubble.style.display = 'none'; return; }
          bubble.textContent = [...new Set(hits.map(m => m.note))].join('\\n\\n'); bubble.style.whiteSpace = 'pre-line'; bubble.style.display = 'block';
          bubble.style.left = Math.min(e.clientX + 12, window.innerWidth - 300) + 'px'; bubble.style.top = (e.clientY + 16) + 'px';
        });

        function cmd(c) { book.focus(); document.execCommand(c); }
        window.addEventListener('load', () => { snapshot(); goFraction(START); setMarks(MARKS); });
        document.fonts && document.fonts.ready.then(() => show(false));
        """
    }

    /// Everything Write mode highlights in a chapter — strikes, notes, flags, rule matches, style checks, similar spots,
    /// codex names — as page positions, each with the reason shown when you hover it.
    func ebookMarks(_ path: String) -> String {
        let t = text(path)
        let doc = EbookDoc(t)
        var out: [[String: Any]] = []
        func add(_ kind: String, _ r: NSRange, _ why: String) {
            guard r.length > 0, let a = doc.point(at: r.location), let z = doc.point(at: NSMaxRange(r), end: true), a.b < z.b || (a.b == z.b && a.o < z.o) else { return }
            out.append(["kind": kind, "a": ["b": a.b, "o": a.o], "z": ["b": z.b, "o": z.o], "note": why])
        }
        for o in overlays(for: path, text: t).prefix(600) {
            switch o {
            case let .strike(r, _): add("strike", r, "Struck — select it and press ⌘⇧X again to undo")
            case let .note(r, id): add("note", r, "Note: " + (annotations.first { $0.id == id }?.note ?? ""))
            case let .flag(r, why): add("flag", r, why)
            case let .similar(r): add("similar", r, "Similar to something you struck")
            case let .rule(r): add("rule", r, "Rule match — see the Rules panel")
            case let .learned(r): add("learned", r, "You've cut this before")
            case let .style(r, why): add("style", r, why)
            case let .codex(r, why): add("codex", r, why)
            case .focus: break
            }
        }
        let d = (try? JSONSerialization.data(withJSONObject: out)) ?? Data("[]".utf8)
        return String(decoding: d, as: UTF8.self)
    }

    /// What the page sends back.
    func handleEbook(_ path: String, _ m: [String: Any]) -> (reload: Bool, text: String?) {
        switch m["type"] as? String {
        case "edit":
            guard let raw = m["items"], let d = try? JSONSerialization.data(withJSONObject: raw),
                  let items = try? JSONDecoder().decode([EbookDoc.Item].self, from: d) else { return (true, nil) }
            let old = text(path)
            let doc = EbookDoc(old)
            let new = doc.rebuild(items)
            if new != old { updateDraft(path, new) }
            // The page renumbered its blocks to match the new text; if it can't have, it must be reloaded.
            return (EbookDoc(new).blocks.count != (m["count"] as? Int ?? -1), new)
        case "sel":
            if m["none"] != nil { if selection?.path == path { selection = nil }; return (false, nil) }
            guard let a = m["a"] as? [String: Int], let z = m["z"] as? [String: Int] else { return (false, nil) }
            let doc = EbookDoc(text(path))
            guard let s = doc.sourceLocation(.init(b: a["b"] ?? 0, o: a["o"] ?? 0)),
                  let e = a == z ? s : doc.sourceLocation(.init(b: z["b"] ?? 0, o: z["o"] ?? 0), end: true), e >= s else { return (false, nil) }
            let r = NSRange(location: s, length: e - s)
            selection = Selection(path: path, range: r, text: (text(path) as NSString).substring(with: r))
            selectionWords = wordCount(selection?.text ?? "")
        case "edge": turnChapter(from: path, (m["dir"] as? Int) ?? 1)
        case "exit": if readingFullscreen { toggleReadingFullscreen() }
        default: break
        }
        return (false, nil)
    }
}

// MARK: - Views

struct EbookPreview: View {
    @EnvironmentObject var store: ProjectStore
    let path: String
    var fullscreen = false
    @AppStorage("readerDevice") private var device = ReaderDevice.ereader.rawValue
    @AppStorage("readerPaper") private var paper = ReaderPaper.paper.rawValue
    @AppStorage("readerFontSize") private var fontSize = 17.0
    @State private var page = 0
    @State private var pages = 1
    @State private var command: String?
    @State private var chrome = true

    var dev: ReaderDevice { ReaderDevice(rawValue: device) ?? .ereader }
    var pap: ReaderPaper { ReaderPaper(rawValue: paper) ?? .paper }

    var body: some View {
        if fullscreen { full }
        else if store.readingFullscreen { Color(hex: 0x1A1A1A) }   // the full-screen page has the keyboard; don't compete for it
        else { framed }
    }

    var controls: some View {
        HStack(spacing: 12) {
            Picker("", selection: $paper) { ForEach(ReaderPaper.allCases) { Text($0.label).tag($0.rawValue) } }
                .labelsHidden().fixedSize()
            Picker("", selection: Binding(get: { store.bookSettings.theme }, set: { store.bookSettings.theme = $0; store.saveBook() })) {
                ForEach(BookTheme.all) { Text($0.name).tag($0.id) }
            }.labelsHidden().fixedSize().help("Book theme — the same as in the Book panel and the EPUB export.")
            HStack(spacing: 4) {
                Button { fontSize = max(12, fontSize - 1) } label: { Image(systemName: "textformat.size.smaller") }
                Button { fontSize = min(30, fontSize + 1) } label: { Image(systemName: "textformat.size.larger") }
            }.buttonStyle(.plain)
        }
    }

    func web(spread: Bool) -> some View {
        ReaderWeb(html: store.ebookPage(path, paper: pap, fontSize: fullscreen ? fontSize + 2 : fontSize, spread: spread),
                  text: store.text(path),
                  look: "\(paper)|\(fontSize)|\(spread)|\(fullscreen)|\(store.bookSettings.theme)|\(store.bookSettings.dropCaps)|\(store.bookSettings.smallCapsLead)|\(store.bookSettings.numberStyle)",
                  marks: store.ebookMarks(path),
                  start: store.readingFraction[path] ?? 0,
                  command: $command,
                  onMessage: { m in
                      if m["type"] as? String == "page", let p = m["page"] as? Int, let n = m["pages"] as? Int {
                          page = p; pages = n
                          store.readingFraction[path] = n > 1 ? (Double(p) + 0.5) / Double(n) : 0
                          return (false, nil)
                      }
                      return store.handleEbook(path, m)
                  })
            .id(path)
    }

    // In the editor area: a device on the desk.
    var framed: some View {
        let words = VoiceStats.compute(store.text(path)).words
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("", selection: $device) { ForEach(ReaderDevice.allCases) { Image(systemName: $0.icon).help($0.label).tag($0.rawValue) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().help("Phone · E-reader · Tablet")
                controls
                Button { store.toggleReadingFullscreen() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .buttonStyle(.plain).help("Read full screen, like Apple Books (⌃⌘R)")
                Spacer(minLength: 4)
                Text("\(page + 1) / \(pages)").monospacedDigit().lineLimit(1).fixedSize()
                    .help("Turn pages with ← and →. Click into the text to type; select and press ⌘⇧X to strike or ⌘⇧N for a note.")
                Text("\(max(1, words / 250)) min").foregroundStyle(Theme.dim).lineLimit(1).fixedSize()
            }
            .font(.system(size: 12)).foregroundStyle(Theme.text)
            .controlSize(.small)
            .padding(.horizontal, 14).frame(height: 34)
            .background(Theme.tabBG)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }

            GeometryReader { geo in
                let h = max(200, min(dev.maxHeight, geo.size.height - 32 - dev.bezel * 2 - (dev == .ereader ? 24 : 0)))
                let w = max(160, min(geo.size.width - 40, h * dev.aspect))
                let screenH = w / dev.aspect
                ZStack {
                    RoundedRectangle(cornerRadius: dev == .phone ? 44 : 22).fill(Color(hex: dev == .ereader ? 0x2B2B2B : 0x0E0E0E))
                        .frame(width: w + dev.bezel * 2, height: screenH + dev.bezel * 2 + (dev == .ereader ? 24 : 0))
                        .shadow(color: .black.opacity(0.5), radius: 18, y: 8)
                    web(spread: false)
                        .frame(width: w, height: screenH)
                        .clipShape(RoundedRectangle(cornerRadius: dev == .phone ? 34 : 6))
                        .offset(y: dev == .ereader ? -12 : 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(hex: 0x1A1A1A))
        }
    }

    // Full screen: just the book, two pages side by side when there's room, controls that appear at the top on hover.
    var full: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                pap.color.ignoresSafeArea()
                web(spread: geo.size.width >= 900).padding(.top, 30)
                HStack(spacing: 14) {
                    Button { store.toggleReadingFullscreen() } label: { Label("Done", systemImage: "chevron.left") }.buttonStyle(.plain)
                    Spacer()
                    Text(store.displayName(path)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer()
                    controls
                }
                .font(.system(size: 12))
                .foregroundStyle(pap == .night ? Color(hex: 0xCCCCCC) : Color(hex: 0x444444))
                .controlSize(.small)
                .padding(.horizontal, 18).frame(height: 30)
                .background(pap.color)
                .opacity(chrome ? 1 : 0)
                .animation(.easeInOut(duration: 0.25), value: chrome)
                .onHover { chrome = $0 }
            }
        }
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { chrome = false } }
        .onExitCommand { store.toggleReadingFullscreen() }
    }
}

/// Esc always reaches Margin, with or without a text cursor in the page.
final class ReaderWKWebView: WKWebView {
    var onEscape: (() -> Void)?
    override func keyDown(with e: NSEvent) { if e.keyCode == 53, let f = onEscape { f() } else { super.keyDown(with: e) } }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

struct ReaderWeb: NSViewRepresentable {
    let html: String
    let text: String
    let look: String          // paper, size, theme… — a change reloads the page
    let marks: String
    let start: Double
    @Binding var command: String?
    /// Handles a message from the page; `reload` when the page must be rebuilt, `text` = the chapter after the page's own edit.
    var onMessage: ([String: Any]) -> (reload: Bool, text: String?)

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var parent: ReaderWeb
        var text: String?, look = "", marks = ""
        var fraction = 0.0
        var observer: Any?
        init(_ p: ReaderWeb) { parent = p }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let d = m.body as? [String: Any] else { return }
            if d["type"] as? String == "page", let p = d["page"] as? Int, let n = d["pages"] as? Int { fraction = n > 1 ? (Double(p) + 0.5) / Double(n) : 0 }
            let r = parent.onMessage(d)
            if r.reload { text = nil }                     // forces a rebuild on the next update
            else if let t = r.text { text = t }            // the page already shows this text
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> ReaderWKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(context.coordinator, name: "margin")
        let v = ReaderWKWebView(frame: .zero, configuration: cfg)
        let coord = context.coordinator
        v.onEscape = { [weak coord] in _ = coord?.parent.onMessage(["type": "exit"]) }
        v.setValue(false, forKey: "drawsBackground")
        context.coordinator.fraction = start
        // ⌘B / ⌘I from the Format menu act on the page's selection.
        context.coordinator.observer = NotificationCenter.default.addObserver(forName: .marginEditorCommand, object: nil, queue: .main) { [weak v] n in
            guard let v, v.window?.firstResponder is NSView, (v.window?.firstResponder as? NSView)?.isDescendant(of: v) == true,
                  let c = n.object as? EditorCommand else { return }
            switch c {
            case .bold: v.evaluateJavaScript("cmd('bold')")
            case .italic: v.evaluateJavaScript("cmd('italic')")
            case .emDash: v.evaluateJavaScript("document.execCommand('insertText', false, '—')")
            case .ellipsis: v.evaluateJavaScript("document.execCommand('insertText', false, '…')")
            default: break
            }
        }
        // ← → turn pages at once: take the keyboard when the page appears (and again once a full-screen transition settles).
        for delay in [0.2, 0.8, 1.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak v] in
                guard let v, let w = v.window, !(w.firstResponder is NSTextView) else { return }
                w.makeFirstResponder(v)
            }
        }
        return v
    }

    func updateNSView(_ v: ReaderWKWebView, context: Context) {
        let c = context.coordinator
        c.parent = self
        // Reload only for a new look or a text the page doesn't already show (Claude, a spelling fix, another device).
        // The page's own edits are never reloaded — that would lose the cursor.
        if c.look != look || c.text != text {
            c.look = look; c.text = text; c.marks = marks
            let page = html.replacingOccurrences(of: "goFraction(START)", with: "goFraction(\(c.fraction))")
                .replacingOccurrences(of: "setMarks(MARKS)", with: "setMarks(\(marks))")
            v.loadHTMLString(page, baseURL: nil)
        } else if c.marks != marks {
            c.marks = marks
            v.evaluateJavaScript("setMarks(\(marks))")
        }
        if let cmd = command {
            v.evaluateJavaScript(cmd)
            DispatchQueue.main.async { command = nil }
        }
    }

    static func dismantleNSView(_ v: ReaderWKWebView, coordinator: Coordinator) {
        v.configuration.userContentController.removeScriptMessageHandler(forName: "margin")
        if let o = coordinator.observer { NotificationCenter.default.removeObserver(o) }
    }
}
