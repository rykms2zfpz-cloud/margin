import Foundation
import AppKit

// MARK: - Voice & tone

extension ProjectStore {
    var targetProfile: VoiceProfile? { profiles.first(where: \.isTarget) ?? profiles.first }

    /// Builds a voice profile from files the author picks (reference novels, or their own best chapters).
    func buildProfile(name: String, urls: [URL], makeTarget: Bool) {
        guard !urls.isEmpty else { return }
        analyzing = "Reading \(urls.count) sample\(urls.count == 1 ? "" : "s")…"
        Task.detached(priority: .userInitiated) {
            let p = VoiceAnalyzer.profile(name: name, sources: urls)
            await MainActor.run {
                var p = p
                if makeTarget || self.profiles.isEmpty {
                    for i in self.profiles.indices { self.profiles[i].isTarget = false }
                    p.isTarget = true
                }
                self.profiles.append(p)
                self.saveProfiles()
                self.writeStyleSheet(p)
                self.analyzing = nil
                self.drifts = [:]
                self.toast = "Voice profile “\(p.name)” saved (\(p.words.formatted()) words analysed)."
                self.checkAllChapters()
            }
        }
    }

    func chooseSamples(name: String, makeTarget: Bool) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.plainText, .pdf, .html, .init(filenameExtension: "md")!, .init(filenameExtension: "epub")!]
        panel.directoryURL = root
        panel.message = "Pick sample texts whose voice you want to match: reference novels (EPUB, PDF, TXT) or your own best chapters (MD)."
        panel.prompt = "Analyse"
        if panel.runModal() == .OK { buildProfile(name: name, urls: panel.urls, makeTarget: makeTarget) }
    }

    func profileFromChapters(_ paths: [String], name: String) {
        buildProfile(name: name, urls: paths.compactMap { url($0) }, makeTarget: true)
    }

    func setTarget(_ p: VoiceProfile) {
        for i in profiles.indices { profiles[i].isTarget = profiles[i].id == p.id }
        saveProfiles(); drifts = [:]; checkAllChapters()
    }

    func deleteProfile(_ p: VoiceProfile) {
        profiles.removeAll { $0.id == p.id }
        saveProfiles(); drifts = [:]
    }

    func saveProfiles() { store(profiles, "voice-profiles.json") }

    func writeStyleSheet(_ p: VoiceProfile) {
        guard let root else { return }
        let safe = p.name.replacingOccurrences(of: "/", with: "-")
        let u = root.appendingPathComponent("Voice Profile — \(safe).md")
        try? VoiceAnalyzer.styleSheet(p).write(to: u, atomically: true, encoding: .utf8)
        scanFiles()
    }

    func checkAllChapters() {
        guard let p = targetProfile else { return }
        let items = chapters.map { ($0.path, text($0.path)) }
        analyzing = "Checking \(items.count) chapters against “\(p.name)”…"
        Task.detached(priority: .utility) {
            let out = Dictionary(uniqueKeysWithValues: items.map { ($0.0, VoiceAnalyzer.drift(path: $0.0, raw: $0.1, against: p)) })
            await MainActor.run { self.drifts = out; self.analyzing = nil }
        }
    }

    func drift(for path: String) -> ChapterDrift? {
        if let d = drifts[path] { return d }
        guard let p = targetProfile else { return nil }
        let d = VoiceAnalyzer.drift(path: path, raw: text(path), against: p)
        drifts[path] = d
        return d
    }
}

// MARK: - Publishing

extension ProjectStore {
    func saveExportSettings() { store(exportSettings, "export.json") }

    func exported(_ path: String) -> PlatformExporter.Chapter {
        PlatformExporter.convert(text(path), settings: exportSettings)
    }

    func copyForPlatform(_ path: String) {
        let open = annotations(for: path).count
        let c = exported(path)
        PlatformExporter.copy(c)
        toast = "“\(c.title)” copied for \(exportSettings.platform.rawValue) (\(c.words.formatted()) words)."
            + (open > 0 ? " Heads-up: \(open) open strike/note\(open == 1 ? "" : "s") in this chapter." : "")
    }

    func copyTitle(_ path: String) {
        PlatformExporter.copyTitle(exported(path))
        toast = "Title copied."
    }

    /// Exports chapters as upload pages (one per chapter + index) into a folder the author picks.
    func exportUploadPages(_ paths: [String]) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "Choose a folder for the upload pages."
        panel.directoryURL = root?.appendingPathComponent("Upload")
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        let chs = paths.map { exported($0) }
        func file(_ i: Int) -> String {
            let t = chs[i].title.replacingOccurrences(of: "[/:\\\\?%*|\"<>]", with: " ", options: .regularExpression)
            return String(format: "%03d - ", i + 1) + t + ".html"
        }
        for (i, c) in chs.enumerated() {
            let page = PlatformExporter.uploadPage(c, novel: projectName, index: i + 1, total: chs.count,
                                                   prev: i > 0 ? file(i - 1) : nil, next: i < chs.count - 1 ? file(i + 1) : nil)
            try? page.write(to: dir.appendingPathComponent(file(i)), atomically: true, encoding: .utf8)
        }
        let idx = PlatformExporter.indexPage(novel: projectName, entries: chs.enumerated().map { (file($0.offset), $0.element.title, $0.element.words) })
        try? idx.write(to: dir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        NSWorkspace.shared.open(dir.appendingPathComponent("index.html"))
        toast = "Exported \(chs.count) upload pages."
    }

    /// Readiness check before posting a chapter.
    func readiness(_ path: String) -> [(ok: Bool, text: String)] {
        let open = annotations(for: path)
        let words = wordCount(MarkdownRenderer.plain(text(path)))
        var hits = 0
        for r in rules where r.isEnabled && r.mode != .flag { hits += RuleEngine.scan(r, path: path, text: text(path)).count }
        var out: [(Bool, String)] = [
            (open.isEmpty, open.isEmpty ? "No open strikes or notes" : "\(open.count) open strike/note\(open.count == 1 ? "" : "s")"),
            (hits == 0, hits == 0 ? "All rule fixes applied" : "\(hits) rule fix\(hits == 1 ? "" : "es") not applied"),
            (drafts[path] == nil, drafts[path] == nil ? "Saved" : "Unsaved edits"),
            (words >= 800, "\(words.formatted()) words"),
        ]
        if let d = drift(for: path) { out.append((d.score >= 70, "Voice match \(d.score)/100 with “\(targetProfile?.name ?? "")”")) }
        return out
    }
}

// MARK: - Reader feedback

extension ProjectStore {
    func addFeedback(_ items: [String], url: String) {
        guard !items.isEmpty else { toast = "Nothing found — select a comment first, or open a page with comments/reviews."; return }
        let platform = Platform.allCases.first { p in
            let host = URL(string: p.url)?.host?.replacingOccurrences(of: "www.", with: "") ?? "§"
            return url.contains(host)
        }?.rawValue ?? (URL(string: url)?.host ?? "Web")
        let known = Set(feedback.map(\.text))
        let fresh = items.filter { !known.contains($0) }.map { ReaderFeedback(platform: platform, url: url, text: $0, path: guessChapter(url: url, text: $0)) }
        feedback.insert(contentsOf: fresh, at: 0)
        store(feedback, "feedback.json")
        toast = "Captured \(fresh.count) piece\(fresh.count == 1 ? "" : "s") of feedback."
        activity = .feedback
    }

    /// Tries to match the feedback to a chapter by number in the page URL or a quoted chapter title.
    private func guessChapter(url: String, text: String) -> String? {
        for c in chapters.reversed() {
            let n = c.name.components(separatedBy: " - ").last?.lowercased() ?? ""
            if n.count > 3, url.lowercased().contains(n.replacingOccurrences(of: " ", with: "-")) { return c.path }
        }
        return activePath
    }

    func feedbackToNote(_ f: ReaderFeedback) {
        guard let path = f.path ?? activePath else { toast = "Pick a chapter for this feedback first."; return }
        annotations.append(Annotation(path: path, kind: .note, anchor: Anchor(quote: "", prefix: "", suffix: "", hint: 0),
                                      note: "Reader feedback (\(f.platform)): \(f.text)"))
        saveAnnotations()
        if let i = feedback.firstIndex(of: f) { feedback[i].turnedIntoNote = true }
        store(feedback, "feedback.json")
        toast = "Added as a chapter note — it goes to Claude with the next inbox."
    }

    func setFeedbackChapter(_ f: ReaderFeedback, _ path: String?) {
        if let i = feedback.firstIndex(where: { $0.id == f.id }) { feedback[i].path = path; store(feedback, "feedback.json") }
    }

    func deleteFeedback(_ f: ReaderFeedback) {
        feedback.removeAll { $0.id == f.id }
        store(feedback, "feedback.json")
    }

    func openBrowser() {
        if !openTabs.contains("web:feedback") { openTabs.append("web:feedback") }
        activePath = "web:feedback"
    }
}

// MARK: - Templates

extension ProjectStore {
    static let templateNames = ["Story Bible", "Style Guide", "Series Planning"]

    func templateText(_ name: String) -> String? {
        let candidates = [Bundle.main.resourceURL?.appendingPathComponent("Templates/\(name) — Template.md"),
                          URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Templates/\(name) — Template.md")]
        for c in candidates.compactMap({ $0 }) { if let t = try? String(contentsOf: c, encoding: .utf8) { return t } }
        return nil
    }

    func hasDoc(_ name: String) -> Bool {
        allDocs.contains { $0.path.lowercased().contains(name.lowercased()) }
    }

    func createFromTemplate(_ name: String) {
        guard let root, let t = templateText(name) else { toast = "Template not found."; return }
        let u = root.appendingPathComponent("\(name).md")
        guard !FileManager.default.fileExists(atPath: u.path) else { openTab("\(name).md"); return }
        let filled = t.replacingOccurrences(of: "<Title>", with: projectName)
        try? filled.write(to: u, atomically: true, encoding: .utf8)
        scanFiles()
        openTab("\(name).md")
        toast = "Created \(name).md from the template."
    }
}
