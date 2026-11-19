import SwiftUI
import AppKit

@main
struct MarginApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var store = ProjectStore()

    init() {
        // Highlights in Write mode explain themselves on hover: show those tooltips after a short pause, not macOS's long default.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 350])
    }

    var body: some Scene {
        WindowGroup("Margin") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 1000, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Updater.shared.check(userInitiated: true) }
            }
            CommandGroup(replacing: .newItem) {
                Button("Start New Novel…") { promptNewNovel(store) }.keyboardShortcut("n", modifiers: [.command, .option])
                Button("New Chapter") { store.newChapter() }.keyboardShortcut("n")
                Button("Open Novel Folder…") { store.chooseProject() }.keyboardShortcut("o")
                Button("Title & Author…") { promptRenameNovel(store) }
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { store.save() }.keyboardShortcut("s")
                Button("Export EPUB…") { store.exportEPUB() }
            }
            CommandGroup(replacing: .printItem) {
                Button("Print Chapter / Save as PDF…") { cmd(.print) }.keyboardShortcut("p")
            }
            CommandGroup(after: .textEditing) {
                Menu("Find") {
                    Button("Find…") { cmd(.find) }.keyboardShortcut("f")
                    Button("Find and Replace…") { cmd(.findReplace) }.keyboardShortcut("f", modifiers: [.command, .option])
                    Button("Find Next") { cmd(.findNext) }.keyboardShortcut("g")
                    Button("Find Previous") { cmd(.findPrevious) }.keyboardShortcut("g", modifiers: [.command, .shift])
                    Button("Use Selection for Find") { cmd(.useSelectionForFind) }.keyboardShortcut("e", modifiers: [.command, .option])
                    Divider()
                    Button("Search All Chapters…") { store.activity = .search }.keyboardShortcut("f", modifiers: [.command, .option, .shift])
                }
            }
            CommandMenu("Format") {
                Button("Bold Text") { cmd(.bold) }.keyboardShortcut("b")
                Button("Italic Text") { cmd(.italic) }.keyboardShortcut("i")
                Button("Clear Bold & Italic") { cmd(.clearFormatting) }
                Divider()
                Button("Normal Text") { cmd(.body) }.keyboardShortcut("0", modifiers: [.command, .control])
                Button("Chapter Title") { cmd(.heading1) }.keyboardShortcut("1", modifiers: [.command, .control])
                Button("Heading") { cmd(.heading2) }.keyboardShortcut("2", modifiers: [.command, .control])
                Button("Subheading") { cmd(.heading3) }.keyboardShortcut("3", modifiers: [.command, .control])
                Button("System Window / Letter (boxed)") { cmd(.quote) }.keyboardShortcut("q", modifiers: [.command, .control])
                Button("Bulleted List") { cmd(.bullet) }.keyboardShortcut("l", modifiers: [.command, .control])
                Divider()
                Button("Insert Scene Break") { cmd(.sceneBreak) }.keyboardShortcut(.return, modifiers: [.command, .shift])
                Button("Insert Em Dash —") { cmd(.emDash) }.keyboardShortcut("-", modifiers: [.command, .option])
                Button("Insert Ellipsis …") { cmd(.ellipsis) }
                Divider()
                Button("Bigger Text") { EditorPrefs.zoom(1) }.keyboardShortcut("=")
                Button("Smaller Text") { EditorPrefs.zoom(-1) }.keyboardShortcut("-")
            }
            CommandMenu("Proofread") {
                Button("Strike Through Selection") { store.toggleStrike() }.keyboardShortcut("x", modifiers: [.command, .shift])
                Button("Add Note to Selection…") { store.beginNote() }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Find Similar Spots") { store.findSimilarFromSelection() }.keyboardShortcut("f", modifiers: [.command, .shift])
                Divider()
                Button("Toggle Write / Markdown") { store.toggleMode() }.keyboardShortcut("e")
                Button("Toggle E-book View") { store.togglePreview() }.keyboardShortcut("e", modifiers: [.command, .shift])
                Button(store.readingFullscreen ? "Leave Full-Screen Reading" : "Read Full Screen") { store.toggleReadingFullscreen() }.keyboardShortcut("r", modifiers: [.command, .control])
                Button("Scan Rules in Chapter") { store.scanRules(allChapters: false); store.activity = .rules }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Send Open Items to Claude Inbox") { store.exportInbox() }.keyboardShortcut("i", modifiers: [.command, .shift])
                OpenNotesMenuItem()
                Button("Read Aloud / Stop") { store.toggleReadAloud() }.keyboardShortcut("r", modifiers: [.command, .option])
                Button("Pause / Resume Reading") { store.narrator.togglePause() }.keyboardShortcut("p", modifiers: [.command, .option])
                Divider()
                Button("Add Selection to Story Roadmap") { store.addSelectionToRoadmap() }.keyboardShortcut("m", modifiers: [.command, .shift])
                Button("Open Story Roadmap") { store.openRoadmap() }.keyboardShortcut("g", modifiers: [.command, .shift])
            }
            CommandGroup(after: .toolbar) {
                Button(store.focusMode ? "Leave Distraction-Free" : "Distraction-Free Writing") { store.focusMode.toggle() }.keyboardShortcut("d", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .help) {
                HelpMenuItems(store: store)
            }
            CommandMenu("View Panels") {
                ForEach(Array(Activity.allCases.enumerated()), id: \.offset) { i, a in
                    if i < 10 {
                        Button(a.title.capitalized) { store.activity = a }.keyboardShortcut(KeyEquivalent(Character("\((i + 1) % 10)")), modifiers: [.command, .option])
                    } else {
                        Button(a.title.capitalized) { store.activity = a }
                    }
                }
            }
        }
        Window("Margin Help", id: "help") { HelpWindow() }
        WindowGroup("Panel", id: "panel", for: String.self) { $raw in PanelWindow(raw: raw).environmentObject(store) }
            .defaultSize(width: 340, height: 700)
        Window("Story Roadmap", id: "roadmap-window") { RoadmapWindow().environmentObject(store) }
            .defaultSize(width: 1100, height: 700)
        Window("Notes", id: "notes") { NotesDeskWindow().environmentObject(store) }
            .defaultSize(width: 440, height: 640)
        Window("Continuity Review", id: "continuity") { ContinuityReviewWindow().environmentObject(store) }
            .defaultSize(width: 860, height: 560)
        Settings { EditorSettingsView() }
    }
}

struct OpenNotesMenuItem: View {
    @Environment(\.openWindow) var openWindow
    var body: some View {
        Button("Open Notes Window") { openWindow(id: "notes") }.keyboardShortcut("p", modifiers: [.command, .shift])
    }
}

func openNotesWindow() { NotificationCenter.default.post(name: .marginOpenNotes, object: nil) }

struct HelpMenuItems: View {
    @ObservedObject var store: ProjectStore
    @Environment(\.openWindow) var openWindow
    var body: some View {
        Button("Margin Help") { openWindow(id: "help") }.keyboardShortcut("?", modifiers: .command)
        Button("Show Tutorial") { store.showTutorial = true }
    }
}

func cmd(_ c: EditorCommand) { NotificationCenter.default.post(name: .marginEditorCommand, object: c) }

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        MainActor.assumeIsolated { Updater.shared.start() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
