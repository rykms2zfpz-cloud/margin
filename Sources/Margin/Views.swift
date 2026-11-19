import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.openWindow) private var openWindow
    @AppStorage("sidePanelWidth") private var sideWidth = 290.0

    var body: some View {
        Group {
            if store.root == nil { StartView() }
            else if store.setup.map({ !$0.done && !$0.paused }) ?? false { NovelSetupView().overlay(alignment: .bottom) { ToastView().padding(.bottom, 30) } }
            else { workbench }
        }
        .background(Theme.editorBG)
        .preferredColorScheme(.dark)
        .sheet(item: Binding(get: { store.noteSheet.map { NoteSheetItem(sel: $0) } }, set: { if $0 == nil { store.noteSheet = nil } })) { item in
            NoteSheet(sel: item.sel)
        }
        .sheet(item: $store.preview) { v in VersionPreview(version: v) }
        .sheet(isPresented: $store.showTutorial) { TutorialView().environmentObject(store) }
        .sheet(isPresented: $store.roadReviewOpen) { RoadmapReviewSheet().environmentObject(store) }
        .onReceive(NotificationCenter.default.publisher(for: .marginOpenNotes)) { _ in openWindow(id: "notes") }
        .onReceive(NotificationCenter.default.publisher(for: .marginOpenReview)) { _ in openWindow(id: "continuity") }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshOnActivate()
        }
    }

    var workbench: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if !store.focusMode {
                    ActivityBar().zIndex(2)   // hover labels float over the side panel
                    SidePanel().frame(width: sideWidth)
                    PanelResizer(width: $sideWidth)
                }
                EditorArea()
            }
            if !store.focusMode { StatusBar() }
        }

        .overlay(alignment: .bottom) { ToastView().padding(.bottom, 40) }
        .overlay {
            if store.readingFullscreen, let p = store.activePath, !store.isVirtual(p) {
                EbookPreview(path: p, fullscreen: true).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: store.readingFullscreen)
    }
}

struct NoteSheetItem: Identifiable { let sel: Selection; var id: String { "\(sel.path)\(sel.range)" } }

// MARK: - Activity bar
//
// Grouped (writing · story · Claude · publishing), with the less-used panels behind "More". A panel in "More"
// shows up in the bar by itself while it has something for you (a badge). Right-click any icon to keep it in
// the bar, move it to "More", or open it in its own window (e.g. on a second monitor).

enum ActivityLayout {
    static let groups: [[Activity]] = [
        [.explorer, .search, .notes, .similar, .rules, .style],
        [.plan, .roadmap, .voice, .learned, .health],
        [.claude],
        [.publish, .book, .feedback],
    ]
    static let defaultHidden: Set<Activity> = [.similar, .rules, .voice, .learned, .health, .feedback]
    static var hidden: Set<Activity> {
        get {
            guard let raw = UserDefaults.standard.string(forKey: "activityHidden") else { return defaultHidden }
            return Set(raw.split(separator: ",").compactMap { Activity(rawValue: String($0)) })
        }
        set { UserDefaults.standard.set(newValue.map(\.rawValue).sorted().joined(separator: ","), forKey: "activityHidden") }
    }
}

struct ActivityBar: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.openWindow) private var openWindow
    @State private var hovered: Activity?
    @AppStorage("activityHidden") private var hiddenRaw = ActivityLayout.defaultHidden.map(\.rawValue).sorted().joined(separator: ",")
    @State private var moreOpen = false

    var hidden: Set<Activity> { Set(hiddenRaw.split(separator: ",").compactMap { Activity(rawValue: String($0)) }) }
    func shown(_ a: Activity) -> Bool { !hidden.contains(a) || store.activity == a || (badge(a) ?? 0) > 0 }
    func setHidden(_ a: Activity, _ h: Bool) {
        var s = hidden
        if h { s.insert(a) } else { s.remove(a) }
        hiddenRaw = s.map(\.rawValue).sorted().joined(separator: ",")
    }

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(ActivityLayout.groups.enumerated()), id: \.offset) { gi, group in
                let visible = group.filter(shown)
                if !visible.isEmpty {
                    if gi > 0 { Rectangle().fill(Theme.border).frame(width: 22, height: 1).padding(.vertical, 5) }
                    ForEach(visible, id: \.self) { a in icon(a) }
                }
            }
            if hidden.contains(where: { !shown($0) }) {
                Rectangle().fill(Theme.border).frame(width: 22, height: 1).padding(.vertical, 5)
                Button { moreOpen.toggle() } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .medium))
                        .frame(width: 36, height: 34).foregroundStyle(Theme.dim)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("More panels")
                .popover(isPresented: $moreOpen, arrowEdge: .trailing) { morePopover }
            }
            Spacer()
            icon(.history)
        }
        .padding(.vertical, 8)
        .frame(width: 48)
        .background(Theme.activityBG)
    }

    var morePopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Activity.allCases.filter { hidden.contains($0) && !shown($0) }, id: \.self) { a in
                Button { store.activity = a; moreOpen = false } label: {
                    HStack(spacing: 10) {
                        Image(systemName: a.icon).frame(width: 20)
                        Text(a.title.capitalized)
                        Spacer()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { menu(a) }
            }
            Divider().padding(.vertical, 4)
            Text("Right-click a panel to keep it in the bar.").font(Theme.uiSmall).foregroundStyle(Theme.dim).padding(.horizontal, 10)
        }
        .padding(8).frame(width: 240)
    }

    @ViewBuilder func menu(_ a: Activity) -> some View {
        Button("Open in New Window") { openWindow(id: "panel", value: a.rawValue) }
        if a == .roadmap { Button("Open Roadmap / Timeline in New Window") { openWindow(id: "roadmap-window") } }
        if a != .history {
            if hidden.contains(a) { Button("Keep in Bar") { setHidden(a, false) } }
            else { Button("Move to “More”") { setHidden(a, true) } }
        }
        Button("Reset Bar") { hiddenRaw = ActivityLayout.defaultHidden.map(\.rawValue).sorted().joined(separator: ",") }
    }

    func icon(_ a: Activity) -> some View {
        let active = store.activity == a
        return Button { store.activity = a } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: a.icon).font(.system(size: 16, weight: active ? .semibold : .regular))
                    .frame(width: 36, height: 34)
                    .foregroundStyle(active ? Color.white : Theme.dim)
                    .background(RoundedRectangle(cornerRadius: 8).fill(active ? Theme.accent.opacity(0.28) : (hovered == a ? Theme.hover : .clear)))
                if let n = badge(a), n > 0 {
                    Text("\(min(n, 99))").font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Capsule().fill(Theme.accent)).foregroundStyle(.white).offset(x: 5, y: -3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(a.hint)
        .contextMenu { menu(a) }
        .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovered = inside ? a : (hovered == a ? nil : hovered) } }
        // Label that appears right next to the icon while hovering.
        .overlay(alignment: .leading) {
            if hovered == a {
                Text(a.title.capitalized)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .fixedSize()
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x252526)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
                    .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                    .offset(x: 46)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .zIndex(hovered == a ? 1 : 0)
    }

    func badge(_ a: Activity) -> Int? {
        switch a {
        case .notes: return store.annotations.filter { !$0.resolved }.count
        case .similar: return store.similarHits.count
        case .search: return store.searchHits.count
        case .style: return store.styleHitCount
        case .rules: return store.ruleHits.count
        case .learned: return store.suggestions.count
        case .feedback: return store.feedback.filter { !$0.turnedIntoNote }.count
        case .roadmap: return store.roadProposalCount + store.roadIssues.filter { $0.severity == .error }.count
        default: return nil
        }
    }
}

// MARK: - Side panel

struct SidePanel: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(store.activity.title.capitalized).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button { openWindow(id: "panel", value: store.activity.rawValue) } label: { Image(systemName: "macwindow.on.rectangle") }
                    .buttonStyle(.plain).foregroundStyle(Theme.dim)
                    .help("Open this panel in its own window — e.g. on a second monitor")
            }
            .padding(.horizontal, 16).frame(height: 40)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { PanelContent(activity: store.activity) }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebarBG)
    }
}

struct PanelContent: View {
    let activity: Activity
    var body: some View {
        switch activity {
        case .explorer: ExplorerPanel()
        case .search: SearchPanel()
        case .style: StylePanel()
        case .notes: NotesPanel()
        case .similar: SimilarPanel()
        case .rules: RulesPanel()
        case .roadmap: RoadmapPanel()
        case .claude: ClaudePanel()
        case .plan: PlanPanel()
        case .book: BookPanel()
        case .history: HistoryPanel()
        case .learned: LearnedPanel()
        case .health: HealthPanel()
        case .voice: VoicePanel()
        case .publish: PublishPanel()
        case .feedback: FeedbackPanel()
        }
    }
}

/// A side panel in a window of its own, so it can live on another monitor next to the manuscript.
struct PanelWindow: View {
    @EnvironmentObject var store: ProjectStore
    let raw: String?
    var body: some View {
        let a = raw.flatMap(Activity.init(rawValue:)) ?? .notes
        VStack(alignment: .leading, spacing: 0) {
            if store.root == nil {
                Text("Open a novel first.").foregroundStyle(Theme.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView { VStack(alignment: .leading, spacing: 0) { PanelContent(activity: a) } }
            }
        }
        .frame(minWidth: 280, minHeight: 300)
        .background(Theme.sidebarBG)
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) { ToastView().padding(.bottom, 20) }
        .navigationTitle(a.title.capitalized)
    }
}

/// The roadmap (graph or timeline) in its own window.
struct RoadmapWindow: View {
    @EnvironmentObject var store: ProjectStore
    var body: some View {
        Group {
            if store.root == nil { Text("Open a novel first.").foregroundStyle(Theme.dim).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else { RoadmapHost() }
        }
        .frame(minWidth: 700, minHeight: 400)
        .preferredColorScheme(.dark)
        .navigationTitle("Story Roadmap")
    }
}

/// Drag handle that resizes the side panel; the width is remembered.
struct PanelResizer: View {
    @Binding var width: Double
    @State private var start: Double?
    @State private var hover = false
    var body: some View {
        Rectangle().fill(hover ? Theme.accent.opacity(0.6) : Theme.border).frame(width: hover ? 3 : 1)
            .padding(.horizontal, 3).contentShape(Rectangle()).padding(.horizontal, -3)
            .onHover { h in hover = h; if h { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1).onChanged { v in
                if start == nil { start = width }
                width = min(560, max(220, start! + v.translation.width))
            }.onEnded { _ in start = nil })
    }
}

struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title.uppercased()).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.text)
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
    }
}

struct Row<Content: View>: View {
    var active = false
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) { content() }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(active ? Theme.selection : (hover ? Theme.hover : .clear)))
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct SmallButton: View {
    let title: String
    var icon: String? = nil
    var prominent = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon) }
                Text(title)
            }
            .font(.system(size: 12, weight: prominent ? .medium : .regular))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .frame(maxWidth: prominent ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: 7).fill(prominent ? Theme.accent.opacity(hover ? 0.85 : 1) : Color(hex: hover ? 0x3A3A3A : 0x2F2F2F)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(prominent ? 0 : 0.06)))
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct ExplorerPanel: View {
    @EnvironmentObject var store: ProjectStore
    var body: some View {
        SectionHeader(title: store.projectName)
        if let s = store.setup, !s.done, s.paused {
            SmallButton(title: s.started ? "Continue planning" : "Plan this novel with Claude", icon: "sparkles", prominent: true) { store.pausePlanning(false) }
                .padding(.horizontal, 12).padding(.bottom, 4)
                .help("Margin reads the novel, fills the plan from it and asks you only what's missing.")
        }
        SectionHeader(title: "Chapters (\(store.chapters.count))")
        ForEach(store.chapters) { d in fileRow(d, icon: "doc.text") }
        SectionHeader(title: "Reference & planning")
        ForEach(store.references) { d in fileRow(d, icon: "book.closed") }
        HStack {
            SmallButton(title: "New chapter", icon: "plus") { store.newChapter() }
            SmallButton(title: "Open another novel…", icon: "folder") { store.chooseProject() }
        }.padding(12)
    }

    func fileRow(_ d: DocFile, icon: String) -> some View {
        let n = store.annotations(for: d.path).count
        return Row(active: store.activePath == d.path, action: { store.openTab(d.path) }) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(d.isChapter ? Theme.rule : Theme.note)
            Text(d.name).font(Theme.ui).foregroundStyle(Theme.text).lineLimit(1)
            Spacer()
            if store.drafts[d.path] != nil { Circle().fill(Color.white).frame(width: 7, height: 7) }
            if n > 0 { Text("\(n)").font(Theme.uiSmall).foregroundStyle(Theme.note) }
        }
        .contextMenu {
            Button("Rename…") { promptRename(store, d.path) }
            Button("Show in Finder") { if let u = store.url(d.path) { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
            Divider()
            Button(d.isChapter ? "Delete Chapter…" : "Delete File…", role: .destructive) { confirmDelete(store, d.path) }
        }
    }
}

struct NotesPanel: View {
    @EnvironmentObject var store: ProjectStore
    @State private var allChapters = false
    var body: some View {
        let items = store.annotations.filter { !$0.resolved && (allChapters || $0.path == store.activePath) }
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $allChapters) { Text("This chapter").tag(false); Text("All").tag(true) }
                .pickerStyle(.segmented).labelsHidden()
            Text("⌘⇧X strike · ⌘⇧N note · ⌘⇧F similar · ⌘⇧P notes window · right-click for more").font(Theme.uiSmall).foregroundStyle(Theme.dim)
            SmallButton(title: "Send open items to Claude inbox", icon: "tray.and.arrow.up", prominent: true) { store.exportInbox() }
            HStack(spacing: 6) {
                SmallButton(title: "Notes window", icon: "note.text") { openNotesWindow() }
                    .help("⌘⇧P — general notes about the story; Claude answers and suggests changes to the bible, style guide and chapters")
                SmallButton(title: "Import proofreading PDF…", icon: "doc.richtext") { store.chooseProofreadingPDFs() }
                    .help("Strike-throughs, notes and handwriting from marked-up PDFs become notes here, and Margin learns from them")
            }
        }.padding(12)
        CanonSection()
        if items.isEmpty { Text("Nothing here yet. Select text in the chapter and press ⌘⇧X or ⌘⇧N.").font(Theme.ui).foregroundStyle(Theme.dim).padding(12) }
        ForEach(items) { a in
            Row(action: {
                let ns = store.text(a.path) as NSString
                if let r = a.anchor.resolve(in: ns) { store.jump(to: a.path, range: r) }
            }) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Image(systemName: a.kind == .strike ? "strikethrough" : "note.text").foregroundStyle(a.kind == .strike ? Theme.strike : Theme.note)
                        Text(store.displayName(a.path)).font(Theme.uiSmall).foregroundStyle(Theme.dim)
                        if a.exported { Text("sent").font(Theme.uiSmall).foregroundStyle(Theme.good) }
                        Spacer()
                        Button { store.resolve(a) } label: { Image(systemName: "checkmark") }.buttonStyle(.plain).foregroundStyle(Theme.dim).help("Resolved")
                        Button { store.remove(a) } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(Theme.dim).help("Delete")
                    }
                    Text(a.anchor.quote).font(Theme.ui).foregroundStyle(Theme.text).lineLimit(3)
                        .strikethrough(a.kind == .strike, color: Theme.strike)
                    if !a.note.isEmpty { Text(a.note).font(Theme.ui).foregroundStyle(Theme.note).lineLimit(4) }
                }.padding(.vertical, 4)
            }
        }
    }
}

struct SimilarPanel: View {
    @EnvironmentObject var store: ProjectStore
    @State private var query = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Word or phrase…", text: $query).textFieldStyle(.roundedBorder)
                    .onSubmit { store.findSimilar(query) }
                SmallButton(title: "Find") { store.findSimilar(query) }
            }
            if store.indexing { Text("Indexing chapters…").font(Theme.uiSmall).foregroundStyle(Theme.dim) }
            Text("Matches every form of the words (glance → glanced, glancing) across all chapters, offline.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim)
            if !store.similarHits.isEmpty {
                Text("\(store.similarHits.count) spots like “\(store.similarQuery)”").font(Theme.ui).foregroundStyle(Theme.similar)
                HStack {
                    SmallButton(title: "Strike all", icon: "strikethrough") { store.strikeAllSimilar() }
                    SmallButton(title: "Make rule", icon: "wand.and.stars") {
                        let q = store.similarQuery.lowercased()
                        store.addRule(Rule(id: "flag-" + q.replacingOccurrences(of: " ", with: "-"), description: "Check uses of “\(q)”",
                                           find: store.pattern(for: q), replace: nil, mode: .flag, source: "manual"))
                        store.toast = "Flag rule added."
                    }
                    SmallButton(title: "Clear") { store.clearSimilar() }
                }
            }
        }
        .padding(12)
        .onAppear { query = store.similarQuery }
        .onChange(of: store.similarQuery) { _, q in query = q }
        ForEach(Array(Dictionary(grouping: store.similarHits, by: \.path).sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }), id: \.key) { path, hits in
            SectionHeader(title: "\(store.displayName(path)) · \(hits.count)")
            ForEach(hits) { h in
                Row(action: { store.jump(to: h.path, range: h.range) }) {
                    Text(h.context).font(Theme.uiSmall).foregroundStyle(Theme.text).lineLimit(2)
                }
            }
        }
    }
}

struct RulesPanel: View {
    @EnvironmentObject var store: ProjectStore
    @State private var showAdd = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Rules run on your Mac — no tokens. Claude writes them once, Margin applies them forever.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim)
            HStack {
                SmallButton(title: "Scan chapter", icon: "magnifyingglass") { store.scanRules(allChapters: false) }
                SmallButton(title: "Scan all") { store.scanRules(allChapters: true) }
            }
            HStack {
                SmallButton(title: "Run auto rules", icon: "bolt") { store.applyAutoRules() }
                SmallButton(title: "New rule", icon: "plus") { showAdd = true }
            }
        }.padding(12)
        .sheet(isPresented: $showAdd) { RuleEditor() }

        if !store.ruleHits.isEmpty {
            SectionHeader(title: "\(store.ruleHits.count) matches")
            let fixable = store.ruleHits.filter { $0.replacement != nil }
            if !fixable.isEmpty {
                SmallButton(title: "Accept all \(fixable.count) fixes", icon: "checkmark.circle", prominent: true) { store.acceptAll(fixable) }
                    .padding(.horizontal, 12).padding(.bottom, 6)
            }
            ForEach(store.ruleHits.prefix(300)) { h in
                Row(action: { store.jump(to: h.path, range: h.range) }) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(h.ruleID).font(Theme.uiSmall).foregroundStyle(Theme.rule)
                            Text(store.displayName(h.path)).font(Theme.uiSmall).foregroundStyle(Theme.dim).lineLimit(1)
                            Spacer()
                            if h.replacement != nil {
                                Button { store.accept(h) } label: { Image(systemName: "checkmark") }.buttonStyle(.plain).foregroundStyle(Theme.good).help("Accept")
                            }
                            Button { store.skip(h) } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Theme.dim).help("Skip")
                        }
                        if let rep = h.replacement {
                            (Text(h.matched).strikethrough(color: Theme.strike).foregroundColor(Theme.strike) + Text("  →  ").foregroundColor(Theme.dim) + Text(rep.isEmpty ? "(cut)" : rep).foregroundColor(Theme.good))
                                .font(Theme.ui)
                        }
                        Text(h.context).font(Theme.uiSmall).foregroundStyle(Theme.dim).lineLimit(2)
                    }.padding(.vertical, 3)
                }
            }
        }

        SectionHeader(title: "\(store.rules.count) rules")
        ForEach(store.rules) { r in
            HStack(alignment: .top, spacing: 8) {
                Toggle("", isOn: Binding(get: { r.isEnabled }, set: { v in
                    if let i = store.rules.firstIndex(of: r) { store.rules[i].enabled = v; store.saveRules() }
                })).toggleStyle(.checkbox).labelsHidden()
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(r.id).font(Theme.ui).foregroundStyle(Theme.text)
                        Text(r.mode.label).font(Theme.uiSmall).padding(.horizontal, 4)
                            .background(RoundedRectangle(cornerRadius: 2).fill(r.mode == .auto ? Theme.good.opacity(0.3) : (r.mode == .suggest ? Theme.rule.opacity(0.3) : Theme.similar.opacity(0.3))))
                        if let s = r.source { Text(s).font(Theme.uiSmall).foregroundStyle(Theme.dim) }
                    }
                    Text(r.description).font(Theme.uiSmall).foregroundStyle(Theme.dim).lineLimit(3)
                }
                Spacer()
                Button { store.rules.removeAll { $0.id == r.id }; store.saveRules() } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundStyle(Theme.dim)
            }.padding(.horizontal, 12).padding(.vertical, 4)
        }
    }
}

struct RuleEditor: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) var dismiss
    @State private var id = ""
    @State private var desc = ""
    @State private var find = ""
    @State private var replace = ""
    @State private var mode: RuleMode = .suggest
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New rule").font(.headline)
            TextField("Name (e.g. no-began-to)", text: $id)
            TextField("Why (shown in the list)", text: $desc)
            TextField("Find (regular expression)", text: $find).font(.system(.body, design: .monospaced))
            TextField("Replace with (empty = flag only; $1 = group)", text: $replace).font(.system(.body, design: .monospaced))
            Picker("Mode", selection: $mode) { ForEach(RuleMode.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
            if !find.isEmpty, (try? NSRegularExpression(pattern: find)) == nil { Text("That pattern isn't valid.").foregroundStyle(Theme.strike) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Add") {
                    store.addRule(Rule(id: id.isEmpty ? "rule-\(store.rules.count + 1)" : id, description: desc, find: find,
                                       replace: replace.isEmpty ? nil : replace, mode: replace.isEmpty ? .flag : mode, source: "manual"))
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(find.isEmpty || (try? NSRegularExpression(pattern: find)) == nil)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20).frame(width: 460)
    }
}

struct HistoryPanel: View {
    @EnvironmentObject var store: ProjectStore
    var body: some View {
        if let p = store.activePath {
            Text("Every change to “\(store.displayName(p))” is a step you can go back to — including edits Claude or other apps make.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim).padding(12)
            ForEach(store.versions(for: p)) { v in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Image(systemName: icon(v.kind)).foregroundStyle(color(v.kind))
                        Text(v.date.formatted(date: .abbreviated, time: .shortened)).font(Theme.uiSmall).foregroundStyle(Theme.dim)
                        Spacer()
                        if v.wordsAdded > 0 { Text("+\(v.wordsAdded)").font(Theme.uiSmall).foregroundStyle(Theme.good) }
                        if v.wordsRemoved > 0 { Text("−\(v.wordsRemoved)").font(Theme.uiSmall).foregroundStyle(Theme.strike) }
                    }
                    Text(v.summary).font(Theme.ui).foregroundStyle(Theme.text).lineLimit(3)
                    HStack {
                        SmallButton(title: "View") { store.preview = v }
                        if v.id != store.versions(for: p).first?.id {
                            SmallButton(title: "Restore", icon: "arrow.uturn.backward") { store.restore(v) }
                        } else {
                            Text("current").font(Theme.uiSmall).foregroundStyle(Theme.good)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                Divider().overlay(Theme.border)
            }
        } else {
            Text("Open a chapter to see its history.").foregroundStyle(Theme.dim).padding(12)
        }
    }
    func icon(_ k: String) -> String {
        ["baseline": "flag", "edit": "pencil", "rule": "wand.and.stars", "restore": "arrow.uturn.backward", "external": "arrow.down.doc"][k] ?? "circle"
    }
    func color(_ k: String) -> Color {
        ["baseline": Theme.good, "edit": Theme.text, "rule": Theme.rule, "restore": Theme.note, "external": Theme.learned][k] ?? Theme.dim
    }
}

struct VersionPreview: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) var dismiss
    let version: Version
    @State private var compare = true
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading) {
                    Text(version.summary).font(.headline)
                    Text(version.date.formatted(date: .complete, time: .standard)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $compare) { Text("Changes since").tag(true); Text("This version").tag(false) }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                Button("Restore this version") { store.restore(version); dismiss() }
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(14)
            if compare {
                VersionCompare(version: version)
            } else {
                ScrollView {
                    Text(AttributedString(MarkdownRenderer.render(store.versionText(version) ?? "").text))
                        .textSelection(.enabled).padding(30).frame(maxWidth: 760, alignment: .leading)
                }.background(Theme.editorBG)
            }
        }.frame(width: 860, height: 680)
    }
}

struct LearnedPanel: View {
    @EnvironmentObject var store: ProjectStore
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Editing lessons: the standing rules Claude and the on-device model follow (also filled from imported proofreading PDFs).")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            SmallButton(title: "Open editing lessons", icon: "list.bullet.rectangle") { store.openLessons() }
        }.padding(12)
        Text("Margin watches what you strike and change. When you fix the same thing twice, it offers to make it a rule so you never fix it by hand again. Dotted purple underlines mark phrases you've cut before.")
            .font(Theme.uiSmall).foregroundStyle(Theme.dim).padding(12)
        let s = store.suggestions
        if s.isEmpty { Text("No patterns yet — keep proofreading.").font(Theme.ui).foregroundStyle(Theme.dim).padding(.horizontal, 12) }
        ForEach(s) { sg in
            VStack(alignment: .leading, spacing: 6) {
                Text(sg.text).font(Theme.ui).foregroundStyle(Theme.text)
                HStack {
                    SmallButton(title: "Make rule", icon: "wand.and.stars", prominent: false) { store.adopt(sg) }
                    SmallButton(title: "Find all") {
                        if case let .replace(f, _) = sg.kind { store.findSimilar(f) }
                        if case let .flag(f) = sg.kind { store.findSimilar(f) }
                    }
                    SmallButton(title: "Ignore") { store.dismiss(sg) }
                }
            }.padding(.horizontal, 12).padding(.vertical, 6)
        }
        SectionHeader(title: "Most struck")
        ForEach(store.learning.struck.sorted { $0.value > $1.value }.prefix(20), id: \.key) { k, v in
            HStack { Text(k).font(Theme.ui).foregroundStyle(Theme.text); Spacer(); Text("×\(v)").font(Theme.uiSmall).foregroundStyle(Theme.dim) }
                .padding(.horizontal, 12).padding(.vertical, 2)
        }
    }
}

struct HealthPanel: View {
    @EnvironmentObject var store: ProjectStore
    var body: some View {
        let items = store.health()
        let missing = items.filter { !$0.present }
        VStack(alignment: .leading, spacing: 4) {
            Text("\(items.count - missing.count) of \(items.count) sections that professional series bibles and style sheets use.")
                .font(Theme.ui).foregroundStyle(Theme.text)
            Text("Missing ones come with a prompt to build them with Claude.").font(Theme.uiSmall).foregroundStyle(Theme.dim)
        }.padding(12)
        let absent = ProjectStore.templateNames.filter { !store.hasDoc($0) }
        if !absent.isEmpty {
            SectionHeader(title: "Start from a template")
            ForEach(absent, id: \.self) { n in
                SmallButton(title: "Create \(n)", icon: "doc.badge.plus") { store.createFromTemplate(n) }.padding(.horizontal, 12).padding(.vertical, 2)
            }
        }
        if !missing.isEmpty { SectionHeader(title: "Missing") }
        ForEach(missing) { i in
            VStack(alignment: .leading, spacing: 4) {
                HStack { Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.similar); Text(i.title).font(Theme.ui).foregroundStyle(Theme.text)
                    Spacer(); Text(i.doc == "bible" ? "Bible" : "Style").font(Theme.uiSmall).foregroundStyle(Theme.dim) }
                Text(i.why).font(Theme.uiSmall).foregroundStyle(Theme.dim)
                SmallButton(title: "Copy prompt for Claude", icon: "doc.on.clipboard") { store.copyPrompt(i.prompt) }
            }.padding(.horizontal, 12).padding(.vertical, 6)
        }
        SectionHeader(title: "Present")
        ForEach(items.filter(\.present)) { i in
            HStack { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good); Text(i.title).font(Theme.ui).foregroundStyle(Theme.text) }
                .padding(.horizontal, 12).padding(.vertical, 2)
        }
    }
}

// MARK: - Editor area

struct EditorArea: View {
    @EnvironmentObject var store: ProjectStore
    var body: some View {
        VStack(spacing: 0) {
            if !store.focusMode { TabBar() }
            if store.activePath == "web:feedback" {
                PlatformBrowser(web: store.web)
            } else if store.activePath == ProjectStore.roadmapTab {
                RoadmapHost()
            } else if store.activePath == ProjectStore.bookTab {
                BookPreview()
            } else if store.activePath == ProjectStore.planTab {
                PlanView()
            } else if let p = store.activePath {
                if !store.focusMode { Breadcrumb(path: p) }
                ConflictBanner(path: p)
                if store.mode(p) == .preview {
                    EbookPreview(path: p).id(p + "preview")
                } else {
                    TextPane(store: store, path: p, mode: store.mode(p))
                        .id(p + store.mode(p).rawValue)
                }
                NarratorBar(narrator: store.narrator)
            } else {
                Text("Open a chapter from the Explorer").foregroundStyle(Theme.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.editorBG)
    }
}

struct TabBar: View {
    @EnvironmentObject var store: ProjectStore
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(store.openTabs, id: \.self) { p in
                    let active = p == store.activePath
                    HStack(spacing: 6) {
                        Image(systemName: p.hasPrefix("web:") ? "globe" : p == ProjectStore.roadmapTab ? "point.3.connected.trianglepath.dotted" : p == ProjectStore.bookTab ? "book.pages" : p == ProjectStore.planTab ? "rectangle.grid.3x2" : (store.mode(p) == .reader ? "book" : store.mode(p) == .preview ? "book.pages" : "chevron.left.forwardslash.chevron.right")).font(.system(size: 10))
                            .foregroundStyle(Theme.rule)
                        Text(p.hasPrefix("web:") ? "Reader platforms" : p == ProjectStore.roadmapTab ? "Story roadmap" : p == ProjectStore.bookTab ? "Book preview" : p == ProjectStore.planTab ? "Plan" : store.displayName(p)).font(Theme.ui).foregroundStyle(active ? .white : Theme.dim).lineLimit(1)
                        Button { store.closeTab(p) } label: {
                            Image(systemName: store.drafts[p] != nil ? "circle.fill" : "xmark").font(.system(size: store.drafts[p] != nil ? 7 : 9))
                        }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                    }
                    .padding(.horizontal, 12).frame(height: 35)
                    .background(active ? Theme.tabActiveBG : Theme.tabBG)
                    .overlay(alignment: .top) { Rectangle().fill(active ? Theme.accent : .clear).frame(height: 1) }
                    .overlay(alignment: .trailing) { Rectangle().fill(Theme.border).frame(width: 1) }
                    .onTapGesture { store.activePath = p }
                }
            }
        }
        .frame(height: 35)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.tabBG)
    }
}

struct Breadcrumb: View {
    @EnvironmentObject var store: ProjectStore
    let path: String
    var body: some View {
        HStack(spacing: 4) {
            Text(store.projectName); Image(systemName: "chevron.right").font(.system(size: 8))
            Text(path.replacingOccurrences(of: "/", with: "  ›  "))
            Spacer()
            ListenButton(narrator: store.narrator).padding(.trailing, 8)
            Picker("", selection: Binding(get: { store.mode(path) }, set: { store.setMode($0, for: path) })) {
                Text("Write").tag(ViewMode.reader); Text("Markdown").tag(ViewMode.source); Text("E-book").tag(ViewMode.preview)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 220).controlSize(.small)
            .help("⌘E Write ↔ Markdown · ⌘⇧E E-book on/off")
        }
        .font(Theme.uiSmall).foregroundStyle(Theme.dim)
        .padding(.horizontal, 14).frame(height: 26)
        .background(Theme.editorBG)
    }
}

// MARK: - Status bar

struct StatusBar: View {
    @EnvironmentObject var store: ProjectStore
    var body: some View {
        let raw = store.activePath.map { store.text($0) } ?? ""
        let st = VoiceStats.compute(raw)
        let s = store.settings
        HStack(spacing: 14) {
            Label(store.projectName, systemImage: "books.vertical")
            if store.activePath != nil {
                Text("\(st.words) words").foregroundStyle(lengthOK(st.words) ? .white : Color(hex: 0xFFE08A))
                    .help("Target \(s.chapterMin)–\(s.chapterMax)")
                Text(String(format: "⌀ %.1f words/sentence", st.avgSentence))
                    .foregroundStyle(st.avgSentence >= s.sentenceMin && st.avgSentence <= s.sentenceMax ? .white : Color(hex: 0xFFE08A))
                    .help("Voice baseline: \(Int(s.sentenceMin))–\(Int(s.sentenceMax))")
                Text(String(format: "%.0f%% one-liners", st.oneLinerPct))
                    .foregroundStyle(st.oneLinerPct >= s.oneLinerMin && st.oneLinerPct <= s.oneLinerMax ? .white : Color(hex: 0xFFE08A))
                    .help("Voice baseline: \(Int(s.oneLinerMin))–\(Int(s.oneLinerMax))%")
                Text(String(format: "%.0f%% dialogue", st.dialoguePct))
            }
            Spacer()
            let open = store.annotations.filter { !$0.resolved }
            let today = store.wordsToday()
            Label("\(today.mine) / \(store.dailyGoal) today" + (today.outside != 0 ? " · Claude \(today.outside)" : ""), systemImage: today.mine >= store.dailyGoal && store.dailyGoal > 0 ? "checkmark.seal.fill" : "target")
                .help("Words you added today (goal in Margin › Settings). Writing streak: \(store.writingStreak()) days.")
            Label("\(open.filter { !$0.exported }.count) for Claude", systemImage: "tray")
            Label("\(store.rules.count) rules", systemImage: "wand.and.stars")
            if store.selectionWords > 0 { Text("\(store.selectionWords) selected") }
            if !store.openConflicts.isEmpty {
                Label("\(store.openConflicts.count) to reconcile\(store.online ? "" : " · offline")", systemImage: "arrow.triangle.branch")
                    .foregroundStyle(Color(hex: 0xFFE08A))
                    .help("A chapter changed outside Margin while you edited it. Both versions are kept; Claude reconciles them when you're online.")
            }
            if let p = store.activePath, !store.isVirtual(p) {
                Label(store.drafts[p] != nil ? "Saving…" : "Saved", systemImage: store.drafts[p] != nil ? "circle.dotted" : "checkmark.circle")
                    .help("Margin saves by itself a few seconds after you stop typing, and whenever you quit, close the window or switch apps. A safety copy is kept about a second after each change, so even a force-quit loses almost nothing.")
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(Theme.statusBG)
    }
    func lengthOK(_ w: Int) -> Bool {
        guard let p = store.activePath, store.chapters.contains(where: { $0.path == p }) else { return true }
        return w >= store.settings.chapterMin && w <= store.settings.chapterMax + 1500
    }
}

struct ToastView: View {
    @EnvironmentObject var store: ProjectStore
    var body: some View {
        if let t = store.toast {
            Text(t).font(Theme.ui).foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x2D2D2D)).shadow(radius: 8))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border))
                .task(id: t) {
                    try? await Task.sleep(for: .seconds(3.5))
                    if store.toast == t { store.toast = nil }
                }
        }
    }
}

// MARK: - Note sheet

struct NoteSheet: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) var dismiss
    let sel: Selection
    @State private var body_ = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Note for Claude").font(.headline)
            Text("“\(sel.text)”").italic().lineLimit(4).foregroundStyle(.secondary)
            TextEditor(text: $body_).font(.system(size: 14)).frame(height: 120)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.gray.opacity(0.4)))
            HStack {
                Text("⌘↩ to save").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add note") { store.addNote(body_, for: sel); dismiss() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(body_.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }.padding(20).frame(width: 480)
    }
}

/// Canon check for the open chapter: misspelled names, names nobody introduced, style-sheet spellings, banned words, POV slips.
struct CanonSection: View {
    @EnvironmentObject var store: ProjectStore
    var body: some View {
        if let p = store.activePath, store.chapters.contains(where: { $0.path == p }) {
            let hits = store.canonHits(p)
            if !hits.isEmpty {
                SectionHeader(title: "Canon check (\(hits.count))")
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(hits.prefix(30).enumerated()), id: \.offset) { _, h in
                        Button { store.jump(to: p, range: h.range) } label: {
                            Text(h.message).font(Theme.uiSmall).foregroundStyle(h.severity == .error ? Color.orange : Theme.text)
                                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        }.buttonStyle(.plain)
                    }
                    let spell = store.spellingHits(p).filter { !$0.soft }.count
                    if spell > 0, let v = store.spellingVariant {
                        SmallButton(title: "Fix \(spell) \(v.label) spelling\(spell == 1 ? "" : "s")", icon: "textformat.abc", prominent: true) {
                            let n = store.fixSpelling(p)
                            store.toast = "Fixed \(n) word\(n == 1 ? "" : "s") — one step in History."
                        }.help("Changes only words with one clear \(v.label) spelling; canon names are never touched.")
                    }
                    Text("Checked offline against the bible, glossary, roadmap and the novel's \(store.spellingVariant?.label ?? "") spelling — highlighted in orange in the text.").font(.system(size: 10)).foregroundStyle(Theme.dim)
                }.padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
    }
}
