import Foundation
import AppKit

struct RoadFocus: Equatable {
    let id = UUID()
    var node: String
}

extension ProjectStore {
    static let roadmapTab = "roadmap:canvas"
    private static let roadmapFile = "roadmap.json"
    private static let seenFile = "history/roadmap-seen.json"

    var roadProposalCount: Int { roadmap.nodes.filter(\.isProposed).count + roadmap.links.filter(\.isProposed).count }
    var chapterPaths: [String] { chapters.map(\.path) }

    // MARK: Load & save

    func loadRoadmap() {
        roadSelection = nil
        roadCandidates = []
        let seen = load([String].self, Self.seenFile)
        roadLoadError = nil
        if let u = marginDir?.appendingPathComponent(Self.roadmapFile), let data = try? Data(contentsOf: u) {
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            do { roadmap = try dec.decode(Roadmap.self, from: data) } catch {
                // Never overwrite a roadmap we can't read (e.g. a typo in a hand or Claude edit): keep it, say why.
                roadLoadError = "roadmap.json can't be read — \(Self.describe(error)). Fix the file (or ask Claude to); Margin won't save the roadmap until then."
                roadmap = Roadmap(); roadIssues = []
                jsonMTimes[Self.roadmapFile] = mtime(Self.roadmapFile)
                return
            }
        } else {
            roadmap = Roadmap()
        }
        markUnseenAsProposed(seen: seen.map(Set.init))
        roadmap.prune()
        if RoadLayout.isTower(roadmap) {
            snapshotRoadmap(reason: "relayout")
            for i in roadmap.nodes.indices { roadmap.nodes[i].x = nil; roadmap.nodes[i].y = nil }
        }
        let unplaced = roadmap.nodes.contains { $0.x == nil || $0.y == nil }
        placeNewRoadNodes()
        if unplaced || seen == nil, !roadmap.nodes.isEmpty { saveRoadmap() } else { recheckRoadmap() }
        dropWrittenCards()
        jsonMTimes[Self.roadmapFile] = mtime(Self.roadmapFile)
    }

    static func describe(_ e: Error) -> String {
        switch e {
        case DecodingError.dataCorrupted(let c): return "invalid JSON" + (c.underlyingError.map { " (\(($0 as NSError).userInfo[NSDebugDescriptionErrorKey] ?? ""))" } ?? "")
        case DecodingError.keyNotFound(let k, let c): return "missing “\(k.stringValue)” at \(c.codingPath.map(\.stringValue).joined(separator: "."))"
        case DecodingError.typeMismatch(_, let c), DecodingError.valueNotFound(_, let c):
            return "wrong value at \(c.codingPath.map(\.stringValue).joined(separator: "."))"
        default: return e.localizedDescription
        }
    }

    private func markUnseenAsProposed(seen: Set<String>?) { roadmap.markUnseenAsProposed(seen: seen) }

    private func placeNewRoadNodes() { RoadLayout.autoPlace(&roadmap, chapters: chapterPaths) }

    /// Called when the app comes back to the front: picks up what Claude added to roadmap.json meanwhile.
    func reloadRoadmapIfChanged() {
        guard root != nil, jsonMTimes[Self.roadmapFile] != mtime(Self.roadmapFile) else { return }
        snapshotRoadmap(reason: "external")
        let before = roadProposalCount
        let keepSelection = roadSelection
        loadRoadmap()
        roadSelection = keepSelection.flatMap { roadmap.node($0) != nil ? $0 : nil }
        let added = roadProposalCount - before
        if added > 0 { toast = "Claude proposed \(added) roadmap change\(added == 1 ? "" : "s") — review them in Story Roadmap." }
    }

    func saveRoadmap() {
        guard roadLoadError == nil else { toast = roadLoadError; return }
        roadmap.prune()
        store(roadmap, Self.roadmapFile)
        roadSeen = Set(roadmap.nodes.map(\.id) + roadmap.links.map(\.id))
        store(Array(roadSeen).sorted(), Self.seenFile)
        recheckRoadmap()
        writeDigest()
    }

    /// A chapter was deleted: its proposals and events go (a copy of the roadmap is kept in history first);
    /// accepted characters, places, lore and threads stay, since other chapters may lean on them.
    @discardableResult
    func forgetChapterInRoadmap(_ path: String) -> Int {
        guard roadLoadError == nil else { return 0 }
        let gone = Set(roadmap.nodes.filter { $0.chapter == path && ($0.isProposed || $0.kind == .event) }.map(\.id))
        let touched = !gone.isEmpty || roadmap.mapped[path] != nil || roadmap.chapters[path] != nil
        guard touched else { return 0 }
        snapshotRoadmap(reason: "delete-chapter")
        roadmap.nodes.removeAll { gone.contains($0.id) }
        roadmap.links.removeAll { gone.contains($0.from) || gone.contains($0.to) }
        for i in roadmap.nodes.indices where roadmap.nodes[i].chapter == path { roadmap.nodes[i].chapter = nil }
        roadmap.mapped[path] = nil
        roadmap.chapters[path] = nil
        saveRoadmap()
        return gone.count
    }

    /// Plan cards whose chapter already exists (same title as a chapter file) are done: drop them, so "write the
    /// next chapter" can never pick a chapter that is already written.
    @discardableResult
    func dropWrittenCards() -> [String] {
        guard roadLoadError == nil, !roadmap.cards.isEmpty else { return [] }
        func key(_ s: String) -> String { s.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined() }
        let written = Set(chapters.map { c -> String in
            let name = ((c.path as NSString).lastPathComponent as NSString).deletingPathExtension
            return key(name.range(of: " - ").map { String(name[$0.upperBound...]) } ?? name)
        })
        let done = roadmap.cards.filter { !key($0.title).isEmpty && written.contains(key($0.title)) }
        guard !done.isEmpty else { return [] }
        let ids = Set(done.map(\.id))
        roadmap.cards.removeAll { ids.contains($0.id) }
        saveRoadmap()
        return done.map(\.title)
    }

    /// Keeps a copy of roadmap.json in history before outside changes land, so nothing is ever lost.
    private func snapshotRoadmap(reason: String) {
        guard let src = marginDir?.appendingPathComponent(Self.roadmapFile), let historyDir,
              FileManager.default.fileExists(atPath: src.path) else { return }
        let df = DateFormatter(); df.dateFormat = "yyyyMMdd-HHmmss"
        let dest = historyDir.appendingPathComponent("roadmap/\(df.string(from: Date()))-\(reason).json")
        try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: src, to: dest)
    }

    func recheckRoadmap() {
        let paths = chapterPaths
        roadMentions = RoadmapText.mentions(roadmap, chapters: paths, texts: { self.text($0) })
        roadIssues = RoadmapChecker.check(roadmap, chapters: paths, texts: { self.text($0) }, mentions: roadMentions)
    }

    private func writeDigest() {
        guard let u = marginDir?.appendingPathComponent("ROADMAP.md") else { return }
        let md = RoadmapDigest.markdown(roadmap, chapters: chapterPaths, projectName: projectName, issues: roadIssues, name: { self.displayName($0) }) + planDigest
        try? md.write(to: u, atomically: true, encoding: .utf8)
    }

    // MARK: Navigation

    func openRoadmap(focus: String? = nil) {
        if !openTabs.contains(Self.roadmapTab) { openTabs.append(Self.roadmapTab) }
        activePath = Self.roadmapTab
        activity = .roadmap
        if let focus { roadSelection = focus; roadFocus = RoadFocus(node: focus) }
    }

    func jumpToPassage(_ n: RoadNode) {
        guard let c = n.chapter else { return }
        if let a = n.anchor, let r = a.resolve(in: text(c) as NSString) { jump(to: c, range: r) } else { openTab(c) }
    }

    // MARK: Editing

    @discardableResult
    func addRoadNode(_ kind: RoadNodeKind, title: String, chapter: String? = nil, anchor: Anchor? = nil, at p: CGPoint? = nil) -> String {
        var n = RoadNode(id: Roadmap.newID(kind, title), kind: kind, title: title, chapter: chapter, anchor: anchor,
                         origin: "author", proposed: false, created: Date())
        if kind == .thread { n.status = "open" }
        if let p { n.x = p.x; n.y = p.y }
        roadmap.nodes.append(n)
        placeNewRoadNodes()
        saveRoadmap()
        roadSelection = n.id
        return n.id
    }

    func updateRoadNode(_ n: RoadNode) {
        guard let i = roadmap.nodes.firstIndex(where: { $0.id == n.id }) else { return }
        roadmap.nodes[i] = n
        saveRoadmap()
    }

    /// Inspector edits: update in memory at once, write to disk when typing pauses.
    func editRoadNode(_ n: RoadNode) {
        guard let i = roadmap.nodes.firstIndex(where: { $0.id == n.id }) else { return }
        roadmap.nodes[i] = n
        roadSaveTask?.cancel()
        roadSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled { self.saveRoadmap() }
        }
    }

    /// Re-runs the automatic layout for every node (columns by chapter).
    func tidyRoadmap() {
        snapshotRoadmap(reason: "tidy")
        for i in roadmap.nodes.indices { roadmap.nodes[i].x = nil; roadmap.nodes[i].y = nil }
        placeNewRoadNodes()
        saveRoadmap()
    }

    func moveRoadNode(_ id: String, to p: CGPoint, persist: Bool) {
        guard let i = roadmap.nodes.firstIndex(where: { $0.id == id }) else { return }
        roadmap.nodes[i].x = (Double(p.x) / 10).rounded() * 10   // snap to the grid
        roadmap.nodes[i].y = (Double(p.y) / 10).rounded() * 10
        if persist { store(roadmap, Self.roadmapFile) }
    }

    func deleteRoadNode(_ id: String) {
        roadmap.nodes.removeAll { $0.id == id }
        for i in roadmap.nodes.indices { roadmap.nodes[i].states?.removeAll { $0.entity == id } }
        if roadSelection == id { roadSelection = nil }
        saveRoadmap()
    }

    /// Wires `from`'s output to `to`'s matching input. Returns false if the sockets don't fit.
    @discardableResult
    func connect(_ from: String, _ to: String, kind: RoadLinkKind? = nil) -> Bool {
        guard from != to, let a = roadmap.node(from), let b = roadmap.node(to),
              let k = kind ?? a.kind.defaultLink(to: b.kind) else {
            toast = "Those sockets don't fit: events lead to events or set up threads; threads are paid off by events; characters, places, items and lore feed into events."
            return false
        }
        if roadmap.links.contains(where: { $0.from == from && $0.to == to && $0.kind == k }) { return true }
        roadmap.links.append(RoadLink(id: "l-\(UUID().uuidString.prefix(8).lowercased())", from: from, to: to, kind: k, origin: "author", proposed: false))
        saveRoadmap()
        return true
    }

    func setLinkKind(_ id: String, _ k: RoadLinkKind) {
        guard let i = roadmap.links.firstIndex(where: { $0.id == id }) else { return }
        roadmap.links[i].kind = k
        saveRoadmap()
    }

    func deleteLink(_ id: String) {
        roadmap.links.removeAll { $0.id == id }
        saveRoadmap()
    }

    /// ⌘⇧M: turns the selected passage into an event node anchored to it.
    func addSelectionToRoadmap() {
        guard let sel = selection, chapters.contains(where: { $0.path == sel.path }) else {
            toast = "Select a passage in a chapter first."; return
        }
        let words = sel.text.split(whereSeparator: { $0.isWhitespace }).prefix(8).joined(separator: " ")
        let anchor = Anchor.make(range: sel.range, in: text(sel.path) as NSString)
        let id = addRoadNode(.event, title: words.isEmpty ? "New event" : words, chapter: sel.path, anchor: anchor)
        if let i = roadmap.nodes.firstIndex(where: { $0.id == id }) {
            roadmap.nodes[i].summary = sel.text.count > 160 ? String(sel.text.prefix(157)) + "…" : sel.text
            saveRoadmap()
        }
        openRoadmap(focus: id)
        toast = "Added to the roadmap — name it and wire it to what it causes."
    }

    // MARK: Proposals

    func acceptRoadNode(_ id: String) {
        guard let i = roadmap.nodes.firstIndex(where: { $0.id == id }) else { return }
        roadmap.nodes[i].proposed = false
        // Its proposed wires to already-accepted nodes come with it.
        let accepted = Set(roadmap.nodes.filter { !$0.isProposed }.map(\.id))
        for j in roadmap.links.indices where roadmap.links[j].isProposed && (roadmap.links[j].from == id || roadmap.links[j].to == id)
            && accepted.contains(roadmap.links[j].from) && accepted.contains(roadmap.links[j].to) {
            roadmap.links[j].proposed = false
        }
        saveRoadmap()
    }

    func rejectRoadNode(_ id: String) {
        snapshotRoadmap(reason: "reject")
        deleteRoadNode(id)
    }

    func acceptLink(_ id: String) {
        guard let i = roadmap.links.firstIndex(where: { $0.id == id }) else { return }
        for end in [roadmap.links[i].from, roadmap.links[i].to] {
            if let j = roadmap.nodes.firstIndex(where: { $0.id == end }) { roadmap.nodes[j].proposed = false }
        }
        roadmap.links[i].proposed = false
        saveRoadmap()
    }

    func acceptAllRoadProposals() {
        for i in roadmap.nodes.indices { roadmap.nodes[i].proposed = false }
        for i in roadmap.links.indices { roadmap.links[i].proposed = false }
        saveRoadmap()
        toast = "All roadmap proposals accepted."
    }

    func rejectAllRoadProposals() {
        snapshotRoadmap(reason: "reject-all")
        roadmap.nodes.removeAll(where: \.isProposed)
        roadmap.links.removeAll(where: \.isProposed)
        roadSelection = nil
        saveRoadmap()
        toast = "Proposals removed — a copy is kept in .margin/history/roadmap."
    }

    func clearComment(_ id: String) {
        guard let i = roadmap.nodes.firstIndex(where: { $0.id == id }) else { return }
        roadmap.nodes[i].comment = nil
        saveRoadmap()
    }

    // MARK: Mapping status

    var unmappedChapters: [String] {
        RoadmapChecker.unmapped(roadmap, chapters: chapterPaths, hash: { sha(self.diskText($0)) })
    }

    func markMapped(_ paths: [String]) {
        for p in paths { roadmap.mapped[p] = sha(diskText(p)) }
        saveRoadmap()
        toast = "Marked \(paths.count) chapter\(paths.count == 1 ? "" : "s") as mapped."
    }

    // MARK: Unmapped names (offline)

    func findUnmappedNames() {
        let map = roadmap, paths = chapterPaths
        var texts: [String: String] = [:]
        for p in paths { texts[p] = text(p) }
        roadFindingNames = true
        Task.detached(priority: .userInitiated) {
            let found = RoadmapText.unmappedNames(map, chapters: paths, texts: { texts[$0] ?? "" })
            await MainActor.run {
                self.roadCandidates = found
                self.roadFindingNames = false
                if found.isEmpty { self.toast = "Every frequent name is already on the roadmap." }
            }
        }
    }

    func addCandidate(_ c: RoadmapText.Candidate, as kind: RoadNodeKind) {
        addRoadNode(kind, title: c.name, chapter: c.firstChapter)
        roadCandidates.removeAll { $0.name == c.name }
    }

    // MARK: Claude

    /// The roadmap part of the inbox: what Claude should map, and the warnings that need judgment.
    func roadmapInboxSection() -> String {
        let todo = unmappedChapters
        let judged = roadIssues.filter(\.forClaude)
        guard !todo.isEmpty || !judged.isEmpty else { return "" }
        var md = "## Story roadmap\n\n"
        md += "Read `.margin/ROADMAP.md` first. Follow the roadmap rules in `.margin/README.md`: write your additions to `.margin/roadmap-add.json` (Margin merges them as proposals); never edit `roadmap.json`.\n\n"
        if !todo.isEmpty {
            md += "**Map these chapters** (new or changed since last mapped) — add plot-relevant events, wires, threads and state changes, and list the chapter under `mapped`:\n"
            let shown = todo.prefix(15)
            md += shown.map { "- \($0)" }.joined(separator: "\n") + "\n"
            if todo.count > shown.count { md += "- …and \(todo.count - shown.count) more; do these first, the rest go in the next inbox.\n" }
            md += "\n"
        }
        if !judged.isEmpty {
            md += "**Continuity checks needing judgment** — propose a fix (a node `comment`, a new event, or a chapter note):\n"
            md += judged.map { "- \($0.text) (nodes: \($0.nodes.map { "`\($0)`" }.joined(separator: ", ")))" }.joined(separator: "\n") + "\n\n"
        }
        return md
    }

    func copyRoadmapPrompt(writing: Bool) {
        let base = "\(projectName)/.margin"
        if writing {
            copyPrompt("Before writing the next chapter of \(projectName), read \(base)/ROADMAP.md and the roadmap rules in \(base)/README.md. Don't contradict the cast status or what caused what, and move at least one open setup forward. After writing, add the chapter's plot-relevant events, wires, threads and state changes to \(base)/roadmap-add.json (format in the README) and list the chapter under \"mapped\". Never edit roadmap.json itself.")
        } else {
            copyPrompt("Map the chapters listed under “Story roadmap” in \(base)/inbox.md into \(base)/roadmap-add.json, following the roadmap rules in \(base)/README.md. Everything you add is a proposal.")
        }
    }
}

extension ProjectStore {
    /// Names of characters, places, items and lore in the text, with what the roadmap knows about them as a tooltip.
    func codexOverlays(_ text: String) -> [Overlay] {
        let entities = roadmap.nodes.filter { $0.kind.isEntity && !$0.isProposed }
        guard !entities.isEmpty else { return [] }
        var out: [Overlay] = []
        let full = NSRange(location: 0, length: (text as NSString).length)
        for e in entities {
            let names = e.names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count >= 2 }
            let alts = Set(names + names.map { $0.prefix(1).uppercased() + $0.dropFirst() }).sorted().map(NSRegularExpression.escapedPattern(for:))
            guard !alts.isEmpty, let re = try? NSRegularExpression(pattern: "\\b(?:\(alts.joined(separator: "|")))\\b") else { continue }
            var tip = "\(e.title) — \(e.kind.label.lowercased())"
            if let s = e.status, !s.isEmpty { tip += " · \(s)" }
            if !e.summary.isEmpty { tip += "\n\(e.summary)" }
            for m in re.matches(in: text, range: full) { out.append(.codex(m.range, tip)) }
        }
        return out
    }
}
