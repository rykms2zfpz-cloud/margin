import SwiftUI

// MARK: - Settling Claude's roadmap proposals, one card at a time
//
// Like the planning session: each proposal is a card with Claude's reasoning or question, the node (editable),
// where it plugs in, the nodes it may duplicate (found offline), a few numbered choices and room for the author's
// own thoughts. Thoughts on a chapter-anchored node become a note on that passage, so Claude sees them in the inbox.

/// One thing to settle: a proposed node (with its proposed wires), or a proposed wire between two existing nodes.
enum RoadProposal: Identifiable, Hashable {
    case node(String)
    case link(String)
    var id: String { switch self { case .node(let i): return "n-" + i; case .link(let i): return "l-" + i } }
}

extension ProjectStore {
    var roadProposals: [RoadProposal] {
        let nodes = roadmap.nodes.filter(\.isProposed)
        let ids = Set(nodes.map(\.id))
        let idx = Dictionary(uniqueKeysWithValues: chapterPaths.enumerated().map { ($1, $0) })
        // Cast and world first (events wire to them), then story nodes in chapter order.
        let sorted = nodes.sorted { a, b in
            if a.kind.isEntity != b.kind.isEntity { return a.kind.isEntity }
            return (RoadmapChecker.time(a, idx) ?? -1) < (RoadmapChecker.time(b, idx) ?? -1)
        }
        return sorted.map { .node($0.id) } + roadmap.links.filter { $0.isProposed && !ids.contains($0.from) && !ids.contains($0.to) }.map { .link($0.id) }
    }

    /// Accepted nodes this proposal may duplicate — same title, one title inside the other, a near-miss spelling,
    /// or a shared aliases. Offline; best match first.
    func similarRoadNodes(to n: RoadNode, limit: Int = 3) -> [RoadNode] {
        func norm(_ s: String) -> String { s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ") }
        let stop: Set<String> = ["the", "a", "an", "of", "and", "to", "in", "her", "his", "their", "first", "timeline", "with", "for", "from"]
        let mine = Set(n.names.map(norm))
        let myWords = Set(mine.flatMap { $0.split(separator: " ").map(String.init) }.filter { $0.count >= 4 && !stop.contains($0) })
        var scored: [(RoadNode, Int)] = []
        for o in roadmap.nodes where !o.isProposed && o.id != n.id && (o.kind == n.kind || (o.kind.isEntity && n.kind.isEntity)) {
            let theirs = Set(o.names.map(norm))
            var score = 0
            if !mine.isDisjoint(with: theirs) { score = 100 }
            else if mine.contains(where: { m in theirs.contains { t in m.count >= 4 && t.count >= 4 && (m.contains(t) || t.contains(m)) } }) { score = 70 }
            else if mine.contains(where: { m in theirs.contains { TextChecks.confusable(m, $0) } }) { score = 60 }
            else {
                let words = Set(theirs.flatMap { $0.split(separator: " ").map(String.init) }.filter { $0.count >= 4 && !stop.contains($0) })
                let shared = myWords.intersection(words).count
                if shared >= 2 || (shared == 1 && o.kind == n.kind && n.kind.isEntity) { score = 20 + shared * 10 }
            }
            if score > 0 { scored.append((o, score + (o.kind == n.kind ? 5 : 0))) }
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    /// Folds a proposed node into an existing one: its wires and state changes move over, its title becomes an alias.
    func mergeRoadNode(_ id: String, into target: String) {
        guard let p = roadmap.node(id), let ti = roadmap.nodes.firstIndex(where: { $0.id == target }) else { return }
        if p.kind.isEntity, p.title.lowercased() != roadmap.nodes[ti].title.lowercased() {
            var a = roadmap.nodes[ti].aliases ?? []
            for name in p.names where name.lowercased() != roadmap.nodes[ti].title.lowercased() && !a.contains(where: { $0.lowercased() == name.lowercased() }) { a.append(name) }
            roadmap.nodes[ti].aliases = a.isEmpty ? nil : a
        }
        for i in roadmap.links.indices {
            if roadmap.links[i].from == id { roadmap.links[i].from = target }
            if roadmap.links[i].to == id { roadmap.links[i].to = target }
        }
        // Drop wires that became duplicates or loops.
        var seen = Set<String>()
        roadmap.links.removeAll { l in
            let key = "\(l.from)>\(l.to)>\(l.kind.rawValue)"
            defer { seen.insert(key) }
            return l.from == l.to || seen.contains(key)
        }
        for i in roadmap.nodes.indices { for j in (roadmap.nodes[i].states ?? []).indices where roadmap.nodes[i].states![j].entity == id { roadmap.nodes[i].states![j].entity = target } }
        roadmap.nodes.removeAll { $0.id == id }
        if roadSelection == id { roadSelection = target }
        saveRoadmap()
    }

    /// The author's thoughts on a proposal: a note on the passage (goes to Claude with the inbox), else on the node.
    func addRoadThought(_ thought: String, about n: RoadNode, verdict: String) {
        let t = thought.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if let c = n.chapter, let a = n.anchor, !a.quote.isEmpty, a.resolve(in: text(c) as NSString) != nil {
            annotations.append(Annotation(path: c, kind: .note, anchor: a, note: "Roadmap — “\(n.title)” (\(verdict)): \(t)"))
            store(annotations, "annotations.json")
        } else if let i = roadmap.nodes.firstIndex(where: { $0.id == n.id }) {
            roadmap.nodes[i].comment = [roadmap.nodes[i].comment, "Author: \(t)"].compactMap { $0 }.joined(separator: "\n")
            saveRoadmap()
        } else {
            // Rejected and not anchored: keep the reason where Claude will read it next time.
            let note = "- Roadmap proposal “\(n.title)” left out: \(t)\n"
            if let u = marginDir?.appendingPathComponent("lessons.md") {
                let old = (try? String(contentsOf: u, encoding: .utf8)) ?? "# Standing lessons\n\n"
                try? (old + (old.hasSuffix("\n") ? "" : "\n") + note).write(to: u, atomically: true, encoding: .utf8)
            }
        }
        revision += 1
    }
}

struct RoadmapReviewSheet: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @State private var current: RoadProposal?
    @State private var draft = RoadNode(id: "", kind: .event, title: "")
    @State private var keepWires: Set<String> = []
    @State private var choice: Int?
    @State private var thoughts = ""
    @State private var settled = 0

    var body: some View {
        let list = store.roadProposals
        VStack(spacing: 0) {
            HStack {
                Label("Settle Claude's roadmap proposals", systemImage: "point.3.connected.trianglepath.dotted").font(.system(size: 13, weight: .semibold))
                Spacer()
                if let c = current, let i = list.firstIndex(of: c) { Text("\(i + 1) of \(list.count)").font(.system(size: 12)).foregroundStyle(Theme.dim).monospacedDigit() }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18).frame(height: 44)
            .background(Theme.tabBG)
            Divider()
            ScrollView {
                Group {
                    if let c = current, list.contains(c) {
                        switch c {
                        case .node(let id): if store.roadmap.node(id) != nil { nodeCard(id) }
                        case .link(let id): if let l = store.roadmap.links.first(where: { $0.id == id }) { linkCard(l) }
                        }
                    } else {
                        finished
                    }
                }.padding(22)
            }
        }
        .frame(width: 640).frame(minHeight: 420, idealHeight: 680, maxHeight: 760)
        .background(Color(hex: 0x1C1C1C))
        .foregroundStyle(Theme.text)
        .onAppear { load(list.first) }
    }

    var finished: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 40)).foregroundStyle(Theme.good)
            Text(settled > 0 ? "All \(settled) proposal\(settled == 1 ? "" : "s") settled." : "Nothing waiting to be settled.").font(.system(size: 16, weight: .semibold))
            Text("New proposals arrive whenever Claude maps or writes chapters.").font(Theme.ui).foregroundStyle(Theme.dim)
            Button("Close") { dismiss() }.keyboardShortcut(.defaultAction).padding(.top, 6)
        }.frame(maxWidth: .infinity).padding(.top, 120)
    }

    // MARK: Loading

    func load(_ p: RoadProposal?) {
        current = p
        choice = nil
        thoughts = ""
        guard case .node(let id) = p, let n = store.roadmap.node(id) else { return }
        draft = n
        keepWires = Set(store.roadmap.links.filter { $0.isProposed && ($0.from == id || $0.to == id) }.map(\.id))
        choice = 0
    }

    func advance() {
        settled += 1
        let list = store.roadProposals
        load(list.first)
    }

    // MARK: Node card

    struct Option { var title: String; var detail: String; var icon: String }

    func options(_ n: RoadNode, similar: [RoadNode]) -> [Option] {
        var o = [Option(title: "Add it to the roadmap", detail: n.kind.isEntity ? "As a new \(n.kind.label.lowercased()) with the title and summary below." :
                            "Placed in \(n.chapter.map { store.displayName($0) } ?? "the shelf (no chapter yet)"), with the wires you keep below.", icon: "checkmark")]
        for s in similar.prefix(2) {
            o.append(Option(title: "It's “\(s.title)” — merge into it", detail: "No new node: its wires move to the existing \(s.kind.label.lowercased())" + (n.kind.isEntity ? " and “\(n.title)” becomes another name for it." : "."), icon: "arrow.triangle.merge"))
        }
        o.append(Option(title: "Leave it out", detail: "Removed from the roadmap. Your thoughts below tell Claude why, so it doesn't propose it again.", icon: "xmark"))
        return o
    }

    @ViewBuilder func nodeCard(_ id: String) -> some View {
        let n = store.roadmap.node(id)!
        let similar = store.similarRoadNodes(to: n)
        let opts = options(n, similar: similar)
        let wires = store.roadmap.links.filter { $0.isProposed && ($0.from == id || $0.to == id) }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Label(n.kind.label, systemImage: n.kind.icon).font(.system(size: 11, weight: .medium)).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(n.kind.color.opacity(0.35))).foregroundStyle(.white)
                if let c = n.chapter { Text(store.displayName(c)).font(.system(size: 11)).foregroundStyle(Theme.dim) }
                Spacer()
                if n.chapter != nil { Button { store.jumpToPassage(n) } label: { Label("Show passage", systemImage: "text.magnifyingglass") }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.rule) }
            }
            if let c = n.comment, !c.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(c.contains("?") ? "CLAUDE ASKS" : "WHY CLAUDE PROPOSES IT").font(.system(size: 10, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.dim)
                    Text(c).font(.system(size: 13)).foregroundStyle(Theme.text.opacity(0.9)).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                TextField("Title", text: $draft.title).textFieldStyle(.plain).font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
                TextField("What happens / what it is", text: $draft.summary, axis: .vertical).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.dim).lineLimit(1...6)
                if let q = n.anchor?.quote, !q.isEmpty {
                    Text("“\(q.count > 220 ? String(q.prefix(220)) + "…" : q)”").font(.system(size: 12).italic()).foregroundStyle(Theme.dim.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12).background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0x262626)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))

            if !wires.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("WHERE IT PLUGS IN").font(.system(size: 10, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.dim)
                    ForEach(wires) { l in
                        let other = store.roadmap.node(l.from == id ? l.to : l.from)
                        Toggle(isOn: Binding(get: { keepWires.contains(l.id) }, set: { if $0 { keepWires.insert(l.id) } else { keepWires.remove(l.id) } })) {
                            HStack(spacing: 6) {
                                Circle().fill(l.kind.color).frame(width: 7, height: 7)
                                Text(l.from == id ? "\(l.kind.label) →" : "← \(l.kind.label)").foregroundStyle(Theme.dim)
                                Text(other?.title ?? "?").foregroundStyle(Theme.text)
                                if other?.isProposed == true { Text("(also proposed)").foregroundStyle(Theme.note) }
                            }.font(.system(size: 12))
                        }.toggleStyle(.checkbox)
                    }
                }
            }
            if !similar.isEmpty {
                Text("Already on the roadmap and alike: " + similar.map { "“\($0.title)”" }.joined(separator: ", "))
                    .font(.system(size: 12)).foregroundStyle(Theme.similar).fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 8) {
                ForEach(Array(opts.enumerated()), id: \.offset) { i, o in
                    let on = choice == i
                    Button { choice = i } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(i + 1)").font(.system(size: 12, weight: .bold).monospacedDigit()).frame(width: 24, height: 24)
                                .background(Circle().fill(on ? Theme.accent : Color(hex: 0x3A3A3A))).foregroundStyle(.white)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(o.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                                Text(o.detail).font(.system(size: 12.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Theme.accent : Theme.dim.opacity(0.5))
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(on ? Theme.accent.opacity(0.14) : Color(hex: 0x262626)))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Theme.accent : Theme.border, lineWidth: on ? 1.5 : 1))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("YOUR THOUGHTS").font(.system(size: 10, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.dim)
                ZStack(alignment: .topLeading) {
                    if thoughts.isEmpty {
                        Text(n.comment?.contains("?") == true ? "Answer Claude's question, or add a condition… (optional — Claude reads it next time)" : "Optional — Claude reads it next time.")
                            .font(.system(size: 13)).foregroundStyle(Theme.dim.opacity(0.7)).padding(.horizontal, 5).padding(.vertical, 8)
                    }
                    TextEditor(text: $thoughts).font(.system(size: 13)).scrollContentBackground(.hidden).frame(height: 64)
                }
                .padding(6).background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x262626)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
            }
            HStack {
                Button("Skip for now") { skip() }.buttonStyle(.plain).foregroundStyle(Theme.rule).font(.system(size: 12))
                Spacer()
                Button { settle(n, similar: similar, count: opts.count) } label: {
                    Label("Settle", systemImage: "arrow.right").padding(.horizontal, 14).padding(.vertical, 6)
                        .background(Capsule().fill(choice == nil ? Color(hex: 0x3A3A3A) : Theme.accent)).foregroundStyle(.white)
                }.buttonStyle(.plain).disabled(choice == nil).keyboardShortcut(.return, modifiers: .command)
            }
        }
    }

    func skip() {
        let list = store.roadProposals
        guard let c = current, let i = list.firstIndex(of: c) else { load(list.first); return }
        load(list.count > 1 ? list[(i + 1) % list.count] : nil)
    }

    func settle(_ n: RoadNode, similar: [RoadNode], count: Int) {
        guard let c = choice else { return }
        if c == 0 {
            var m = draft; m.proposed = false
            store.updateRoadNode(m)
            for l in store.roadmap.links where l.isProposed && (l.from == n.id || l.to == n.id) {
                if keepWires.contains(l.id) {
                    let other = l.from == n.id ? l.to : l.from
                    if store.roadmap.node(other)?.isProposed == false { store.acceptLink(l.id) }   // wires to other proposals wait for them
                } else { store.deleteLink(l.id) }
            }
            store.addRoadThought(thoughts, about: m, verdict: "added")
        } else if c == count - 1 {
            store.addRoadThought(thoughts, about: n, verdict: "left out")
            store.rejectRoadNode(n.id)
        } else if c - 1 < similar.count {
            let target = similar[c - 1]
            for l in store.roadmap.links where l.isProposed && (l.from == n.id || l.to == n.id) && !keepWires.contains(l.id) { store.deleteLink(l.id) }
            store.addRoadThought(thoughts, about: n, verdict: "merged into “\(target.title)”")
            store.mergeRoadNode(n.id, into: target.id)
            // Wires that now join two accepted nodes are accepted too.
            for l in store.roadmap.links where l.isProposed && (l.from == target.id || l.to == target.id) && keepWires.contains(l.id) {
                if store.roadmap.node(l.from)?.isProposed == false && store.roadmap.node(l.to)?.isProposed == false { store.acceptLink(l.id) }
            }
        }
        advance()
    }

    // MARK: Wire card

    @ViewBuilder func linkCard(_ l: RoadLink) -> some View {
        let a = store.roadmap.node(l.from), b = store.roadmap.node(l.to)
        VStack(alignment: .leading, spacing: 14) {
            Label("New wire between existing nodes", systemImage: "cable.connector").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.dim)
            HStack(spacing: 10) {
                Text(a?.title ?? l.from).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                Text(l.kind.label).font(.system(size: 12)).padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(l.kind.color.opacity(0.3)))
                Text(b?.title ?? l.to).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
            }
            if let note = l.note, !note.isEmpty { Text(note).font(.system(size: 13)).foregroundStyle(Theme.text.opacity(0.9)).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Skip for now") { skip() }.buttonStyle(.plain).foregroundStyle(Theme.rule).font(.system(size: 12))
                Spacer()
                Button("Leave it out") { store.deleteLink(l.id); advance() }.keyboardShortcut("2", modifiers: .command)
                Button("Keep the wire") { store.acceptLink(l.id); advance() }.keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
            }
        }
    }
}
