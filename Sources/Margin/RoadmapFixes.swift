import SwiftUI

// MARK: - One-click fixes for continuity issues
//
// Each continuity issue opens a small popover with the fixes that make sense for it. Every fix is an ordinary
// roadmap edit (story order, wire direction, removing a wire) or dismissing the issue, so it lands in history
// like any other change and can be undone by editing the node.

struct RoadFix: Identifiable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    var destructive = false
    let apply: () -> Void
}

extension ProjectStore {
    func fixes(for issue: RoadIssue) -> [RoadFix] {
        var out: [RoadFix] = []
        let link = issue.link.flatMap { id in roadmap.links.first { $0.id == id } }
        let idx = Dictionary(uniqueKeysWithValues: chapterPaths.enumerated().map { ($1, $0) })

        if issue.id.hasPrefix("order-"), let l = link, let a = roadmap.node(l.from), let b = roadmap.node(l.to),
           let ta = RoadmapChecker.time(a, idx), let tb = RoadmapChecker.time(b, idx) {
            out.append(RoadFix(id: "flashback", title: "“\(a.title)” is a flashback",
                detail: "Give it a story order just before “\(b.title)”.", icon: "clock.arrow.circlepath") { [weak self] in
                self?.setStoryOrder(a.id, tb - 0.001)
            })
            out.append(RoadFix(id: "later", title: "“\(b.title)” happens later in the story",
                detail: "Give it a story order just after “\(a.title)”.", icon: "clock.badge.checkmark") { [weak self] in
                self?.setStoryOrder(b.id, ta + 0.001)
            })
            out.append(RoadFix(id: "reverse", title: "The wire points the wrong way",
                detail: "Make “\(b.title)” \(l.kind.label) “\(a.title)” instead.", icon: "arrow.left.arrow.right") { [weak self] in
                self?.reverseLink(l.id)
            })
        }
        if issue.id.hasPrefix("payoff-"), let l = link {
            out.append(RoadFix(id: "unpay", title: "That's not the payoff",
                detail: "Remove the “paid off by” wire.", icon: "scissors", destructive: true) { [weak self] in self?.deleteLink(l.id) })
        }
        if issue.id.hasPrefix("status-"), let l = link, let who = roadmap.node(l.from) {
            out.append(RoadFix(id: "notthere", title: "\(who.title) isn't really in it",
                detail: "Remove the wire from \(who.title) to this event.", icon: "scissors", destructive: true) { [weak self] in self?.deleteLink(l.id) })
        }
        if issue.id.hasPrefix("order-"), let l = link {
            out.append(RoadFix(id: "unwire", title: "They aren't connected",
                detail: "Remove the wire.", icon: "scissors", destructive: true) { [weak self] in self?.deleteLink(l.id) })
        }
        if issue.id.hasPrefix("thread-"), let t = issue.nodes.first {
            out.append(RoadFix(id: "drop", title: "Dropped on purpose",
                detail: "Mark the setup as dropped; Margin stops counting.", icon: "xmark.bin") { [weak self] in self?.setThreadStatus(t, "dropped") })
        }
        if issue.id.hasPrefix("paidnolink-"), let t = issue.nodes.first {
            out.append(RoadFix(id: "reopen", title: "It isn't paid off yet",
                detail: "Mark the setup open again.", icon: "arrow.uturn.backward") { [weak self] in self?.setThreadStatus(t, "open") })
        }
        if issue.forClaude {
            out.append(RoadFix(id: "claude", title: "Ask Claude",
                detail: "Put it in the Claude inbox with the other notes.", icon: "tray.and.arrow.up") { [weak self] in self?.exportInbox() })
        }
        out.append(RoadFix(id: "ignore", title: "It's fine — ignore this",
            detail: "Hide this warning for good (it's kept in roadmap.json).", icon: "eye.slash") { [weak self] in self?.ignoreIssue(issue.id) })
        return out
    }

    /// Problems that must be settled before Claude writes new chapters: every error and warning.
    var blockingIssues: [RoadIssue] { roadIssues.filter { $0.severity >= .warning } }

    func setStoryOrder(_ id: String, _ order: Double) {
        guard let i = roadmap.nodes.firstIndex(where: { $0.id == id }) else { return }
        roadmap.nodes[i].order = (order * 1000).rounded() / 1000
        saveRoadmap()
        toast = "Story order set for “\(roadmap.nodes[i].title)”. Change or clear it in the node's inspector."
    }

    func reverseLink(_ id: String) {
        guard let i = roadmap.links.firstIndex(where: { $0.id == id }) else { return }
        let l = roadmap.links[i]
        roadmap.links[i].from = l.to
        roadmap.links[i].to = l.from
        saveRoadmap()
    }

    func setThreadStatus(_ id: String, _ status: String) {
        guard let i = roadmap.nodes.firstIndex(where: { $0.id == id }) else { return }
        roadmap.nodes[i].status = status
        saveRoadmap()
    }

    func ignoreIssue(_ id: String) {
        guard !roadmap.ignored.contains(id) else { return }
        roadmap.ignored.append(id)
        saveRoadmap()
    }

    func unignoreAllIssues() {
        roadmap.ignored = []
        saveRoadmap()
    }
}

/// The popover shown when a continuity issue is clicked.
struct IssueFixPopover: View {
    @EnvironmentObject var store: ProjectStore
    let issue: RoadIssue
    let close: () -> Void

    var body: some View {
        IssueFixContent(issue: issue, close: close, closeAfterFix: true).padding(12).frame(width: 340)
    }
}

struct IssueFixContent: View {
    @EnvironmentObject var store: ProjectStore
    let issue: RoadIssue
    let close: () -> Void
    var closeAfterFix = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: issue.severity.icon).foregroundStyle(issue.severity.color)
                Text(issue.text).font(Theme.ui).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Text("HOW TO FIX").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.dim)
            ForEach(store.fixes(for: issue)) { f in FixRow(fix: f) { f.apply(); if closeAfterFix { close() } } }
            Divider()
            HStack {
                ForEach(issue.nodes.prefix(3).compactMap { store.roadmap.node($0) }) { n in
                    Button { store.openRoadmap(focus: n.id); close() } label: { Label(n.title, systemImage: n.kind.icon).lineLimit(1) }
                        .buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule)
                }
            }
        }
    }
}

/// Shown when "Write" is pressed while problems are open: one problem at a time, each with its fixes. When the last
/// one is settled the popover closes itself and writing starts.
struct WriteGateView: View {
    @EnvironmentObject var store: ProjectStore
    let chapters: Int
    let cancel: () -> Void
    let proceed: () -> Void

    var body: some View {
        let open = store.blockingIssues
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "hand.raised.fill").foregroundStyle(Theme.strike)
                Text("Fix \(open.count) problem\(open.count == 1 ? "" : "s") before writing").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.dim)
            }
            Text("Claude writes \(chapters == 1 ? "the next chapter" : "the next \(chapters) chapters") on top of the roadmap, so contradictions in it would spread. Writing starts as soon as the last one is settled.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            if let first = open.first {
                IssueFixContent(issue: first, close: cancel, closeAfterFix: false)
                    .id(first.id)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
            }
        }
        .padding(14)
        .frame(width: 380)
        .onChange(of: open.map(\.id)) { _, now in if now.isEmpty { proceed() } }
    }
}

private struct FixRow: View {
    let fix: RoadFix
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: fix.icon).frame(width: 16).foregroundStyle(fix.destructive ? Theme.strike : Theme.rule)
                VStack(alignment: .leading, spacing: 1) {
                    Text(fix.title).font(Theme.ui).foregroundStyle(Theme.text)
                    Text(fix.detail).font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Theme.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// A continuity row in the sidebar: click for the fix popover.
struct IssueRow: View {
    @EnvironmentObject var store: ProjectStore
    let issue: RoadIssue
    @State private var open = false

    var body: some View {
        Row(action: { open = true }) {
            Image(systemName: issue.severity.icon).foregroundStyle(issue.severity.color).font(.system(size: 11))
            Text(issue.text).font(Theme.uiSmall).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
        }
        .help("Click for ways to fix this.")
        .popover(isPresented: $open, arrowEdge: .trailing) {
            IssueFixPopover(issue: issue) { open = false }.environmentObject(store)
        }
    }
}
