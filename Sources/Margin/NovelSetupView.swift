import SwiftUI
import AppKit

// MARK: - The planning session window
//
// Left: the topics and how far each is. Middle: Claude's reaction, then one decision card — the problem, 1–5 suggestions,
// and room for the author's own thoughts. Right: what's decided so far (editable), the roadmap as it builds, and the
// documents exactly as they're being written.

struct NovelSetupView: View {
    @EnvironmentObject var store: ProjectStore
    @State private var picked: Set<Int> = []
    @State private var comment = ""
    @State private var spark = ""
    @State private var pane = 0
    @State private var allTopics = false
    @State private var doc: SetupDoc = .bible
    @State private var writeFirst = true
    @State private var model = SetupAI.model
    @State private var confirmLater = false

    @State private var windowWidth: CGFloat = 1200
    var rightWidth: CGFloat { windowWidth < 1150 ? 320 : windowWidth < 1400 ? 380 : 440 }

    var body: some View {
        if let s = store.setup {
            let issues = s.issues
            HStack(spacing: 0) {
                sidebar(s, issues)
                    .frame(width: 210)
                    .background(Theme.sidebarBG)
                Rectangle().fill(Theme.border).frame(width: 1)
                center(s, issues)
                    .frame(minWidth: 420, maxWidth: .infinity)
                Rectangle().fill(Theme.border).frame(width: 1)
                right(s, issues)
                    .frame(width: rightWidth)
                    .background(Theme.sidebarBG)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.editorBG)
            .background(GeometryReader { g in Color.clear.onAppear { windowWidth = g.size.width }.onChange(of: g.size.width) { _, w in windowWidth = w } })
            .onChange(of: s.card) { _, _ in picked = []; comment = "" }
        }
    }

    // MARK: Sidebar

    func sidebar(_ s: NovelSetup, _ issues: [SetupIssue]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("PLANNING").font(.system(size: 10, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.dim)
                Button { promptRenameNovel(store) } label: {
                    Text(s.title).font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2).multilineTextAlignment(.leading)
                }.buttonStyle(.plain).help("Change the title or author. The folder takes the title when planning is finished.")
            }.padding(.horizontal, 16).padding(.top, 22).padding(.bottom, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(s.topics) { t in
                        let p = s.progress(t), cur = s.topic == t.id
                        let bad = issues.contains { i in topicOf(i.about) == t.id }
                        Button {
                            guard !store.setupBusy, s.started, t.id != s.topic else { return }
                            store.setupSend("[JUMP] The author wants to work on topic \(t.id) now.")
                        } label: {
                            HStack(spacing: 10) {
                                ZStack {
                                    Circle().stroke(Theme.border, lineWidth: 3)
                                    Circle().trim(from: 0, to: p).stroke(p >= 1 ? Theme.good : Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                                    if p >= 1 { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.good) }
                                }.frame(width: 18, height: 18)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(t.title).font(.system(size: 13, weight: cur ? .semibold : .regular)).foregroundStyle(cur ? .white : Theme.text)
                                    Text(t.blurb).font(.system(size: 10)).foregroundStyle(Theme.dim).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if bad { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(.orange) }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 6).fill(cur ? Theme.selection : .clear))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 6)
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 10) {
                let done = s.topics.filter { s.isComplete($0) }.count
                ProgressView(value: Double(done), total: Double(s.topics.count)).tint(Theme.good)
                Text("\(done) of \(s.topics.count) topics · \(s.history.count) decisions").font(.system(size: 11)).foregroundStyle(Theme.dim)
                Picker("Partner", selection: $model) {
                    Text("Sonnet — quick").tag("sonnet")
                    Text("Opus — deeper").tag("opus")
                }.font(.system(size: 11)).onChange(of: model) { _, m in SetupAI.model = m }
                if s.adopted {
                    Button { store.pausePlanning(true) } label: { Label("Work on the chapters first", systemImage: "doc.text") }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.rule)
                        .help("Planning waits in the Explorer; nothing decided so far is lost.")
                }
                Button { confirmLater = true } label: { Label("Continue later", systemImage: "pause.circle") }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.rule)
                    .confirmationDialog("Close “\(s.title)” and continue planning next time you open it?", isPresented: $confirmLater) {
                        Button("Close novel") { store.closeNovel() }
                    } message: { Text("Everything decided so far is saved. Chapters can only be written once planning is finished.") }
            }.padding(16)
        }
    }

    func topicOf(_ about: String) -> String? {
        let key = about.split(separator: ":").first.map(String.init) ?? about
        return SetupCatalog.topics.first { $0.keys.contains(key) || $0.lists.contains(key) }?.id
    }

    // MARK: Center: Claude + the card

    func center(_ s: NovelSetup, _ issues: [SetupIssue]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !s.started {
                    if s.adopted { AdoptStartCard() } else { startCard(s) }
                } else {
                    if s.isComplete { finishBanner(s, issues) }
                    if !issues.isEmpty { issueList(issues) }
                    if let r = s.react, !r.isEmpty { reaction(r) }
                    if store.setupBusy { thinking } else if let c = s.card { card(c, s) }
                    if let e = store.setupError { errorBox(e) }
                    if !s.history.isEmpty { earlier(s) }
                }
            }
            .padding(.horizontal, 34).padding(.vertical, 28)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    func startCard(_ s: NovelSetup) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Let's plan “\(s.title)”").font(.system(size: 28, weight: .semibold)).foregroundStyle(.white)
            Text("We'll brainstorm it together, one decision at a time. Each card shows what has to be decided and why, a few concrete suggestions, and room for your own thoughts. Pick, combine, push back, or say something completely different. Margin writes the Story Bible, Style Guide and Series Plan and builds the roadmap as we go, and checks the plan for contradictions after every answer. Writing starts when the plan holds together.")
                .font(.system(size: 13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            Text("HOW MUCH SHOULD WE PLAN?").font(.system(size: 10, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.dim).padding(.top, 6)
            HStack(spacing: 10) {
                depthTile(false, "Essentials", "list.bullet.rectangle", "Bible, style, series spine, arc 1 and the opening chapters. About 11 topics — then write and discover the rest.", s)
                depthTile(true, "Complete series plan", "map", "For long serials: scale and word budget, every arc, world history, the full power ladder, the hidden villain plan, mysteries with their truths, planned fates and the ending. About 19 topics.", s)
            }
            Text("WHAT'S THE SPARK?").font(.system(size: 10, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.dim).padding(.top, 6)
            editor($spark, placeholder: "A scene, a character, a “what if”, a feeling, a genre you want to write. A sentence is enough, a page is fine.", height: 150)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(["Progression fantasy", "LitRPG", "Cozy fantasy", "Romantasy", "Dark fantasy", "Sci-fi", "Mystery", "Horror"], id: \.self) { g in
                    Button(g) { spark += (spark.isEmpty ? "" : spark.hasSuffix(" ") ? "" : " ") + g.lowercased() + ". " }
                        .buttonStyle(.plain).font(.system(size: 11)).lineLimit(1).fixedSize().padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Capsule().fill(Color(hex: 0x313131))).foregroundStyle(Theme.text)
                }
            }
            HStack {
                Spacer()
                bigButton("Start brainstorming", icon: "sparkles", enabled: !spark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ClaudeCLI.find() != nil) {
                    guard var s2 = store.setup else { return }
                    s2.spark = spark.trimmingCharacters(in: .whitespacesAndNewlines)
                    store.setup = s2
                    store.setupSend("[START] Working title: \(s2.title)\nPlanning depth: \(s2.deep ? "COMPLETE series plan" : "essentials")\nThe author's spark: \(s2.spark)")
                }
            }
            if ClaudeCLI.find() == nil {
                Text("Claude Code wasn't found. It comes with the Claude desktop app (Code tab). Install it, open it once to sign in, then come back.")
                    .font(.system(size: 12)).foregroundStyle(Theme.strike)
            }
            if store.setupBusy { thinking }
            if let e = store.setupError { errorBox(e) }
        }
    }

    func depthTile(_ deep: Bool, _ title: String, _ icon: String, _ text: String, _ s: NovelSetup) -> some View {
        let on = s.deep == deep
        return Button { store.setup?.deep = deep } label: {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text(text).font(.system(size: 11.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10).fill(on ? Theme.accent.opacity(0.14) : Color(hex: 0x262626)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Theme.accent : Theme.border, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    func reaction(_ r: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color(hex: 0xD97757), Color(hex: 0xC15F3C)], startPoint: .top, endPoint: .bottom))
                Image(systemName: "sparkle").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            }.frame(width: 30, height: 30)
            Text(r).font(.system(size: 14)).foregroundStyle(Theme.text).lineSpacing(3).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0x2A2A2A)))
        }
    }

    func card(_ c: SetupCard, _ s: NovelSetup) -> some View {
        let topic = SetupCatalog.topic(c.topic)
        let multi = c.multi ?? false
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if let topic { Label(topic.title, systemImage: topic.icon).font(.system(size: 11, weight: .medium)).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Theme.accent.opacity(0.22))).foregroundStyle(Theme.rule) }
                if c.same == true { Label("Revised with your comment", systemImage: "arrow.triangle.2.circlepath").font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Theme.note.opacity(0.2))).foregroundStyle(Theme.note) }
                Spacer()
                if multi { Text("pick one or more").font(.system(size: 11)).foregroundStyle(Theme.dim) }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("THE PROBLEM").font(.system(size: 10, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.dim)
                Text(c.problem).font(.system(size: 13)).foregroundStyle(Theme.text.opacity(0.9)).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Text(c.question).font(.system(size: 19, weight: .semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            VStack(spacing: 8) {
                ForEach(Array(c.options.enumerated()), id: \.offset) { i, o in
                    let on = picked.contains(i)
                    Button {
                        if on { picked.remove(i) } else { if !multi { picked = [] }; picked.insert(i) }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(i + 1)").font(.system(size: 12, weight: .bold).monospacedDigit()).frame(width: 24, height: 24)
                                .background(Circle().fill(on ? Theme.accent : Color(hex: 0x3A3A3A))).foregroundStyle(.white)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(o.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                                Text(o.detail).font(.system(size: 12.5)).foregroundStyle(Theme.dim).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: on ? (multi ? "checkmark.square.fill" : "checkmark.circle.fill") : (multi ? "square" : "circle"))
                                .foregroundStyle(on ? Theme.accent : Theme.dim.opacity(0.5))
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
                editor($comment, placeholder: picked.isEmpty ? "None of these quite right? Say what you want instead, or what's missing." :
                        "Tweak it, combine it, add a condition… (optional)", height: 76)
            }
            let send = bigButton("Send", icon: "arrow.up", enabled: !picked.isEmpty || !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                store.answerSetup(picked: Array(picked), comment: comment)
            }.keyboardShortcut(.return, modifiers: .command)
            let tools = HStack(spacing: 8) {
                ghost("More ideas", "arrow.clockwise") { store.setupSend("[MORE] Same question, different options.\(comment.isEmpty ? "" : " Direction from the author: \(comment)")") }
                ghost("You decide", "dice") { store.setupSend("[YOU DECIDE] for “\(c.question)”.\(comment.isEmpty ? "" : " Keep in mind: \(comment)")") }
                if let topic, !s.isComplete(topic) {
                    ghost("Draft the rest", "wand.and.stars") { store.setupSend("[FILL] topic \(topic.id).\(comment.isEmpty ? "" : " Keep in mind: \(comment)")") }
                        .help("Claude drafts every open item of “\(topic.title)” from what's decided. Check them on the right — anything it had to guess is flagged.")
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { tools; Spacer(minLength: 8); send }
                VStack(alignment: .trailing, spacing: 10) { HStack { tools; Spacer(minLength: 0) }; send }
            }
        }
        .padding(22)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(hex: 0x202020)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
    }

    var thinking: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text("Thinking it through…").font(.system(size: 13)).foregroundStyle(Theme.dim)
            Spacer()
            Button("Stop") { store.stopSetupTurn() }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.rule)
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(hex: 0x202020)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
    }

    func errorBox(_ e: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.strike)
            Text(e).font(.system(size: 12)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer()
            Button("Try again") { store.retrySetup() }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.rule)
        }.padding(12).background(RoundedRectangle(cornerRadius: 8).fill(Theme.strike.opacity(0.12)))
    }

    func issueList(_ issues: [SetupIssue]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("\(issues.count) thing\(issues.count == 1 ? "" : "s") to settle before writing", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
            ForEach(issues.prefix(6)) { i in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: i.severity == .error ? "xmark.octagon.fill" : "exclamationmark.circle").font(.system(size: 11))
                        .foregroundStyle(i.severity == .error ? Theme.strike : .orange).padding(.top, 1)
                    Text(i.text).font(.system(size: 12)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if i.severity == .warning || i.id.hasPrefix("cf-") {
                        Button(i.id.hasPrefix("cf-") ? "Settled" : "Keep as is") { store.acceptSetupIssue(i.id) }
                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.rule)
                            .help(i.id.hasPrefix("cf-") ? "You've dealt with this — remove the flag" : "This is intended — stop flagging it")
                    }
                }
            }
            if issues.count > 6 { Text("+ \(issues.count - 6) more — Claude takes them one at a time.").font(.system(size: 11)).foregroundStyle(Theme.dim) }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.orange.opacity(0.35), lineWidth: 1))
    }

    func finishBanner(_ s: NovelSetup, _ issues: [SetupIssue]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if s.canFinish {
                Label("The plan is complete and holds together", systemImage: "checkmark.seal.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.good)
                Text("Everything is decided, Margin's checks are clear, and Claude's coherence review found nothing left. Finishing accepts the planned cast, places, rules and setups into the roadmap and writes the compact writing brief Claude works from.")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                Toggle(s.adopted ? "Then let Claude write chapter \(store.chapters.count + 1) from the first card" : "Then let Claude write chapter 1 from the first card", isOn: $writeFirst).font(.system(size: 12))
                if s.adopted {
                    Text("Your own Story Bible, Style Guide and Series Planning move to Reference Material › Before Margin; Margin writes the planned ones in their place.")
                        .font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
                HStack { Spacer(); bigButton("Finish planning", icon: "flag.checkered", enabled: true) {
                    let adopted = s.adopted
                    store.finishSetup()
                    if writeFirst { if adopted { store.activity = .claude; store.writeChapters(count: 1, brief: "") } else { store.writeFirstChapter() } }
                } }
            } else if !issues.isEmpty {
                Label("Everything is decided — \(issues.count) issue\(issues.count == 1 ? "" : "s") left", systemImage: "checklist").font(.system(size: 14, weight: .semibold)).foregroundStyle(.orange)
                Text("Planning ends when the plan holds together. Answer the cards below; Claude works through the issues one by one.").font(.system(size: 12)).foregroundStyle(Theme.dim)
            } else {
                Label("Everything is decided", systemImage: "checklist.checked").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.rule)
                Text("Last step: Claude reads the whole plan against itself — rules vs. events, setups vs. payoffs, wants vs. arcs, timeline — and flags anything that doesn't hold.")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                HStack { Spacer(); bigButton("Run the coherence review", icon: "checkmark.shield", enabled: !store.setupBusy) {
                    store.setupSend("[REVIEW] The author asks for the full coherence review now.")
                } }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill((s.canFinish ? Theme.good : Theme.accent).opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke((s.canFinish ? Theme.good : Theme.accent).opacity(0.4), lineWidth: 1))
    }

    func earlier(_ s: NovelSetup) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(s.history.suffix(12).reversed().enumerated()), id: \.offset) { _, h in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.question).font(.system(size: 11)).foregroundStyle(Theme.dim)
                        Text(h.answer).font(.system(size: 12)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.padding(.top, 6)
        } label: { Text("Decisions so far (\(s.history.count))").font(.system(size: 12)).foregroundStyle(Theme.dim) }
    }

    // MARK: Right: decided / roadmap / documents

    func right(_ s: NovelSetup, _ issues: [SetupIssue]) -> some View {
        VStack(spacing: 0) {
            Picker("", selection: $pane) {
                Text("Decided").tag(0); Text("Roadmap").tag(1); Text("Documents").tag(2)
            }.pickerStyle(.segmented).labelsHidden().padding(12)
            switch pane {
            case 1:
                VStack(alignment: .leading, spacing: 6) {
                    let planned = store.roadmap.nodes.filter { $0.origin == "planning" }
                    Text("\(planned.count) nodes and \(store.roadmap.cards.filter { $0.origin == "planning" }.count) chapter cards from the plan — accepted when planning is finished.")
                        .font(.system(size: 11)).foregroundStyle(Theme.dim).padding(.horizontal, 12)
                    RoadmapCanvas().environmentObject(store)
                }
            case 2:
                VStack(spacing: 6) {
                    Picker("", selection: $doc) { ForEach(SetupDoc.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().padding(.horizontal, 12)
                    ScrollView {
                        Text(store.setupDocText(doc)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    }
                }
            default:
                decided(s, issues)
            }
        }
    }

    func decided(_ s: NovelSetup, _ issues: [SetupIssue]) -> some View {
        let flagged = Dictionary(grouping: issues, by: { $0.about })
        let topics = allTopics ? s.topics : s.topics.filter { $0.id == s.topic }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Toggle("All topics", isOn: $allTopics).toggleStyle(.switch).controlSize(.mini).font(.system(size: 11)).foregroundStyle(Theme.dim)
                ForEach(topics) { t in
                    VStack(alignment: .leading, spacing: 10) {
                        Label(t.title, systemImage: t.icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        ForEach(t.keys, id: \.self) { k in
                            if let f = SetupCatalog.field(k) {
                                fieldRow(f.title, hint: f.hint, value: s.values[k] ?? "", changed: s.changed.contains(k), flags: flagged[k] ?? []) { store.editSetupValue(k, $0) }
                            }
                        }
                        ForEach(t.lists, id: \.self) { lid in
                            if let l = SetupCatalog.list(lid) { listBlock(l, s, flagged) }
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0x1E1E1E)))
                }
            }.padding(.horizontal, 12).padding(.bottom, 16)
        }
    }

    func listBlock(_ l: SetupList, _ s: NovelSetup, _ flagged: [String: [SetupIssue]]) -> some View {
        let es = s.entries(l.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(l.title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(Theme.dim)
                Spacer()
                Text(s.minimum(l) > 0 ? "\(es.count) / \(s.minimum(l))+" : "\(es.count)").font(.system(size: 10).monospacedDigit()).foregroundStyle(es.count >= s.minimum(l) ? Theme.good : .orange)
            }
            if es.isEmpty { Text(s.minimum(l) > 0 ? "None yet — coming up." : "None (optional).").font(.system(size: 11)).foregroundStyle(Theme.dim) }
            ForEach(es) { e in
                let key = "\(l.id):\(e.name)"
                let fl = flagged[key] ?? []
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(e.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        if s.changed.contains(key) { Text("new").font(.system(size: 9, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(Theme.accent)).foregroundStyle(.white) }
                        Spacer()
                        Button { store.removeSetupEntry(l.id, e.name) } label: { Image(systemName: "trash").font(.system(size: 10)) }
                            .buttonStyle(.plain).foregroundStyle(Theme.dim).help("Remove \(e.name)")
                    }
                    ForEach(fl) { i in flagLine(i) }
                    ForEach(l.fields, id: \.key) { f in
                        let v = e.fields[f.key] ?? ""
                        if !v.isEmpty || l.required.contains(f.key) {
                            fieldRow(f.label, hint: l.required.contains(f.key) ? "required" : "", value: v, changed: false, flags: [], compact: true) {
                                store.editSetupEntry(l.id, e.name, field: f.key, $0)
                            }
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x262626)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(!fl.isEmpty ? Color.orange.opacity(0.7) : s.changed.contains(key) ? Theme.accent.opacity(0.7) : .clear, lineWidth: 1))
            }
            ForEach(flagged[l.id] ?? []) { i in flagLine(i) }
        }
    }

    func flagLine(_ i: SetupIssue) -> some View {
        Label(i.text, systemImage: i.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
            .font(.system(size: 11)).foregroundStyle(i.severity == .error ? Theme.strike : .orange).fixedSize(horizontal: false, vertical: true)
    }

    func fieldRow(_ title: String, hint: String, value: String, changed: Bool, flags: [SetupIssue], compact: Bool = false, set: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: compact ? 10.5 : 11, weight: .medium)).foregroundStyle(Theme.dim)
                if value.isEmpty { Text(hint == "required" ? "open" : "open — \(hint)").font(.system(size: 10)).foregroundStyle(.orange.opacity(0.8)).lineLimit(1) }
                if changed { Circle().fill(Theme.accent).frame(width: 6, height: 6) }
            }
            TextField("", text: Binding(get: { value }, set: set), axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: compact ? 12 : 12.5)).foregroundStyle(Theme.text)
                .lineLimit(1...8)
                .padding(.horizontal, 7).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.22)))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(!flags.isEmpty ? Color.orange.opacity(0.8) : changed ? Theme.accent.opacity(0.6) : Theme.border, lineWidth: 1))
            ForEach(flags) { flagLine($0) }
        }
    }

    // MARK: Bits

    func editor(_ text: Binding<String>, placeholder: String, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if text.wrappedValue.isEmpty {
                Text(placeholder).font(.system(size: 13)).foregroundStyle(Theme.dim.opacity(0.7)).padding(.horizontal, 12).padding(.vertical, 10).allowsHitTesting(false)
            }
            TextEditor(text: text).font(.system(size: 13)).scrollContentBackground(.hidden).padding(.horizontal, 7).padding(.vertical, 6)
        }
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.25)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 1))
    }

    func bigButton(_ title: String, icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(enabled ? Theme.accent : Color(hex: 0x3A3A3A)))
                .foregroundStyle(enabled ? .white : Theme.dim)
        }.buttonStyle(.plain).disabled(!enabled || store.setupBusy)
    }

    func ghost(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 12)).lineLimit(1).fixedSize().padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).stroke(Theme.border, lineWidth: 1)).foregroundStyle(Theme.text)
        }.buttonStyle(.plain).disabled(store.setupBusy)
    }
}

/// Asks for a working title, then starts the planning session.
@MainActor
func promptNewNovel(_ store: ProjectStore) {
    let a = NSAlert()
    a.messageText = "Start a new novel"
    a.informativeText = "Margin creates a folder for it in your novels folder and walks you through planning it — story bible, style, plan and roadmap — before the first chapter."
    let stack = NSStackView(frame: NSRect(x: 0, y: 0, width: 280, height: 56))
    stack.orientation = .vertical; stack.spacing = 8
    let f = NSTextField(string: "")
    f.placeholderString = "Working title (rename any time)"
    let au = NSTextField(string: NovelIdentity.defaultAuthor)
    au.placeholderString = "Author (pen name)"
    for x in [f, au] { x.translatesAutoresizingMaskIntoConstraints = false; stack.addArrangedSubview(x); x.widthAnchor.constraint(equalToConstant: 280).isActive = true }
    a.accessoryView = stack
    a.addButton(withTitle: "Start planning"); a.addButton(withTitle: "Cancel")
    a.window.initialFirstResponder = f
    if a.runModal() == .alertFirstButtonReturn {
        let name = au.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { NovelIdentity.defaultAuthor = name }
        store.startNewNovel(named: f.stringValue)
    }
}
