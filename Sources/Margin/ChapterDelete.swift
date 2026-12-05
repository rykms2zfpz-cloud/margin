import Foundation
import AppKit

// MARK: - Deleting a chapter
//
// The file goes to the Trash (Finder › Put Back restores it), never straight to oblivion. Its notes, roadmap
// proposals and events go with it; a copy of the roadmap is kept in history first.

extension ProjectStore {
    func deleteChapter(_ path: String) {
        guard let u = url(path) else { return }
        if claudeProcess != nil { toast = "Claude is working in the novel — wait or press Stop before deleting a chapter."; return }
        let lastText = drafts[path] ?? readDisk(path)
        if drafts[path] != nil { drafts[path] = nil }
        saveWork[path]?.cancel(); autosaveWork[path]?.cancel()
        clearJournal(path)
        do { try FileManager.default.trashItem(at: u, resultingItemURL: nil) } catch {
            toast = "Couldn't move it to the Trash: \(error.localizedDescription)"; return
        }
        // History keeps the deleted text (shared with Inkwright): a "delete" step, then every step moves to a Trash
        // label so a new chapter with the same name starts with a clean history.
        if let lastText {
            recordVersion(path, lastText, kind: "delete", summary: "Moved to the Trash", added: 0, removed: wordCount(lastText))
        }
        history?.move([path: "Trash/\(HistoryV2Format.stamp(Date()))/\(path)"])
        reloadHistoryIfChanged()
        openTabs.removeAll { $0 == path }
        if activePath == path { activePath = openTabs.last }
        let notes = annotations.filter { $0.path == path }.count
        if notes > 0 { annotations.removeAll { $0.path == path }; saveAnnotations() }
        texts[path] = nil
        scanFiles()
        let events = forgetChapterInRoadmap(path)
        var what = ["moved to the Trash"]
        if notes > 0 { what.append("\(notes) note\(notes == 1 ? "" : "s") removed") }
        if events > 0 { what.append("\(events) roadmap item\(events == 1 ? "" : "s") removed (copy in history)") }
        toast = "“\(displayName(path))” \(what.joined(separator: ", "))."
    }
}

@MainActor
func confirmDelete(_ store: ProjectStore, _ path: String) {
    let a = NSAlert()
    a.alertStyle = .warning
    a.messageText = "Delete “\(store.displayName(path))”?"
    a.informativeText = "The file goes to the Trash — Finder › Put Back restores it. Its notes and its roadmap proposals and events are removed; a copy of the roadmap stays in history. Other chapters keep their numbers."
    a.addButton(withTitle: "Move to Trash"); a.addButton(withTitle: "Cancel")
    a.buttons.first?.hasDestructiveAction = true
    if a.runModal() == .alertFirstButtonReturn { store.deleteChapter(path) }
}
