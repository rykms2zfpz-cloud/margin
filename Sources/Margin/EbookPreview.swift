import SwiftUI
import WebKit

// MARK: - E-book preview (third editor mode next to Write and Markdown)
//
// Shows the open chapter as a reader sees it on a phone, an e-reader or a tablet: paginated like Kindle / Apple Books,
// in the book theme from the Book panel, with paper, sepia or night pages. Read-only; ⌥⌘1 / ⌥⌘2 / ⌥⌘3 or the picker
// above the text switch between Write, Markdown and E-book and keep roughly the same place in the chapter.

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
        if m != .preview { lastEditMode[p] = m }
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

    /// ⌥⌘3 and the toolbar: into the preview, or back to the mode you came from.
    func togglePreview() {
        guard let p = activePath, !isVirtual(p) else { return }
        setMode(mode(p) == .preview ? (lastEditMode[p] ?? .reader) : .preview)
    }

    func ebookHTML(_ path: String, paper: ReaderPaper, fontSize: Double) -> String {
        let s = bookSettings
        let theme = BookTheme.named(s.theme)
        let c = BookText.parse(text(path), path: path, numberStyle: s.numberStyle)
        let body = BookEPUB.chapterHTML(c, theme: theme, s: s)
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
        <style>
        \(BookEPUB.css(theme))
        :root { --m: 7vw; }
        html, body { margin: 0; padding: 0; height: 100%; overflow: hidden; background: \(paper.bg); color: \(paper.fg);
          -webkit-font-smoothing: antialiased; }
        body { font-size: \(fontSize)px; }
        #book { box-sizing: border-box; height: 100vh; margin: 0 var(--m); padding: 6vh 0 8vh;
          column-width: calc(100vw - 2 * var(--m)); column-gap: calc(2 * var(--m)); column-fill: auto; }
        header.chapter { margin-top: 1.2em; page-break-before: auto; }
        header.chapter .label, div.scene, header.chapter .orn { color: \(paper.dim); }
        div.box { border-color: \(paper.dim); \(paper == .night ? "background: #1f1f1f;" : "") }
        p, div.box, li { break-inside: auto; }
        h1, h2, header.chapter { break-after: avoid; }
        #foot { position: fixed; bottom: 2.4vh; left: 0; right: 0; text-align: center; font: 11px -apple-system, sans-serif; color: \(paper.dim); }
        </style></head><body><div id="book">\(body)</div><div id="foot"></div>
        <script>
        let page = 0;
        function pages() { return Math.max(1, Math.round(document.getElementById('book').scrollWidth / window.innerWidth)); }
        function show() {
          const n = pages(); page = Math.max(0, Math.min(page, n - 1));
          document.getElementById('book').style.transform = 'translateX(' + (-page * window.innerWidth) + 'px)';
          document.getElementById('foot').textContent = (page + 1) + ' of ' + n;
          window.webkit.messageHandlers.margin.postMessage({page: page, pages: n});
        }
        function go(d) { page += d; show(); }
        function goFraction(f) { page = Math.floor(f * pages()); show(); }
        document.addEventListener('keydown', e => {
          if (['ArrowRight', 'ArrowDown', 'PageDown', ' '].includes(e.key)) { go(1); e.preventDefault(); }
          if (['ArrowLeft', 'ArrowUp', 'PageUp'].includes(e.key)) { go(-1); e.preventDefault(); }
          if (e.key === 'Home') { page = 0; show(); } if (e.key === 'End') { page = 1e9; show(); }
        });
        document.addEventListener('click', e => { go(e.clientX < window.innerWidth / 3 ? -1 : 1); });
        window.addEventListener('resize', () => show());
        window.addEventListener('load', () => { goFraction(START); });
        document.fonts && document.fonts.ready.then(() => show());
        </script></body></html>
        """
    }
}

struct EbookPreview: View {
    @EnvironmentObject var store: ProjectStore
    let path: String
    @AppStorage("readerDevice") private var device = ReaderDevice.ereader.rawValue
    @AppStorage("readerPaper") private var paper = ReaderPaper.paper.rawValue
    @AppStorage("readerFontSize") private var fontSize = 17.0
    @State private var page = 0
    @State private var pages = 1
    @State private var command: String?

    var dev: ReaderDevice { ReaderDevice(rawValue: device) ?? .ereader }
    var pap: ReaderPaper { ReaderPaper(rawValue: paper) ?? .paper }

    var body: some View {
        let words = VoiceStats.compute(store.text(path)).words
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("", selection: $device) { ForEach(ReaderDevice.allCases) { Image(systemName: $0.icon).help($0.label).tag($0.rawValue) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().help("Phone · E-reader · Tablet")
                Picker("", selection: $paper) { ForEach(ReaderPaper.allCases) { Text($0.label).tag($0.rawValue) } }
                    .labelsHidden().fixedSize()
                Picker("", selection: Binding(get: { store.bookSettings.theme }, set: { store.bookSettings.theme = $0; store.saveBook() })) {
                    ForEach(BookTheme.all) { Text($0.name).tag($0.id) }
                }.labelsHidden().fixedSize().help("Book theme — the same as in the Book panel and the EPUB export.")
                HStack(spacing: 4) {
                    Button { fontSize = max(12, fontSize - 1) } label: { Image(systemName: "textformat.size.smaller") }
                    Button { fontSize = min(28, fontSize + 1) } label: { Image(systemName: "textformat.size.larger") }
                }.buttonStyle(.plain)
                Spacer(minLength: 4)
                Button { command = "go(-1)" } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain).disabled(page == 0)
                Text("\(page + 1) / \(pages)").monospacedDigit().lineLimit(1).fixedSize()
                Button { command = "go(1)" } label: { Image(systemName: "chevron.right") }.buttonStyle(.plain).disabled(page >= pages - 1)
                Text("\(max(1, words / 250)) min").foregroundStyle(Theme.dim).lineLimit(1).fixedSize().help("Reading time for the whole chapter at 250 words a minute.")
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
                    ReaderWeb(html: store.ebookHTML(path, paper: pap, fontSize: fontSize),
                              start: store.readingFraction[path] ?? 0,
                              command: $command,
                              onPage: { p, n in
                                  page = p; pages = n
                                  store.readingFraction[path] = n > 1 ? Double(p) / Double(n) : 0
                              })
                        .frame(width: w, height: screenH)
                        .clipShape(RoundedRectangle(cornerRadius: dev == .phone ? 34 : 6))
                        .offset(y: dev == .ereader ? -12 : 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(hex: 0x1A1A1A))
        }
    }
}

struct ReaderWeb: NSViewRepresentable {
    let html: String
    let start: Double
    @Binding var command: String?
    var onPage: (Int, Int) -> Void

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var parent: ReaderWeb
        var html = ""
        var fraction = 0.0
        init(_ p: ReaderWeb) { parent = p }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let d = m.body as? [String: Any], let p = d["page"] as? Int, let n = d["pages"] as? Int else { return }
            fraction = n > 1 ? Double(p) / Double(n) : 0
            parent.onPage(p, n)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(context.coordinator, name: "margin")
        let v = WKWebView(frame: .zero, configuration: cfg)
        v.setValue(false, forKey: "drawsBackground")
        context.coordinator.fraction = start
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { v.window?.makeFirstResponder(v) }   // arrow keys turn pages
        return v
    }

    func updateNSView(_ v: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.html != html {
            context.coordinator.html = html
            // Same place after a change of theme, paper or size.
            v.loadHTMLString(html.replacingOccurrences(of: "goFraction(START)", with: "goFraction(\(context.coordinator.fraction))"), baseURL: nil)
        }
        if let c = command {
            v.evaluateJavaScript(c)
            DispatchQueue.main.async { command = nil }
        }
    }

    static func dismantleNSView(_ v: WKWebView, coordinator: Coordinator) {
        v.configuration.userContentController.removeScriptMessageHandler(forName: "margin")
    }
}
