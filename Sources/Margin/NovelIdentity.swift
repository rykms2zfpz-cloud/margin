import Foundation
import AppKit
import SwiftUI

// MARK: - The novel's name and author
//
// The folder follows the title: when the author settles on a title (Book panel, File › Rename Novel…, or the
// planning header), Margin renames the novel's folder to match. The author's name is remembered across novels,
// so it is typed once and every new book starts with it.

enum NovelIdentity {
    /// The pen name every new novel starts with.
    static var defaultAuthor: String {
        get { UserDefaults.standard.string(forKey: "authorName") ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "authorName") }
    }

    /// A title made safe as a folder name.
    static func folderName(_ title: String) -> String {
        var n = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while n.hasPrefix(".") { n.removeFirst() }
        return String(n.prefix(120))
    }

    /// A rename asked for while Claude was busy in the folder; done when it finishes.
    @MainActor static var pendingRename: String?
}

extension ProjectStore {
    /// The one place the novel's title changes: book settings, the planning session and the folder all follow.
    func setNovelTitle(_ raw: String) {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard root != nil, !title.isEmpty else { return }
        if bookSettings.title != title { bookSettings.title = title; saveBook() }
        if var s = setup, s.title != title { s.title = title; setup = s; saveSetup() }
        renameFolder(to: title)
    }

    func setAuthorName(_ raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        bookSettings.author = name
        saveBook()
        if !name.isEmpty { NovelIdentity.defaultAuthor = name }
    }

    /// Renames the novel's folder to the title. Waits while Claude works in the folder; refuses if the name is taken.
    func renameFolder(to title: String) {
        guard let old = root else { return }
        let name = NovelIdentity.folderName(title)
        guard !name.isEmpty, name != old.lastPathComponent else { NovelIdentity.pendingRename = nil; return }
        // The planning conversation is resumed by folder path, so a novel still being planned keeps its folder
        // until planning is finished (finishSetup renames it from the planning title).
        // (An existing novel whose planning hasn't started has no conversation yet, so it can move freely.)
        if let s = setup, !s.done, !(s.adopted && s.sessionID == nil) {
            toast = "The folder becomes “\(name)” when planning is finished."
            return
        }
        if claudeProcess != nil || setupBusy {
            NovelIdentity.pendingRename = title
            toast = "The folder becomes “\(name)” as soon as Claude finishes."
            return
        }
        NovelIdentity.pendingRename = nil
        let dest = old.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        let fm = FileManager.default
        // A case-only change ("tbd" → "TBD") is the same folder on macOS, not a clash.
        if fm.fileExists(atPath: dest.path) && dest.path.lowercased() != old.path.lowercased() {
            toast = "Kept the folder name — “\(name)” already exists next to it."
            return
        }
        // Everything open goes to disk first; the editor reopens at the same place afterwards.
        saveAll(reason: "manual")
        let tabs = openTabs, active = activePath
        var moveError: Error?
        var coordError: NSError?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: old, options: .forMoving,
                                                         writingItemAt: dest, options: .forReplacing, error: &coordError) { from, to in
            do {
                try fm.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            } catch { moveError = error }
        }
        if let e = moveError ?? coordError {
            toast = "Couldn't rename the folder: \(e.localizedDescription)"
            return
        }
        recentProjects = recentProjects.map { $0 == old.path ? dest.path : $0 }
        open(dest)
        for p in tabs where fm.fileExists(atPath: dest.appendingPathComponent(p).path) && !openTabs.contains(p) { openTab(p) }
        if let active, openTabs.contains(active) { activePath = active }
        toast = "Renamed the novel's folder to “\(name)”."
    }

    /// Called when Claude finishes: a rename that had to wait happens now.
    func finishPendingRename() {
        if let t = NovelIdentity.pendingRename, claudeProcess == nil, !setupBusy { renameFolder(to: t) }
    }
}

/// File › Rename Novel… — title and author in one small sheet.
@MainActor
func promptRenameNovel(_ store: ProjectStore) {
    guard store.root != nil else { store.toast = "Open a novel first."; return }
    let a = NSAlert()
    a.messageText = "Title and author"
    a.informativeText = "The novel's folder is renamed to the title. The author's name is remembered for your next novels."
    let stack = NSStackView(frame: NSRect(x: 0, y: 0, width: 300, height: 56))
    stack.orientation = .vertical; stack.spacing = 8
    let t = NSTextField(string: store.bookSettings.title.isEmpty ? store.projectName : store.bookSettings.title)
    t.placeholderString = "Title"
    let au = NSTextField(string: store.bookSettings.author.isEmpty ? NovelIdentity.defaultAuthor : store.bookSettings.author)
    au.placeholderString = "Author (pen name)"
    for f in [t, au] { f.translatesAutoresizingMaskIntoConstraints = false; stack.addArrangedSubview(f); f.widthAnchor.constraint(equalToConstant: 300).isActive = true }
    a.accessoryView = stack
    a.addButton(withTitle: "Save"); a.addButton(withTitle: "Cancel")
    a.window.initialFirstResponder = t
    guard a.runModal() == .alertFirstButtonReturn else { return }
    store.setAuthorName(au.stringValue)
    store.setNovelTitle(t.stringValue)
}

/// A text field that hands its value over only when the author presses Return or leaves it — so the folder is
/// renamed once for "The Ashen Crown", not once per letter.
struct CommitField: View {
    let label: String
    let value: String
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 10)).foregroundStyle(Theme.dim)
            TextField("", text: $text).textFieldStyle(.roundedBorder).controlSize(.small)
                .focused($focused)
                .onSubmit { send() }
                .onChange(of: focused) { _, now in if !now { send() } }
                .onAppear { text = value }
                .onChange(of: value) { _, v in if !focused { text = v } }
        }
    }

    func send() { if text != value { commit(text) } }
}
