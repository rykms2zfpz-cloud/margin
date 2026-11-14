import SwiftUI
import AppKit

// MARK: - Where novels live (chosen by the user, never hard-coded)

enum Library {
    static var folder: URL? {
        get { UserDefaults.standard.string(forKey: "libraryFolder").map { URL(fileURLWithPath: $0) } }
        set { UserDefaults.standard.set(newValue?.path, forKey: "libraryFolder") }
    }
    static var suggested: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!.appendingPathComponent("Margin Novels")
    }

    @MainActor static func choose(message: String = "Choose the folder where Margin keeps your novels. Each novel gets its own folder inside it.") -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Use This Folder"; p.message = message
        p.directoryURL = folder ?? suggested.deletingLastPathComponent()
        guard p.runModal() == .OK, let u = p.url else { return nil }
        folder = u
        return u
    }
}

extension ProjectStore {
    /// Creates a new novel folder (chapters folder, a first chapter, story bible and style guide from the templates) and opens it.
    func createNovel(named raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
        guard !name.isEmpty else { toast = "Give the novel a name first."; return }
        let lib = Library.folder ?? Library.suggested
        let dir = lib.appendingPathComponent(name)
        let fm = FileManager.default
        guard !fm.fileExists(atPath: dir.path) else { open(dir); return }
        do {
            try fm.createDirectory(at: dir.appendingPathComponent("Chapters"), withIntermediateDirectories: true)
            try "# One: Untitled\n\n".write(to: dir.appendingPathComponent("Chapters/Chapter 001 - One.md"), atomically: true, encoding: .utf8)
            for t in ["Story Bible", "Style Guide"] {
                if let text = templateText(t) {
                    try text.replacingOccurrences(of: "<Title>", with: name).write(to: dir.appendingPathComponent("\(t).md"), atomically: true, encoding: .utf8)
                }
            }
        } catch { toast = "Couldn't create the novel: \(error.localizedDescription)"; return }
        open(dir)
        modes["Chapters/Chapter 001 - One.md"] = .reader
        toast = "“\(name)” created in \(lib.lastPathComponent)."
    }
}

// MARK: - First-run tutorial

struct TutorialView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) var dismiss
    @State private var step = 0
    @State private var library = Library.folder ?? Library.suggested
    @State private var novelName = ""
    let steps = 6

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<steps, id: \.self) { i in Capsule().fill(i <= step ? Theme.accent : Theme.border).frame(height: 4) }
            }.padding(.horizontal, 28).padding(.top, 22)
            Group {
                switch step {
                case 0: welcome
                case 1: storage
                case 2: novel
                case 3: tour
                case 4: workflow
                default: done
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 36).padding(.top, 22)
            HStack {
                if step > 0 { Button("Back") { step -= 1 } }
                Spacer()
                Button("Skip tutorial") { finish() }.buttonStyle(.plain).foregroundStyle(.secondary)
                Button(step == steps - 1 ? "Start writing" : "Next") {
                    if step == 1 { Library.folder = library; try? FileManager.default.createDirectory(at: library, withIntermediateDirectories: true) }
                    if step == steps - 1 { finish() } else { step += 1 }
                }.keyboardShortcut(.defaultAction)
            }.padding(24)
        }
        .frame(width: 720, height: 560)
    }

    func finish() {
        if Library.folder == nil { Library.folder = library; try? FileManager.default.createDirectory(at: library, withIntermediateDirectories: true) }
        UserDefaults.standard.set(true, forKey: "tutorialDone")
        dismiss()
    }

    func title(_ t: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t).font(.system(size: 26, weight: .semibold))
            Text(sub).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(.bottom, 14)
    }

    func point(_ icon: String, _ head: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(Theme.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(head).font(.system(size: 13, weight: .semibold))
                Text(body).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("Welcome to Margin", "A writing and editing workbench for novels and web serials — built to work hand in hand with Claude. This short tour takes about two minutes.")
            point("pencil.and.outline", "Write and edit like in a word processor", "Your chapters look the way readers will see them. Bold, italics, headings, scene breaks and system boxes are one shortcut away.")
            point("sparkles", "Claude works inside your novel", "Claude can write chapters, work through your notes and keep the plot consistent — and you approve every change.")
            point("lock.shield", "Your files stay yours", "Chapters are plain text files in a folder you choose. No account, no cloud of ours, every version kept.")
        }
    }

    var storage: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("Where should your novels live?", "Pick any folder — on this Mac, in iCloud Drive, Dropbox or an external drive. Margin creates one folder per novel inside it. You can change this later in Margin › Settings.")
            HStack {
                Image(systemName: "folder.fill").foregroundStyle(Theme.accent)
                Text(library.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.system(size: 13, design: .monospaced)).lineLimit(2)
                Spacer()
                Button("Choose…") { if let u = Library.choose() { library = u } }
            }
            .padding(12).background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12)))
            Text("Tip: a folder in iCloud Drive keeps your novel on all your Macs automatically. Margin handles edits made on two Macs at once safely.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    var novel: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("Start a novel", "Create a new one, or open a folder of Markdown chapters you already have. You can skip this and do it later.")
            HStack {
                TextField("Novel title", text: $novelName).textFieldStyle(.roundedBorder)
                Button("Start planning") {
                    let n = novelName
                    finish()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { store.startNewNovel(named: n) }
                }.disabled(novelName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("Creates the novel's folder and plans it with you, brainstorming with Claude one decision at a time, until the Story Bible, Style Guide, Series Plan and roadmap are complete and consistent. Then you start writing.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider().padding(.vertical, 6)
            Button { store.chooseProject(); if store.root != nil { step += 1 } } label: { Label("Open an existing novel folder…", systemImage: "folder") }
            Text("Margin finds the folder with the most .md files and treats it as your chapters (one file per chapter, e.g. “Chapter 001 - One.md”). Everything else becomes reference material.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let r = store.root { Label("Open: \(r.lastPathComponent)", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
        }
    }

    var tour: some View {
        VStack(alignment: .leading, spacing: 11) {
            title("Find your way around", "The icons on the far left open the tools. Hover over one to see its name.")
            point("doc.on.doc", "Explorer", "Your chapters and planning files. ⌘N makes a new chapter.")
            point("text.bubble", "Notes & strikes", "Select text: ⌘⇧X strikes it, ⌘⇧N adds a note. Notes go to Claude in one click.")
            point("text.badge.checkmark", "Style check", "Learns what you care about — the more you fix or ignore, the smarter it gets.")
            point("rectangle.grid.3x2", "Plan & Story roadmap", "Index cards, outline and beat sheets on top of a map of what causes what, so the story never contradicts itself.")
            point("bubble.left.and.text.bubble.right", "Claude", "Write the next chapter, work through notes, check continuity — right inside Margin.")
            point("paperplane", "Publish & Book", "Copy chapters to Royal Road & co, track your buffer, and lay out a print book or e-book.")
        }
    }

    var workflow: some View {
        VStack(alignment: .leading, spacing: 11) {
            title("Get the most out of it", "The loop that works best:")
            point("1.circle.fill", "Plan", "Put the next chapters on the corkboard as cards (or ask Claude to propose them).")
            point("2.circle.fill", "Draft", "Claude › Write next chapter — it follows your plan, your voice, your lessons and the roadmap.")
            point("3.circle.fill", "Edit", "Read in Write mode. Fix small things directly; strike or note what Claude should rework.")
            point("4.circle.fill", "Send", "Claude › Work through my notes. Every change it makes is in History — nothing is ever lost.")
            point("5.circle.fill", "Teach", "Add standing rules to your Editing lessons (Learned panel) or import marked-up proofreading PDFs. Margin and Claude follow them from then on.")
            point("6.circle.fill", "Post", "Publish › copy to your platform, mark it posted, watch the buffer.")
        }
    }

    var done: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("You're ready", "A few things that happen by themselves:")
            point("checkmark.circle", "Saving", "Margin saves as you go — you never need ⌘S. Even a crash loses at most a second.")
            point("arrow.triangle.branch", "Safety", "If a chapter changes somewhere else while you edit, nothing is overwritten; Claude helps sort it out.")
            point("questionmark.circle", "Help", "Help › Margin Help explains every feature in plain words. Help › Show Tutorial brings this tour back.")
        }
    }
}

// MARK: - Welcome screen (no novel open)

struct StartView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.openWindow) var openWindow
    @State private var name = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Margin").font(.system(size: 34, weight: .light)).foregroundStyle(Theme.text)
            Text("Writing, editing and publishing for novels and web serials").foregroundStyle(Theme.dim)
            HStack {
                TextField("Working title of a new novel", text: $name).textFieldStyle(.roundedBorder).frame(width: 260)
                    .onSubmit { if !name.trimmingCharacters(in: .whitespaces).isEmpty { store.startNewNovel(named: name) } }
                Button("Start new novel") { store.startNewNovel(named: name) }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("Margin plans it with you first — brainstorming with Claude until bible, style guide, plan and roadmap are complete.").font(Theme.uiSmall).foregroundStyle(Theme.dim)
            Button { store.chooseProject() } label: { Label("Open a novel folder…", systemImage: "folder") }.buttonStyle(.plain).foregroundStyle(Theme.rule)
            if let lib = Library.folder {
                Text("Novels folder: \(lib.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))").font(Theme.uiSmall).foregroundStyle(Theme.dim)
            }
            if !store.recentProjects.isEmpty {
                Text("Recent").font(.headline).foregroundStyle(Theme.text).padding(.top, 10)
                ForEach(store.recentProjects, id: \.self) { p in
                    Button((p as NSString).lastPathComponent) { store.open(URL(fileURLWithPath: p)) }.buttonStyle(.plain).foregroundStyle(Theme.rule)
                }
            }
            HStack(spacing: 14) {
                Button("Show tutorial") { store.showTutorial = true }.buttonStyle(.plain).foregroundStyle(Theme.rule)
                Button("Help") { openWindow(id: "help") }.buttonStyle(.plain).foregroundStyle(Theme.rule)
            }.padding(.top, 10)
        }
        .padding(60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.editorBG)
    }
}
