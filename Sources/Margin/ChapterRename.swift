import Foundation
import AppKit

// MARK: - Renaming chapters
//
// Everything Margin keeps about a chapter — notes, history, roadmap events, posting dates, plan cards, flags — is
// keyed by the chapter's file path. Renaming the file in Finder used to leave all of that (and the open tab) pointing
// at a file that no longer exists, so the chapter showed up blank. Two ways in now:
//  • Rename inside Margin (right-click a chapter › Rename…): the file, its "# heading" and every reference move together.
//  • Rename in Finder: when Margin comes back to the front it notices the file vanished and an identical one appeared,
//    and moves every reference along the same way.

enum ChapterName {
    /// Splits a chapter file name into the part Margin keeps (number and "Chapter N:" label) and the editable title.
    /// "Chapter 015 - Chapter 15: Back Trail.md" → ("Chapter 015 - Chapter 15: ", "Back Trail")
    /// "Chapter 079 - Untitled.md" → ("Chapter 079 - ", "Untitled")
    static func parts(_ fileName: String) -> (lead: String, title: String) {
        var stem = fileName
        if stem.lowercased().hasSuffix(".md") { stem = String(stem.dropLast(3)) }
        var lead = ""
        var rest = stem
        if let r = stem.range(of: " - ") {
            lead = String(stem[..<r.upperBound]); rest = String(stem[r.upperBound...])
        } else if stem.range(of: "^(Chapter\\s+)?\\d+$", options: [.regularExpression, .caseInsensitive]) != nil {
            return (stem + " - ", "")
        }
        if let r = rest.range(of: "^Chapter\\s+\\d+\\s*:\\s*", options: [.regularExpression, .caseInsensitive]) {
            lead += String(rest[r]); rest = String(rest[r.upperBound...])
        }
        return (lead, rest)
    }

    /// A title made safe for a file name (no slashes, no leading dot, no line breaks).
    static func clean(_ title: String) -> String {
        var t = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while t.hasPrefix(".") { t.removeFirst() }
        return t
    }

    static func fileName(lead: String, title: String) -> String { lead + clean(title) + ".md" }

    /// The chapter text with its "# heading" carrying the new title, or nil when the heading isn't recognisably the
    /// old title (then the heading is left as the author wrote it).
    /// "# Chapter 15: Back Trail" with old "Back Trail", new "Cold Trail" → "# Chapter 15: Cold Trail"
    static func retitled(_ text: String, old: String, new: String) -> String? {
        var lines = text.components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { $0.hasPrefix("# ") }), i < 8 else { return nil }
        let heading = String(lines[i].dropFirst(2)).trimmingCharacters(in: .whitespaces)
        let oldT = old.trimmingCharacters(in: .whitespaces)
        let newT = clean(new)
        guard !newT.isEmpty else { return nil }
        if !oldT.isEmpty, heading.hasSuffix(oldT) {
            lines[i] = "# " + heading.dropLast(oldT.count) + newT
        } else if heading.isEmpty || heading.caseInsensitiveCompare("Untitled") == .orderedSame || heading.caseInsensitiveCompare("TITLE") == .orderedSame {
            lines[i] = "# " + newT
        } else if let r = heading.range(of: "^Chapter\\s+\\d+\\s*:\\s*$", options: [.regularExpression, .caseInsensitive]) {
            lines[i] = "# " + heading[r] + newT
        } else {
            return nil
        }
        let out = lines.joined(separator: "\n")
        return out == text ? nil : out
    }

    /// Pairs files that vanished with files that appeared, when the pairing is certain: the same text, or — when
    /// exactly one chapter went and one came — the same chapter number.
    static func pairRenames(vanished: [String], appeared: [String], vanishedHash: (String) -> String?,
                            appearedHash: (String) -> String?) -> [String: String] {
        var map: [String: String] = [:]
        var left = Set(appeared)
        for v in vanished {
            guard let h = vanishedHash(v) else { continue }
            let same = left.filter { appearedHash($0) == h }
            if same.count == 1, let a = same.first { map[v] = a; left.remove(a) }
        }
        let rest = vanished.filter { map[$0] == nil }
        if rest.count == 1, left.count == 1, let v = rest.first, let a = left.first,
           number(v) != nil, number(v) == number(a),
           (v as NSString).deletingLastPathComponent == (a as NSString).deletingLastPathComponent {
            map[v] = a
        }
        return map
    }

    static func number(_ path: String) -> Int? {
        let name = (path as NSString).lastPathComponent
        guard let m = name.range(of: "\\d+", options: .regularExpression) else { return nil }
        return Int(name[m])
    }

    /// Rewrites one stored file's references from old paths to new ones. JSON paths appear as whole quoted strings,
    /// with or without escaped slashes; Markdown digests mention them as plain text.
    static func rewrite(_ s: String, _ map: [String: String], json: Bool) -> String {
        var out = s
        for (old, new) in map {
            if json {
                for (o, n) in [(old, new), (old.replacingOccurrences(of: "/", with: "\\/"), new.replacingOccurrences(of: "/", with: "\\/"))] {
                    out = out.replacingOccurrences(of: "\"\(jsonEscaped(o))\"", with: "\"\(jsonEscaped(n))\"")
                }
            } else {
                out = out.replacingOccurrences(of: old, with: new)
            }
        }
        return out
    }

    private static func jsonEscaped(_ s: String) -> String { s.replacingOccurrences(of: "\"", with: "\\\"") }
}

extension ProjectStore {
    /// Renames a chapter or planning file: the file, its heading (optional) and every reference Margin keeps.
    func renameDoc(_ path: String, to title: String, updateHeading: Bool) {
        guard let root, let u = url(path) else { return }
        if claudeProcess != nil { toast = "Claude is working in the novel — wait or press Stop before renaming."; return }
        let fileName = (path as NSString).lastPathComponent
        let (lead, oldTitle) = ChapterName.parts(fileName)
        let newTitle = ChapterName.clean(title)
        guard !newTitle.isEmpty else { toast = "A chapter needs a title."; return }
        let folder = (path as NSString).deletingLastPathComponent
        let newName = ChapterName.fileName(lead: lead, title: newTitle)
        let newPath = folder.isEmpty ? newName : "\(folder)/\(newName)"
        if drafts[path] != nil { save(path) }
        if drafts[path] != nil { toast = "Couldn't save the chapter first — nothing was renamed."; return }
        if newPath != path {
            let dest = root.appendingPathComponent(newPath)
            // Same name in another case is fine on macOS (case-insensitive disk) — a real clash isn't.
            if FileManager.default.fileExists(atPath: dest.path), newPath.lowercased() != path.lowercased() {
                toast = "There already is a file called “\(newName)”."; return
            }
            saveWork[path]?.cancel(); autosaveWork[path]?.cancel()
            clearJournal(path)
            do { try FileManager.default.moveItem(at: u, to: dest) } catch {
                toast = "Couldn't rename: \(error.localizedDescription)"; return
            }
            migratePaths([path: newPath])
        }
        var what = newPath != path ? "Renamed to “\(newTitle)”" : "Kept the file name"
        if updateHeading, let t = readDisk(newPath), let re = ChapterName.retitled(t, old: oldTitle, new: newTitle) {
            commit(newPath, re, kind: "edit", summary: "Chapter title changed to “\(newTitle)”")
            what += " — heading updated"
        }
        toast = what + ". Notes, history and roadmap moved with it."
    }

    /// Moves every reference Margin keeps from old file paths to new ones — on disk in `.margin`, and in memory.
    func migratePaths(_ map: [String: String]) {
        guard !map.isEmpty, let marginDir else { return }
        let fm = FileManager.default
        // 1. Stored data: every JSON file in .margin, plus the Markdown digests Claude reads. History v2 gets move
        //    events (its logs are append-only; the frozen v1 index is left as it was).
        let files = ((try? fm.contentsOfDirectory(atPath: marginDir.path)) ?? []).map { marginDir.appendingPathComponent($0) }
        history?.move(map)
        for f in files {
            let ext = f.pathExtension.lowercased()
            guard ext == "json" || ["ROADMAP.md", "inbox.md"].contains(f.lastPathComponent),
                  let s = try? String(contentsOf: f, encoding: .utf8) else { continue }
            let r = ChapterName.rewrite(s, map, json: ext == "json")
            if r != s { try? r.write(to: f, atomically: true, encoding: .utf8) }
        }
        // 2. Memory: tabs, modes, caches, drafts.
        func move<V>(_ d: inout [String: V]) { for (o, n) in map { if let v = d.removeValue(forKey: o) { d[n] = v } } }
        openTabs = openTabs.map { map[$0] ?? $0 }
        if let a = activePath, let n = map[a] { activePath = n }
        move(&modes); move(&readingFraction); move(&lastEditMode); move(&drafts); move(&draftBase); move(&texts)
        for o in map.keys { saveWork[o]?.cancel(); autosaveWork[o]?.cancel(); unreadable.remove(o) }
        canonHitCache = [:]; styleCache = [:]
        if let s = selection, let n = map[s.path] { selection = Selection(path: n, range: s.range, text: s.text) }
        // 3. Reload everything that was rewritten on disk.
        reloadData()
        scanFiles()
        loadRoadmap()
        loadSchedule()
        loadBook()
        loadSetup()
        loadDesk()
        loadConflicts()
        buildIndex()
        for o in map.keys { clearJournal(o) }
        for n in map.values where drafts[n] != nil { writeJournal(n) }
        revision += 1
    }

    /// Picks up renames made in Finder (or by another app) while Margin was in the background.
    func adoptOutsideRenames() {
        guard root != nil else { return }
        let before = Set(allDocs.map(\.path))
        scanFiles()
        let now = Set(allDocs.map(\.path))
        let vanished = before.subtracting(now).filter { url($0).map { !FileManager.default.fileExists(atPath: $0.path) } ?? false }
        let appeared = now.subtracting(before)
        guard !vanished.isEmpty else {
            if !appeared.isEmpty { revision += 1 }
            return
        }
        guard !appeared.isEmpty else { return }
        let map = ChapterName.pairRenames(
            vanished: vanished.sorted(), appeared: appeared.sorted(),
            vanishedHash: { p in self.texts[p].map(sha) ?? self.versions.last(where: { $0.path == p })?.hash },
            appearedHash: { p in self.readDisk(p).map(sha) })
        guard !map.isEmpty else { return }
        migratePaths(map)
        toast = map.count == 1
            ? "“\(displayName(map.values.first!))” was renamed outside Margin — its notes, history and roadmap moved with it."
            : "\(map.count) files were renamed outside Margin — their notes, history and roadmap moved with them."
    }
}

@MainActor
func promptRename(_ store: ProjectStore, _ path: String) {
    let name = (path as NSString).lastPathComponent
    let (lead, title) = ChapterName.parts(name)
    let a = NSAlert()
    a.messageText = "Rename “\(store.displayName(path))”"
    a.informativeText = lead.isEmpty ? "The new name of the file." : "The number stays “\(lead.trimmingCharacters(in: .whitespaces))”. Notes, history, roadmap and posting dates move with the chapter."
    let field = NSTextField(string: title)
    field.frame = NSRect(x: 0, y: 28, width: 300, height: 24)
    let box = NSButton(checkboxWithTitle: "Also change the title inside the chapter", target: nil, action: nil)
    box.state = .on
    box.frame = NSRect(x: 0, y: 0, width: 300, height: 20)
    let acc = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 54))
    acc.addSubview(field); acc.addSubview(box)
    a.accessoryView = acc
    a.addButton(withTitle: "Rename"); a.addButton(withTitle: "Cancel")
    a.window.initialFirstResponder = field
    if a.runModal() == .alertFirstButtonReturn {
        store.renameDoc(path, to: field.stringValue, updateHeading: box.state == .on)
    }
}
