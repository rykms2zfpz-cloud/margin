import SwiftUI
import PDFKit

// MARK: - Store: book settings, building, export

extension ProjectStore {
    static let bookTab = "book:preview"

    func loadBook() {
        var b = load(BookSettings.self, "book.json") ?? BookSettings()
        if b.title.isEmpty { b.title = setup?.title ?? projectName }
        if b.author.isEmpty { b.author = NovelIdentity.defaultAuthor }
        bookSettings = b
        bookPreviewURL = nil
        bookResult = nil
    }

    func saveBook() { store(bookSettings, "book.json") }

    func isSideChapter(_ path: String) -> Bool {
        let n = (path as NSString).lastPathComponent.lowercased()
        return n.range(of: "^chapter \\d+b\\b", options: .regularExpression) != nil || n.contains(" side ")
    }

    var bookChapterPaths: [String] {
        let all = chapters.map(\.path)
        let from = bookSettings.firstChapter.flatMap { all.firstIndex(of: $0) } ?? 0
        let to = bookSettings.lastChapter.flatMap { all.firstIndex(of: $0) } ?? (all.count - 1)
        guard from <= to, !all.isEmpty else { return [] }
        return all[from...to].filter { bookSettings.includeSideChapters || !isSideChapter($0) }
    }

    func bookContent() -> (chapters: [BookChapter], back: [BookChapter]) {
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        let s = bookSettings
        let chs = bookChapterPaths.map { BookText.parse(text($0), path: $0, numberStyle: s.numberStyle) }
        var back: [BookChapter] = []
        if let p = s.authorNotePath, !p.isEmpty {
            var c = BookText.parse(text(p), path: p, numberStyle: "none")
            c.label = nil
            if c.title.isEmpty { c.title = "Author's Note" }
            back.append(c)
        }
        func para(_ t: String) -> [BookChapter.Block] { t.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { .para($0) } }
        if !s.alsoBy.isEmpty { back.append(BookChapter(path: "", label: nil, title: "Also by \(s.author)", blocks: para(s.alsoBy))) }
        if !s.aboutAuthor.isEmpty { back.append(BookChapter(path: "", label: nil, title: "About the Author", blocks: para(s.aboutAuthor))) }
        return (chs, back)
    }

    /// Lays out the print book in the background and shows it as two-page spreads.
    func buildBookPreview(open: Bool = true) {
        let (chs, back) = bookContent()
        guard !chs.isEmpty else { toast = "Pick at least one chapter for the book."; return }
        let s = bookSettings
        bookBuilding = true
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("margin-book-preview-\(UUID().uuidString.prefix(6)).pdf")
        Task.detached(priority: .userInitiated) {
            let t0 = Date()
            let b = PrintBook(settings: s, chapters: chs, backMatter: back)
            b.layout()
            let ok = b.render(to: dest)
            let r = b.result(seconds: Date().timeIntervalSince(t0))
            await MainActor.run {
                self.bookBuilding = false
                guard ok else { self.toast = "Couldn't lay out the book."; return }
                self.bookPreviewURL = dest
                self.bookResult = r
                if open {
                    if !self.openTabs.contains(Self.bookTab) { self.openTabs.append(Self.bookTab) }
                    self.activePath = Self.bookTab
                }
            }
        }
    }

    func exportBookPDF() {
        let (chs, back) = bookContent()
        guard !chs.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "\(bookSettings.title.isEmpty ? projectName : bookSettings.title) — print \(bookSettings.trim).pdf"
        panel.message = "Print-ready interior PDF (fonts embedded, trim size = page size). Upload it to KDP Print or IngramSpark as the manuscript."
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        let s = bookSettings
        bookBuilding = true
        Task.detached(priority: .userInitiated) {
            let b = PrintBook(settings: s, chapters: chs, backMatter: back)
            b.layout()
            let ok = b.render(to: dest)
            let r = b.result(seconds: 0)
            await MainActor.run {
                self.bookBuilding = false
                self.bookResult = r
                self.toast = ok ? "Print PDF saved: \(r.pages) pages, inside margin \(String(format: "%.2f", r.gutterInches + 0.25)) in." : "Export failed."
                if ok { NSWorkspace.shared.activateFileViewerSelecting([dest]) }
            }
        }
    }

    func exportBookEPUB() {
        guard let root else { return }
        let (chs, back) = bookContent()
        guard !chs.isEmpty else { toast = "Pick at least one chapter for the book."; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "epub")!]
        panel.nameFieldStringValue = "\(bookSettings.title.isEmpty ? projectName : bookSettings.title).epub"
        panel.message = "EPUB 3 e-book for Kindle (KDP accepts EPUB), Apple Books, Kobo and Google Play."
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        let cover = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))?
            .first { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) && $0.lastPathComponent.lowercased().contains("cover") }
        do {
            try BookEPUB.write(settings: bookSettings, chapters: chs, back: back, cover: cover, to: dest)
            toast = "EPUB saved: \(chs.count) chapters\(cover != nil ? ", with cover" : "")."
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        } catch {
            toast = "EPUB export failed: \(error.localizedDescription)"
        }
    }
}

// MARK: - Panel

struct BookPanel: View {
    @EnvironmentObject var store: ProjectStore

    func bind<T>(_ kp: WritableKeyPath<BookSettings, T>) -> Binding<T> {
        Binding(get: { store.bookSettings[keyPath: kp] }, set: { store.bookSettings[keyPath: kp] = $0; store.saveBook() })
    }
    func optPath(_ kp: WritableKeyPath<BookSettings, String?>) -> Binding<String> {
        Binding(get: { store.bookSettings[keyPath: kp] ?? "" }, set: { store.bookSettings[keyPath: kp] = $0.isEmpty ? nil : $0; store.saveBook() })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Lay the novel out as a printed book and an e-book. Same settings for both; preview shows real two-page spreads.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            HStack {
                SmallButton(title: store.bookBuilding ? "Laying out…" : "Preview", icon: "book.pages", prominent: true) { store.buildBookPreview() }
                    .disabled(store.bookBuilding)
            }
            HStack {
                SmallButton(title: "Print PDF…", icon: "printer") { store.exportBookPDF() }
                SmallButton(title: "EPUB…", icon: "book") { store.exportBookEPUB() }
            }
            if let r = store.bookResult {
                Text("\(r.pages) pages · inside margin \(String(format: "%.2f", r.gutterInches + 0.25)) in (KDP: ≥ \(String(format: "%.3f", r.gutterInches)))")
                    .font(Theme.uiSmall).foregroundStyle(Theme.dim)
                if r.pages > 828 {
                    Label("KDP paperbacks max out at 828 pages — split this into volumes with the chapter range below.", systemImage: "exclamationmark.triangle")
                        .font(Theme.uiSmall).foregroundStyle(Theme.similar).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.padding(12)

        SectionHeader(title: "Book")
        VStack(alignment: .leading, spacing: 6) {
            CommitField(label: "Title — the novel's folder is renamed to match", value: store.bookSettings.title) { store.setNovelTitle($0) }
            field("Subtitle", bind(\.subtitle))
            CommitField(label: "Author — remembered for your next novels", value: store.bookSettings.author) { store.setAuthorName($0) }
            field("Publisher (optional)", bind(\.publisher))
            HStack { field("ISBN print", bind(\.isbnPrint)); field("ISBN e-book", bind(\.isbnEbook)) }
            Stepper("Copyright year \(String(store.bookSettings.year))", value: bind(\.year), in: 1990...2100).font(Theme.uiSmall)
        }.padding(.horizontal, 12)

        SectionHeader(title: "Chapters")
        VStack(alignment: .leading, spacing: 6) {
            Picker("From", selection: optPath(\.firstChapter)) {
                Text("First chapter").tag("")
                ForEach(store.chapters) { Text($0.name).tag($0.path) }
            }.controlSize(.small)
            Picker("To", selection: optPath(\.lastChapter)) {
                Text("Last chapter").tag("")
                ForEach(store.chapters) { Text($0.name).tag($0.path) }
            }.controlSize(.small)
            Toggle("Include side chapters", isOn: bind(\.includeSideChapters)).toggleStyle(.checkbox)
            Text("\(store.bookChapterPaths.count) chapters").font(Theme.uiSmall).foregroundStyle(Theme.dim)
        }.font(Theme.uiSmall).padding(.horizontal, 12)

        SectionHeader(title: "Front & back matter")
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Contents page", isOn: bind(\.includeTOC)).toggleStyle(.checkbox)
            area("Dedication", bind(\.dedication))
            area("Epigraph", bind(\.epigraph)); field("Epigraph source", bind(\.epigraphSource))
            area("Copyright notice", bind(\.copyrightExtra))
            Picker("Author's note at the end", selection: optPath(\.authorNotePath)) {
                Text("None").tag("")
                ForEach(store.references) { Text($0.name).tag($0.path) }
            }.controlSize(.small)
            area("Also by (one title per line)", bind(\.alsoBy))
            area("About the author", bind(\.aboutAuthor))
        }.font(Theme.uiSmall).padding(.horizontal, 12)

        SectionHeader(title: "Design")
        VStack(alignment: .leading, spacing: 6) {
            Picker("Theme", selection: bind(\.theme)) { ForEach(BookTheme.all) { Text($0.name).tag($0.id) } }.controlSize(.small)
            Text(BookTheme.named(store.bookSettings.theme).about).font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            Picker("Trim size", selection: bind(\.trim)) { ForEach(TrimSize.all) { Text($0.name).tag($0.id) } }.controlSize(.small)
            Stepper(String(format: "Text size %.1f pt", store.bookSettings.fontSize), value: bind(\.fontSize), in: 9...14, step: 0.5)
            Picker("Chapter numbers", selection: bind(\.numberStyle)) {
                Text("Chapter One").tag("words"); Text("Chapter 1").tag("numerals"); Text("Title only").tag("none")
            }.controlSize(.small)
            Toggle("Drop caps", isOn: bind(\.dropCaps)).toggleStyle(.checkbox)
            Toggle("Small-caps first words", isOn: bind(\.smallCapsLead)).toggleStyle(.checkbox)
            Toggle("Chapters start on a right-hand page", isOn: bind(\.startOnRight)).toggleStyle(.checkbox)
            Toggle("Running heads (author / chapter title)", isOn: bind(\.runningHeads)).toggleStyle(.checkbox)
        }.font(Theme.uiSmall).padding(.horizontal, 12).padding(.bottom, 20)
    }

    func field(_ label: String, _ b: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 10)).foregroundStyle(Theme.dim)
            TextField("", text: b).textFieldStyle(.roundedBorder).controlSize(.small)
        }
    }
    func area(_ label: String, _ b: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 10)).foregroundStyle(Theme.dim)
            TextField("", text: b, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...5).controlSize(.small)
        }
    }
}

// MARK: - Spread preview

struct BookPreview: View {
    @EnvironmentObject var store: ProjectStore
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let r = store.bookResult {
                    Text("\(store.bookSettings.title) · \(TrimSize.named(store.bookSettings.trim).name) · \(r.pages) pages · \(BookTheme.named(store.bookSettings.theme).name)")
                }
                Spacer()
                if store.bookBuilding { ProgressView().controlSize(.small); Text("Laying out…") }
                else { Button("Refresh") { store.buildBookPreview() }.buttonStyle(.plain).foregroundStyle(Theme.rule) }
            }
            .font(Theme.uiSmall).foregroundStyle(Theme.text)
            .padding(.horizontal, 12).frame(height: 30).background(Theme.tabBG)
            if let u = store.bookPreviewURL { PDFSpread(url: u) }
            else { Text("Press Preview in the Book panel.").foregroundStyle(Theme.dim).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }
}

struct PDFSpread: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.displayMode = .twoUpContinuous
        v.displaysAsBook = true
        v.autoScales = true
        v.backgroundColor = NSColor(white: 0.18, alpha: 1)
        v.pageShadowsEnabled = true
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) {
        if v.document?.documentURL != url { v.document = PDFDocument(url: url) }
    }
}
