import Foundation
import AppKit
import SwiftUI
import Network

enum ViewMode: String { case reader, source, preview }
enum Activity: String, CaseIterable {
    case explorer, search, notes, similar, rules, style, plan, roadmap, claude, voice, history, learned, health, publish, book, feedback
    var icon: String {
        switch self {
        case .explorer: return "doc.on.doc"
        case .search: return "magnifyingglass"
        case .plan: return "rectangle.grid.3x2"
        case .book: return "book.closed"
        case .claude: return "bubble.left.and.text.bubble.right"
        case .style: return "text.badge.checkmark"
        case .notes: return "text.bubble"
        case .similar: return "sparkle.magnifyingglass"
        case .rules: return "wand.and.stars"
        case .roadmap: return "point.3.connected.trianglepath.dotted"
        case .history: return "clock.arrow.circlepath"
        case .learned: return "brain"
        case .health: return "heart.text.square"
        case .voice: return "waveform.path.ecg"
        case .publish: return "paperplane"
        case .feedback: return "person.2.wave.2"
        }
    }
    /// Longer tooltip for the activity bar.
    var hint: String {
        switch self {
        case .explorer: return "Explorer — chapters and planning files"
        case .search: return "Search & replace across all chapters"
        case .notes: return "Notes & strikes — your marks and what goes to Claude"
        case .similar: return "Similar spots — every other form of a word you struck"
        case .rules: return "Rules — fixes you apply to many chapters at once"
        case .style: return "Style check — learning editing checks and on-device suggestions"
        case .plan: return "Plan — corkboard, outline and beat sheet"
        case .roadmap: return "Story roadmap — plot map and continuity checks"
        case .claude: return "Claude — run Claude on this novel from inside Margin"
        case .voice: return "Voice & tone — how close each chapter is to your voice"
        case .history: return "History — every version, with changes highlighted"
        case .learned: return "Learned from you — patterns Margin noticed in your edits"
        case .health: return "Bible health — gaps in the story bible and style guide"
        case .publish: return "Publish — copy to Royal Road & co, schedule, buffer"
        case .book: return "Book — print-ready PDF and e-book layout with preview"
        case .feedback: return "Reader feedback — comments and reviews from your platforms"
        }
    }
    var title: String {
        switch self {
        case .explorer: return "EXPLORER"
        case .search: return "SEARCH & REPLACE"
        case .plan: return "PLAN"
        case .book: return "BOOK — PRINT & E-BOOK"
        case .claude: return "CLAUDE"
        case .style: return "STYLE CHECK"
        case .notes: return "NOTES & STRIKES"
        case .similar: return "SIMILAR SPOTS"
        case .rules: return "RULES"
        case .roadmap: return "STORY ROADMAP"
        case .history: return "HISTORY"
        case .learned: return "LEARNED FROM YOU"
        case .health: return "BIBLE HEALTH"
        case .voice: return "VOICE & TONE"
        case .publish: return "PUBLISH"
        case .feedback: return "READER FEEDBACK"
        }
    }
}

struct Selection: Equatable {
    var path: String
    var range: NSRange
    var text: String
}

struct ScrollRequest: Equatable {
    let id = UUID()
    var path: String
    var range: NSRange
}

@MainActor
final class ProjectStore: ObservableObject {
    // Project
    @Published var root: URL?
    @Published var chapters: [DocFile] = []
    @Published var references: [DocFile] = []
    @Published var settings = ProjectSettings()

    // Editor
    @Published var openTabs: [String] = []
    @Published var activePath: String?
    @Published var modes: [String: ViewMode] = [:]
    var readingFraction: [String: Double] = [:]   // where the e-book preview / editor was, per chapter (0…1)
    var lastEditMode: [String: ViewMode] = [:]    // the mode to return to from the e-book preview
    @Published var drafts: [String: String] = [:]
    @Published var selection: Selection?
    @Published var scrollRequest: ScrollRequest?
    @Published var activity: Activity = .explorer
    @Published var revision = 0          // bumps when anything shown in the editor changes
    @Published var selectionWords = 0
    @Published var readingFullscreen = false   // the e-book view over the whole window (⌃⌘F)
    var enteredWindowFullscreen = false
    @Published var focusMode = false     // distraction-free: hides everything but the page

    // Data
    @Published var annotations: [Annotation] = []
    @Published var rules: [Rule] = []
    @Published var versions: [Version] = []
    var historySignature = ""              // history v2 logs as last read (other apps append to their own logs)
    var lockTimer: Timer?
    var lockStarted = ""
    var lockOthers: [String] = []
    var lockQuitObserver: NSObjectProtocol?
    @Published var learning = LearningData()

    // Similar
    @Published var similarQuery = ""
    @Published var similarHits: [SimilarHit] = []
    @Published var indexing = false
    private var index: [String: [Token]] = [:]

    // Rules
    @Published var ruleHits: [RuleHit] = []
    @Published var ruleScanScope = "chapter"

    // Voice
    @Published var profiles: [VoiceProfile] = []
    @Published var drifts: [String: ChapterDrift] = [:]
    @Published var analyzing: String?

    // Publish & feedback
    @Published var exportSettings = ExportSettings()
    @Published var feedback: [ReaderFeedback] = []

    // Story roadmap
    @Published var roadmap = Roadmap()
    @Published var roadSelection: String?
    @Published var roadIssues: [RoadIssue] = []
    // Continuity review: a recommended fix per blocking issue (offline rules first, then one small Claude call)
    @Published var issueRecs: [String: IssueRec] = [:]
    @Published var recsPending: Set<String> = []
    @Published var claudeIssueNotes: [String: ClaudeIssueNote] = [:]
    let narrator = Narrator()
    @Published var recError: String?
    @Published var pendingWrite: PendingWrite?
    @Published var reviewFocus: String?
    var recProcess: Process?
    @Published var roadMentions: [String: [Int: Int]] = [:]
    @Published var roadCandidates: [RoadmapText.Candidate] = []
    @Published var roadFocus: RoadFocus?
    @Published var roadFindingNames = false
    @Published var roadReviewOpen = false
    var roadSeen: Set<String> = []

    // Search, schedule
    @Published var searchQuery = ""
    @Published var searchReplacement = ""
    @Published var searchOptions = SearchOptions()
    @Published var searchHits: [SearchHit] = []
    @Published var postingSchedule = PostingSchedule()

    // Style knowledge, learning, on-device AI
    @Published var styleBaseline: [StyleCheck] = []
    @Published var styleLearning = StyleLearning()
    @Published var globalStyleLearning = StyleLearning()
    var styleCache: [String: (String, [StyleHit])] = [:]
    @Published var aiSuggestions: [AISuggestion] = []
    @Published var aiBusy = false

    // Claude (Claude Code in the novel folder)
    @Published var claudeLog: [ClaudeLine] = []
    @Published var claudeRunning = false
    var claudeProcess: Process?
    /// Batch writing: (chapter being written, how many in the batch); nil when no batch is running.
    @Published var claudeBatch: (done: Int, total: Int)?

    // Saving & sync
    @Published var conflicts: [Conflict] = []
    @Published var online = false   // the first network report flips this and triggers the check-in
    @Published var lastSaved: Date?

    // Book layout
    @Published var bookSettings = BookSettings()
    @Published var bookBuilding = false
    @Published var bookPreviewURL: URL?
    @Published var bookResult: PrintResult?
    @Published var planMode = 0
    @Published var showTutorial = !UserDefaults.standard.bool(forKey: "tutorialDone")
    // New-novel planning session
    @Published var setup: NovelSetup?
    @Published var setupBusy = false
    @Published var setupError: String?
    var setupProcess: Process?
    // Notes window (general notes answered by Claude, see NotesDesk)
    @Published var desk = NotesDesk()
    @Published var deskBusy = false
    @Published var deskError: String?
    var deskProcess: Process?
    var deskRetry = ""
    var deskRetryNotes: [UUID] = []
    var lastSetupMessage = ""
    var canonCache: (String, Canon)?
    var canonHitCache: [String: (String, [CanonHit])] = [:]
    var draftBase: [String: DraftBase] = [:]
    var autosaveWork: [String: DispatchWorkItem] = [:]
    var saveWork: [String: DispatchWorkItem] = [:]
    var lifecycleObservers: [NSObjectProtocol] = []
    var termSource: DispatchSourceSignal?
    var pathMonitor: NWPathMonitor?
    @Published var roadLoadError: String?
    var roadSaveTask: Task<Void, Never>?
    var roadViewport: RoadViewport?
    let web = WebHolder()
    var feedbackHome: String { exportSettings.platform.url.isEmpty ? Platform.royalRoad.url : exportSettings.platform.url }

    // UI
    @Published var noteSheet: Selection?
    @Published var preview: Version?
    @Published var toast: String?

    var texts: [String: String] = [:]
    /// Files that exist but can't be read yet (see `readDisk`).
    var unreadable: Set<String> = []
    private var keptUnreadable: Set<String> = []
    private let fm = FileManager.default
    var jsonMTimes: [String: Date] = [:]

    init() {
        narrator.onChapterEnd = { [weak self] p in self?.readNextChapter(after: p) }
        startSyncServices()
        if let p = UserDefaults.standard.string(forKey: "lastProject"), fm.fileExists(atPath: p) {
            open(URL(fileURLWithPath: p))
        }
    }

    // MARK: Paths

    var marginDir: URL? { root?.appendingPathComponent(".margin", isDirectory: true) }
    var historyDir: URL? { marginDir?.appendingPathComponent("history", isDirectory: true) }
    func url(_ path: String) -> URL? { root?.appendingPathComponent(path) }
    var projectName: String { root?.lastPathComponent ?? "Margin" }

    var recentProjects: [String] {
        get { UserDefaults.standard.stringArray(forKey: "recentProjects") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.prefix(8)), forKey: "recentProjects") }
    }

    // MARK: Open

    func chooseProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Open Novel"
        panel.message = "Choose the folder of one novel — the folder that holds its chapter files."
        panel.directoryURL = Library.folder
        if panel.runModal() == .OK, let u = panel.url { open(u) }
    }

    /// When a folder *inside* a novel is chosen (its chapter folder, say), the novel is the nearest folder above it
    /// that already has Margin data. Opening the subfolder would start an empty `.margin` there and hide every note,
    /// rule and lesson the novel has.
    static func novelRoot(for url: URL) -> URL {
        let fm = FileManager.default
        // Real work, not just the README and first-seen copies Margin writes on any open.
        func hasData(_ u: URL) -> Bool {
            ["annotations.json", "settings.json", "rules.json", "learning.json", "roadmap.json", "lessons.md"]
                .contains { fm.fileExists(atPath: u.appendingPathComponent(".margin/\($0)").path) }
        }
        if hasData(url) { return url }
        var up = url.deletingLastPathComponent()
        for _ in 0..<3 {
            if up.path == "/" || up.path == url.path { break }
            if hasData(up) { return up }
            up = up.deletingLastPathComponent()
        }
        return url
    }

    func open(_ chosen: URL) {
        let url = Self.novelRoot(for: chosen.standardizedFileURL)
        if url.path != chosen.standardizedFileURL.path {
            toast = "Opened the novel “\(url.lastPathComponent)” — “\(chosen.lastPathComponent)” is one of its folders."
        }
        stopLock()   // the novel that was open before
        root = url
        UserDefaults.standard.set(url.path, forKey: "lastProject")
        recentProjects = [url.path] + recentProjects.filter { $0 != url.path }
        texts = [:]; drafts = [:]; openTabs = []; activePath = nil; ruleHits = []; similarHits = []
        try? fm.createDirectory(at: historyDir!, withIntermediateDirectories: true)
        writeReadmeIfMissing()
        history?.writeReadme()
        history?.importLegacy()   // history v1 → v2, once per step; the v1 files stay as they are
        startLock()
        settings = load(ProjectSettings.self, "settings.json") ?? ProjectSettings()
        reloadData()
        scanFiles()
        baselineAll()
        loadRoadmap()
        loadIssueNotes()
        loadSchedule()
        loadStyle()
        loadBook()
        loadSetup()
        offerAdoptionIfNeeded()   // a novel Margin never planned: the planning session reads it first
        loadDesk()
        canonCache = nil; canonHitCache = [:]
        importClaudeFlags()
        draftBase = [:]
        loadConflicts()
        recoverJournals()
        adoptICloudConflicts()
        if let first = chapters.first { openTab(first.path) }
        buildIndex()
    }

    func reloadData() {
        annotations = load([Annotation].self, "annotations.json") ?? []
        rules = load(RulesFile.self, "rules.json")?.rules ?? []
        versions = history?.versions() ?? []
        historySignature = history?.signature ?? ""
        learning = load(LearningData.self, "learning.json") ?? LearningData()
        profiles = load([VoiceProfile].self, "voice-profiles.json") ?? []
        exportSettings = load(ExportSettings.self, "export.json") ?? ExportSettings()
        feedback = load([ReaderFeedback].self, "feedback.json") ?? []
        drifts = [:]
        for f in ["annotations.json", "rules.json", "history/index.json", "learning.json"] { jsonMTimes[f] = mtime(f) }
    }

    func scanFiles() {
        guard let root else { return }
        let skip: Set<String> = ["Backups", "Upload", "Proofreading", ".margin"]
        var mdByFolder: [String: [String]] = [:]
        let items = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        var refs: [String] = []
        for item in items {
            let name = item.lastPathComponent
            if name.hasPrefix(".") || skip.contains(name) { continue }
            if item.hasDirectoryPath {
                let all = (try? fm.contentsOfDirectory(atPath: item.path)) ?? []
                // Evicted iCloud files (`.Chapter 3.md.icloud`) still count as chapters; reading them starts the download.
                let evicted = all.filter { $0.hasPrefix(".") && $0.hasSuffix(".md.icloud") }.map { String($0.dropFirst().dropLast(7)) }
                let mds = Array(Set(all.filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") } + evicted))
                mdByFolder[name] = mds.map { "\(name)/\($0)" }
            } else if name.hasSuffix(".md") {
                refs.append(name)
            }
        }
        let chapterFolder = settings.chapterFolder
            ?? mdByFolder.max(by: { $0.value.count < $1.value.count })?.key
        for (folder, files) in mdByFolder where folder != chapterFolder { refs += files }
        let chapterFiles = (chapterFolder.flatMap { mdByFolder[$0] } ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        chapters = chapterFiles.map { DocFile(path: $0, name: displayName($0), isChapter: true) }
        references = refs.sorted().map { DocFile(path: $0, name: displayName($0), isChapter: false) }
    }

    /// Tabs that are not files: the reader-platform browser and the roadmap canvas.
    func isVirtual(_ path: String) -> Bool { path.hasPrefix("web:") || path.hasPrefix("roadmap:") || path.hasPrefix("book:") || path.hasPrefix("plan:") }

    func displayName(_ path: String) -> String {
        var n = (path as NSString).lastPathComponent
        if n.hasSuffix(".md") { n = String(n.dropLast(3)) }
        if n.hasPrefix("Chapter ") { n = String(n.dropFirst(8)) }
        return n
    }

    var allDocs: [DocFile] { chapters + references }

    // MARK: Text access

    func text(_ path: String) -> String {
        if let d = drafts[path] { return d }
        if let t = texts[path] { return t }
        guard let t = readDisk(path) else { return "" }   // not cached: retried until the file can be read
        texts[path] = t
        return t
    }

    func diskText(_ path: String) -> String { readDisk(path) ?? "" }

    /// Reads a file's text, or nil when the file exists but can't be read right now — typically an iCloud file
    /// that isn't downloaded yet while offline, or one that is still syncing. Such files are never treated as
    /// empty: Margin won't record them in History, show them as blank, or save over them.
    /// A missing file reads as "" (new / deleted file).
    func readDisk(_ path: String) -> String? {
        guard let u = url(path) else { return "" }
        if let d = try? Data(contentsOf: u) {
            unreadable.remove(path)
            if let t = String(data: d, encoding: .utf8) { return t }
            // Not UTF-8 — e.g. a Windows-1252 file from another editor. Read it rather than show a blank chapter;
            // Margin writes it back as UTF-8 on the next save.
            return String(data: d, encoding: .windowsCP1252) ?? String(data: d, encoding: .isoLatin1) ?? ""
        }
        if !fm.fileExists(atPath: u.path) && !fm.fileExists(atPath: Self.iCloudPlaceholder(u).path) { unreadable.remove(path); return "" }
        if !unreadable.contains(path) {
            unreadable.insert(path)
            try? fm.startDownloadingUbiquitousItem(at: u)
            retryUnreadable()
        }
        return nil
    }

    /// Older iCloud Drive keeps evicted files as `.Name.md.icloud` placeholders.
    static func iCloudPlaceholder(_ u: URL) -> URL { u.deletingLastPathComponent().appendingPathComponent(".\(u.lastPathComponent).icloud") }

    func isUnreadable(_ path: String) -> Bool { unreadable.contains(path) }

    /// Polls files that couldn't be read (iCloud downloads) and refreshes the editor once they arrive.
    private func retryUnreadable(attempt: Int = 0) {
        guard attempt < 120 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.unreadable.isEmpty else { return }
                for p in self.unreadable { if self.readDisk(p) != nil { self.texts[p] = nil; self.checkExternal(p); self.revision += 1 } }
                if !self.unreadable.isEmpty { self.retryUnreadable(attempt: attempt + 1) }
            }
        }
    }

    // MARK: Tabs

    func openTab(_ path: String) {
        if !openTabs.contains(path) { openTabs.append(path) }
        activePath = path
        checkExternal(path)
    }

    func closeTab(_ path: String) {
        if drafts[path] != nil { save(path) }
        openTabs.removeAll { $0 == path }
        if activePath == path { activePath = openTabs.last }
    }

    func mode(_ path: String) -> ViewMode { modes[path] ?? .reader }

    func toggleMode() {
        guard let p = activePath, !isVirtual(p) else { return }
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        if mode(p) == .preview { setMode(lastEditMode[p] ?? .reader); return }
        if mode(p) == .source, drafts[p] != nil { save(p) }
        modes[p] = mode(p) == .reader ? .source : .reader
        lastEditMode[p] = modes[p]
        revision += 1
    }

    func jump(to path: String, range: NSRange) {
        openTab(path)
        scrollRequest = ScrollRequest(path: path, range: range)
    }

    // MARK: Editing & history ("steps")

    func updateDraft(_ path: String, _ t: String) {
        drafts[path] = t
        draftChanged(path)
    }

    /// Saves a draft safely: merges with changes made outside Margin, or parks a real conflict — never overwrites them.
    func save(_ path: String? = nil, autosave: Bool = false, summary: String? = nil) {
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        guard let p = path ?? activePath, let d = drafts[p] else { return }
        autosaveWork[p]?.cancel(); saveWork[p]?.cancel()
        guard readDisk(p) != nil else {
            // Never write over a file whose current text we can't see (iCloud still downloading). The draft and its
            // crash journal stay; the next autosave tries again.
            toast = "\(displayName(p)) isn't available from iCloud yet — your edits are kept and will be saved once it has downloaded."
            return
        }
        guard let final = reconcileBeforeWrite(p, mine: d) else { return }
        drafts[p] = nil
        commit(p, final, kind: "edit", summary: summary ?? (final == d ? "Edited in Margin" : "Edited in Margin (merged with changes made outside)"), coalesce: autosave && final == d)
        draftBase[p] = nil
        clearJournal(p)
        lastSaved = Date()
    }

    /// Every change Margin writes goes through here: the previous state is already in
    /// history, the new state is written, then recorded as a new step.
    func commit(_ path: String, _ newText: String, kind: String, summary: String, coalesce: Bool = false) {
        checkExternal(path)
        let old = diskText(path)
        guard old != newText, let u = url(path) else { return }
        do { try newText.write(to: u, atomically: true, encoding: .utf8) } catch {
            toast = "Could not save: \(error.localizedDescription)"; return
        }
        texts[path] = newText
        let (added, removed) = wordDelta(old, newText)
        recordVersion(path, newText, kind: kind, summary: summary, added: added, removed: removed, coalesce: coalesce)
        if kind == "edit" {
            learnFromEdit(old: old, new: newText)
            if chapters.contains(where: { $0.path == path }) { learnStyle(old: old, new: newText) }
        }
        reindex(path)
        revision += 1
    }

    func baselineAll() {
        for d in allDocs where !versions.contains(where: { $0.path == d.path }) {
            guard let t = readDisk(d.path) else { continue }
            recordVersion(d.path, t, kind: "baseline", summary: "Original — first seen by Margin", added: 0, removed: 0)
        }
    }

    /// Detects changes made outside Margin (Claude, Pages, another editor) and records them as steps.
    func checkExternal(_ path: String) {
        guard !isVirtual(path), let disk = readDisk(path) else { return }
        let h = sha(disk)
        guard let last = versions.last(where: { $0.path == path }) else {
            recordVersion(path, disk, kind: "baseline", summary: "Original — first seen by Margin", added: 0, removed: 0)
            return
        }
        if last.hash != h {
            let prev = versionText(last) ?? ""
            let (a, r) = wordDelta(prev, disk)
            recordVersion(path, disk, kind: "external", summary: "Changed outside Margin (Claude or another editor)", added: a, removed: r)
            texts[path] = disk
            reindex(path)
            revision += 1
        }
    }

    func refreshOnActivate() {
        guard root != nil else { return }
        let changed = ["annotations.json", "rules.json", "learning.json"].contains { jsonMTimes[$0] != mtime($0) }
        if changed {
            annotations = load([Annotation].self, "annotations.json") ?? annotations
            rules = load(RulesFile.self, "rules.json")?.rules ?? rules
            learning = load(LearningData.self, "learning.json") ?? learning
            for f in ["annotations.json", "rules.json", "learning.json"] { jsonMTimes[f] = mtime(f) }
        }
        adoptOutsideRenames()   // renamed in Finder: move notes, history and roadmap along instead of showing a blank chapter
        reloadHistoryIfChanged()
        for p in openTabs where drafts[p] == nil { checkExternal(p) }
        adoptICloudConflicts()
        reloadRoadmapIfChanged()
        importRoadmapAdditions()   // written by Claude outside Margin (e.g. in Claude Code)
        importClaudeFlags()
        revision += 1
    }

    /// Appends a step to this Mac's history log (history v2, see HistoryV2.swift).
    func recordVersion(_ path: String, _ text: String, kind: String, summary: String, added: Int, removed: Int, coalesce: Bool = false) {
        guard let history else { return }
        // Autosaves within ten minutes of the last autosave update that step instead of adding a new one.
        if coalesce, let i = versions.lastIndex(where: { $0.path == path }), versions[i].kind == "edit",
           versions[i].summary == "Edited in Margin", Date().timeIntervalSince(versions[i].date) < 600 {
            let old = versions[i]
            if let v = history.add(id: old.id, path: path, text: text, kind: old.kind, summary: old.summary,
                                   added: old.wordsAdded + added, removed: old.wordsRemoved + removed, date: old.date) {
                versions[i] = v
            }
            historySignature = history.signature
            return
        }
        if let v = history.add(path: path, text: text, kind: kind, summary: summary, added: added, removed: removed) {
            versions.append(v)
        } else {
            toast = "Couldn't add this step to History (is the disk full?). The chapter itself was saved."
        }
        historySignature = history.signature
    }

    func versionText(_ v: Version) -> String? {
        if let t = history?.text(hash: v.hash) { return t }
        return v.file.flatMap { f in historyDir.flatMap { try? String(contentsOf: $0.appendingPathComponent(f), encoding: .utf8) } }
    }

    func versions(for path: String) -> [Version] { versions.filter { $0.path == path }.reversed() }

    func restore(_ v: Version) {
        guard let t = versionText(v) else { return }
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .short
        drafts[v.path] = nil
        commit(v.path, t, kind: "restore", summary: "Restored the version from \(df.string(from: v.date))")
        toast = "Restored — the version you replaced is still in history."
    }

    private func wordDelta(_ a: String, _ b: String) -> (Int, Int) {
        let wa = a.split(whereSeparator: { $0.isWhitespace })
        let wb = b.split(whereSeparator: { $0.isWhitespace })
        if wa.count > 20000 || wb.count > 20000 { return (max(0, wb.count - wa.count), max(0, wa.count - wb.count)) }
        let d = wb.difference(from: wa)
        return (d.insertions.count, d.removals.count)
    }

    // MARK: Annotations

    func annotations(for path: String) -> [Annotation] { annotations.filter { $0.path == path && !$0.resolved } }

    func toggleStrike() {
        guard let sel = selection, sel.range.length > 0 else { toast = "Select some text first."; return }
        let ns = text(sel.path) as NSString
        if let existing = annotations(for: sel.path).first(where: { $0.kind == .strike && $0.anchor.resolve(in: ns).map { NSIntersectionRange($0, sel.range).length > 0 } == true }) {
            annotations.removeAll { $0.id == existing.id }
        } else {
            annotations.append(Annotation(path: sel.path, kind: .strike, anchor: .make(range: sel.range, in: ns)))
            learnFromStrike(sel.text)
            findSimilar(sel.text, excluding: (sel.path, sel.range))
        }
        saveAnnotations()
    }

    func beginNote() {
        guard let sel = selection, sel.range.length > 0 else { toast = "Select the text the note is about."; return }
        noteSheet = sel
    }

    func addNote(_ body: String, for sel: Selection) {
        let ns = text(sel.path) as NSString
        annotations.append(Annotation(path: sel.path, kind: .note, anchor: .make(range: sel.range, in: ns), note: body))
        saveAnnotations()
    }

    func remove(_ a: Annotation) { annotations.removeAll { $0.id == a.id }; saveAnnotations() }
    func resolve(_ a: Annotation) {
        if let i = annotations.firstIndex(where: { $0.id == a.id }) { annotations[i].resolved = true }
        saveAnnotations()
    }

    func saveAnnotations() { store(annotations, "annotations.json"); revision += 1 }

    // MARK: Similar

    func buildIndex() {
        let docs = chapters.map(\.path)
        let snapshot = Dictionary(uniqueKeysWithValues: docs.map { ($0, text($0)) })
        indexing = true
        Task.detached(priority: .utility) {
            let idx: [String: [Token]] = snapshot.mapValues { Lemmatizer.tokens($0) }
            await MainActor.run {
                self.index = idx
                self.indexing = false
                if !self.similarQuery.isEmpty { self.findSimilar(self.similarQuery) }
            }
        }
    }

    private func reindex(_ path: String) {
        guard chapters.contains(where: { $0.path == path }) else { return }
        index[path] = Lemmatizer.tokens(text(path))
    }

    func findSimilar(_ query: String, excluding: (String, NSRange)? = nil) {
        similarQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var texts: [String: String] = [:]
        for p in index.keys { texts[p] = text(p) }
        var hits = SimilarFinder.find(query: similarQuery, in: index, texts: texts)
        if let (p, r) = excluding { hits.removeAll { $0.path == p && NSIntersectionRange($0.range, r).length > 0 } }
        similarHits = hits
        if !hits.isEmpty { activity = .similar }
        revision += 1
    }

    func findSimilarFromSelection() {
        guard let sel = selection, sel.range.length > 0 else { toast = "Select a word or phrase first."; return }
        findSimilar(sel.text, excluding: (sel.path, sel.range))
        activity = .similar
    }

    func strikeAllSimilar() {
        for h in similarHits {
            let ns = text(h.path) as NSString
            annotations.append(Annotation(path: h.path, kind: .strike, anchor: .make(range: h.range, in: ns), note: "Same as “\(similarQuery)”"))
        }
        toast = "Struck \(similarHits.count) spots."
        similarHits = []
        saveAnnotations()
    }

    func clearSimilar() { similarHits = []; similarQuery = ""; revision += 1 }

    // MARK: Rules

    func saveRules() { store(RulesFile(rules: rules), "rules.json"); revision += 1 }

    func scanRules(allChapters: Bool) {
        let paths = allChapters ? chapters.map(\.path) : [activePath].compactMap { $0 }
        var hits: [RuleHit] = []
        for r in rules where r.isEnabled {
            for p in paths { hits += RuleEngine.scan(r, path: p, text: text(p)) }
        }
        ruleHits = hits
        ruleScanScope = allChapters ? "all" : "chapter"
        revision += 1
    }

    func accept(_ hit: RuleHit) {
        let t = RuleEngine.apply([hit], to: text(hit.path))
        drafts[hit.path] = nil
        commit(hit.path, t, kind: "rule", summary: "Rule “\(hit.ruleID)”: “\(hit.matched)” → “\(hit.replacement ?? "")”")
        ruleHits.removeAll { $0.id == hit.id }
        rescanAfterChange(hit.path)
    }

    func skip(_ hit: RuleHit) { ruleHits.removeAll { $0.id == hit.id }; revision += 1 }

    /// Applies every fixable hit of the given hits, one history step per chapter.
    func acceptAll(_ hits: [RuleHit]) {
        let byPath = Dictionary(grouping: hits.filter { $0.replacement != nil }, by: \.path)
        for (p, hs) in byPath {
            drafts[p] = nil
            let ids = Set(hs.map(\.ruleID)).sorted().joined(separator: ", ")
            commit(p, RuleEngine.apply(hs, to: text(p)), kind: "rule", summary: "\(hs.count) fixes from rules: \(ids)")
        }
        let done = Set(hits.map(\.id))
        ruleHits.removeAll { done.contains($0.id) }
        toast = "Applied \(hits.filter { $0.replacement != nil }.count) fixes. Every chapter got its own history step."
        revision += 1
    }

    func applyAutoRules() {
        var hits: [RuleHit] = []
        for r in rules where r.isEnabled && r.mode == .auto {
            for c in chapters { hits += RuleEngine.scan(r, path: c.path, text: text(c.path)) }
        }
        if hits.isEmpty { toast = "Auto rules: nothing to fix." } else { acceptAll(hits) }
    }

    private func rescanAfterChange(_ path: String) {
        // Ranges in the same file shifted — rescan that file only.
        let others = ruleHits.filter { $0.path != path }
        var fresh: [RuleHit] = []
        for r in rules where r.isEnabled { fresh += RuleEngine.scan(r, path: path, text: text(path)) }
        ruleHits = others + fresh
        revision += 1
    }

    func addRule(_ r: Rule) {
        rules.removeAll { $0.id == r.id }
        rules.append(r)
        saveRules()
    }

    // MARK: Learning ("watching you")

    private func learnFromStrike(_ s: String) {
        let k = EditLearner.clean(s)
        guard !k.isEmpty, k.split(separator: " ").count <= 6 else { return }
        learning.struck[k, default: 0] += 1
        store(learning, "learning.json")
    }

    private func learnFromEdit(old: String, new: String) {
        for (f, t) in EditLearner.pairs(old: old, new: new) {
            if t.isEmpty { learning.struck[f, default: 0] += 1 } else { learning.pairs["\(f)\u{1F}\(t)", default: 0] += 1 }
        }
        store(learning, "learning.json")
    }

    var suggestions: [Suggestion] {
        let existing = Set(rules.map { $0.find.lowercased() })
        var out: [Suggestion] = []
        for (k, n) in learning.pairs where n >= 2 {
            let parts = k.components(separatedBy: "\u{1F}")
            guard parts.count == 2, !learning.dismissed.contains(k), !existing.contains(pattern(for: parts[0]).lowercased()) else { continue }
            out.append(Suggestion(id: k, kind: .replace(from: parts[0], to: parts[1]), count: n,
                                  text: "You changed “\(parts[0])” → “\(parts[1])” \(n) times."))
        }
        for (k, n) in learning.struck where n >= 2 {
            guard !learning.dismissed.contains(k), !existing.contains(pattern(for: k).lowercased()) else { continue }
            out.append(Suggestion(id: k, kind: .flag(k), count: n, text: "You struck “\(k)” \(n) times."))
        }
        return out.sorted { $0.count > $1.count }
    }

    func pattern(for phrase: String) -> String {
        "\\b" + NSRegularExpression.escapedPattern(for: phrase).replacingOccurrences(of: " ", with: "\\s+") + "\\b"
    }

    func adopt(_ s: Suggestion) {
        switch s.kind {
        case let .replace(from, to):
            addRule(Rule(id: "learned-" + from.replacingOccurrences(of: " ", with: "-"), description: "You always change “\(from)” to “\(to)”.",
                         find: pattern(for: from), replace: NSRegularExpression.escapedTemplate(for: to), mode: .suggest, source: "learned"))
        case let .flag(p):
            addRule(Rule(id: "learned-cut-" + p.replacingOccurrences(of: " ", with: "-"), description: "You often cut “\(p)”.",
                         find: pattern(for: p), replace: nil, mode: .flag, source: "learned"))
        }
        toast = "Rule added. Run a scan in Rules to see every match."
    }

    func dismiss(_ s: Suggestion) {
        learning.dismissed.append(s.id)
        store(learning, "learning.json")
        revision += 1
    }

    /// Phrases you've struck before, highlighted wherever they appear (the "learned eye").
    func learnedRanges(_ text: String) -> [NSRange] {
        let ns = text as NSString
        let terms = learning.struck.filter { $0.value >= 2 && !learning.dismissed.contains($0.key) }.map(\.key).prefix(60)
        var out: [NSRange] = []
        for t in terms {
            guard let re = try? NSRegularExpression(pattern: pattern(for: t), options: [.caseInsensitive]) else { continue }
            out += re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
        }
        return out
    }

    // MARK: Overlays for the editor

    func overlays(for path: String, text: String) -> [Overlay] {
        let ns = text as NSString
        var out: [Overlay] = []
        for a in annotations(for: path) where !a.anchor.quote.isEmpty {
            guard let r = a.anchor.resolve(in: ns) else { continue }
            if a.kind == .note, a.note.hasPrefix("❓") || a.note.hasPrefix("⚠") { out.append(.flag(r, a.note + "  (Notes panel)")); continue }
            out.append(a.kind == .strike ? .strike(r, a.id) : .note(r, a.id))
        }
        if chapters.contains(where: { $0.path == path }) {
            for h in canonHits(path) where NSMaxRange(h.range) <= ns.length { out.append(.flag(h.range, h.message)) }
        }
        for h in similarHits where h.path == path && NSMaxRange(h.range) <= ns.length { out.append(.similar(h.range)) }
        for h in ruleHits where h.path == path && NSMaxRange(h.range) <= ns.length { out.append(.rule(h.range)) }
        if activity == .search { for h in searchHits where h.path == path && NSMaxRange(h.range) <= ns.length { out.append(.similar(h.range)) } }
        for r in learnedRanges(text) { out.append(.learned(r)) }
        if chapters.contains(where: { $0.path == path }) {
            if EditorPrefs.styleHighlights {
                let msg = Dictionary(styleBaseline.map { ($0.id, $0.message) }, uniquingKeysWith: { a, _ in a })
                let sure = Set(styleBaseline.filter { styleWeight($0) >= ProjectStore.underlineThreshold }.map(\.id))
                for h in styleHits(path) where sure.contains(h.check) && NSMaxRange(h.range) <= ns.length && h.range.length > 0 {
                    out.append(.style(h.range, (msg[h.check] ?? h.check) + (h.replacement.map { "  → “\($0)”" } ?? "") + "  (Style Check panel)"))
                }
            }
            if EditorPrefs.codexHighlights { out += codexOverlays(text) }
        }
        return out
    }

    // MARK: Claude inbox

    /// Writes a compact inbox for Claude: only what scripts can't handle, with minimal context.
    func exportInbox() {
        guard let marginDir else { return }
        let open = annotations.filter { !$0.resolved }
        var md = "# Margin inbox for Claude\n\n"
        md += "_Generated \(Date().formatted(date: .abbreviated, time: .shortened)). Read `.margin/README.md` for the format and `.margin/lessons.md` for the author's standing editing lessons._\n\n"
        md += "Fix each item in the chapter file, then set `\"resolved\": true` for its id in `.margin/annotations.json`. "
        md += "If the same fix applies in many places, add a rule to `.margin/rules.json` instead of editing each one, "
        md += "and add a line to the Proofreading lessons in the Style Guide.\n\n"
        for (path, items) in Dictionary(grouping: open, by: \.path).sorted(by: { $0.key < $1.key }) {
            md += "## \(path)\n\n"
            let ns = text(path) as NSString
            for a in items {
                if a.anchor.quote.isEmpty { md += "- **CHAPTER NOTE** `\(a.id.uuidString.prefix(8))` — \(a.note)\n"; continue }
                let ctx = a.anchor.resolve(in: ns).map { contextSnippet(ns, $0, radius: 80) } ?? "(text no longer found)"
                md += "- **\(a.kind == .strike ? "CUT/REWORK" : "NOTE")** `\(a.id.uuidString.prefix(8))` — “\(a.anchor.quote)”"
                if !a.note.isEmpty { md += "\n  - Author: \(a.note)" }
                md += "\n  - context: \(ctx)\n"
            }
            md += "\n"
        }
        let sugg = suggestions
        if !sugg.isEmpty {
            md += "## Patterns Margin noticed\n\n" + sugg.map { "- \($0.text)" }.joined(separator: "\n") + "\n"
        }
        md += roadmapInboxSection()
        try? md.write(to: marginDir.appendingPathComponent("inbox.md"), atomically: true, encoding: .utf8)
        for i in annotations.indices where !annotations[i].resolved { annotations[i].exported = true }
        saveAnnotations()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("Process the Margin inbox: \(projectName)/.margin/inbox.md", forType: .string)
        let unmappedCount = RoadmapChecker.unmapped(roadmap, chapters: chapters.map(\.path), hash: { sha(self.diskText($0)) }).count
        toast = "Inbox written (\(open.count) items\(unmappedCount > 0 ? ", \(unmappedCount) chapters to map" : "")). A prompt for Claude is on your clipboard."
    }

    // MARK: Bible health

    func health() -> [HealthItem] {
        let bible = allDocs.first { $0.path.lowercased().contains("bible") }.map { text($0.path) }
        let style = allDocs.first { $0.path.lowercased().contains("style guide") }.map { text($0.path) }
        return BibleHealth.check(bible: bible, style: style)
    }

    func copyPrompt(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        toast = "Prompt copied — paste it to Claude."
    }

    // MARK: JSON helpers

    func mtime(_ rel: String) -> Date? {
        guard let u = marginDir?.appendingPathComponent(rel) else { return nil }
        return (try? fm.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date
    }

    func load<T: Decodable>(_ t: T.Type, _ rel: String) -> T? {
        guard let u = marginDir?.appendingPathComponent(rel), let d = try? Data(contentsOf: u) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        do { return try dec.decode(t, from: d) } catch {
            // A file Margin can't read (hand-edited, half-synced, or written by a newer Margin) must not be silently
            // replaced by defaults on the next save: keep a copy next to it first.
            guard !d.isEmpty, !keptUnreadable.contains(rel) else { return nil }
            keptUnreadable.insert(rel)
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let backup = u.deletingPathExtension().appendingPathExtension("unreadable-\(stamp).json")
            try? fm.copyItem(at: u, to: backup)
            toast = "Margin couldn't read .margin/\(rel) — a copy was kept as \(backup.lastPathComponent)."
            return nil
        }
    }

    func store<T: Encodable>(_ v: T, _ rel: String) {
        guard let u = marginDir?.appendingPathComponent(rel) else { return }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? enc.encode(v) { try? d.write(to: u, options: .atomic) }
        jsonMTimes[rel] = mtime(rel)
    }

    private func writeReadmeIfMissing() {
        guard let u = marginDir?.appendingPathComponent("README.md"),
              (try? String(contentsOf: u, encoding: .utf8)) != Self.readme else { return }
        try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Self.readme.write(to: u, atomically: true, encoding: .utf8)
    }

    static let readme = """
    # .margin — data for the Margin proofreading app

    This folder belongs to Margin. The chapters themselves are never stored here except as history copies.

    | File | What it is | Who writes it |
    |------|-----------|---------------|
    | `annotations.json` | Strikes and notes. Each has `path`, `kind` (strike/note), `anchor.quote` (exact text), `note`, `resolved`. | Margin; Claude sets `resolved: true` when done |
    | `rules.json` | `{ "rules": [ { id, description, find (regex), replace (template, optional), mode: auto/suggest/flag, scope (path prefix, optional), source } ] }` | Margin, Claude, the author |
    | `inbox.md` | Compact export of open items for Claude. | Margin |
    | `learning.json` | What the author strikes and changes repeatedly. | Margin |
    | `history/` | Every version of every chapter ("steps"), shared with Inkwright: `history/v2/` (see its README). The old `index.json` is kept as it was. Never delete. | Margin, Inkwright |
    | `settings.json` | Voice-meter targets, chapter folder. | the author |
    | `roadmap.json` | The story roadmap: a node graph of plot events, setups and the cast. Schema below. **Claude: don't read or edit it** — write `roadmap-add.json`. | the author, Margin |
    | `roadmap-add.json` | Claude's additions to the roadmap: `{"nodes": [], "links": [], "mapped": ["<chapter path>"], "cardsDone": ["<card id>"], "chapters": {"<chapter path>": {"synopsis": "…"}}}`. Margin merges it into `roadmap.json` as proposals and empties it. | Claude |
    | `lessons.md` | The author's standing editing lessons (from proofreading rounds). **Read before writing or editing.** | the author, Margin (PDF import) |
    | `brief.md` | Compact writing brief from the planning session: core, voice, craft, world rules, cast, plan. **Read it instead of the full Story Bible / Style Guide**; open those only for a missing detail. | Margin (read-only) |
    | `setup.json` | The planning session's decisions (source of the brief and the planning documents). | Margin |
    | `flags.json` | Things Claude isn't sure about: `[{"path": "<chapter path>", "quote": "<exact text>", "note": "<question>"}]`. Margin turns them into highlighted notes and empties the file. | Claude |
    | `ROADMAP.md` | Compact readable digest of the accepted roadmap: cast & status, open setups, event timeline, warnings. | Margin (read-only) |

    **Never guess silently.** If you are not sure about a fact while writing or editing (something not in `brief.md`, the bible or `ROADMAP.md`,
    a name, a date, a power level, a rule), write the most plausible version and add an entry to `flags.json` quoting the exact passage —
    the author sees it highlighted in the draft. Use only names that exist in the brief/bible/roadmap; a new name needs a flag too.

    **For Claude:** prefer adding a rule over editing 30 places by hand. Rules in `suggest` mode are reviewed by the author in the app;
    use `auto` only for unambiguous fixes (spellings, punctuation). Margin records your edits to chapter files as history steps automatically.

    ## Story roadmap — for Claude

    The roadmap is the story's continuity safeguard. **Before** writing or revising a chapter, read `ROADMAP.md`
    (cast status, open setups, what caused what) and don't contradict it. **In the same pass** as any chapter you write or
    revise, write what changed to `roadmap-add.json` (Margin merges it into `roadmap.json` as proposals; never edit `roadmap.json` itself):

    - **Event nodes** only for plot-relevant events — things that change something later (a decision, reveal, loss, promise,
      betrayal, power gained). Usually 3–8 per chapter. Not every scene.
    - **Wires** (`links`): `causes` / `enables` / `prevents` (event → event), `plants` (event → thread), `paysOff` (thread → event),
      `involves` (character → event), `at` (place → event), `uses` (item or lore → event). Wire every new event to at least one cause or effect.
    - **Thread nodes** for every setup, promise, mystery or Chekhov's gun; `status`: `open`, `paid` or `dropped`.
    - **State changes** on events: `"states": [{"entity": "<node id>", "key": "status", "value": "dead"}]`. Margin flags any later event
      that involves an entity whose status is dead / gone / missing / captured / destroyed / lost / sealed.
    - The planning layer lives in the same file: `"chapters": {"<chapter path>": {"synopsis", "pov", "status", "color", "beat"}}`,
      `"cards": [{"id", "title", "synopsis", "beat", "order", "origin": "claude"}]` (planned, unwritten chapters, in order) and
      `"plan": {"template"}`. When asked to write "the next chapter", write the first card in `cards` then list its id under `cardsDone`.
    - New characters, places, items and lore rules get their own nodes (`aliases` for nicknames).
    - Everything you add is a proposal; put your reasoning or your question for the author in `"comment"`. The author settles each
      proposal in Margin. To suggest a change to an existing node, add `{"id": "<its id>", "comment": "…"}` to `nodes` (wire by the ids in `ROADMAP.md`).
    - Anchor nodes to the text: `"chapter": "<chapter path>"`, `"anchor": {"quote": "<exact text from the chapter>"}`.
    - When a chapter is fully mapped, list its path under `"mapped"` — Margin records the file's hash.
    - Leave `x` / `y` out — Margin places new nodes.

    Only `id`, `kind` and `title` are required. Node: `{ "id": "ev-ambush-at-ford", "kind": "event|thread|character|place|item|lore", "title": "…", "summary": "…", "chapter": "…",
    "anchor": {…}, "storyTime": "Day 3", "order": 12.5, "aliases": [], "status": "…", "states": [], "proposed": true, "origin": "claude", "comment": "…" }`
    (`order` only for flashbacks or other out-of-order scenes: a decimal position on the chapter scale.)

    Link: `{ "id": "l-…", "from": "<node id>", "to": "<node id>", "kind": "causes", "note": "…", "proposed": true, "origin": "claude" }`
    """
}
