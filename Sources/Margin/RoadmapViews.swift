import SwiftUI
import AppKit

// MARK: - Colours (ComfyUI-like: muted node headers, bright wires)

extension RoadNodeKind {
    var color: Color {
        switch self {
        case .event: return Color(hex: 0x2F5E8C)
        case .thread: return Color(hex: 0x6B3F7A)
        case .character: return Color(hex: 0x2E6B4F)
        case .place: return Color(hex: 0x7A6A2E)
        case .item: return Color(hex: 0x7A3E3E)
        case .lore: return Color(hex: 0x4A4A6A)
        }
    }
}

extension RoadLinkKind {
    var color: Color {
        switch self {
        case .causes: return Color(hex: 0xFFA94D)
        case .enables: return Color(hex: 0xE2C08D)
        case .prevents: return Color(hex: 0xF14C4C)
        case .plants: return Color(hex: 0xC586C0)
        case .paysOff: return Color(hex: 0xFF7EB6)
        case .involves: return Color(hex: 0x4FC1FF)
        case .at: return Color(hex: 0x89D185)
        case .uses: return Color(hex: 0x4EC9B0)
        }
    }
    var isCast: Bool { [.involves, .at, .uses].contains(self) }
    /// What a wire dragged from this socket into empty space should create.
    var newTargetKind: RoadNodeKind { self == .plants ? .thread : .event }
}

extension RoadIssue.Severity {
    var color: Color { self == .error ? Theme.strike : (self == .warning ? Theme.similar : Theme.dim) }
    var icon: String { self == .error ? "exclamationmark.octagon.fill" : (self == .warning ? "exclamationmark.triangle.fill" : "info.circle") }
}

struct RoadViewport { var offset: CGSize; var scale: CGFloat }

// MARK: - Canvas

struct RoadmapCanvas: View {
    @EnvironmentObject var store: ProjectStore
    @State private var offset: CGSize = .zero
    @State private var scale: CGFloat = 0.9
    @State private var panStart: CGSize?
    @State private var zoomStart: CGFloat?
    @State private var dragStart: [String: CGPoint] = [:]
    @State private var wire: PendingWire?
    @State private var size: CGSize = .zero
    @State private var frameInWindow: CGRect = .zero
    @State private var monitor: Any?
    @State private var castWires = true
    @State private var confirmTidy = false

    struct PendingWire { var from: String; var socket: Int; var to: CGPoint }

    func toCanvas(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - offset.width) / scale, y: (p.y - offset.height) / scale) }
    func toScreen(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale + offset.width, y: p.y * scale + offset.height) }
    func rect(_ n: RoadNode) -> CGRect { CGRect(x: n.x ?? 0, y: n.y ?? 0, width: RoadLayout.width, height: RoadLayout.height(n)) }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    background
                    nodesLayer
                    columnHeader.allowsHitTesting(false)
                    if store.roadmap.nodes.isEmpty { emptyState }
                }
                .coordinateSpace(name: "road")
                .clipped()
                .overlay(alignment: .topTrailing) {
                    if let id = store.roadSelection, store.roadmap.node(id) != nil {
                        RoadInspector(nodeID: id).frame(width: 300).padding(.top, 30).padding(.trailing, 8).padding(.bottom, 8)
                    }
                }
                .onAppear {
                    size = geo.size; frameInWindow = geo.frame(in: .global)
                    restoreViewport(); installMonitor()
                    if let f = store.roadFocus { center(on: f.node) }
                }
                .onChange(of: geo.size) { _, s in size = s; frameInWindow = geo.frame(in: .global) }
                .onDisappear { store.roadViewport = RoadViewport(offset: offset, scale: scale); removeMonitor() }
            }
        }
        .background(Color(hex: 0x1A1A1A))
        .onChange(of: store.roadFocus) { _, f in if let f { center(on: f.node) } }
        .confirmationDialog("Re-arrange every node by chapter?", isPresented: $confirmTidy) {
            Button("Tidy layout") { store.tidyRoadmap() }
        } message: { Text("Your own arrangement is replaced. A copy of the roadmap is kept in history.") }
    }

    // MARK: Toolbar

    var toolbar: some View {
        HStack(spacing: 10) {
            RoadmapStylePicker()
            Divider().frame(height: 14)
            Menu {
                ForEach(RoadNodeKind.allCases) { k in Button { addNode(k, at: nil) } label: { Label(k.label, systemImage: k.icon) } }
            } label: { Label("Add node", systemImage: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
            Toggle("Cast wires", isOn: $castWires).toggleStyle(.checkbox)
                .help("Show wires from characters, places, items and lore. Off: only for the selected node.")
            Button("Tidy") { confirmTidy = true }.buttonStyle(.plain).foregroundStyle(Theme.rule)
            Spacer()
            if store.roadProposalCount > 0 {
                Button { store.roadReviewOpen = true } label: { Label("Review \(store.roadProposalCount) from Claude", systemImage: "rectangle.stack.badge.person.crop") }
                    .buttonStyle(.plain).foregroundStyle(Theme.note).help("Settle each proposal: add, merge into an existing node, or leave out — with your thoughts for Claude.")
                Button("Accept all") { store.acceptAllRoadProposals() }.buttonStyle(.plain).foregroundStyle(Theme.good)
                Button("Reject all") { store.rejectAllRoadProposals() }.buttonStyle(.plain).foregroundStyle(Theme.strike)
                Divider().frame(height: 14)
            }
            Button { zoom(to: scale / 1.25, around: CGPoint(x: size.width / 2, y: size.height / 2)) } label: { Image(systemName: "minus.magnifyingglass") }.buttonStyle(.plain)
            Text("\(Int(scale * 100))%").monospacedDigit().frame(width: 40)
            Button { zoom(to: scale * 1.25, around: CGPoint(x: size.width / 2, y: size.height / 2)) } label: { Image(systemName: "plus.magnifyingglass") }.buttonStyle(.plain)
            Button("Fit") { fitAll() }.buttonStyle(.plain).foregroundStyle(Theme.rule)
            Button("Latest") { showLatest() }.buttonStyle(.plain).foregroundStyle(Theme.rule)
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Theme.tabBG)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 40)).foregroundStyle(Theme.dim)
            Text("The roadmap is empty").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
            Text("Select a passage in a chapter and press ⌘⇧M, add nodes from the toolbar,\nor let Claude map your chapters: Proofread › Send Open Items to Claude Inbox (⌘⇧I).")
                .multilineTextAlignment(.center).font(Theme.ui).foregroundStyle(Theme.dim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    // MARK: Background: grid, chapter columns, wires

    var background: some View {
        Canvas { ctx, sz in
            drawGrid(ctx, sz)
            drawColumns(ctx, sz)
            drawWires(ctx)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("road"))
            .onChanged { v in
                if panStart == nil { panStart = offset }
                offset = CGSize(width: panStart!.width + v.translation.width, height: panStart!.height + v.translation.height)
            }
            .onEnded { _ in panStart = nil })
        .simultaneousGesture(MagnifyGesture()
            .onChanged { v in
                if zoomStart == nil { zoomStart = scale }
                zoom(to: zoomStart! * v.magnification, around: v.startLocation)
            }
            .onEnded { _ in zoomStart = nil })
        .onTapGesture { store.roadSelection = nil }
        .contextMenu {
            ForEach(RoadNodeKind.allCases) { k in Button("Add \(k.label.lowercased()) here") { addNode(k, at: nil) } }
        }
    }

    func drawGrid(_ ctx: GraphicsContext, _ sz: CGSize) {
        for (step, color) in [(20.0, Color(hex: 0x212121)), (100.0, Color(hex: 0x272727))] {
            let s = step * scale
            guard s >= 6 else { continue }
            var path = Path()
            var x = offset.width.truncatingRemainder(dividingBy: s); if x < 0 { x += s }
            while x < sz.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: sz.height)); x += s }
            var y = offset.height.truncatingRemainder(dividingBy: s); if y < 0 { y += s }
            while y < sz.height { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: sz.width, y: y)); y += s }
            ctx.stroke(path, with: .color(color), lineWidth: 1)
        }
    }

    func drawColumns(_ ctx: GraphicsContext, _ sz: CGSize) {
        let gap = (RoadLayout.column - RoadLayout.width) / 2
        var path = Path()
        for i in 0...max(store.chapters.count, 1) {
            let x = toScreen(CGPoint(x: Double(i) * RoadLayout.column - gap, y: 0)).x
            if x >= 0 && x <= sz.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: sz.height)) }
        }
        ctx.stroke(path, with: .color(Color.white.opacity(0.05)), style: StrokeStyle(lineWidth: 1, dash: [4, 6]))
        // A faint line at y = 0 separates the cast band (above) from the story band (below).
        let y0 = toScreen(.zero).y - 15 * scale
        if y0 > 0 && y0 < sz.height {
            var l = Path(); l.move(to: CGPoint(x: 0, y: y0)); l.addLine(to: CGPoint(x: sz.width, y: y0))
            ctx.stroke(l, with: .color(Color.white.opacity(0.08)), lineWidth: 1)
        }
    }

    var columnHeader: some View {
        Canvas { ctx, sz in
            ctx.fill(Path(CGRect(x: 0, y: 0, width: sz.width, height: 22)), with: .color(Color(hex: 0x1A1A1A).opacity(0.92)))
            let shelfX = store.roadmap.nodes.compactMap(\.x).filter { $0 < -RoadLayout.shelfGap / 2 }
            if let lo = shelfX.min(), let hi = shelfX.max() {
                let a = toScreen(CGPoint(x: lo, y: 0)).x, b = toScreen(CGPoint(x: hi + RoadLayout.width, y: 0)).x
                if b > 0 && a < sz.width {
                    ctx.draw(Text("Cast, world & setups not tied to a chapter yet").font(.system(size: 11, weight: .medium)).foregroundColor(Theme.note),
                             at: CGPoint(x: min(max((a + b) / 2, 140), sz.width - 140, toScreen(.zero).x - 200), y: 11))
                }
            }
            let every = max(1, Int((110 / (RoadLayout.column * scale)).rounded(.up)))
            for (i, c) in store.chapters.enumerated() where i % every == 0 {
                let x = toScreen(CGPoint(x: Double(i) * RoadLayout.column + RoadLayout.width / 2, y: 0)).x
                guard x > -150 && x < sz.width + 150 else { continue }
                let active = c.path == lastChapterTab
                ctx.draw(Text(c.name).font(.system(size: 11, weight: active ? .bold : .regular)).foregroundColor(active ? .white : Theme.dim),
                         at: CGPoint(x: x, y: 11))
            }
        }
        .frame(height: 22)
    }

    /// The chapter the author was last looking at (highlighted in the column header).
    var lastChapterTab: String? { store.openTabs.last { !store.isVirtual($0) } }

    func drawWires(_ ctx: GraphicsContext) {
        let byID = Dictionary(store.roadmap.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let sel = store.roadSelection
        let width = min(4, max(1, 2.2 * scale))
        for l in store.roadmap.links {
            guard let a = byID[l.from], let b = byID[l.to],
                  let oi = RoadLayout.outputIndex(a, l.kind), let ii = RoadLayout.inputIndex(b, l.kind) else { continue }
            let touches = sel == l.from || sel == l.to
            if l.kind.isCast && !castWires && !touches { continue }
            let p0 = toScreen(RoadLayout.outputPoint(a, oi)), p3 = toScreen(RoadLayout.inputPoint(b, ii))
            let alpha: Double = sel == nil ? (l.kind.isCast ? 0.45 : 0.9) : (touches ? 1 : 0.15)
            ctx.stroke(bezier(p0, p3), with: .color(l.kind.color.opacity(alpha)),
                       style: StrokeStyle(lineWidth: touches ? width * 1.5 : width, lineCap: .round, dash: l.isProposed ? [6, 4] : []))
        }
        if let w = wire, let a = byID[w.from] {
            let k = a.kind.outputs[w.socket].kinds[0]
            ctx.stroke(bezier(toScreen(RoadLayout.outputPoint(a, w.socket)), toScreen(w.to)), with: .color(k.color),
                       style: StrokeStyle(lineWidth: width, lineCap: .round, dash: [4, 3]))
        }
    }

    func bezier(_ p0: CGPoint, _ p3: CGPoint) -> Path {
        let dx = max(50 * scale, abs(p3.x - p0.x) * 0.5)
        var p = Path()
        p.move(to: p0)
        p.addCurve(to: p3, control1: CGPoint(x: p0.x + dx, y: p0.y), control2: CGPoint(x: p3.x - dx, y: p3.y))
        return p
    }

    // MARK: Nodes

    var nodesLayer: some View {
        let visible = CGRect(origin: toCanvas(.zero), size: CGSize(width: size.width / scale, height: size.height / scale)).insetBy(dx: -300, dy: -300)
        let nodes = store.roadmap.nodes.filter { visible.intersects(rect($0)) }
        let worst = Dictionary(store.roadIssues.flatMap { i in i.nodes.prefix(1).map { ($0, i.severity) } }, uniquingKeysWith: { max($0, $1) })
        let connectedIn = Set(store.roadmap.links.compactMap { l in store.roadmap.node(l.to).flatMap { RoadLayout.inputIndex($0, l.kind) }.map { "\(l.to)#\($0)" } })
        let connectedOut = Set(store.roadmap.links.compactMap { l in store.roadmap.node(l.from).flatMap { RoadLayout.outputIndex($0, l.kind) }.map { "\(l.from)#\($0)" } })
        return ZStack(alignment: .topLeading) {
            ForEach(nodes) { n in
                RoadNodeView(node: n,
                             selected: store.roadSelection == n.id,
                             issue: worst[n.id],
                             states: stateLines(n),
                             footer: footer(n),
                             connectedIn: Set((0..<n.kind.inputs.count).filter { connectedIn.contains("\(n.id)#\($0)") }),
                             connectedOut: Set((0..<n.kind.outputs.count).filter { connectedOut.contains("\(n.id)#\($0)") }),
                             onWire: { i, loc in wire = PendingWire(from: n.id, socket: i, to: toCanvas(loc)) },
                             onWireEnd: { i, loc in finishWire(from: n, socket: i, at: toCanvas(loc)) })
                    .offset(x: n.x ?? 0, y: n.y ?? 0)
                    .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("road"))
                        .onChanged { v in
                            if dragStart[n.id] == nil { dragStart[n.id] = CGPoint(x: n.x ?? 0, y: n.y ?? 0); store.roadSelection = n.id }
                            let s = dragStart[n.id]!
                            store.moveRoadNode(n.id, to: CGPoint(x: s.x + v.translation.width / scale, y: s.y + v.translation.height / scale), persist: false)
                        }
                        .onEnded { v in
                            if let s = dragStart[n.id] {
                                store.moveRoadNode(n.id, to: CGPoint(x: s.x + v.translation.width / scale, y: s.y + v.translation.height / scale), persist: true)
                            }
                            dragStart[n.id] = nil
                        })
                    .onTapGesture(count: 2) { store.jumpToPassage(n) }
                    .onTapGesture { store.roadSelection = n.id }
                    .contextMenu { nodeMenu(n) }
            }
        }
        .scaleEffect(scale, anchor: .topLeading)
        .offset(offset)
    }

    @ViewBuilder func nodeMenu(_ n: RoadNode) -> some View {
        if n.isProposed {
            Button("Accept") { store.acceptRoadNode(n.id) }
            Button("Reject") { store.rejectRoadNode(n.id) }
            Divider()
        }
        if n.chapter != nil { Button("Go to passage") { store.jumpToPassage(n) } }
        Button("Delete node", role: .destructive) { store.deleteRoadNode(n.id) }
    }

    func stateLines(_ n: RoadNode) -> [String] {
        (n.states ?? []).prefix(3).map { "⇒ \(store.roadmap.node($0.entity)?.title ?? $0.entity).\($0.key) = \($0.value)" }
    }

    func footer(_ n: RoadNode) -> String {
        var parts: [String] = []
        if n.kind.isEntity {
            let m = store.roadMentions[n.id] ?? [:]
            if let s = n.status, !s.isEmpty { parts.append(s) }
            parts.append(m.isEmpty ? "not found in text" : "in \(m.count) ch.")
        } else {
            parts.append(n.chapter.map { store.displayName($0) } ?? "no chapter")
            if let t = n.storyTime, !t.isEmpty { parts.append(t) }
            if n.kind == .thread { parts.append(n.status ?? "open") }
        }
        return parts.joined(separator: " · ")
    }

    func finishWire(from a: RoadNode, socket: Int, at p: CGPoint) {
        defer { wire = nil }
        let kinds = a.kind.outputs[socket].kinds
        if let target = store.roadmap.nodes.last(where: { $0.id != a.id && rect($0).insetBy(dx: -8, dy: -8).contains(p) }) {
            guard let k = a.kind.defaultLink(to: target.kind), kinds.contains(k) else {
                store.toast = "“\(a.kind.outputs[socket].name)” can't plug into a \(target.kind.label.lowercased())."
                return
            }
            store.connect(a.id, target.id, kind: k)
        } else {
            // Dropped on empty canvas: create the node this socket leads to, like ComfyUI's quick-add.
            let k = kinds[0]
            let newKind = k.newTargetKind
            let id = store.addRoadNode(newKind, title: newKind == .thread ? "New setup" : "New event",
                                       chapter: a.kind.isEntity ? nil : a.chapter, at: CGPoint(x: p.x, y: p.y - 20))
            store.connect(a.id, id, kind: k)
        }
    }

    func addNode(_ k: RoadNodeKind, at p: CGPoint?) {
        let c = toCanvas(CGPoint(x: size.width / 2 - 115 * scale, y: size.height / 2))
        let chapter = k.isEntity ? nil : lastChapterTab.flatMap { t in store.chapters.contains { $0.path == t } ? t : nil }
        store.addRoadNode(k, title: "New \(k.label.lowercased())", chapter: chapter, at: p ?? c)
    }

    // MARK: Viewport

    func zoom(to s: CGFloat, around screen: CGPoint) {
        let ns = min(2.0, max(0.12, s))
        let c = toCanvas(screen)
        scale = ns
        offset = CGSize(width: screen.x - c.x * ns, height: screen.y - c.y * ns)
    }

    func center(on id: String) {
        guard let n = store.roadmap.node(id), size.width > 0 else { return }
        if scale < 0.5 { scale = 0.8 }
        let r = rect(n)
        let w = size.width - (store.roadSelection != nil ? 316 : 0)
        offset = CGSize(width: w / 2 - r.midX * scale, height: size.height / 2 - r.midY * scale)
    }

    func fit(_ nodes: [RoadNode], maxScale: CGFloat) {
        guard let first = nodes.first, size.width > 0 else { return }
        let b = nodes.dropFirst().reduce(rect(first)) { $0.union(rect($1)) }.insetBy(dx: -60, dy: -60)
        scale = min(maxScale, max(0.12, min(size.width / b.width, (size.height - 22) / b.height)))
        offset = CGSize(width: size.width / 2 - b.midX * scale, height: (size.height + 22) / 2 - b.midY * scale)
    }

    func fitAll() { fit(store.roadmap.nodes, maxScale: 1) }

    /// Where the author is writing: the last chapters that have nodes.
    func showLatest() {
        let story = store.roadmap.nodes.filter { !$0.kind.isEntity }
        guard let maxX = story.map({ $0.x ?? 0 }).max() else { fitAll(); return }
        fit(story.filter { ($0.x ?? 0) >= maxX - RoadLayout.column * 2 }, maxScale: 0.9)
    }

    func restoreViewport() {
        if let v = store.roadViewport { offset = v.offset; scale = v.scale } else { showLatest() }
    }

    // Trackpad: two-finger scroll pans, pinch zooms. Mouse wheel or ⌘-scroll zooms around the pointer.
    func installMonitor() {
        removeMonitor()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            guard store.activePath == ProjectStore.roadmapTab, let h = e.window?.contentView?.bounds.height else { return e }
            let p = CGPoint(x: e.locationInWindow.x, y: h - e.locationInWindow.y)
            guard frameInWindow.contains(p) else { return e }
            let local = CGPoint(x: p.x - frameInWindow.minX, y: p.y - frameInWindow.minY)
            if store.roadSelection != nil && local.x > size.width - 316 { return e }   // over the inspector
            if e.modifierFlags.contains(.command) || !e.hasPreciseScrollingDeltas {
                zoom(to: scale * exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.01 : 0.08)), around: local)
            } else {
                offset = CGSize(width: offset.width + e.scrollingDeltaX, height: offset.height + e.scrollingDeltaY)
            }
            return nil
        }
    }

    func removeMonitor() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }
}

// MARK: - Node

struct RoadNodeView: View {
    let node: RoadNode
    let selected: Bool
    let issue: RoadIssue.Severity?
    let states: [String]
    let footer: String
    let connectedIn: Set<Int>
    let connectedOut: Set<Int>
    var onWire: (Int, CGPoint) -> Void
    var onWireEnd: (Int, CGPoint) -> Void

    var body: some View {
        let ins = node.kind.inputs, outs = node.kind.outputs
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(spacing: 0) {
                ForEach(0..<max(ins.count, outs.count), id: \.self) { i in
                    HStack(spacing: 5) {
                        if i < ins.count {
                            socket(ins[i].kinds[0].color, filled: connectedIn.contains(i)).offset(x: -5)
                            Text(ins[i].name).foregroundStyle(Theme.dim)
                        }
                        Spacer(minLength: 0)
                        if i < outs.count {
                            Text(outs[i].name).foregroundStyle(Theme.dim)
                            socket(outs[i].kinds[0].color, filled: connectedOut.contains(i)).offset(x: 5)
                                .frame(width: 18, height: 18).contentShape(Rectangle())
                                .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("road"))
                                    .onChanged { onWire(i, $0.location) }
                                    .onEnded { onWireEnd(i, $0.location) })
                                .help("Drag to another node, or into empty space to create one")
                                .padding(.trailing, -4)
                        }
                    }
                    .font(.system(size: 10))
                    .frame(height: RoadLayout.row)
                }
            }
            .padding(.top, 6)
            if !node.summary.isEmpty {
                Text(node.summary).font(.system(size: 10.5)).foregroundStyle(Theme.text).lineLimit(2)
                    .frame(height: 34, alignment: .topLeading).padding(.horizontal, 8)
            }
            if !states.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(states, id: \.self) { Text($0).font(.system(size: 10)).foregroundStyle(Theme.note).lineLimit(1).frame(height: 14) }
                }.padding(.horizontal, 8).padding(.bottom, 4)
            }
            Spacer(minLength: 0)
            Text(footer).font(.system(size: 9.5)).foregroundStyle(Theme.dim).lineLimit(1)
                .padding(.horizontal, 8).frame(height: 20, alignment: .center)
        }
        .frame(width: RoadLayout.width, height: RoadLayout.height(node), alignment: .top)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x353535)))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(selected ? Color.white : (node.isProposed ? Theme.note : Color.black.opacity(0.5)),
                          style: StrokeStyle(lineWidth: selected ? 2 : (node.isProposed ? 1.5 : 1), dash: node.isProposed ? [5, 3] : [])))
        .opacity(node.isProposed ? 0.88 : 1)
        .shadow(color: .black.opacity(0.45), radius: selected ? 8 : 4, y: 2)
    }

    var header: some View {
        HStack(spacing: 6) {
            Image(systemName: node.kind.icon).font(.system(size: 10))
            Text(node.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            if node.comment?.isEmpty == false { Image(systemName: "text.bubble.fill").font(.system(size: 10)).foregroundStyle(Theme.note) }
            if node.isProposed {
                Text("Claude").font(.system(size: 9, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Theme.note)).foregroundStyle(.black)
            }
            if let issue { Image(systemName: issue.icon).font(.system(size: 10)).foregroundStyle(issue.color) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(height: RoadLayout.header)
        .background(UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8).fill(node.kind.color))
    }

    func socket(_ c: Color, filled: Bool) -> some View {
        Circle().fill(filled ? c : Color(hex: 0x353535)).overlay(Circle().strokeBorder(c, lineWidth: 2)).frame(width: 10, height: 10)
    }
}

// MARK: - Inspector

struct RoadInspector: View {
    @EnvironmentObject var store: ProjectStore
    let nodeID: String

    var node: RoadNode { store.roadmap.node(nodeID) ?? RoadNode(id: nodeID, kind: .event, title: "") }

    func bind<T>(_ kp: WritableKeyPath<RoadNode, T>) -> Binding<T> {
        Binding(get: { node[keyPath: kp] }, set: { var n = node; n[keyPath: kp] = $0; store.editRoadNode(n) })
    }
    func bindText(_ kp: WritableKeyPath<RoadNode, String?>) -> Binding<String> {
        Binding(get: { node[keyPath: kp] ?? "" }, set: { var n = node; n[keyPath: kp] = $0.isEmpty ? nil : $0; store.editRoadNode(n) })
    }

    var body: some View {
        let n = node
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: n.kind.icon).foregroundStyle(n.kind.color)
                    Picker("", selection: bind(\.kind)) { ForEach(RoadNodeKind.allCases) { Text($0.label).tag($0) } }
                        .labelsHidden().controlSize(.small)
                    Spacer()
                    Button { store.roadSelection = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                }
                if n.isProposed {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Proposed by Claude").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.note)
                        if let c = n.comment, !c.isEmpty { Text(c).font(Theme.uiSmall).foregroundStyle(Theme.text).textSelection(.enabled) }
                        HStack {
                            SmallButton(title: "Accept", icon: "checkmark", prominent: true) { store.acceptRoadNode(n.id) }
                            SmallButton(title: "Reject", icon: "xmark") { store.rejectRoadNode(n.id) }
                        }
                    }.padding(8).background(RoundedRectangle(cornerRadius: 4).fill(Theme.note.opacity(0.12)))
                } else if let c = n.comment, !c.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Claude suggests").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.note)
                        Text(c).font(Theme.uiSmall).foregroundStyle(Theme.text).textSelection(.enabled)
                        Button("Dismiss") { store.clearComment(n.id) }.buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule)
                    }.padding(8).background(RoundedRectangle(cornerRadius: 4).fill(Theme.note.opacity(0.12)))
                }

                field("Title") { TextField("", text: bind(\.title)).textFieldStyle(.roundedBorder) }
                field("Summary") { TextField("What happens / what it is", text: bind(\.summary), axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...5) }

                if !n.kind.isEntity {
                    field("Chapter") {
                        Picker("", selection: bindText(\.chapter)) {
                            Text("None").tag("")
                            ForEach(store.chapters) { Text($0.name).tag($0.path) }
                        }.labelsHidden().controlSize(.small)
                    }
                    HStack {
                        field("Story time") { TextField("e.g. Day 3", text: bindText(\.storyTime)).textFieldStyle(.roundedBorder) }
                        field("Order") {
                            TextField("auto", text: Binding(get: { n.order.map { String($0) } ?? "" },
                                                            set: { var m = node; m.order = Double($0.replacingOccurrences(of: ",", with: ".")); store.editRoadNode(m) }))
                                .textFieldStyle(.roundedBorder).frame(width: 60)
                                .help("Only for flashbacks: the position on the chapter scale where this really happens (e.g. 2.5 = between chapters 3 and 4, counting from 0).")
                        }
                    }
                }
                if n.kind == .thread {
                    field("Status") {
                        Picker("", selection: Binding(get: { n.status ?? "open" }, set: { var m = node; m.status = $0; store.editRoadNode(m) })) {
                            Text("Open").tag("open"); Text("Paid off").tag("paid"); Text("Dropped on purpose").tag("dropped")
                        }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
                    }
                }
                if n.kind.isEntity {
                    field("Other names") {
                        TextField("comma-separated", text: Binding(get: { (n.aliases ?? []).joined(separator: ", ") },
                            set: { var m = node; let a = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }; m.aliases = a.isEmpty ? nil : a; store.editRoadNode(m) }))
                            .textFieldStyle(.roundedBorder)
                    }
                    field("Status at start") { TextField("e.g. alive, sealed", text: bindText(\.status)).textFieldStyle(.roundedBorder) }
                    let m = store.roadMentions[n.id] ?? [:]
                    if let first = m.keys.min(), let last = m.keys.max() {
                        Text("Named in \(m.count) chapters: first \(store.chapters[first].name), last \(store.chapters[last].name).")
                            .font(Theme.uiSmall).foregroundStyle(Theme.dim)
                    } else {
                        Text("Not found in any chapter under these names.").font(Theme.uiSmall).foregroundStyle(Theme.dim)
                    }
                }
                if n.kind == .event { statesEditor(n) }
                linksList(n)

                let issues = store.roadIssues.filter { $0.nodes.contains(n.id) }
                if !issues.isEmpty {
                    Text("CONTINUITY").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.dim)
                    ForEach(issues) { i in
                        IssueRow(issue: i).padding(.horizontal, -12)
                    }
                }

                HStack {
                    if n.chapter != nil { SmallButton(title: "Go to passage", icon: "text.magnifyingglass") { store.jumpToPassage(n) } }
                    Spacer()
                    Button(role: .destructive) { store.deleteRoadNode(n.id) } label: { Label("Delete", systemImage: "trash") }
                        .buttonStyle(.plain).foregroundStyle(Theme.strike).font(Theme.uiSmall)
                }.padding(.top, 4)
            }
            .padding(12)
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.sidebarBG))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
        .shadow(color: .black.opacity(0.5), radius: 10)
        .font(Theme.ui)
        .foregroundStyle(Theme.text)
    }

    func field<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.dim)
            c()
        }
    }

    func statesEditor(_ n: RoadNode) -> some View {
        let entities = store.roadmap.nodes.filter { $0.kind.isEntity }
        return VStack(alignment: .leading, spacing: 4) {
            Text("CHANGES").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.dim)
            ForEach(Array((n.states ?? []).enumerated()), id: \.offset) { i, s in
                HStack(spacing: 4) {
                    Picker("", selection: Binding(get: { s.entity }, set: { v in var m = node; m.states?[i].entity = v; store.editRoadNode(m) })) {
                        ForEach(entities) { Text($0.title).tag($0.id) }
                        if !entities.contains(where: { $0.id == s.entity }) { Text(s.entity).tag(s.entity) }
                    }.labelsHidden().controlSize(.small).frame(width: 90)
                    TextField("key", text: Binding(get: { s.key }, set: { v in var m = node; m.states?[i].key = v; store.editRoadNode(m) }))
                        .textFieldStyle(.roundedBorder).controlSize(.small).frame(width: 60)
                    TextField("value", text: Binding(get: { s.value }, set: { v in var m = node; m.states?[i].value = v; store.editRoadNode(m) }))
                        .textFieldStyle(.roundedBorder).controlSize(.small)
                    Button { var m = node; m.states?.remove(at: i); if m.states?.isEmpty == true { m.states = nil }; store.editRoadNode(m) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).foregroundStyle(Theme.dim)
                }
            }
            if let e = entities.first {
                Button { var m = node; m.states = (m.states ?? []) + [StateChange(entity: e.id, key: "status", value: "")]; store.editRoadNode(m) } label: {
                    Label("Add change (e.g. status = dead)", systemImage: "plus.circle")
                }.buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule)
            } else {
                Text("Add characters, places or items to record what this event changes.").font(Theme.uiSmall).foregroundStyle(Theme.dim)
            }
        }
    }

    func linksList(_ n: RoadNode) -> some View {
        let ls = store.roadmap.links(of: n.id)
        return VStack(alignment: .leading, spacing: 4) {
            Text("WIRES").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.dim)
            if ls.isEmpty { Text("Drag from an output socket (right side) to another node.").font(Theme.uiSmall).foregroundStyle(Theme.dim) }
            ForEach(ls) { l in
                let other = store.roadmap.node(l.from == n.id ? l.to : l.from)
                HStack(spacing: 4) {
                    Circle().fill(l.kind.color).frame(width: 7, height: 7)
                    Text(l.from == n.id ? "→" : "←").foregroundStyle(Theme.dim)
                    if l.kind.isCausal {
                        Picker("", selection: Binding(get: { l.kind }, set: { store.setLinkKind(l.id, $0) })) {
                            ForEach([RoadLinkKind.causes, .enables, .prevents]) { Text($0.label).tag($0) }
                        }.labelsHidden().controlSize(.mini).frame(width: 80)
                    } else {
                        Text(l.kind.label).font(Theme.uiSmall).foregroundStyle(Theme.dim)
                    }
                    Button(other?.title ?? "?") { if let o = other { store.roadSelection = o.id; store.roadFocus = RoadFocus(node: o.id) } }
                        .buttonStyle(.plain).font(Theme.uiSmall).lineLimit(1)
                    Spacer(minLength: 0)
                    if l.isProposed {
                        Button { store.acceptLink(l.id) } label: { Image(systemName: "checkmark.circle") }.buttonStyle(.plain).foregroundStyle(Theme.good).help("Accept this wire")
                    }
                    Button { store.deleteLink(l.id) } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain).foregroundStyle(Theme.dim).help("Remove this wire")
                }
            }
        }
    }
}

// MARK: - Side panel

struct RoadmapPanel: View {
    @EnvironmentObject var store: ProjectStore
    @State private var showInfo = false

    var body: some View {
        let map = store.roadmap
        let unmapped = store.unmappedChapters
        VStack(alignment: .leading, spacing: 8) {
            if let err = store.roadLoadError {
                HStack(alignment: .top) {
                    Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(Theme.strike)
                    Text(err).font(Theme.uiSmall).foregroundStyle(Theme.text).textSelection(.enabled)
                }
                SmallButton(title: "Try again", icon: "arrow.clockwise") { store.loadRoadmap() }
            }
            Text("A map of what causes what. It keeps the story consistent: Margin checks it offline, Claude extends it whenever it maps or writes chapters, and you approve every change.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim)
            SmallButton(title: "Open roadmap", icon: "point.3.connected.trianglepath.dotted", prominent: true) { store.openRoadmap() }
            Text("\(map.nodes.filter { $0.kind == .event }.count) events · \(map.nodes.filter { $0.kind == .thread }.count) setups · \(map.nodes.filter(\.kind.isEntity).count) cast & world · \(map.links.count) wires")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim)
        }.padding(12)

        let proposed = map.nodes.filter(\.isProposed)
        if store.roadProposalCount > 0 {
            SectionHeader(title: "Proposed by Claude (\(store.roadProposalCount))")
            ForEach(proposed.prefix(40)) { n in nodeRow(n, detail: n.comment) }
            let looseLinks = map.links.filter(\.isProposed).filter { l in !proposed.contains { $0.id == l.from || $0.id == l.to } }
            if !looseLinks.isEmpty {
                Text("+ \(looseLinks.count) new wire\(looseLinks.count == 1 ? "" : "s") between existing nodes").font(Theme.uiSmall).foregroundStyle(Theme.dim).padding(.horizontal, 12)
            }
            SmallButton(title: "Review one by one…", icon: "rectangle.stack.badge.person.crop", prominent: true) { store.roadReviewOpen = true }
                .padding(.horizontal, 12).padding(.top, 4)
            HStack {
                SmallButton(title: "Accept all", icon: "checkmark") { store.acceptAllRoadProposals() }
                SmallButton(title: "Reject all", icon: "xmark") { store.rejectAllRoadProposals() }
            }.padding(.horizontal, 12).padding(.vertical, 6)
        }

        HStack {
            SectionHeader(title: "Continuity (\(store.blockingIssues.count))")
            Spacer()
            if !store.roadIssues.isEmpty {
                Button("Send to Claude") { store.sendIssuesToClaude() }.buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule)
                    .disabled(store.claudeRunning)
                    .help("Claude looks at every problem below: proposes the missing wires (you settle them in Review) and says which ones are fine as they are.")
            }
            if !store.blockingIssues.isEmpty {
                Button("Review all") { store.openReview() }.buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule).padding(.trailing, 12)
            }
        }
        if !store.claudeSaysFine.isEmpty {
            Button("Ignore the \(store.claudeSaysFine.count) Claude judged fine") { store.ignoreWhatClaudeSaysIsFine() }
                .buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule).padding(.horizontal, 12)
        }
        if store.roadIssues.isEmpty {
            Text(map.nodes.isEmpty ? "Nothing to check yet." : "No contradictions found.").font(Theme.uiSmall).foregroundStyle(Theme.dim).padding(.horizontal, 12)
        }
        ForEach(store.roadIssues.prefix(60)) { i in IssueRow(issue: i) }
        if !map.ignored.isEmpty {
            Button("\(map.ignored.count) ignored — show again") { store.unignoreAllIssues() }
                .buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.dim).padding(.horizontal, 12)
        }

        SectionHeader(title: "Mapping")
        VStack(alignment: .leading, spacing: 6) {
            if unmapped.isEmpty {
                Label("Every chapter is mapped.", systemImage: "checkmark.circle.fill").font(Theme.uiSmall).foregroundStyle(Theme.good)
            } else {
                Text("\(unmapped.count) chapter\(unmapped.count == 1 ? " is" : "s are") new or changed since last mapped\(unmapped.count <= 3 ? ": " + unmapped.map { store.displayName($0) }.joined(separator: ", ") : "").")
                    .font(Theme.uiSmall).foregroundStyle(Theme.text)
                SmallButton(title: "Send to Claude inbox", icon: "tray.and.arrow.up", prominent: true) { store.exportInbox() }
                HStack {
                    SmallButton(title: "Mark mapped", icon: "checkmark") { store.markMapped(unmapped) }
                        .help("Tell Margin the roadmap is up to date for these chapters.")
                }
            }
            SmallButton(title: "Copy prompt: write next chapter", icon: "doc.on.clipboard") { store.copyRoadmapPrompt(writing: true) }
                .help("A prompt that makes Claude read the roadmap before writing and add to it afterwards.")
        }.padding(.horizontal, 12)

        SectionHeader(title: "Names not on the roadmap")
        VStack(alignment: .leading, spacing: 4) {
            if store.roadFindingNames { HStack { ProgressView().controlSize(.small); Text("Reading chapters…").font(Theme.uiSmall).foregroundStyle(Theme.dim) } }
            else { SmallButton(title: "Find names in the text", icon: "person.text.rectangle") { store.findUnmappedNames() } }
            ForEach(store.roadCandidates.prefix(25)) { c in
                HStack {
                    Text(c.name).font(Theme.ui).foregroundStyle(Theme.text)
                    Text("×\(c.count)").font(Theme.uiSmall).foregroundStyle(Theme.dim)
                    Spacer()
                    Menu("Add") {
                        ForEach(RoadNodeKind.allCases.filter(\.isEntity)) { k in Button(k.label) { store.addCandidate(c, as: k) } }
                    }.menuStyle(.borderlessButton).fixedSize().font(Theme.uiSmall)
                    Button { store.roadCandidates.removeAll { $0.name == c.name } } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(Theme.dim)
                }
            }
        }.padding(.horizontal, 12)

        let open = map.nodes.filter { $0.kind == .thread && !$0.isProposed && ($0.status ?? "open") == "open" }
        if !open.isEmpty {
            SectionHeader(title: "Open setups (\(open.count))")
            ForEach(open) { n in nodeRow(n, detail: n.summary.isEmpty ? nil : n.summary) }
        }

        let cast = map.nodes.filter { $0.kind == .character && !$0.isProposed }
        if !cast.isEmpty {
            SectionHeader(title: "Characters (\(cast.count))")
            ForEach(cast.sorted { $0.title < $1.title }) { n in
                let last = store.roadMentions[n.id]?.keys.max()
                nodeRow(n, detail: [n.status, last.map { "last named in \(store.chapters[$0].name)" }].compactMap { $0 }.joined(separator: " · "))
            }
        }
        Spacer(minLength: 20)
    }

    func nodeRow(_ n: RoadNode, detail: String?) -> some View {
        Row(active: store.roadSelection == n.id, action: { store.openRoadmap(focus: n.id) }) {
            Image(systemName: n.kind.icon).font(.system(size: 10)).foregroundStyle(n.kind.color.opacity(1)).frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(n.title).font(Theme.ui).foregroundStyle(Theme.text).lineLimit(1)
                if let d = detail, !d.isEmpty { Text(d).font(Theme.uiSmall).foregroundStyle(Theme.dim).lineLimit(2) }
            }
        }
    }
}
