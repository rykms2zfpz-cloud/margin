import SwiftUI

// MARK: - Story timeline (the roadmap's second view, next to the node graph)
//
// Like a timeline app: chapters run left to right, the top "Story" lane holds every event, and below it each
// character, place, item or lore entry gets its own lane with a dot wherever it takes part — dots of one event are
// joined by a thin vertical line, so you see at a glance who was where. Setups / threads are spans from the event
// that plants them to their payoff (dashed to the end while still open). A character's lane stops at their death.
// Everything is drawn from the roadmap offline; click an event to select it, double-click to go to its passage.

struct RoadmapStylePicker: View {
    @AppStorage("roadmapStyle") var style = "graph"
    var body: some View {
        Picker("", selection: $style) {
            Label("Graph", systemImage: "point.3.connected.trianglepath.dotted").tag("graph")
            Label("Timeline", systemImage: "chart.bar.xaxis").tag("timeline")
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help("Graph: how events cause each other. Timeline: who and what takes part, chapter by chapter.")
    }
}

/// Picks the graph or the timeline, as chosen in the toolbar.
struct RoadmapHost: View {
    @AppStorage("roadmapStyle") var style = "graph"
    var body: some View {
        if style == "timeline" { RoadmapTimeline() } else { RoadmapCanvas() }
    }
}

struct TimelineLayout {
    struct Event { let node: RoadNode; let x: CGFloat; let chapter: Int }
    struct Lane { let node: RoadNode; let dots: [(x: CGFloat, event: String)]; let start: CGFloat; let end: CGFloat; let ended: Bool }
    struct Span { let node: RoadNode; let from: CGFloat; let to: CGFloat; let open: Bool }
    struct Column { let index: Int; let x: CGFloat; let width: CGFloat; let title: String }

    var columns: [Column] = []
    var events: [Event] = []
    var labelRow: [String: Int] = [:]
    var labelRows = 1
    var lanes: [(kind: RoadNodeKind, lanes: [Lane])] = []
    var spans: [Span] = []
    var width: CGFloat = 0

    static let laneH: CGFloat = 26
    static let labelH: CGFloat = 18
    static let rulerH: CGFloat = 28

    @MainActor init(store: ProjectStore, zoom: CGFloat, kinds: Set<RoadNodeKind>, showProposed: Bool, query: String) {
        let paths = store.chapterPaths
        let idx = Dictionary(uniqueKeysWithValues: paths.enumerated().map { ($1, $0) })
        let nodes = store.roadmap.nodes.filter { showProposed || !$0.isProposed }
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let links = store.roadmap.links.filter { (showProposed || !$0.isProposed) && byID[$0.from] != nil && byID[$0.to] != nil }

        // Events placed in their chapter, in story order within it.
        var perChapter: [Int: [RoadNode]] = [:]
        for n in nodes where n.kind == .event {
            guard let t = RoadmapChecker.time(n, idx) else { continue }
            perChapter[min(max(Int(t), 0), max(paths.count - 1, 0)), default: []].append(n)
        }
        for k in perChapter.keys { perChapter[k]!.sort { (RoadmapChecker.time($0, idx) ?? 0) < (RoadmapChecker.time($1, idx) ?? 0) } }

        let base = 44 * zoom, perEvent = 26 * zoom
        var x: CGFloat = 0
        for (i, p) in paths.enumerated() {
            let w = max(base, CGFloat(perChapter[i]?.count ?? 0) * perEvent + 12 * zoom)
            columns.append(Column(index: i, x: x, width: w, title: store.displayName(p)))
            for (k, n) in (perChapter[i] ?? []).enumerated() {
                let count = CGFloat(perChapter[i]!.count)
                events.append(Event(node: n, x: x + w * (CGFloat(k) + 0.5) / count, chapter: i))
            }
            x += w
        }
        width = max(x, 400)
        let ex = Dictionary(events.map { ($0.node.id, $0.x) }, uniquingKeysWith: { a, _ in a })

        // Event labels: greedy rows so they don't overlap.
        var rowEnd: [CGFloat] = []
        for e in events {
            let w = CGFloat(min(e.node.title.count, 28)) * 6.2 + 14
            if let r = rowEnd.firstIndex(where: { $0 < e.x - 4 }) { rowEnd[r] = e.x + w; labelRow[e.node.id] = r }
            else if rowEnd.count < 6 { rowEnd.append(e.x + w); labelRow[e.node.id] = rowEnd.count - 1 }
            else { labelRow[e.node.id] = -1 }   // too crowded: dot only, the title shows on hover
        }
        labelRows = max(rowEnd.count, 1)

        // Lanes: an entity takes part in an event through involves / at / uses wires (either direction).
        var part: [String: [String]] = [:]
        for l in links where [.involves, .at, .uses].contains(l.kind) {
            if ex[l.to] != nil { part[l.from, default: []].append(l.to) }
            else if ex[l.from] != nil { part[l.to, default: []].append(l.from) }
        }
        // Deaths: an event that sets someone's status to dead/gone ends their lane.
        var endAt: [String: CGFloat] = [:]
        for e in events {
            for s in e.node.states ?? [] where s.key.lowercased() == "status" {
                let v = s.value.lowercased()
                if ["dead", "died", "killed", "gone", "missing", "destroyed"].contains(where: v.contains) { endAt[s.entity] = min(endAt[s.entity] ?? .infinity, e.x) }
            }
        }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        for kind in [RoadNodeKind.character, .place, .item, .lore] where kinds.contains(kind) {
            var ls: [Lane] = []
            for n in nodes where n.kind == kind {
                if !q.isEmpty && !n.names.contains(where: { $0.lowercased().contains(q) }) { continue }
                let dots = Array(Set(part[n.id] ?? [])).compactMap { id in ex[id].map { (x: $0, event: id) } }.sorted { $0.x < $1.x }
                guard let first = dots.first else { continue }
                let ended = endAt[n.id] != nil
                ls.append(Lane(node: n, dots: dots, start: first.x, end: endAt[n.id] ?? dots.last!.x, ended: ended))
            }
            ls.sort { $0.dots.count != $1.dots.count ? $0.dots.count > $1.dots.count : $0.start < $1.start }
            if !ls.isEmpty { lanes.append((kind, ls)) }
        }

        // Threads: planted → paid off.
        if kinds.contains(.thread) {
            for n in nodes where n.kind == .thread {
                if !q.isEmpty && !n.names.contains(where: { $0.lowercased().contains(q) }) { continue }
                let planted = links.filter { $0.kind == .plants && $0.to == n.id }.compactMap { ex[$0.from] }.min()
                let paid = links.filter { $0.kind == .paysOff && $0.from == n.id }.compactMap { ex[$0.to] }.max()
                let chapterX = n.chapter.flatMap { idx[$0] }.flatMap { i in columns.indices.contains(i) ? columns[i].x + 6 : nil }
                guard let from = planted ?? chapterX else { continue }
                spans.append(Span(node: n, from: from, to: paid ?? width - 8, open: paid == nil))
            }
            spans.sort { $0.from < $1.from }
        }
    }

    var storyH: CGFloat { CGFloat(labelRows) * Self.labelH + 26 }
    var lanesTop: CGFloat { Self.rulerH + storyH + 8 }
    /// Lane rows in order, with a section header row before each kind.
    var rows: [(title: String, node: RoadNode?, isHeader: Bool)] {
        var out: [(String, RoadNode?, Bool)] = []
        for (kind, ls) in lanes {
            out.append((kind.label + "s", nil, true))
            out += ls.map { ($0.node.title, $0.node, false) }
        }
        if !spans.isEmpty {
            out.append(("Setups & threads", nil, true))
            out += spans.map { ($0.node.title, $0.node, false) }
        }
        return out
    }
    var height: CGFloat { lanesTop + CGFloat(rows.count) * Self.laneH + 20 }

    func color(_ k: RoadNodeKind) -> Color {
        switch k {
        case .character: return Color(hex: 0x4FC1FF)
        case .place: return Color(hex: 0x89D185)
        case .item: return Color(hex: 0xD18616)
        case .lore: return Color(hex: 0xC586C0)
        case .thread: return Color(hex: 0xE2C08D)
        case .event: return Color(hex: 0xE8E8E8)
        }
    }
}

struct RoadmapTimeline: View {
    @EnvironmentObject var store: ProjectStore
    @AppStorage("timelineZoom") private var zoom = 1.0
    @AppStorage("timelineKinds") private var kindsRaw = "character,place,thread"
    @State private var showProposed = true
    @State private var query = ""
    @State private var hover: String?

    var kinds: Set<RoadNodeKind> { Set(kindsRaw.split(separator: ",").compactMap { RoadNodeKind(rawValue: String($0)) }) }
    func toggle(_ k: RoadNodeKind) {
        var s = kinds
        if s.contains(k) { s.remove(k) } else { s.insert(k) }
        kindsRaw = s.map(\.rawValue).sorted().joined(separator: ",")
    }

    var body: some View {
        let lay = TimelineLayout(store: store, zoom: zoom, kinds: kinds, showProposed: showProposed, query: query)
        VStack(spacing: 0) {
            toolbar
            if lay.events.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 40)).foregroundStyle(Theme.dim)
                    Text("No events on the roadmap yet").font(.system(size: 15, weight: .semibold))
                    Text("Events appear here once chapters are mapped — select a passage and press ⌘⇧M, or let Claude map them.")
                        .font(Theme.ui).foregroundStyle(Theme.dim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        laneTitles(lay).frame(width: 170)
                        Rectangle().fill(Theme.border).frame(width: 1, height: lay.height)
                        ScrollView(.horizontal) {
                            chart(lay).frame(width: lay.width + 220, height: lay.height)
                        }
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let id = store.roadSelection, store.roadmap.node(id) != nil {
                        RoadInspector(nodeID: id).frame(width: 300).padding(8)
                    }
                }
            }
        }
        .background(Color(hex: 0x1A1A1A))
    }

    var toolbar: some View {
        HStack(spacing: 10) {
            RoadmapStylePicker()
            Divider().frame(height: 14)
            ForEach([RoadNodeKind.character, .place, .item, .lore, .thread]) { k in
                Toggle(isOn: Binding(get: { kinds.contains(k) }, set: { _ in toggle(k) })) {
                    Label(k == .thread ? "Threads" : k.label + "s", systemImage: k.icon)
                }
                .toggleStyle(.button).buttonStyle(.borderless).controlSize(.small)
            }
            Toggle("Proposals", isOn: $showProposed).toggleStyle(.checkbox).help("Show Claude's proposals that aren't settled yet (dashed)")
            Spacer()
            TextField("Filter lanes", text: $query).textFieldStyle(.roundedBorder).frame(width: 140)
            Button { zoom = max(0.4, zoom / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }.buttonStyle(.plain)
            Text("\(Int(zoom * 100))%").monospacedDigit().frame(width: 40)
            Button { zoom = min(4, zoom * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }.buttonStyle(.plain)
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Theme.tabBG)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    func laneTitles(_ lay: TimelineLayout) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: TimelineLayout.rulerH)
            Text("Story").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                .frame(height: lay.storyH, alignment: .top).padding(.top, 4).padding(.leading, 12)
            Color.clear.frame(height: 8)
            ForEach(Array(lay.rows.enumerated()), id: \.offset) { _, r in
                Group {
                    if r.isHeader {
                        Text(r.title.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.dim)
                    } else if let n = r.node {
                        Button { store.roadSelection = n.id } label: {
                            HStack(spacing: 5) {
                                Circle().fill(lay.color(n.kind)).frame(width: 7, height: 7)
                                Text(r.title).font(.system(size: 12)).lineLimit(1)
                                    .foregroundStyle(store.roadSelection == n.id ? .white : Theme.text)
                            }
                        }.buttonStyle(.plain)
                    }
                }
                .frame(height: TimelineLayout.laneH, alignment: .leading).padding(.leading, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func chart(_ lay: TimelineLayout) -> some View {
        let sel = store.roadSelection
        let laneY: [String: CGFloat] = Dictionary(lay.rows.enumerated().compactMap { i, r in
            r.node.map { ($0.id, lay.lanesTop + CGFloat(i) * TimelineLayout.laneH + TimelineLayout.laneH / 2) }
        }, uniquingKeysWith: { a, _ in a })
        let storyY = TimelineLayout.rulerH + 12
        return Canvas { ctx, size in
            // Chapter columns and ruler.
            for c in lay.columns {
                if c.index % 2 == 1 { ctx.fill(Path(CGRect(x: c.x, y: 0, width: c.width, height: size.height)), with: .color(.white.opacity(0.018))) }
                ctx.stroke(Path { $0.move(to: CGPoint(x: c.x, y: 0)); $0.addLine(to: CGPoint(x: c.x, y: size.height)) }, with: .color(.white.opacity(0.05)))
                let label = c.width > 70 ? "\(c.index + 1) · \(c.title)" : "\(c.index + 1)"
                ctx.draw(Text(label).font(.system(size: 10)).foregroundColor(Theme.dim), in: CGRect(x: c.x + 4, y: 7, width: c.width - 6, height: 14))
            }
            ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: TimelineLayout.rulerH)); $0.addLine(to: CGPoint(x: size.width, y: TimelineLayout.rulerH)) }, with: .color(Theme.border))
            // Lane guides.
            for (i, r) in lay.rows.enumerated() where !r.isHeader {
                let y = lay.lanesTop + CGFloat(i) * TimelineLayout.laneH + TimelineLayout.laneH / 2
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) }, with: .color(.white.opacity(0.035)))
            }
            // Participation: vertical connector per event through all its dots.
            var eventDots: [String: [CGFloat]] = [:]
            for (_, ls) in lay.lanes { for l in ls { for d in l.dots { if let y = laneY[l.node.id] { eventDots[d.event, default: []].append(y) } } } }
            for e in lay.events {
                guard let ys = eventDots[e.node.id], let maxY = ys.max() else { continue }
                let on = sel == e.node.id || hover == e.node.id
                ctx.stroke(Path { $0.move(to: CGPoint(x: e.x, y: storyY + 4)); $0.addLine(to: CGPoint(x: e.x, y: maxY)) },
                           with: .color(.white.opacity(on ? 0.5 : 0.09)), lineWidth: on ? 1.5 : 1)
            }
            // Entity lanes: a bar from first to last appearance (or death), dots where they take part.
            for (kind, ls) in lay.lanes {
                let col = lay.color(kind)
                for l in ls {
                    guard let y = laneY[l.node.id] else { continue }
                    let bar = CGRect(x: l.start, y: y - 2, width: max(l.end - l.start, 1), height: 4)
                    ctx.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(col.opacity(sel == l.node.id ? 0.55 : 0.25)))
                    for d in l.dots {
                        let on = sel == d.event || hover == d.event || sel == l.node.id
                        let r: CGFloat = on ? 5.5 : 4
                        ctx.fill(Path(ellipseIn: CGRect(x: d.x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(col))
                    }
                    if l.ended { ctx.draw(Text("†").font(.system(size: 13, weight: .bold)).foregroundColor(Theme.strike), at: CGPoint(x: l.end + 9, y: y)) }
                }
            }
            // Threads.
            for s in lay.spans {
                guard let y = laneY[s.node.id] else { continue }
                let col = lay.color(.thread)
                var p = Path(); p.move(to: CGPoint(x: s.from, y: y)); p.addLine(to: CGPoint(x: s.to, y: y))
                ctx.stroke(p, with: .color(col.opacity(sel == s.node.id ? 1 : 0.7)), style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: s.open ? [6, 5] : []))
                ctx.fill(Path(ellipseIn: CGRect(x: s.from - 4, y: y - 4, width: 8, height: 8)), with: .color(col))
                if !s.open { ctx.fill(Path(CGRect(x: s.to - 4, y: y - 4, width: 8, height: 8)), with: .color(col)) }
            }
            // Story lane: every event, with its title.
            ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: storyY)); $0.addLine(to: CGPoint(x: size.width, y: storyY)) }, with: .color(.white.opacity(0.15)))
            for e in lay.events {
                let on = sel == e.node.id || hover == e.node.id
                let r: CGFloat = on ? 6 : 4.5
                let dot = Path(ellipseIn: CGRect(x: e.x - r, y: storyY - r, width: r * 2, height: r * 2))
                if e.node.isProposed { ctx.stroke(dot, with: .color(Theme.note), style: StrokeStyle(lineWidth: 1.5, dash: [2, 2])) }
                else { ctx.fill(dot, with: .color(on ? Theme.accent : .white.opacity(0.85))) }
                if let row = lay.labelRow[e.node.id], row >= 0 {
                    let t = e.node.title.count > 28 ? String(e.node.title.prefix(27)) + "…" : e.node.title
                    let y = storyY + 10 + CGFloat(row) * TimelineLayout.labelH
                    if row > 0 { ctx.stroke(Path { $0.move(to: CGPoint(x: e.x, y: storyY + r)); $0.addLine(to: CGPoint(x: e.x, y: y + 2)) }, with: .color(.white.opacity(0.12))) }
                    ctx.draw(Text(t).font(.system(size: 11, weight: on ? .semibold : .regular))
                                .foregroundColor(e.node.isProposed ? Theme.note : (on ? .white : Theme.text)),
                             at: CGPoint(x: e.x + 3, y: y + 7), anchor: .leading)
                }
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active(let p) = phase { hover = hit(p, lay, laneY: laneY, storyY: storyY) } else { hover = nil }
        }
        .gesture(SpatialTapGesture(count: 2).onEnded { v in
            if let id = hit(v.location, lay, laneY: laneY, storyY: storyY), let n = store.roadmap.node(id) { store.jumpToPassage(n) }
        })
        .simultaneousGesture(SpatialTapGesture().onEnded { v in
            store.roadSelection = hit(v.location, lay, laneY: laneY, storyY: storyY, lanesToo: true)
        })
        .help(hover.flatMap { store.roadmap.node($0) }.map { n in
            [n.title, n.summary, n.chapter.map { "Chapter: " + store.displayName($0) }, "Double-click to open the passage"]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        } ?? "")
    }

    /// The event under the pointer (story lane or a participation dot); with `lanesToo`, a lane or thread bar too.
    func hit(_ p: CGPoint, _ lay: TimelineLayout, laneY: [String: CGFloat], storyY: CGFloat, lanesToo: Bool = false) -> String? {
        let near = lay.events.min { abs($0.x - p.x) < abs($1.x - p.x) }
        if let e = near, abs(e.x - p.x) < 8 {
            if abs(p.y - storyY) < 9 { return e.node.id }
            if let row = lay.labelRow[e.node.id], row >= 0 {
                let y = storyY + 10 + CGFloat(row) * TimelineLayout.labelH
                if p.y >= y - 2 && p.y <= y + TimelineLayout.labelH { return e.node.id }
            }
        }
        // Labels extend to the right of their dot.
        for e in lay.events {
            guard let row = lay.labelRow[e.node.id], row >= 0 else { continue }
            let y = storyY + 10 + CGFloat(row) * TimelineLayout.labelH
            let w = CGFloat(min(e.node.title.count, 28)) * 6.2 + 6
            if p.y >= y && p.y <= y + TimelineLayout.labelH && p.x >= e.x && p.x <= e.x + w { return e.node.id }
        }
        for (_, ls) in lay.lanes {
            for l in ls {
                guard let y = laneY[l.node.id], abs(p.y - y) < TimelineLayout.laneH / 2 else { continue }
                if let d = l.dots.first(where: { abs($0.x - p.x) < 7 }) { return d.event }
                if lanesToo { return l.node.id }
            }
        }
        if lanesToo, let s = lay.spans.first(where: { laneY[$0.node.id].map { abs(p.y - $0) < TimelineLayout.laneH / 2 } ?? false }) { return s.node.id }
        return nil
    }
}
