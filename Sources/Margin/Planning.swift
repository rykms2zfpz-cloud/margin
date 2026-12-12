import SwiftUI

// MARK: - Planning layer on top of the roadmap
//
// Corkboard, outline and beat sheet are views of the same data, stored in roadmap.json next to the plot graph:
// per-chapter metadata (synopsis, POV, status, colour, beat), planned cards for chapters not written yet,
// and the chosen beat-sheet template. The roadmap stays the engine underneath (events, continuity); these
// views are the everyday planning surface.

struct ChapterMeta: Codable, Hashable {
    var synopsis: String?
    var pov: String?
    var status: String?       // idea, draft, revised, final
    var color: String?
    var beat: String?
    var notes: String?
}

struct PlanCard: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var synopsis: String = ""
    var beat: String?
    var color: String?
    var order: Double = 0
    var origin: String?

    init(id: String = "card-" + UUID().uuidString.prefix(8).lowercased(), title: String, synopsis: String = "", beat: String? = nil, color: String? = nil, order: Double = 0, origin: String? = "author") {
        self.id = id; self.title = title; self.synopsis = synopsis; self.beat = beat; self.color = color; self.order = order; self.origin = origin
    }
    enum CodingKeys: String, CodingKey { case id, title, synopsis, beat, color, order, origin }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Untitled"
        synopsis = try c.decodeIfPresent(String.self, forKey: .synopsis) ?? ""
        beat = try c.decodeIfPresent(String.self, forKey: .beat)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        order = try c.decodeIfPresent(Double.self, forKey: .order) ?? 0
        origin = try c.decodeIfPresent(String.self, forKey: .origin)
    }
}

struct PlanSettings: Codable, Hashable {
    var template = "savethecat"
    var first: String?
    var last: String?
}

struct Beat: Identifiable, Hashable { let id: String; let name: String; let at: Double; let about: String }

struct BeatTemplate: Identifiable, Hashable {
    let id: String; let name: String; let beats: [Beat]
    static func b(_ id: String, _ n: String, _ at: Double, _ a: String) -> Beat { Beat(id: id, name: n, at: at, about: a) }
    static let all: [BeatTemplate] = [
        BeatTemplate(id: "savethecat", name: "Save the Cat (15 beats)", beats: [
            b("opening", "Opening Image", 0.0, "A snapshot of the hero's world and flaw before anything changes."),
            b("theme", "Theme Stated", 0.05, "Someone hints at the lesson the hero will have to learn."),
            b("setup", "Set-Up", 0.06, "The ordinary world, what's missing, what's at stake."),
            b("catalyst", "Catalyst", 0.10, "The event that knocks the hero out of their status quo."),
            b("debate", "Debate", 0.15, "Doubt and hesitation: should I go?"),
            b("break2", "Break into Two", 0.20, "The hero chooses to step into the new world."),
            b("bstory", "B Story", 0.22, "A relationship that carries the theme."),
            b("fun", "Fun and Games", 0.30, "The promise of the premise — what readers came for."),
            b("midpoint", "Midpoint", 0.50, "False victory or false defeat; the stakes go up."),
            b("badguys", "Bad Guys Close In", 0.62, "Pressure from outside and cracks from inside."),
            b("allislost", "All Is Lost", 0.75, "The lowest point; something or someone is lost."),
            b("darknight", "Dark Night of the Soul", 0.78, "The hero sits with the loss and finally understands."),
            b("break3", "Break into Three", 0.80, "The new insight shows the way forward."),
            b("finale", "Finale", 0.88, "The plan, the twist, the hero proves they've changed."),
            b("final", "Final Image", 0.99, "The opposite of the opening image."),
        ]),
        BeatTemplate(id: "threeact", name: "Three-Act Structure", beats: [
            b("setup", "Setup", 0.0, "Introduce the world, the hero and what they want."),
            b("inciting", "Inciting Incident", 0.12, "The problem arrives."),
            b("pp1", "Plot Point 1", 0.25, "The hero commits; Act Two begins."),
            b("rising", "Rising Action", 0.37, "Complications and escalating attempts."),
            b("midpoint", "Midpoint", 0.50, "A reversal that changes the goal or the approach."),
            b("pp2", "Plot Point 2", 0.75, "The worst moment; Act Three begins."),
            b("climax", "Climax", 0.90, "The final confrontation."),
            b("resolution", "Resolution", 0.97, "The new normal."),
        ]),
        BeatTemplate(id: "herosjourney", name: "Hero's Journey (12 stages)", beats: [
            b("ordinary", "Ordinary World", 0.0, "Home, before the adventure."),
            b("call", "Call to Adventure", 0.08, "The challenge appears."),
            b("refusal", "Refusal of the Call", 0.12, "Fear or duty holds the hero back."),
            b("mentor", "Meeting the Mentor", 0.17, "Guidance, a gift, a push."),
            b("threshold", "Crossing the Threshold", 0.25, "Into the unknown world."),
            b("tests", "Tests, Allies, Enemies", 0.35, "Learning the new world's rules."),
            b("approach", "Approach", 0.45, "Preparing for the central ordeal."),
            b("ordeal", "Ordeal", 0.50, "Facing death, literally or symbolically."),
            b("reward", "Reward", 0.60, "Seizing the prize."),
            b("roadback", "The Road Back", 0.75, "Consequences chase the hero home."),
            b("resurrection", "Resurrection", 0.90, "The final test; the hero is reborn."),
            b("elixir", "Return with the Elixir", 0.97, "Coming home changed, with something to share."),
        ]),
        BeatTemplate(id: "storycircle", name: "Story Circle (8 steps)", beats: [
            b("you", "You", 0.0, "A character in a zone of comfort."), b("need", "Need", 0.12, "But they want something."),
            b("go", "Go", 0.25, "They enter an unfamiliar situation."), b("search", "Search", 0.37, "Adapt to it."),
            b("find", "Find", 0.50, "Get what they wanted."), b("take", "Take", 0.62, "Pay a heavy price for it."),
            b("return", "Return", 0.75, "Return to their familiar situation."), b("change", "Change", 0.90, "Having changed."),
        ]),
        BeatTemplate(id: "sevenpoint", name: "Seven-Point Structure", beats: [
            b("hook", "Hook", 0.0, "The starting state — opposite of the ending."), b("turn1", "Plot Turn 1", 0.15, "The call to action."),
            b("pinch1", "Pinch 1", 0.35, "Pressure from the antagonist forces action."), b("midpoint", "Midpoint", 0.50, "From reacting to acting."),
            b("pinch2", "Pinch 2", 0.62, "Everything goes wrong."), b("turn2", "Plot Turn 2", 0.80, "The last piece falls into place."),
            b("resolution", "Resolution", 0.97, "The climax and the end state."),
        ]),
        BeatTemplate(id: "serialarc", name: "Web-serial arc (progression)", beats: [
            b("hook", "Hook chapter", 0.0, "A strong first-chapter promise of what this arc is about."),
            b("shake", "Status quo shaken", 0.08, "The arc's problem arrives."),
            b("power1", "First power gain", 0.15, "An early, satisfying step up — readers subscribe here."),
            b("progress", "Progression & exploration", 0.25, "Training, loot, new places; the fun of the system."),
            b("antagonist", "Arc antagonist revealed", 0.40, "The face of the arc's threat."),
            b("escalation", "Midpoint escalation", 0.50, "Stakes jump; a plan forms."),
            b("setback", "Setback", 0.65, "A loss that costs something real."),
            b("regroup", "Regroup / training", 0.72, "Prepare, ally up, earn the next power."),
            b("climax", "Arc climax", 0.88, "The big fight or confrontation; setups pay off."),
            b("reward", "Reward & next hook", 0.97, "Level-up, aftermath, and the hook into the next arc."),
        ]),
    ]
    static func named(_ id: String) -> BeatTemplate { all.first { $0.id == id } ?? all[0] }
}

enum PlanItem: Hashable, Identifiable {
    case chapter(String), card(String)
    var id: String { switch self { case .chapter(let p): return "ch:" + p; case .card(let c): return "card:" + c } }
    init?(_ s: String) {
        if s.hasPrefix("ch:") { self = .chapter(String(s.dropFirst(3))) } else if s.hasPrefix("card:") { self = .card(String(s.dropFirst(5))) } else { return nil }
    }
}

let planColors: [(String, Color)] = [("red", Color(hex: 0xC0504D)), ("orange", Color(hex: 0xD9822B)), ("yellow", Color(hex: 0xD6B656)),
                                     ("green", Color(hex: 0x6A9955)), ("blue", Color(hex: 0x4F81BD)), ("purple", Color(hex: 0x8064A2)), ("grey", Color(hex: 0x7F7F7F))]
func planColor(_ n: String?) -> Color? { planColors.first { $0.0 == n }?.1 }

// MARK: - Store

extension ProjectStore {
    static let planTab = "plan:board"

    var planArc: [String] {
        let all = chapters.map(\.path)
        let p = roadmap.plan
        let from = p.first.flatMap { all.firstIndex(of: $0) } ?? 0
        let to = p.last.flatMap { all.firstIndex(of: $0) } ?? (all.count - 1)
        return from <= to && !all.isEmpty ? Array(all[from...to]) : []
    }
    var planCardsSorted: [PlanCard] { roadmap.cards.sorted { $0.order < $1.order } }
    var beatTemplate: BeatTemplate { BeatTemplate.named(roadmap.plan.template) }

    func meta(_ path: String) -> ChapterMeta { roadmap.chapters[path] ?? ChapterMeta() }
    func setMeta(_ path: String, _ m: ChapterMeta) { roadmap.chapters[path] = m; savePlanSoon() }
    func setPlan(_ p: PlanSettings) { roadmap.plan = p; savePlanSoon() }

    func savePlanSoon() {
        roadSaveTask?.cancel()
        roadSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled { self.saveRoadmap() }
        }
    }

    func openPlan(_ mode: Int) {
        planMode = mode
        if !openTabs.contains(Self.planTab) { openTabs.append(Self.planTab) }
        activePath = Self.planTab
    }

    @discardableResult
    func addCard(title: String = "New chapter idea", beat: String? = nil) -> String {
        let c = PlanCard(title: title, beat: beat, order: (roadmap.cards.map(\.order).max() ?? 0) + 1)
        roadmap.cards.append(c); savePlanSoon(); return c.id
    }
    func updateCard(_ c: PlanCard) { if let i = roadmap.cards.firstIndex(where: { $0.id == c.id }) { roadmap.cards[i] = c; savePlanSoon() } }
    func deleteCard(_ id: String) { roadmap.cards.removeAll { $0.id == id }; savePlanSoon() }

    /// Corkboard drag: put card `id` just before card `before`.
    func moveCard(_ id: String, before: String) {
        guard id != before, let target = roadmap.cards.first(where: { $0.id == before }), let i = roadmap.cards.firstIndex(where: { $0.id == id }) else { return }
        let prev = planCardsSorted.last { $0.order < target.order && $0.id != id }?.order ?? (target.order - 1)
        roadmap.cards[i].order = (prev + target.order) / 2
        savePlanSoon()
    }

    func setBeat(_ item: PlanItem, _ beat: String?) {
        switch item {
        case .chapter(let p): var m = meta(p); m.beat = beat; setMeta(p, m)
        case .card(let id): if var c = roadmap.cards.first(where: { $0.id == id }) { c.beat = beat; updateCard(c) }
        }
    }

    func beatOf(_ item: PlanItem) -> String? {
        switch item {
        case .chapter(let p): return meta(p).beat
        case .card(let id): return roadmap.cards.first { $0.id == id }?.beat
        }
    }

    func items(onBeat id: String?) -> [PlanItem] {
        planArc.filter { meta($0).beat == id }.map(PlanItem.chapter) + planCardsSorted.filter { $0.beat == id }.map { .card($0.id) }
    }

    /// Where a beat should land in the chosen arc (by chapter count, written + planned).
    func targetChapter(_ b: Beat) -> String {
        let n = planArc.count + roadmap.cards.count
        guard n > 0 else { return "—" }
        let i = Int((b.at * Double(n - 1)).rounded())
        if i < planArc.count { return "≈ " + displayName(planArc[i]) }
        return "≈ planned card \(i - planArc.count + 1)"
    }

    func status(_ path: String) -> String {
        if schedule.posted[path] != nil { return "posted" }
        return meta(path).status ?? "draft"
    }

    func events(in path: String) -> [RoadNode] { roadmap.nodes.filter { $0.kind == .event && $0.chapter == path && !$0.isProposed } }

    var planDigest: String {
        var md = "\n## Plan (corkboard / outline / beat sheet)\n\nBeat template: \(beatTemplate.name).\n\n"
        let withSyn = chapters.filter { (meta($0.path).synopsis ?? "").isEmpty == false }
        if !withSyn.isEmpty {
            md += "### Chapter synopses\n" + withSyn.map { c in
                let m = meta(c.path)
                return "- \(c.name): \(m.synopsis ?? "")" + (m.beat.map { b in " _[beat: \(beatTemplate.beats.first { $0.id == b }?.name ?? b)]_" } ?? "")
            }.joined(separator: "\n") + "\n\n"
        }
        if !roadmap.cards.isEmpty {
            // Built in steps: Swift 6 gives up type-checking this as one expression.
            let lines: [String] = planCardsSorted.enumerated().map { i, c in
                let synopsis: String = c.synopsis.isEmpty ? "" : " — \(c.synopsis)"
                let beat: String = c.beat.map { b in " _[beat: \(beatTemplate.beats.first { $0.id == b }?.name ?? b)]_" } ?? ""
                return "\(i + 1). **\(c.title)**" + synopsis + beat
            }
            md += "### Planned next chapters (in order — write them in this order)\n" + lines.joined(separator: "\n") + "\n"
        }
        return md
    }
}

// MARK: - Views

struct PlanView: View {
    @EnvironmentObject var store: ProjectStore
    @State private var editing: PlanItem?

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    Picker("", selection: $store.planMode) { Text("Corkboard").tag(0); Text("Outline").tag(1); Text("Beat sheet").tag(2) }
                        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 300)
                    Spacer(minLength: 8)
                    Button { editing = .card(store.addCard()) } label: { Label("Plan a chapter", systemImage: "plus") }.buttonStyle(.plain).foregroundStyle(Theme.rule).fixedSize()
                }
                HStack(spacing: 8) {
                    if store.planMode == 2 {
                        Picker("", selection: Binding(get: { store.roadmap.plan.template }, set: { var p = store.roadmap.plan; p.template = $0; store.setPlan(p) })) {
                            ForEach(BeatTemplate.all) { Text($0.name).tag($0.id) }
                        }.labelsHidden().frame(minWidth: 120, maxWidth: 220)
                    }
                    Spacer(minLength: 8)
                    Text("Arc from").foregroundStyle(Theme.dim).fixedSize()
                    Picker("", selection: Binding(get: { store.roadmap.plan.first ?? "" }, set: { var p = store.roadmap.plan; p.first = $0.isEmpty ? nil : $0; store.setPlan(p) })) {
                        Text("first chapter").tag(""); ForEach(store.chapters) { Text($0.name).tag($0.path) }
                    }.labelsHidden().frame(minWidth: 80, maxWidth: 150)
                    Text("to").foregroundStyle(Theme.dim).fixedSize()
                    Picker("", selection: Binding(get: { store.roadmap.plan.last ?? "" }, set: { var p = store.roadmap.plan; p.last = $0.isEmpty ? nil : $0; store.setPlan(p) })) {
                        Text("last chapter").tag(""); ForEach(store.chapters) { Text($0.name).tag($0.path) }
                    }.labelsHidden().frame(minWidth: 80, maxWidth: 150)
                }
            }
            .font(.system(size: 12)).controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 6).background(Theme.tabBG)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
            switch store.planMode {
            case 1: OutlineView(editing: $editing)
            case 2: BeatSheetView(editing: $editing)
            default: CorkboardView(editing: $editing)
            }
        }
        .sheet(item: $editing) { item in PlanItemEditor(item: item) }
    }
}

struct CorkboardView: View {
    @EnvironmentObject var store: ProjectStore
    @Binding var editing: PlanItem?
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 16)], spacing: 16) {
                ForEach(store.planArc, id: \.self) { p in
                    IndexCard(item: .chapter(p)).onTapGesture(count: 2) { store.openTab(p) }.onTapGesture { editing = .chapter(p) }
                }
                ForEach(store.planCardsSorted) { c in
                    IndexCard(item: .card(c.id)).onTapGesture { editing = .card(c.id) }
                        .dropDestination(for: String.self) { items, _ in
                            for s in items { if case .card(let id)? = PlanItem(s) { store.moveCard(id, before: c.id) } }
                            return true
                        }
                }
                Button { editing = .card(store.addCard()) } label: {
                    VStack { Image(systemName: "plus").font(.system(size: 22)); Text("Plan a chapter") }
                        .frame(maxWidth: .infinity, minHeight: 140).foregroundStyle(Color.white.opacity(0.7))
                        .background(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                }.buttonStyle(.plain)
            }.padding(20)
        }
        .background(Color(hex: 0x5C4632))   // cork
    }
}

struct IndexCard: View {
    @EnvironmentObject var store: ProjectStore
    let item: PlanItem
    var body: some View {
        let (title, synopsis, color, footer, planned) = info()
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(color ?? Color(hex: 0xB9B09A)).frame(height: 5)
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: 0x2B2B2B)).lineLimit(2).padding(.horizontal, 10)
            Text(synopsis.isEmpty ? "No synopsis yet — click to add" : synopsis)
                .font(.custom("Iowan Old Style", size: 12)).foregroundStyle(synopsis.isEmpty ? Color(hex: 0x9A9384) : Color(hex: 0x3A3A3A))
                .lineLimit(6).frame(maxWidth: .infinity, alignment: .topLeading).padding(.horizontal, 10)
            Spacer(minLength: 0)
            Text(footer).font(.system(size: 10)).foregroundStyle(Color(hex: 0x7A7466)).lineLimit(1).padding(.horizontal, 10).padding(.bottom, 8)
        }
        .frame(height: 170)
        .background(RoundedRectangle(cornerRadius: 3).fill(planned ? Color(hex: 0xFBF7E9) : Color(hex: 0xF4EFE1)))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(planned ? Color(hex: 0x9A9384) : .clear, style: StrokeStyle(lineWidth: 1, dash: [5, 3])))
        .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
        .contentShape(Rectangle())
        .draggable(item.id)
    }

    func info() -> (String, String, Color?, String, Bool) {
        switch item {
        case .chapter(let p):
            let m = store.meta(p)
            let beat = m.beat.flatMap { b in store.beatTemplate.beats.first { $0.id == b }?.name }
            let ev = store.events(in: p).count
            var footer = "\(store.status(p)) · \(wordCount(store.text(p)).formatted()) w"
            if ev > 0 { footer += " · \(ev) events" }
            if let beat { footer += " · \(beat)" }
            if let pov = m.pov, !pov.isEmpty { footer += " · \(pov)" }
            let syn = m.synopsis ?? store.events(in: p).prefix(3).map(\.title).joined(separator: " · ")
            return (store.displayName(p), syn, planColor(m.color), footer, false)
        case .card(let id):
            let c = store.roadmap.cards.first { $0.id == id }
            let beat = c?.beat.flatMap { b in store.beatTemplate.beats.first { $0.id == b }?.name }
            return (c?.title ?? "?", c?.synopsis ?? "", planColor(c?.color), "planned" + (beat.map { " · \($0)" } ?? "") + (c?.origin == "claude" ? " · from Claude" : ""), true)
        }
    }
}

struct OutlineView: View {
    @EnvironmentObject var store: ProjectStore
    @Binding var editing: PlanItem?
    let statuses = ["idea", "draft", "revised", "final"]
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("Chapter").frame(width: 170, alignment: .leading); Text("Synopsis").frame(maxWidth: .infinity, alignment: .leading)
                    Text("POV").frame(width: 80, alignment: .leading); Text("Status").frame(width: 90, alignment: .leading)
                    Text("Beat").frame(width: 150, alignment: .leading); Text("Words").frame(width: 60, alignment: .trailing); Text("Events").frame(width: 50, alignment: .trailing)
                }.font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim).padding(.horizontal, 12).padding(.vertical, 6)
                ForEach(store.planArc, id: \.self) { p in
                    let m = store.meta(p)
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Circle().fill(planColor(m.color) ?? .clear).frame(width: 7, height: 7)
                            Button(store.displayName(p)) { store.openTab(p) }.buttonStyle(.plain).lineLimit(1)
                        }.frame(width: 170, alignment: .leading)
                        TextField("one or two sentences", text: Binding(get: { m.synopsis ?? "" }, set: { var x = store.meta(p); x.synopsis = $0.isEmpty ? nil : $0; store.setMeta(p, x) }), axis: .vertical)
                            .textFieldStyle(.plain).lineLimit(1...3).frame(maxWidth: .infinity)
                        TextField("", text: Binding(get: { m.pov ?? "" }, set: { var x = store.meta(p); x.pov = $0.isEmpty ? nil : $0; store.setMeta(p, x) }))
                            .textFieldStyle(.plain).frame(width: 80)
                        if store.schedule.posted[p] != nil { Text("posted").foregroundStyle(Theme.good).frame(width: 90, alignment: .leading) }
                        else {
                            Picker("", selection: Binding(get: { m.status ?? "draft" }, set: { var x = store.meta(p); x.status = $0; store.setMeta(p, x) })) {
                                ForEach(statuses, id: \.self) { Text($0).tag($0) }
                            }.labelsHidden().frame(width: 90)
                        }
                        beatPicker(.chapter(p)).frame(width: 150)
                        Text(wordCount(store.text(p)).formatted()).monospacedDigit().foregroundStyle(Theme.dim).frame(width: 60, alignment: .trailing)
                        Text("\(store.events(in: p).count)").monospacedDigit().foregroundStyle(Theme.dim).frame(width: 50, alignment: .trailing)
                    }
                    .font(.system(size: 12)).foregroundStyle(Theme.text).controlSize(.small)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
                }
                ForEach(store.planCardsSorted) { c in
                    HStack(spacing: 8) {
                        Button(c.title) { editing = .card(c.id) }.buttonStyle(.plain).foregroundStyle(Theme.note).lineLimit(1).frame(width: 170, alignment: .leading)
                        Text(c.synopsis.isEmpty ? "planned" : c.synopsis).foregroundStyle(Theme.dim).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        Text("").frame(width: 80); Text("planned").foregroundStyle(Theme.note).frame(width: 90, alignment: .leading)
                        beatPicker(.card(c.id)).frame(width: 150)
                        Text("").frame(width: 110)
                    }.font(.system(size: 12)).controlSize(.small).padding(.horizontal, 12).padding(.vertical, 5)
                }
            }
        }.background(Theme.editorBG)
    }

    func beatPicker(_ item: PlanItem) -> some View {
        Picker("", selection: Binding(get: { store.beatOf(item) ?? "" }, set: { store.setBeat(item, $0.isEmpty ? nil : $0) })) {
            Text("—").tag(""); ForEach(store.beatTemplate.beats) { Text($0.name).tag($0.id) }
        }.labelsHidden()
    }
}

struct BeatSheetView: View {
    @EnvironmentObject var store: ProjectStore
    @Binding var editing: PlanItem?
    var body: some View {
        let t = store.beatTemplate
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ruler(t)
                VStack(alignment: .leading, spacing: 4) {
                    Text("NOT ON A BEAT — drag onto a beat below").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.dim)
                    chips(store.items(onBeat: nil).filter { item in
                        if let b = store.beatOf(item) { return !t.beats.contains { $0.id == b } }
                        return true
                    } + store.planArc.filter { p in store.meta(p).beat.map { b in !t.beats.contains { $0.id == b } } ?? false }.map(PlanItem.chapter))
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.03)))
                .dropDestination(for: String.self) { items, _ in items.compactMap(PlanItem.init).forEach { store.setBeat($0, nil) }; return true }

                ForEach(t.beats) { b in
                    let on = store.items(onBeat: b.id)
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(b.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                                Text("\(Int(b.at * 100))%").font(.system(size: 10)).foregroundStyle(Theme.dim)
                            }
                            Text(b.about).font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                            Text("Lands around \(store.targetChapter(b))").font(.system(size: 10)).foregroundStyle(Theme.rule)
                        }.frame(width: 280, alignment: .leading)
                        VStack(alignment: .leading) {
                            if on.isEmpty { Text("Drop a chapter or card here").font(Theme.uiSmall).foregroundStyle(Theme.dim.opacity(0.6)) }
                            chips(on)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading).padding(8)
                        .background(RoundedRectangle(cornerRadius: 6).strokeBorder(on.isEmpty ? Theme.border : Theme.rule.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: on.isEmpty ? [4, 3] : [])))
                        .dropDestination(for: String.self) { items, _ in items.compactMap(PlanItem.init).forEach { store.setBeat($0, b.id) }; return true }
                    }
                    .padding(.vertical, 6)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
                }
            }.padding(16)
        }.background(Theme.editorBG)
    }

    func chips(_ items: [PlanItem]) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(items) { item in
                let (title, planned): (String, Bool) = {
                    switch item {
                    case .chapter(let p): return (store.displayName(p), false)
                    case .card(let id): return (store.roadmap.cards.first { $0.id == id }?.title ?? "?", true)
                    }
                }()
                Text(title).font(.system(size: 11)).lineLimit(1)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(planned ? Theme.note.opacity(0.18) : Theme.rule.opacity(0.18)))
                    .overlay(Capsule().strokeBorder(planned ? Theme.note.opacity(0.6) : .clear, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                    .foregroundStyle(Theme.text)
                    .draggable(item.id)
                    .onTapGesture { editing = item }
            }
        }
    }

    /// The arc as a line: chapter ticks, planned chapters dashed, beat targets as markers.
    func ruler(_ t: BeatTemplate) -> some View {
        let n = store.planArc.count + store.roadmap.cards.count
        return Canvas { ctx, sz in
            guard n > 1 else { return }
            let y = sz.height / 2
            let x0: CGFloat = 10, x1 = sz.width - 10
            func x(_ f: Double) -> CGFloat { x0 + (x1 - x0) * f }
            var line = Path(); line.move(to: CGPoint(x: x0, y: y)); line.addLine(to: CGPoint(x: x(Double(store.planArc.count - 1) / Double(n - 1)), y: y))
            ctx.stroke(line, with: .color(Theme.dim), lineWidth: 2)
            if store.roadmap.cards.count > 0 {
                var p = Path(); p.move(to: CGPoint(x: x(Double(store.planArc.count - 1) / Double(n - 1)), y: y)); p.addLine(to: CGPoint(x: x1, y: y))
                ctx.stroke(p, with: .color(Theme.note), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
            }
            for i in 0..<n {
                var tick = Path(); let xx = x(Double(i) / Double(n - 1))
                tick.move(to: CGPoint(x: xx, y: y - 3)); tick.addLine(to: CGPoint(x: xx, y: y + 3))
                ctx.stroke(tick, with: .color(Theme.dim.opacity(0.6)), lineWidth: 1)
            }
            var lastLabel: [CGFloat] = [-1000, -1000]   // above, below
            for (k, b) in t.beats.enumerated() {
                let xx = x(b.at)
                let filled = !store.items(onBeat: b.id).isEmpty
                ctx.fill(Path(ellipseIn: CGRect(x: xx - 5, y: y - 5, width: 10, height: 10)), with: .color(filled ? Theme.good : Theme.similar))
                // Label only where it fits; every beat is listed in full below.
                let side = k % 2
                let w = CGFloat(b.name.count) * 5.2
                if xx - w / 2 > lastLabel[side] + 6 {
                    ctx.draw(Text(b.name).font(.system(size: 9)).foregroundColor(Theme.dim), at: CGPoint(x: min(max(xx, x0 + w / 2), x1 - w / 2), y: y + (side == 0 ? -14 : 14)))
                    lastLabel[side] = xx + w / 2
                }
            }
        }
        .frame(height: 56)
        .padding(.top, 14)
        .overlay(alignment: .topTrailing) {
            Text("\(store.planArc.count) written · \(store.roadmap.cards.count) planned · \(t.beats.filter { !store.items(onBeat: $0.id).isEmpty }.count)/\(t.beats.count) beats placed")
                .font(.system(size: 10)).foregroundStyle(Theme.dim)
        }
    }
}

/// Simple wrapping layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > w, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
        return CGSize(width: w, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

struct PlanItemEditor: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) var dismiss
    let item: PlanItem
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch item {
            case .chapter(let p):
                let m = store.meta(p)
                Text(store.displayName(p)).font(.headline)
                field("Synopsis", Binding(get: { m.synopsis ?? "" }, set: { var x = store.meta(p); x.synopsis = $0.isEmpty ? nil : $0; store.setMeta(p, x) }), lines: 5)
                field("Point of view", Binding(get: { m.pov ?? "" }, set: { var x = store.meta(p); x.pov = $0.isEmpty ? nil : $0; store.setMeta(p, x) }))
                field("Notes", Binding(get: { m.notes ?? "" }, set: { var x = store.meta(p); x.notes = $0.isEmpty ? nil : $0; store.setMeta(p, x) }), lines: 3)
                colorRow(Binding(get: { m.color }, set: { var x = store.meta(p); x.color = $0; store.setMeta(p, x) }))
                beatRow
                let ev = store.events(in: p)
                if !ev.isEmpty {
                    Text("On the roadmap: " + ev.map(\.title).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Open chapter") { store.openTab(p); dismiss() }
                    Button("Show on roadmap") { if let e = ev.first { store.openRoadmap(focus: e.id) } else { store.openRoadmap() }; dismiss() }
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            case .card(let id):
                if let c = store.roadmap.cards.first(where: { $0.id == id }) {
                    Text("Planned chapter").font(.headline)
                    field("Title", Binding(get: { c.title }, set: { var x = c; x.title = $0; store.updateCard(x) }))
                    field("What happens", Binding(get: { c.synopsis }, set: { var x = c; x.synopsis = $0; store.updateCard(x) }), lines: 6)
                    colorRow(Binding(get: { c.color }, set: { var x = c; x.color = $0; store.updateCard(x) }))
                    beatRow
                    HStack {
                        Button("Delete card", role: .destructive) { store.deleteCard(id); dismiss() }
                        Button("Have Claude write it") {
                            if !store.blockingIssues.isEmpty {
                                store.activity = .roadmap
                                store.toast = "Fix the \(store.blockingIssues.count) roadmap problem\(store.blockingIssues.count == 1 ? "" : "s") under Continuity first (click each one) — then Claude can write."
                                dismiss(); return
                            }
                            store.activity = .claude
                            store.runClaude("\(store.claudeContext) Then write the next chapter as a new file in the chapter folder, following the naming pattern, the voice of recent chapters and the open setups on the roadmap. It is this planned card: “\(c.title)” — \(c.synopsis). Afterwards add its plot-relevant events to .margin/roadmap.json as proposals, add a one-sentence synopsis for the new chapter under \"chapters\" in roadmap.json, and remove the card with id \"\(c.id)\" from \"cards\".")
                            dismiss()
                        }.disabled(store.claudeRunning)
                        Spacer()
                        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                    }
                } else { Text("This card was removed."); Button("Close") { dismiss() } }
            }
        }
        .padding(20).frame(width: 520)
    }

    var beatRow: some View {
        Picker("Beat (\(store.beatTemplate.name))", selection: Binding(get: { store.beatOf(item) ?? "" }, set: { store.setBeat(item, $0.isEmpty ? nil : $0) })) {
            Text("—").tag(""); ForEach(store.beatTemplate.beats) { Text($0.name).tag($0.id) }
        }
    }
    func field(_ label: String, _ b: Binding<String>, lines: Int = 1) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField("", text: b, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...max(1, lines))
        }
    }
    func colorRow(_ b: Binding<String?>) -> some View {
        HStack(spacing: 6) {
            Text("Colour").font(.caption).foregroundStyle(.secondary)
            ForEach(planColors, id: \.0) { n, c in
                Circle().fill(c).frame(width: 16, height: 16).overlay(Circle().strokeBorder(.white, lineWidth: b.wrappedValue == n ? 2 : 0))
                    .onTapGesture { b.wrappedValue = b.wrappedValue == n ? nil : n }
            }
        }
    }
}

struct PlanPanel: View {
    @EnvironmentObject var store: ProjectStore
    var body: some View {
        let t = store.beatTemplate
        let withSyn = store.planArc.filter { !(store.meta($0).synopsis ?? "").isEmpty }.count
        VStack(alignment: .leading, spacing: 8) {
            Text("Plan with index cards, an outline and a beat sheet. It's all stored with the story roadmap, so Claude sees your plan when it writes and Margin checks continuity against it.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            SmallButton(title: "Corkboard", icon: "rectangle.grid.3x2", prominent: true) { store.openPlan(0) }
            HStack {
                SmallButton(title: "Outline", icon: "list.bullet.indent") { store.openPlan(1) }
                SmallButton(title: "Beat sheet", icon: "chart.line.uptrend.xyaxis") { store.openPlan(2) }
            }
            Text("\(store.planArc.count) chapters in this arc · \(withSyn) with a synopsis · \(store.roadmap.cards.count) planned · \(t.beats.filter { !store.items(onBeat: $0.id).isEmpty }.count)/\(t.beats.count) beats placed (\(t.name))")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
        }.padding(12)
        SectionHeader(title: "Claude")
        VStack(alignment: .leading, spacing: 6) {
            SmallButton(title: "Write missing synopses", icon: "text.quote") {
                store.activity = .claude
                store.runClaude("\(store.claudeContext) Then, in .margin/roadmap.json, under \"chapters\" (keyed by chapter path), add a one- or two-sentence \"synopsis\" and the \"pov\" character for every chapter in the arc that has no synopsis yet. Arc: \(store.planArc.first ?? "") to \(store.planArc.last ?? ""). Don't change anything else.")
            }.disabled(store.claudeRunning)
            SmallButton(title: "Suggest beats for this arc", icon: "wand.and.stars") {
                store.activity = .claude
                store.runClaude("\(store.claudeContext) Then assign the chapters of this arc (\(store.planArc.first ?? "") to \(store.planArc.last ?? "")) to the beats of the \(t.name) template (beat ids: \(t.beats.map(\.id).joined(separator: ", "))) by setting \"beat\" under \"chapters\" in .margin/roadmap.json. Only the chapters that clearly are a beat. Then tell me which beats are missing or misplaced and why.")
            }.disabled(store.claudeRunning)
            SmallButton(title: "Plan the next chapters", icon: "rectangle.stack.badge.plus") {
                store.activity = .claude
                store.runClaude("\(store.claudeContext) Then propose the next 5 chapters as planned cards in .margin/roadmap.json under \"cards\" (each: id, title, synopsis, beat from the \(t.name) template if it fits, order, \"origin\": \"claude\"), moving open setups forward. Don't write chapters.")
            }.disabled(store.claudeRunning)
        }.padding(.horizontal, 12).padding(.bottom, 20)
    }
}
