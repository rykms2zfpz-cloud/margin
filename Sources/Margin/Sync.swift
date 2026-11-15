import Foundation
import AppKit
import SwiftUI
import Network

// MARK: - Never lose an edit
//
// 1. Journal: about a second after you stop typing, every unsaved chapter is written to .margin/autosave/.
//    A force-quit or power cut can't run any code, but on the next launch Margin finds the journal and
//    recovers the edits. At most ~1 second of typing can be lost.
// 2. Autosave: edits are saved to the chapter file after a few seconds' pause, and always on quit, on closing
//    the window and when you switch to another app. History is coalesced so autosave doesn't flood it.
// 3. Conflict-safe: before writing, Margin checks the file wasn't changed underneath you (by Claude, or by
//    iCloud from another device). If it was, both sets of changes are merged paragraph by paragraph; where they
//    overlap, both versions are kept and nothing is overwritten.
// 4. Check-in: when the Mac is online, Claude reconciles kept conflicts and explains what it chose.

struct DraftBase { var hash: String; var text: String }

struct DraftJournal: Codable {
    var path: String
    var baseHash: String
    var baseText: String
    var text: String
    var date: Date
}

struct Conflict: Codable, Identifiable, Hashable {
    var id: String
    var path: String
    var date: Date
    var source: String                 // "outside Margin" or "iCloud (another device)"
    var status: String                 // waiting, claude, mine, theirs, merged
    var note: String?
    var resolved: Date?
    var isOpen: Bool { status == "waiting" }
}

// MARK: Three-way merge (paragraph level)

enum ThreeWayMerge {
    struct Hunk { var start: Int; var end: Int; var lines: [String] }   // replaces base[start..<end]

    static func hunks(base: [String], other: [String]) -> [Hunk] {
        let diff = other.difference(from: base)
        var removed = Set<Int>(), inserted = Set<Int>()
        for c in diff { switch c { case .remove(let o, _, _): removed.insert(o); case .insert(let o, _, _): inserted.insert(o) } }
        var out: [Hunk] = []
        var i = 0, j = 0
        var cur: Hunk?
        while i < base.count || j < other.count {
            if i < base.count, removed.contains(i) {
                if cur == nil { cur = Hunk(start: i, end: i, lines: []) }
                cur!.end = i + 1; i += 1
            } else if j < other.count, inserted.contains(j) {
                if cur == nil { cur = Hunk(start: i, end: i, lines: []) }
                cur!.lines.append(other[j]); j += 1
            } else {
                if let c = cur { out.append(c); cur = nil }
                i += 1; j += 1
            }
        }
        if let c = cur { out.append(c) }
        return out
    }

    /// Merges two edited versions of the same base. Returns nil when both sides changed the same paragraph differently.
    static func merge(base: String, mine: String, theirs: String) -> String? {
        if mine == theirs { return mine }
        if mine == base { return theirs }
        if theirs == base { return mine }
        let b = base.components(separatedBy: "\n"), m = mine.components(separatedBy: "\n"), t = theirs.components(separatedBy: "\n")
        let hm = hunks(base: b, other: m), ht = hunks(base: b, other: t)
        // Conflict check: overlapping base ranges (or the same insertion point) with different results.
        for x in hm {
            for y in ht {
                let overlap = (x.start < y.end && y.start < x.end) || (x.start == y.start && (x.start == x.end || y.start == y.end))
                if overlap && !(x.start == y.start && x.end == y.end && x.lines == y.lines) { return nil }
            }
        }
        // Apply all hunks (identical ones once), from the end so indices stay valid.
        var all = hm
        for y in ht where !hm.contains(where: { $0.start == y.start && $0.end == y.end && $0.lines == y.lines }) { all.append(y) }
        var out = b
        for h in all.sorted(by: { ($0.start, $0.end) > ($1.start, $1.end) }) {
            out.replaceSubrange(h.start..<h.end, with: h.lines)
        }
        return out.joined(separator: "\n")
    }
}

// MARK: Store

extension ProjectStore {
    var journalDir: URL? { marginDir?.appendingPathComponent("autosave", isDirectory: true) }
    var conflictsDir: URL? { marginDir?.appendingPathComponent("conflicts", isDirectory: true) }
    static func escaped(_ path: String) -> String { path.replacingOccurrences(of: "/", with: "__") }

    // Lifecycle: save everything on quit, window close and app switch; watch the network.
    func startSyncServices() {
        let nc = NotificationCenter.default
        lifecycleObservers.append(nc.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveAll(reason: "quit") }
        })
        lifecycleObservers.append(nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveAll(reason: "switch") }
        })
        lifecycleObservers.append(nc.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: nil) { [weak self] n in
            // Only the document window — tooltips, menus and sheets are windows too.
            guard let w = n.object as? NSWindow, w.styleMask.contains(.titled), !(w is NSPanel), w.sheetParent == nil else { return }
            MainActor.assumeIsolated { self?.saveAll(reason: "close") }
        })
        // A polite "kill" (logout, shutdown, `kill <pid>`) also saves first.
        signal(SIGTERM, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.saveAll(reason: "quit") }
            exit(0)
        }
        src.resume()
        termSource = src

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            DispatchQueue.main.async {
                guard let self else { return }
                let cameOnline = up && !self.online
                self.online = up
                if cameOnline { self.checkInWithClaude(automatic: true) }
            }
        }
        monitor.start(queue: DispatchQueue(label: "margin.network"))
        pathMonitor = monitor
    }

    /// Called whenever a draft changes: remember what the file looked like when editing began, journal soon, save soon.
    func draftChanged(_ path: String) {
        if draftBase[path] == nil {
            let disk = diskText(path)
            draftBase[path] = DraftBase(hash: sha(disk), text: disk)
        }
        autosaveWork[path]?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.writeJournal(path) } }
        autosaveWork[path] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        saveWork[path]?.cancel()
        let save = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if self?.drafts[path] != nil { self?.save(path, autosave: true) } } }
        saveWork[path] = save
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: save)
    }

    func writeJournal(_ path: String) {
        guard let d = drafts[path], let base = draftBase[path], let dir = journalDir else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let j = DraftJournal(path: path, baseHash: base.hash, baseText: base.text, text: d, date: Date())
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(j) { try? data.write(to: dir.appendingPathComponent(Self.escaped(path) + ".json"), options: .atomic) }
    }

    func clearJournal(_ path: String) {
        guard let dir = journalDir else { return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(Self.escaped(path) + ".json"))
    }

    func saveAll(reason: String) {
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        for p in Array(drafts.keys) { save(p, autosave: reason != "manual") }
    }

    /// After a crash or force-quit: bring back what the journal kept.
    func recoverJournals() {
        guard let dir = journalDir, let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        var recovered: [String] = []
        for f in files where f.pathExtension == "json" {
            guard let data = try? Data(contentsOf: f), let j = try? dec.decode(DraftJournal.self, from: data) else { continue }
            guard let disk = readDisk(j.path) else { continue }   // keep the journal until the file is readable
            if disk == j.text { try? FileManager.default.removeItem(at: f); continue }
            draftBase[j.path] = DraftBase(hash: j.baseHash, text: j.baseText)
            drafts[j.path] = j.text
            save(j.path, autosave: false, summary: "Recovered unsaved edits from \(j.date.formatted(date: .abbreviated, time: .shortened)) (Margin was closed before saving)")
            recovered.append(displayName(j.path))
        }
        if !recovered.isEmpty { toast = "Recovered unsaved edits in \(recovered.joined(separator: ", ")) after Margin was closed unexpectedly." }
    }

    /// The safe write: merge with changes made outside Margin instead of overwriting them.
    /// Returns the text to write, or nil when the edit was parked as a conflict.
    func reconcileBeforeWrite(_ path: String, mine: String) -> String? {
        let disk = diskText(path)
        guard let base = draftBase[path], sha(disk) != base.hash, disk != mine else { return mine }
        if let merged = ThreeWayMerge.merge(base: base.text, mine: mine, theirs: disk) {
            toast = "\(displayName(path)) was also changed outside Margin — both sets of changes were merged."
            return merged
        }
        parkConflict(path, base: base.text, mine: mine, theirs: disk, source: "outside Margin")
        return nil
    }

    func parkConflict(_ path: String, base: String, mine: String, theirs: String, source: String) {
        let id = "\(Self.escaped(path))-\(Int(Date().timeIntervalSince1970))"
        if let dir = conflictsDir?.appendingPathComponent(id) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? base.write(to: dir.appendingPathComponent("base.md"), atomically: true, encoding: .utf8)
            try? mine.write(to: dir.appendingPathComponent("mine.md"), atomically: true, encoding: .utf8)
            try? theirs.write(to: dir.appendingPathComponent("theirs.md"), atomically: true, encoding: .utf8)
        }
        recordVersion(path, mine, kind: "conflict", summary: "Your edits — kept aside because the file was also changed \(source)", added: 0, removed: 0)
        conflicts.append(Conflict(id: id, path: path, date: Date(), source: source, status: "waiting"))
        saveConflicts()
        drafts[path] = nil
        draftBase[path] = nil
        clearJournal(path)
        checkExternal(path)
        texts[path] = theirs
        revision += 1
        toast = "\(displayName(path)) changed \(source) while you edited. Both versions are kept — \(online ? "Claude is reconciling them." : "Claude will reconcile them when you're online.")"
        checkInWithClaude(automatic: true)
    }

    func loadConflicts() { conflicts = load([Conflict].self, "conflicts.json") ?? [] }
    func saveConflicts() { store(conflicts, "conflicts.json") }
    var openConflicts: [Conflict] { conflicts.filter(\.isOpen) }

    func conflictText(_ c: Conflict, _ which: String) -> String {
        conflictsDir.flatMap { try? String(contentsOf: $0.appendingPathComponent("\(c.id)/\(which).md"), encoding: .utf8) } ?? ""
    }

    func resolve(_ c: Conflict, keepMine: Bool) {
        guard let i = conflicts.firstIndex(where: { $0.id == c.id }) else { return }
        if keepMine {
            drafts[c.path] = nil; draftBase[c.path] = nil
            commit(c.path, conflictText(c, "mine"), kind: "restore", summary: "Conflict resolved: kept your edits")
        }
        conflicts[i].status = keepMine ? "mine" : "theirs"
        conflicts[i].resolved = Date()
        saveConflicts()
        revision += 1
        toast = keepMine ? "Kept your edits. The other version stays in History." : "Kept the current version. Your edits stay in History."
    }

    /// The check-in: Claude reconciles every waiting conflict and writes down what it chose.
    func checkInWithClaude(automatic: Bool) {
        let waiting = openConflicts
        guard !waiting.isEmpty else { if !automatic { toast = "Nothing to reconcile." }; return }
        if automatic && UserDefaults.standard.bool(forKey: "noAutoReconcile") { return }
        guard online || !automatic else { return }
        guard claudeProcess == nil, ClaudeCLI.find() != nil else {
            if !automatic { toast = claudeProcess != nil ? "Claude is busy — try again when it's done." : "Claude Code wasn't found." }
            return
        }
        let list = waiting.map { "- `\($0.path)` → folder `.margin/conflicts/\($0.id)/`" }.joined(separator: "\n")
        let prompt = """
        \(claudeContext) Margin's check-in: these chapters were edited in Margin by the author while the same file was changed \(waiting.map(\.source).contains("iCloud (another device)") ? "outside Margin or on another device" : "outside Margin"). For each one, the conflict folder holds base.md (the version both started from), mine.md (the author's edits in Margin) and theirs.md (the version that is in the chapter file now).
        \(list)
        For each: work out what each side changed relative to base.md. Write ONE reconciled version into the chapter file itself. The author's own edits win wherever both sides touched the same passage, unless theirs.md fixes something the author's version would break (continuity, a lesson in .margin/lessons.md). Keep every non-overlapping change from both sides. Don't change anything else. Then write resolution.md in that conflict folder: 3–8 short bullet points saying what you kept from each side and why.
        """
        claudeLog.append(ClaudeLine(kind: .result, text: "Check-in: reconciling \(waiting.count) chapter\(waiting.count == 1 ? "" : "s")…"))
        runClaude(prompt) { [weak self] _ in self?.finishCheckIn(waiting) }
    }

    func finishCheckIn(_ handled: [Conflict]) {
        var done = 0
        for c in handled {
            guard let i = conflicts.firstIndex(where: { $0.id == c.id }), conflicts[i].isOpen,
                  let res = conflictsDir.flatMap({ try? String(contentsOf: $0.appendingPathComponent("\(c.id)/resolution.md"), encoding: .utf8) }) else { continue }
            conflicts[i].status = "claude"
            conflicts[i].note = res
            conflicts[i].resolved = Date()
            done += 1
        }
        saveConflicts()
        if done > 0 { toast = "Claude reconciled \(done) chapter\(done == 1 ? "" : "s"). See what it chose in the banner or History." }
    }

    /// iCloud keeps losing versions of a file edited on two devices as "conflict versions". Fold them into Margin's flow.
    func adoptICloudConflicts() {
        for c in chapters {
            guard let u = url(c.path), let others = NSFileVersion.unresolvedConflictVersionsOfItem(at: u), !others.isEmpty,
                  let current = readDisk(c.path) else { continue }
            let base = versions.last(where: { $0.path == c.path && $0.kind != "conflict" }).flatMap(versionText) ?? current
            for v in others {
                if let theirs = try? String(contentsOf: v.url, encoding: .utf8), theirs != current {
                    if let merged = ThreeWayMerge.merge(base: base, mine: current, theirs: theirs), merged != current {
                        commit(c.path, merged, kind: "merge", summary: "Merged an iCloud version from \(v.localizedNameOfSavingComputer ?? "another device")")
                    } else if ThreeWayMerge.merge(base: base, mine: current, theirs: theirs) == nil {
                        parkConflict(c.path, base: base, mine: current, theirs: theirs, source: "iCloud (another device)")
                        try? theirs.write(to: u, atomically: true, encoding: .utf8)   // keep both: theirs on disk, yours parked
                    }
                }
                v.isResolved = true
            }
            try? NSFileVersion.removeOtherVersionsOfItem(at: u)
        }
    }
}

// MARK: - UI

struct ConflictBanner: View {
    @EnvironmentObject var store: ProjectStore
    let path: String
    @State private var compare: Conflict?

    var body: some View {
        let mine = store.conflicts.filter { $0.path == path && ($0.isOpen || ($0.status == "claude" && ($0.resolved ?? .distantPast) > Date().addingTimeInterval(-86400 * 3))) }
        ForEach(mine) { c in
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: c.isOpen ? "arrow.triangle.branch" : "checkmark.seal.fill").foregroundStyle(c.isOpen ? Theme.similar : Theme.good)
                VStack(alignment: .leading, spacing: 4) {
                    if c.isOpen {
                        Text("This chapter was changed \(c.source) while you were editing it (\(c.date.formatted(date: .omitted, time: .shortened))). Margin kept both versions and overwrote nothing.")
                        Text(store.online ? "Claude can reconcile them now." : "You're offline — Claude will reconcile them when you're back online.").foregroundStyle(Theme.dim)
                    } else {
                        Text("Claude reconciled your edits with the other version.")
                        if let n = c.note { Text(n.trimmingCharacters(in: .whitespacesAndNewlines)).foregroundStyle(Theme.dim).lineLimit(6) }
                    }
                    HStack(spacing: 8) {
                        SmallButton(title: "Compare", icon: "rectangle.split.2x1") { compare = c }
                        if c.isOpen {
                            SmallButton(title: "Ask Claude now", icon: "sparkles", prominent: true) { store.checkInWithClaude(automatic: false) }.fixedSize()
                            SmallButton(title: "Keep mine") { store.resolve(c, keepMine: true) }
                            SmallButton(title: "Keep this version") { store.resolve(c, keepMine: false) }
                        } else {
                            SmallButton(title: "Use mine instead") { store.resolve(c, keepMine: true) }
                            Button("Dismiss") { if let i = store.conflicts.firstIndex(of: c) { store.conflicts[i].status = "merged"; store.saveConflicts() } }
                                .buttonStyle(.plain).foregroundStyle(Theme.rule)
                        }
                    }
                }
                .font(Theme.uiSmall).foregroundStyle(Theme.text)
                Spacer()
            }
            .padding(10)
            .background(Theme.similar.opacity(c.isOpen ? 0.12 : 0.05))
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
        }
        .sheet(item: $compare) { c in ConflictCompare(conflict: c) }
    }
}

struct ConflictCompare: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) var dismiss
    let conflict: Conflict
    @State private var side = 0
    var body: some View {
        let theirs = store.conflictText(conflict, "theirs"), mine = store.conflictText(conflict, "mine"), base = store.conflictText(conflict, "base")
        let r: (text: NSAttributedString, added: Int, removed: Int) = side == 0 ? DiffRenderer.attributed(old: base, new: mine)
            : side == 1 ? DiffRenderer.attributed(old: base, new: theirs) : DiffRenderer.attributed(old: mine, new: store.text(conflict.path))
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $side) {
                    Text("Your edits").tag(0); Text("The other changes").tag(1); Text("Now vs. your edits").tag(2)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 420)
                Spacer()
                Text("+\(r.added)  −\(r.removed) words").font(Theme.uiSmall).foregroundStyle(Theme.dim)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(12)
            DiffTextView(text: r.text)
        }.frame(width: 860, height: 640)
    }
}
