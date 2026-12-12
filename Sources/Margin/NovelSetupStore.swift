import Foundation

// MARK: - Creating a planned novel, and Claude's side of the brainstorm
//
// Each turn is one short `claude -p` call: no tools, Margin's own small system prompt instead of Claude Code's,
// structured JSON out, and `--resume` so earlier turns come from the prompt cache instead of being re-sent.

enum SetupAI {
    static var model: String {
        get { UserDefaults.standard.string(forKey: "setupModel") ?? "sonnet" }
        set { UserDefaults.standard.set(newValue, forKey: "setupModel") }
    }

    static let schema = #"""
    {"type":"object","properties":{
      "react":{"type":"string"},
      "set":{"type":"array","items":{"type":"object","properties":{"key":{"type":"string"},"value":{"type":"string"}},"required":["key","value"]}},
      "add":{"type":"array","items":{"type":"object","properties":{"list":{"type":"string"},"name":{"type":"string"},"rename":{"type":"string"},
        "fields":{"type":"array","items":{"type":"object","properties":{"key":{"type":"string"},"value":{"type":"string"}},"required":["key","value"]}}},
        "required":["list","name","fields"]}},
      "next":{"type":"object","properties":{"topic":{"type":"string"},"same":{"type":"boolean"},"problem":{"type":"string"},"question":{"type":"string"},
        "multi":{"type":"boolean"},"options":{"type":"array","items":{"type":"object","properties":{"title":{"type":"string"},"detail":{"type":"string"}},"required":["title","detail"]}}},
        "required":["topic","problem","question","options"]},
      "flags":{"type":"array","items":{"type":"object","properties":{"about":{"type":"string"},"note":{"type":"string"}},"required":["about","note"]}},
      "resolve":{"type":"array","items":{"type":"string"}}
    },"required":["react","next"]}
    """#

    static func system(deep: Bool, adopted: Bool = false) -> String {
        """
        You are the author's brainstorming partner inside Margin, \(adopted ? adoptedMode : "planning a new novel before any chapter is written.") Talk like a sharp, warm co-writer \
        sitting next to them: react to what they said, notice consequences and connections, push back honestly when an idea is weak or contradicts \
        something, get excited when it's earned. Then pose the next decision. The app turns your JSON into cards and fills the documents itself, so be brief.

        Reply ONLY with JSON matching the schema:
        - react: your reaction to the author's last answer, ≤60 words, no preamble. If you re-ask, say why.
        - set: fields this answer decided, as {key, value}. Write values as finished bible text: concrete and specific, usually 1–3 sentences, items separated by "; ". \
        Merge the picked option(s) with the author's comment faithfully — the comment wins over the option. One answer may settle several fields. \
        Don't set anything the author hasn't effectively decided, unless they asked you to decide or fill.
        - add: list entries {list, name, fields:[{key,value}]}. Same name updates that entry (only the fields you send change); "rename" renames it.
        - next: the next decision card —
          topic: the topic id it belongs to;
          problem: what has to be decided and why it matters for THIS story, tied to what's already decided (≤45 words);
          question: one clear question;
          options: 2–5 distinct, concrete suggestions that fit everything decided — not generic, not variations of one idea, at least one bold or unexpected; \
        title ≤8 words, detail 1–2 sentences on what it is and what it gives the story;
          multi: true when options can be combined;
          same: true when you ask the same question again because the comment changed the picture, was unclear, or conflicts with canon — rebuild the options around the comment.

        How to work: one decision per card. Follow the app's [OPEN] list: finish the current topic's open items, then move to the next topic in order. \
        Small related fields may share one card. Develop each main character on its own cards (several fields per card is fine). Never contradict decided facts. \
        Keep it the author's story: offer, don't impose. Write in the author's language.

        App messages: [START] (title + spark), [ANSWER] (picked options and/or comment), [MORE] (same question, fresh different options, same:true), \
        [YOU DECIDE] (choose the best option yourself, set it, explain in react), [FILL] (draft ALL open items of the current topic from what's decided, set/add them, \
        tell the author in react to check them, then the next card), [EDITED] (the author changed values by hand — accept them), [JUMP] (continue with that topic), \
        [REVIEW] (everything required is decided: do a full coherence review — see below).

        Coherence is the point of this session: the plan must become a system with firm rules and objectives that can't drift while writing.
        - [ISSUES] lists problems Margin's checks found (⛔ blocking, ⚠ warning). Deal with the FIRST one on your next card before anything else: \
        explain it in problem, offer concrete fixes as options (for a ⚠ warning, one option may be to keep it knowingly). Fix it via set/add once the author answers.
        - flags: whenever you notice a contradiction, a payoff without setup, a rule a planned event would break, a motivation that doesn't fit an arc, \
        a timeline impossibility — or whenever you had to GUESS or are not sure the author meant something — add a flag {about: field key or "list:name", note}. \
        Never guess silently. Flags are shown to the author and block the end of planning until settled.
        - resolve: ids of flags (from [ISSUES], the ones starting "cf-") that the author's answer settled.
        - On [REVIEW]: check the WHOLE plan against itself (rules vs. planned events, setups vs. payoffs, character wants/needs vs. arcs, ending vs. spine, \
        timeline, power progression vs. escalation, voice vs. genre). Report every problem as a flag and start a card on the first. \
        If and only if there is nothing left, return no flags and a card asking whether they want to change anything before writing.

        \(deep ? completeMode : "")
        Topics in order, with field keys and lists:
        \(SetupCatalog.compact(deep: deep))
        """
    }

    static let adoptedMode = """
    planning a novel that is already partly written. The written chapters are canon unless the author says otherwise, and the \
    author's own documents are the starting point: fill what they settle, ask the author to confirm what you inferred or had to guess, \
    and fill the gaps together. Never contradict a written chapter without flagging it. App message [ADOPT] hands you the documents \
    and chapters once; later turns build on it.
    """

    static let completeMode = """
    COMPLETE SERIES PLAN: the author wants most of the novel planned before writing — a long serial that must not drift over millions of words. \
    Work like a showrunner: fix the scale (length, arcs, budget) first; settle the ending and the load-bearing beats before the middle and plan backwards \
    from them; decide the truth of every mystery before its clues and put each clue in an arc before the reveal; give the antagonist a hidden plan that \
    runs offscreen on its own timeline; fix the whole power scale and its ceiling now (controlled escalation — each arc one step bigger, climaxes about \
    different things); plan deaths, exits and betrayals so they can be foreshadowed; give every arc its own antagonist, question, new world element and \
    consequence. Name what may flex. Ask in arc numbers ("Arc 3") so Margin can check the order.

    """

    struct Reply: Decodable {
        struct KV: Decodable { var key: String; var value: String }
        struct Add: Decodable { var list: String; var name: String; var rename: String?; var fields: [KV] }
        struct Next: Decodable { var topic: String; var same: Bool?; var problem: String; var question: String; var multi: Bool?; var options: [SetupOption] }
        var react: String
        var set: [KV]?
        var add: [Add]?
        var next: Next?
        struct Flag: Decodable { var about: String; var note: String }
        var flags: [Flag]?
        var resolve: [String]?
    }
}

extension ProjectStore {
    // MARK: Creating the folder

    /// Creates the folder structure for a new novel and opens it with the planning session in front.
    func startNewNovel(named raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        guard !name.isEmpty else { toast = "Give the novel a working title first."; return }
        let lib = Library.folder ?? Library.suggested
        let dir = lib.appendingPathComponent(name)
        let fm = FileManager.default
        guard !fm.fileExists(atPath: dir.path) else { toast = "A folder called “\(name)” already exists in \(lib.lastPathComponent) — pick another title or open it."; return }
        do {
            for sub in ["Chapters", "Reference Material", "Proofreading", "Upload", ".margin"] {
                try fm.createDirectory(at: dir.appendingPathComponent(sub), withIntermediateDirectories: true)
            }
            let setup = NovelSetup(title: name)
            for d in SetupDoc.allCases {
                if let t = templateText(d.rawValue) { try SetupRender.render(d, template: t, setup: setup).write(to: dir.appendingPathComponent(d.file), atomically: true, encoding: .utf8) }
            }
            try "# Editing lessons — \(name)\n\nStanding rules for every chapter. Add a line whenever you correct the same thing twice.\n\n".write(
                to: dir.appendingPathComponent(".margin/lessons.md"), atomically: true, encoding: .utf8)
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
            var ps = ProjectSettings(); ps.chapterFolder = "Chapters"
            try enc.encode(ps).write(to: dir.appendingPathComponent(".margin/settings.json"))
            try enc.encode(setup).write(to: dir.appendingPathComponent(".margin/setup.json"))
        } catch { toast = "Couldn't create the novel: \(error.localizedDescription)"; return }
        open(dir)
    }

    func loadSetup() {
        setup = load(NovelSetup.self, "setup.json")
        setupBusy = false; setupError = nil
    }

    func saveSetup() {
        guard let s = setup else { return }
        store(s, "setup.json")
        writeSetupDocs()
        syncSetupRoadmap()
    }

    /// Closes the novel (planning stays where it was and continues next time it's opened).
    func closeNovel() {
        setupProcess?.terminate()
        saveSetup()
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        for p in Array(drafts.keys) { save(p) }
        stopLock()
        root = nil
        setup = nil
        UserDefaults.standard.removeObject(forKey: "lastProject")
    }

    func setupDocText(_ d: SetupDoc) -> String {
        guard let s = setup, let t = templateText(d.rawValue) else { return "" }
        return SetupRender.render(d, template: t, setup: s)
    }

    private func writeSetupDocs() {
        guard let root, let s = setup else { return }
        // An existing novel's own documents stay untouched until planning is finished (then they move aside first).
        if s.adopted && !s.done { return }
        for d in SetupDoc.allCases {
            guard let t = templateText(d.rawValue) else { continue }
            let text = SetupRender.render(d, template: t, setup: s)
            let u = root.appendingPathComponent(d.file)
            if (try? String(contentsOf: u, encoding: .utf8)) != text { try? text.write(to: u, atomically: true, encoding: .utf8); texts[d.file] = nil }
        }
        if s.isComplete || s.done { try? SetupRender.brief(s).write(to: root.appendingPathComponent(".margin/brief.md"), atomically: true, encoding: .utf8) }
    }

    // MARK: Roadmap, built in the background

    static func planningID(_ prefix: String, _ name: String) -> String {
        let slug = name.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.prefix(5).joined(separator: "-")
        return "pl-\(prefix)-\(slug.isEmpty ? "x" : slug)"
    }

    /// Mirrors the planned cast, places, rules, setups and chapter cards into the roadmap as proposals.
    func syncSetupRoadmap() {
        guard let s = setup, roadLoadError == nil else { return }
        var wanted: [RoadNode] = []
        func node(_ kind: RoadNodeKind, _ prefix: String, _ e: SetupEntry, _ summary: String?, status: String? = nil) {
            var n = RoadNode(id: Self.planningID(prefix, e.name), kind: kind, title: e.name, summary: summary ?? "", origin: "planning", proposed: true,
                             comment: "From the planning session.", created: Date())
            n.status = status
            wanted.append(n)
        }
        for e in s.entries("characters") { node(.character, "ch", e, [e.fields["role"], e.fields["want"].map { "Wants " + $0 }].compactMap { $0 }.joined(separator: ". "), status: "alive") }
        for e in s.entries("cast") { node(.character, "ch", e, e.fields["role"], status: "alive") }
        for e in s.entries("places") { node(.place, "pl", e, e.fields["look"]) }
        for e in s.entries("factions") { node(.lore, "fa", e, "Faction. " + (e.fields["goal"] ?? "")) }
        for e in s.entries("rules") { node(.lore, "ru", e, [e.fields["rule"], e.fields["cost"].map { "Cost: " + $0 }].compactMap { $0 }.joined(separator: " ")) }
        for e in s.entries("antagonists") where !s.entries("characters").contains(where: { $0.name == e.name }) {
            node(.character, "ch", e, [e.fields["arc"], e.fields["goal"]].compactMap { $0 }.joined(separator: " — "), status: "alive")
        }
        for e in s.entries("mysteries") { node(.thread, "my", e, [e.fields["question"], e.fields["reveal"].map { "Reveal: " + $0 }].compactMap { $0 }.joined(separator: " "), status: "open") }
        for e in s.entries("history") { node(.lore, "hi", e, [e.fields["when"], e.fields["what"]].compactMap { $0 }.joined(separator: ": ")) }
        for e in s.entries("tiers") { node(.lore, "ti", e, "Power tier. " + (e.fields["abilities"] ?? "")) }
        for e in s.entries("threads") { node(.thread, "th", e, [e.fields["seed"], e.fields["payoff"].map { "Payoff: " + $0 }].compactMap { $0 }.joined(separator: " "), status: "open") }

        // An existing novel's roadmap may already know them (mapped from the chapters): don't add a second node.
        let known = Set(roadmap.nodes.filter { $0.origin != "planning" }.map { "\($0.kind.rawValue)|\($0.title.lowercased())" })
        wanted.removeAll { known.contains("\($0.kind.rawValue)|\($0.title.lowercased())") }
        var map = roadmap
        let wantedIDs = Set(wanted.map(\.id))
        // Planning proposals that no longer exist in the plan go; accepted nodes are the author's and stay.
        map.nodes.removeAll { $0.origin == "planning" && $0.isProposed && !wantedIDs.contains($0.id) }
        for w in wanted {
            if let i = map.nodes.firstIndex(where: { $0.id == w.id }) {
                guard map.nodes[i].isProposed else { continue }
                map.nodes[i].title = w.title; map.nodes[i].summary = w.summary; map.nodes[i].status = w.status
            } else { map.nodes.append(w) }
        }
        // Chapter cards mirror the plan only while planning; afterwards writing uses them up (cardsDone), and
        // rebuilding them would hand "write the next chapter" chapter 1 again.
        if !s.done { map.cards.removeAll { $0.origin == "planning" } }
        for (i, e) in s.entries("chapters").enumerated() where !s.done {
            let syn = [e.fields["purpose"], e.fields["beats"]].compactMap { $0 }.joined(separator: " — ")
            map.cards.append(PlanCard(id: "card-" + Self.planningID("c\(i + 1)", e.name).dropFirst(3), title: e.name, synopsis: syn, order: Double(i + 1), origin: "planning"))
        }
        let before = (roadmap.nodes.map { "\($0.id)|\($0.title)|\($0.summary)" }, roadmap.cards.map { "\($0.id)|\($0.synopsis)" })
        let after = (map.nodes.map { "\($0.id)|\($0.title)|\($0.summary)" }, map.cards.map { "\($0.id)|\($0.synopsis)" })
        guard before != after else { return }
        RoadLayout.autoPlace(&map, chapters: chapterPaths)
        roadmap = map
        saveRoadmap()
    }

    // MARK: Talking to Claude

    /// The message for one turn: what the author did, plus the open items so Claude knows where it stands.
    func setupMessage(_ action: String) -> String {
        guard var s = setup else { return action }
        var m = action
        if !s.edited.isEmpty {
            let lines = s.edited.compactMap { k -> String? in
                if let f = SetupCatalog.field(k) { return "\(f.key): \(s.value(k))" }
                if k.hasPrefix("accepted:") { return "the author keeps \(k.dropFirst(9)) as it is" }
                let parts = k.split(separator: ":", maxSplits: 1).map(String.init)
                guard parts.count == 2, let e = s.entries(parts[0]).first(where: { $0.name == parts[1] }) else { return parts.count == 2 ? "\(parts[0]) “\(parts[1])” removed" : nil }
                return "\(parts[0]) “\(e.name)”: " + e.fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
            }
            m += "\n[EDITED] " + lines.joined(separator: "\n")
            s.edited = []
            setup = s
        }
        let issues = s.issues
        if !issues.isEmpty {
            m += "\n[ISSUES] " + issues.prefix(8).map { "\($0.severity == .error ? "⛔" : "⚠") \($0.id): \($0.text)" }.joined(separator: "\n")
        }
        let topics = s.topics
        if let cur = topics.first(where: { $0.id == s.topic }), !s.isComplete(cur) {
            let next = topics.drop { $0.id != cur.id }.dropFirst().first { !s.isComplete($0) }
            m += "\n[OPEN] topic \(cur.id): \(s.open(in: cur).joined(separator: "; "))" + (next.map { ". Then: \($0.id)" } ?? "")
        } else if let t = s.firstOpenTopic {
            m += "\n[OPEN] topic \(s.topic) is complete. Move on to topic \(t.id): \(s.open(in: t).joined(separator: "; "))"
        } else if issues.isEmpty {
            m += "\n[REVIEW] Everything required is decided."
        } else {
            m += "\n[OPEN] Everything required is decided — settle the issues above first."
        }
        return m
    }

    func retrySetup() { setupSend("", raw: lastSetupMessage) }

    func setupSend(_ action: String, raw: String? = nil) {
        guard var s = setup, !setupBusy else { return }
        guard let exe = ClaudeCLI.find() else { setupError = "Claude Code wasn't found — it ships with the Claude desktop app (Code tab)."; return }
        guard let dir = marginDir else { return }
        let message = raw.flatMap { $0.isEmpty ? nil : $0 } ?? setupMessage(action)
        lastSetupMessage = message
        s = setup ?? s
        let fresh = s.sessionID == nil
        if fresh { s.sessionID = UUID().uuidString.lowercased() }
        s.started = true
        setup = s
        saveSetup()
        setupBusy = true; setupError = nil
        runSetupTurn(exe: exe, dir: dir, session: s.sessionID!, fresh: fresh, message: message, retried: false)
    }

    private func runSetupTurn(exe: URL, dir: URL, session: String, fresh: Bool, message: String, retried: Bool) {
        let p = Process()
        p.executableURL = exe
        p.currentDirectoryURL = dir
        p.arguments = ["-p", message, "--output-format", "json", "--tools", "", "--strict-mcp-config", "--setting-sources", "",
                       "--model", SetupAI.model, "--system-prompt", SetupAI.system(deep: setup?.deep ?? false, adopted: setup?.adopted ?? false), "--json-schema", SetupAI.schema]
            + (fresh ? ["--session-id", session] : ["--resume", session])
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (env["PATH"] ?? "/usr/bin:/bin") + ":/opt/homebrew/bin:/usr/local/bin"
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { setupBusy = false; setupError = "Couldn't start Claude: \(error.localizedDescription)"; return }
        setupProcess = p
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let status = p.terminationStatus, reason = p.terminationReason
            DispatchQueue.main.async {
                guard let self else { return }
                self.setupProcess = nil
                if reason == .uncaughtSignal { self.setupBusy = false; return }   // stopped by the author
                let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                if let so = obj?["structured_output"], let d = try? JSONSerialization.data(withJSONObject: so),
                   let reply = try? JSONDecoder().decode(SetupAI.Reply.self, from: d) {
                    self.applySetupReply(reply)
                    return
                }
                // The session may be gone (other Mac, cleared cache): start a new one with everything decided so far.
                if !retried, !fresh, var s = self.setup {
                    s.sessionID = UUID().uuidString.lowercased()
                    self.setup = s
                    let recap = "[START] Continuing a planning session whose history was lost. Decided so far:\n\(s.digest)\n\(message)"
                    self.runSetupTurn(exe: exe, dir: dir, session: s.sessionID!, fresh: true, message: recap, retried: true)
                    return
                }
                self.setupBusy = false
                let e = (obj?["result"] as? String) ?? String(decoding: errData, as: UTF8.self)
                self.setupError = status == 0 && e.isEmpty ? "Claude's answer couldn't be read — try again." : String(e.trimmingCharacters(in: .whitespacesAndNewlines).suffix(400))
                    + (e.lowercased().contains("log") ? " (Open the Claude app once and sign in.)" : "")
            }
        }
    }

    func applySetupReply(_ r: SetupAI.Reply) {
        guard var s = setup else { return }
        s.changed = []
        for kv in r.set ?? [] { s.set(kv.key, kv.value) }
        for a in r.add ?? [] {
            s.upsert(list: a.list, name: a.name, rename: a.rename, fields: Dictionary(a.fields.map { ($0.key, $0.value) }, uniquingKeysWith: { $1 }))
        }
        let wasReview = lastSetupMessage.contains("[REVIEW]")
        let resolved = Set(r.resolve ?? [])
        s.flags.removeAll { resolved.contains($0.id) }
        var n = (s.flags.compactMap { Int($0.id.dropFirst(3)) }.max() ?? s.history.count * 10)
        for f in r.flags ?? [] where !f.note.trimmingCharacters(in: .whitespaces).isEmpty {
            n += 1
            s.flags.append(SetupFlag(id: "cf-\(n)", about: f.about, note: f.note))
        }
        if !s.changed.isEmpty || !(r.flags ?? []).isEmpty { s.reviewed = false }
        if wasReview, (r.flags ?? []).isEmpty, s.isComplete, s.issues.isEmpty { s.reviewed = true }
        s.react = r.react
        if let n = r.next, !n.options.isEmpty || !n.question.isEmpty {
            s.card = SetupCard(topic: SetupCatalog.topic(n.topic) != nil ? n.topic : s.topic, problem: n.problem, question: n.question,
                               options: Array(n.options.prefix(5)), multi: n.multi, same: n.same)
            s.topic = s.card!.topic
        }
        setup = s
        setupBusy = false
        saveSetup()
    }

    func stopSetupTurn() { setupProcess?.terminate() }

    /// The author's answer to the current card.
    func answerSetup(picked: [Int], comment: String) {
        guard var s = setup, let c = s.card else { return }
        let chosen = picked.sorted().compactMap { c.options.indices.contains($0) ? c.options[$0] : nil }
        let comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        var answer = chosen.map(\.title).joined(separator: " + ")
        if !comment.isEmpty { answer += answer.isEmpty ? comment : " — “\(comment)”" }
        s.history.append(SetupTurn(question: c.question, answer: answer, date: Date()))
        setup = s
        var msg = "[ANSWER] to “\(c.question)”:"
        if !chosen.isEmpty { msg += " picked " + chosen.map { "“\($0.title)” (\($0.detail))" }.joined(separator: " + ") + "." }
        if !comment.isEmpty { msg += " Comment: \(comment)" }
        if chosen.isEmpty && comment.isEmpty { msg += " (nothing — ask differently)" }
        setupSend(msg)
    }

    /// A warning the author wants to keep as it is.
    func acceptSetupIssue(_ id: String) {
        guard var s = setup else { return }
        if id.hasPrefix("cf-") { s.flags.removeAll { $0.id == id } } else if !s.accepted.contains(id) { s.accepted.append(id) }
        s.edited.append("accepted:\(id)")
        setup = s
        saveSetup()
    }

    func editSetupValue(_ key: String, _ value: String) {
        guard var s = setup else { return }
        s.reviewed = false
        s.values[key] = value
        if !s.edited.contains(key) { s.edited.append(key) }
        setup = s
    }

    func editSetupEntry(_ list: String, _ name: String, field: String, _ value: String) {
        guard var s = setup, var es = s.lists[list], let i = es.firstIndex(where: { $0.name == name }) else { return }
        es[i].fields[field] = value
        s.lists[list] = es
        s.reviewed = false
        let k = "\(list):\(name)"
        if !s.edited.contains(k) { s.edited.append(k) }
        setup = s
    }

    func removeSetupEntry(_ list: String, _ name: String) {
        guard var s = setup else { return }
        s.lists[list]?.removeAll { $0.name == name }
        let k = "\(list):\(name)"
        if !s.edited.contains(k) { s.edited.append(k) }
        setup = s
        saveSetup()
    }

    /// Everything is decided: final documents, writing brief, voice targets, and the roadmap accepted.
    func finishSetup() {
        guard var s = setup, s.canFinish else { return }
        s.done = true
        s.card = nil
        s.paused = false
        setup = s
        if s.adopted { archiveOriginalDocs() }
        saveSetup()
        func range(_ k: String) -> (Double, Double)? {
            let nums = s.value(k).components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init)
            guard let a = nums.first else { return nil }
            return (a, nums.count > 1 ? nums[1] : a)
        }
        if let r = range("targets.sentence") { settings.sentenceMin = r.0; settings.sentenceMax = r.1 }
        if let r = range("targets.oneliners") { settings.oneLinerMin = r.0; settings.oneLinerMax = r.1 }
        if let r = range("targets.chapter") { settings.chapterMin = Int(r.0); settings.chapterMax = Int(r.1) }
        store(settings, "settings.json")
        for i in roadmap.nodes.indices where roadmap.nodes[i].origin == "planning" { roadmap.nodes[i].proposed = false }
        saveRoadmap()
        scanFiles()
        if bookSettings.title.isEmpty || bookSettings.title == projectName { bookSettings.title = s.title; saveBook() }
        renameFolder(to: s.title)
        toast = s.adopted
            ? "“\(s.title)” is planned. Your earlier documents are in Reference Material › Before Margin; the brief, bible, style guide and roadmap are ready."
            : "“\(s.title)” is planned. The brief, bible, style guide and roadmap are ready — Claude › Write next chapter starts chapter 1."
    }

    /// After planning: Claude writes chapter 1 from the brief and the first chapter card.
    func writeFirstChapter() {
        guard let s = setup, let first = s.entries("chapters").first else { return }
        activity = .claude
        let file = "Chapters/Chapter 001 - \(first.name.replacingOccurrences(of: "/", with: "-")).md"
        runClaude("\(claudeContext) Then write the first chapter as \(file) (start with `# \(first.name)`), following the first card in .margin/roadmap.json → \"cards\" " +
                  "(“\(first.name)”), the brief's voice and craft rules, and the chapter-length target. Afterwards remove that card from \"cards\", add the chapter's synopsis under \"chapters\", " +
                  "and add its plot-relevant events, wires and state changes to .margin/roadmap.json as proposals.")
    }
}
