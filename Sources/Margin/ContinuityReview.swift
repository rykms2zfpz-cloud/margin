import SwiftUI

// MARK: - The continuity review window
//
// Replaces the one-issue-at-a-time popover on "Write". Every blocking issue is listed with the fix Margin (or Claude)
// recommends already picked; the author only opens the ones that feel wrong, then accepts them all in one click.
// Nothing changes in the roadmap until "Accept": picking another option only changes the choice, ⌘Z puts the
// recommendation back. It's its own window, so the roadmap stays visible next to it.

private enum ReviewItem: Hashable {
    case issue(String)
    case group(String)          // issue-id prefix, e.g. "absent"
}

struct ContinuityReviewWindow: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @State private var selection: ReviewItem?
    @State private var choices: [String: String] = [:]      // the author's own picks; otherwise the recommendation
    @State private var note = ""
    @State private var noteOpen = false
    @FocusState private var listFocus: Bool

    private var issues: [RoadIssue] { store.blockingIssues }

    /// Errors one by one; warnings of the same kind bundled when there are several.
    private var items: [(section: String, items: [ReviewItem])] {
        let errors = issues.filter { $0.severity == .error }.map { ReviewItem.issue($0.id) }
        let warnings = issues.filter { $0.severity == .warning }
        var seen = Set<String>(), w: [ReviewItem] = []
        for i in warnings {
            let k = kind(i.id)
            if warnings.filter({ kind($0.id) == k }).count >= 2 {
                if seen.insert(k).inserted { w.append(.group(k)) }
            } else { w.append(.issue(i.id)) }
        }
        return [("Errors", errors), ("Warnings", w)].filter { !$0.1.isEmpty }
    }
    private var flat: [ReviewItem] { items.flatMap(\.items) }

    private func kind(_ id: String) -> String { String(id.prefix { $0 != "-" }) }
    private func members(_ k: String) -> [RoadIssue] { issues.filter { $0.severity == .warning && kind($0.id) == k } }
    private func issue(_ id: String) -> RoadIssue? { issues.first { $0.id == id } }
    private func chosen(_ i: RoadIssue) -> String? { choices[i.id] ?? store.issueRecs[i.id]?.fix }
    private var changedCount: Int { choices.filter { store.issueRecs[$0.key]?.fix != $0.value }.count }
    private var ready: [RoadIssue] { issues.filter { chosen($0) != nil } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if issues.isEmpty {
                done
            } else {
                HSplitView {
                    list.frame(minWidth: 230, idealWidth: 260, maxWidth: 320)
                    detail.frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            footer
        }
        .frame(minWidth: 680, minHeight: 440)
        .background(Theme.editorBG)
        .focusable()
        .focused($listFocus)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in handle(press) }
        .onAppear {
            store.refreshRecs()
            selection = store.reviewFocus.flatMap { f in issue(f).map { i in i.severity == .warning && members(kind(f)).count >= 2 ? .group(kind(f)) : .issue(f) } } ?? flat.first
            listFocus = true
        }
        .onChange(of: issues.map(\.id)) { _, ids in
            choices = choices.filter { ids.contains($0.key) }
            if let s = selection, !flat.contains(s) { selection = flat.first }
            store.refreshRecs()
        }
        .onChange(of: store.reviewFocus) { _, f in
            if let f, issue(f) != nil { selection = .issue(f) }
        }
        .onDisappear { store.pendingWrite = nil; store.reviewFocus = nil }
    }

    // MARK: Header / footer

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").foregroundStyle(Theme.dim)
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
            Text(summary).font(Theme.uiSmall).foregroundStyle(Theme.dim)
            Spacer()
            if !store.recsPending.isEmpty {
                ProgressView().controlSize(.small)
                Text("Claude is looking at \(store.recsPending.count)…").font(Theme.uiSmall).foregroundStyle(Theme.dim)
            }
        }.padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var title: String {
        guard let w = store.pendingWrite else { return "Continuity review" }
        return w.count == 1 ? "Before writing the next chapter" : "Before writing the next \(w.count) chapters"
    }

    private var summary: String {
        let n = issues.count, rec = issues.filter { store.issueRecs[$0.id] != nil }.count
        return "· \(n) issue\(n == 1 ? "" : "s"), \(rec == n ? "all have a recommendation" : "\(rec) with a recommendation")"
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("↑↓ move · 1–\(min(9, max(1, currentFixes.count))) change · ⌘Z use recommendation").font(Theme.uiSmall).foregroundStyle(Theme.dim)
            if let e = store.recError {
                Text(e).font(Theme.uiSmall).foregroundStyle(Theme.similar).lineLimit(1).help(e)
            }
            Spacer()
            if !issues.isEmpty {
                Button("Next") { move(1) }.help("Go to the next issue.")
                let n = ready.count, open = issues.count - n
                Button(acceptLabel(n, open)) { accept() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(n == 0)
                    .help(open > 0 ? "\(open) issue\(open == 1 ? " has" : "s have") no pick yet and stay\(open == 1 ? "s" : "") open." : "Apply every pick to the roadmap\(store.pendingWrite != nil ? ", then start writing" : "").")
            } else if store.pendingWrite == nil {
                Button("Close") { dismiss() }
            }
        }.padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func acceptLabel(_ n: Int, _ open: Int) -> String {
        let base = store.pendingWrite != nil && open == 0 ? "Accept \(n) and write" : "Accept \(n)"
        return open > 0 ? "\(base) (\(open) still open)" : base
    }

    private var done: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle").font(.system(size: 28)).foregroundStyle(Theme.good)
            Text("No continuity problems left.").font(Theme.ui).foregroundStyle(Theme.text)
            if let w = store.pendingWrite {
                Button(w.count == 1 ? "Write the next chapter" : "Write the next \(w.count) chapters") { write(w) }.buttonStyle(.borderedProminent)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: List

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(items, id: \.section) { sec in
                    Text(sec.section == "Errors" ? "Errors · block writing" : "Warnings · block writing")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.dim)
                        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 2)
                    ForEach(sec.items, id: \.self) { item in row(item) }
                }
                if changedCount > 0 {
                    Label("Changed by you: \(changedCount)", systemImage: "person.crop.circle.badge.checkmark")
                        .font(Theme.uiSmall).foregroundStyle(Theme.dim).padding(.horizontal, 12).padding(.top, 10)
                }
            }.padding(.vertical, 6)
        }
        .background(Theme.sidebarBG)
    }

    @ViewBuilder private func row(_ item: ReviewItem) -> some View {
        let selected = selection == item
        Button { selection = item; noteOpen = false; listFocus = true } label: {
            VStack(alignment: .leading, spacing: 2) {
                switch item {
                case .issue(let id):
                    if let i = issue(id) {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: i.severity.icon).foregroundStyle(i.severity.color).font(.system(size: 11))
                            Text(i.text).font(Theme.uiSmall).foregroundStyle(Theme.text).lineLimit(2)
                        }
                        recLine(i)
                    }
                case .group(let k):
                    let ms = members(k)
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.similar).font(.system(size: 11))
                        Text("\(groupName(k)) × \(ms.count)").font(Theme.uiSmall).foregroundStyle(Theme.text)
                    }
                    let picked = Set(ms.compactMap { chosen($0) })
                    Text(picked.count == 1 && ms.allSatisfy({ chosen($0) != nil }) ? "→ " + (fixTitle(ms[0], picked.first!) ?? "") : "→ \(ms.filter { chosen($0) != nil }.count) of \(ms.count) picked")
                        .font(.system(size: 10)).foregroundStyle(Theme.dim).padding(.leading, 17).lineLimit(1)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Theme.selection : .clear)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func recLine(_ i: RoadIssue) -> some View {
        Group {
            if let f = chosen(i), let t = fixTitle(i, f) {
                let mine = choices[i.id] != nil && choices[i.id] != store.issueRecs[i.id]?.fix
                (Text("→ \(t)") + Text(mine ? " · yours" : (store.issueRecs[i.id]?.unsure == true ? " · unsure" : ""))
                    .foregroundColor(mine ? Theme.rule : Theme.similar))
            } else if store.recsPending.contains(i.id) {
                Text("→ Claude is looking…")
            } else {
                Text("→ needs your pick").foregroundColor(Theme.similar)
            }
        }
        .font(.system(size: 10)).foregroundStyle(Theme.dim).padding(.leading, 17).lineLimit(1)
    }

    private func groupName(_ k: String) -> String {
        ["absent": "Characters absent", "thread": "Setups open long", "anchor": "Passages changed"][k] ?? "Similar warnings"
    }

    private func fixTitle(_ i: RoadIssue, _ id: String) -> String? { store.reviewFixes(for: i).first { $0.id == id }?.title }

    // MARK: Detail

    private var currentFixes: [RoadFix] {
        if case .issue(let id) = selection, let i = issue(id) { return store.reviewFixes(for: i) }
        return []
    }

    @ViewBuilder private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                switch selection {
                case .issue(let id): if let i = issue(id) { issueDetail(i) }
                case .group(let k): groupDetail(k)
                case nil: EmptyView()
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func issueDetail(_ i: RoadIssue) -> some View {
        Text(i.text).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
        IssueSnippet(issue: i)
        let fixes = store.reviewFixes(for: i)
        let rec = store.issueRecs[i.id]
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(fixes.enumerated()), id: \.element.id) { n, f in
                OptionRow(number: n + 1, fix: f, selected: chosen(i) == f.id, recommended: rec?.fix == f.id ? rec : nil) {
                    choices[i.id] = f.id
                }
            }
            askClaudeRow(i)
        }
        if rec == nil && !store.recsPending.contains(i.id) {
            Text("No recommendation yet — pick one, or tell Claude what you think.").font(Theme.uiSmall).foregroundStyle(Theme.similar)
        }
    }

    @ViewBuilder private func askClaudeRow(_ i: RoadIssue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { noteOpen.toggle() } label: {
                HStack(spacing: 8) {
                    Text("\(store.reviewFixes(for: i).count + 1)").font(Theme.uiSmall).foregroundStyle(Theme.dim).frame(width: 14)
                    Image(systemName: "bubble.left").frame(width: 16).foregroundStyle(Theme.rule)
                    Text("Something else — tell Claude").font(Theme.ui).foregroundStyle(Theme.text)
                    Spacer()
                    if store.recsPending.contains(i.id) { ProgressView().controlSize(.small) }
                }.padding(6).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if noteOpen {
                TextField("What's really going on? Claude proposes a fix from it.", text: $note, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(2...4)
                HStack {
                    Spacer()
                    Button("Ask Claude") {
                        let n = note
                        choices[i.id] = nil
                        store.issueRecs[i.id] = nil
                        store.requestClaudeRecs([i], note: n)
                        note = ""; noteOpen = false; listFocus = true
                    }.disabled(note.trimmingCharacters(in: .whitespaces).isEmpty || store.recsPending.contains(i.id))
                }
                Text("Claude's fix shows up here as an option for you to accept or change.").font(Theme.uiSmall).foregroundStyle(Theme.dim)
            }
        }
        .background(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
    }

    @ViewBuilder private func groupDetail(_ k: String) -> some View {
        let ms = members(k)
        Text("\(groupName(k)) — \(ms.count) warnings").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
        let common = ms.map { Set(store.reviewFixes(for: $0).map(\.id)) }.reduce(Set(store.reviewFixes(for: ms[0]).map(\.id))) { $0.intersection($1) }
        let shared = store.reviewFixes(for: ms[0]).filter { common.contains($0.id) }
        HStack {
            Text("Same for all:").font(Theme.uiSmall).foregroundStyle(Theme.dim)
            ForEach(shared) { f in
                Button(f.title) { for m in ms { choices[m.id] = f.id } }.controlSize(.small)
            }
        }
        ForEach(ms) { m in
            VStack(alignment: .leading, spacing: 4) {
                Text(m.text).font(Theme.ui).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Picker("", selection: Binding(get: { chosen(m) ?? "" }, set: { choices[m.id] = $0 })) {
                        if chosen(m) == nil { Text("Pick a fix…").tag("") }
                        ForEach(store.reviewFixes(for: m)) { f in Text(f.title).tag(f.id) }
                    }.labelsHidden().controlSize(.small).frame(maxWidth: 280)
                    Button("Details") { selection = .issue(m.id) }.buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule)
                }
                if let r = store.issueRecs[m.id] {
                    Text((r.unsure ? "Unsure · " : "") + r.why + (r.source == "claude" ? " (Claude)" : " (Margin rule)"))
                        .font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                } else if store.recsPending.contains(m.id) {
                    Text("Claude is looking…").font(Theme.uiSmall).foregroundStyle(Theme.dim)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
        }
    }

    // MARK: Actions

    private func move(_ d: Int) {
        let f = flat
        guard !f.isEmpty else { return }
        let at = selection.flatMap { f.firstIndex(of: $0) } ?? -1
        selection = f[max(0, min(f.count - 1, at + d))]
        noteOpen = false
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        if noteOpen { return .ignored }
        if press.key == .downArrow { move(1); return .handled }
        if press.key == .upArrow { move(-1); return .handled }
        if press.modifiers.contains(.command), press.characters == "z" {
            if case .issue(let id) = selection { choices[id] = nil } else if case .group(let k) = selection { for m in members(k) { choices[m.id] = nil } }
            return .handled
        }
        if press.modifiers.isEmpty, let n = Int(press.characters), n >= 1, case .issue(let id) = selection, let i = issue(id) {
            let fixes = store.reviewFixes(for: i)
            if n <= fixes.count { choices[id] = fixes[n - 1].id; return .handled }
            if n == fixes.count + 1 { noteOpen = true; return .handled }
        }
        return .ignored
    }

    private func accept() {
        let picks = issues.compactMap { i in chosen(i).map { (issue: i.id, fix: $0) } }
        store.applyReview(picks)
        choices = [:]
        if let w = store.pendingWrite, store.blockingIssues.isEmpty { write(w) }
        else if store.blockingIssues.isEmpty { dismiss() }
        else { store.refreshRecs() }
    }

    private func write(_ w: PendingWrite) {
        store.pendingWrite = nil
        dismiss()
        store.writeChapters(count: w.count, brief: w.brief)
    }
}

/// One fix option: number, title, detail; the recommended one carries a badge and Margin's or Claude's reason.
private struct OptionRow: View {
    let number: Int
    let fix: RoadFix
    let selected: Bool
    let recommended: IssueRec?
    let pick: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .top, spacing: 8) {
                    Text("\(number)").font(Theme.uiSmall).foregroundStyle(Theme.dim).frame(width: 14)
                    Image(systemName: selected ? "checkmark.circle.fill" : fix.icon).frame(width: 16)
                        .foregroundStyle(selected ? Theme.accent : (fix.destructive ? Theme.strike : Theme.rule))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(fix.title).font(Theme.ui).foregroundStyle(Theme.text)
                        Text(fix.detail).font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if let r = recommended {
                        Text(r.unsure ? "Recommended · unsure" : "Recommended")
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill((r.unsure ? Theme.similar : Theme.accent).opacity(0.22)))
                            .foregroundStyle(r.unsure ? Theme.similar : Theme.rule)
                    }
                }
                if let r = recommended {
                    Text(r.why + (r.source == "claude" ? " — Claude" : " — Margin rule, no Claude call"))
                        .font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 46)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Theme.hover : .clear))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Theme.accent : Theme.border, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// The nodes an issue is about, with the wire between them, and a way to see them on the roadmap.
private struct IssueSnippet: View {
    @EnvironmentObject var store: ProjectStore
    let issue: RoadIssue

    var body: some View {
        let link = issue.link.flatMap { id in store.roadmap.links.first { $0.id == id } }
        let nodes = issue.nodes.prefix(3).compactMap { store.roadmap.node($0) }
        HStack(spacing: 8) {
            if let l = link, let a = store.roadmap.node(l.from), let b = store.roadmap.node(l.to) {
                box(a, bad: false)
                Text("— \(l.kind.label) →").font(Theme.uiSmall).foregroundStyle(Theme.strike)
                box(b, bad: true)
                ForEach(nodes.filter { $0.id != a.id && $0.id != b.id }) { n in
                    Text("since").font(Theme.uiSmall).foregroundStyle(Theme.dim)
                    box(n, bad: false)
                }
            } else {
                ForEach(nodes) { n in box(n, bad: false) }
            }
            Spacer(minLength: 0)
            if let first = nodes.first {
                Button("Open in roadmap") { store.openRoadmap(focus: first.id) }
                    .buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.sidebarBG))
    }

    private func box(_ n: RoadNode, bad: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(n.title, systemImage: n.kind.icon).font(Theme.uiSmall).foregroundStyle(Theme.text).lineLimit(1)
            Text(n.chapter.map { store.displayName($0) } ?? n.kind.label).font(.system(size: 10)).foregroundStyle(Theme.dim).lineLimit(1)
            if let o = n.order { Text("story order \(o, specifier: "%.3g")").font(.system(size: 10)).foregroundStyle(Theme.dim) }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.editorBG))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(bad ? Theme.strike : Theme.border))
        .frame(maxWidth: 170)
    }
}
