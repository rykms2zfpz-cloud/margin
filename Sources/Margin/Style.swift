import Foundation
import NaturalLanguage
import SwiftUI

// MARK: - Baseline knowledge + learning
//
// Margin ships with a baseline of editing knowledge (Resources/Baseline/style-baseline.json): filter words,
// clichés, redundancies, dialogue-tag habits, echoes, rhythm, phone-length paragraphs… Each check has a
// starting confidence ("weight"). Every fix and every "ignore" the author makes adjusts that confidence —
// first across all projects (Application Support/Margin), then per novel (.margin/style-learning.json).

struct StyleCheck: Codable, Identifiable, Hashable {
    var id: String
    var category: String
    var kind: String            // words, phrases, regex, echo, starts, long-sentence, long-paragraph
    var weight: Double
    var message: String
    var words: [String]?
    var phrases: [String]?
    var pattern: String?
    var replace: String?
    var param: Double?
    var caseInsensitive: Bool?
    var pairs: [String: String]?     // kind "pairs": phrase → suggested replacement
    var source: String?
}

struct StyleBaseline: Codable { var version: Int; var name: String; var about: String; var checks: [StyleCheck] }

struct StyleHit: Identifiable, Hashable {
    let id = UUID()
    let check: String
    let range: NSRange
    let matched: String
    let replacement: String?
    var key: String { "\(check)\u{1F}\(StyleEngine.norm(matched))" }
}

struct StyleStat: Codable, Hashable { var fixed = 0; var ignored = 0 }

struct StyleLearning: Codable {
    var stats: [String: StyleStat] = [:]
    var ignoredText: [String: [String]] = [:]   // check id → normalized matches the author waved through
    var muted: [String] = []
    var unmuted: [String] = []                  // project override of a globally muted check
}

enum StyleEngine {
    static let priorStrength = 4.0

    static func loadBaseline() -> StyleBaseline? {
        let candidates = [Bundle.main.resourceURL?.appendingPathComponent("Baseline/style-baseline.json"),
                          URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/Baseline/style-baseline.json")]
        for c in candidates.compactMap({ $0 }) {
            if let d = try? Data(contentsOf: c), let b = try? JSONDecoder().decode(StyleBaseline.self, from: d) { return b }
        }
        return nil
    }

    /// Baseline weight, nudged by everything the author has fixed or ignored (globally, then in this project).
    static func weight(_ c: StyleCheck, global: StyleLearning, project: StyleLearning) -> Double {
        let k = priorStrength
        let g = global.stats[c.id] ?? StyleStat()
        let w1 = (Double(g.fixed) + c.weight * k) / (Double(g.fixed + g.ignored) + k)
        let p = project.stats[c.id] ?? StyleStat()
        return (Double(p.fixed) + w1 * k) / (Double(p.fixed + p.ignored) + k)
    }

    static func isActive(_ c: StyleCheck, global: StyleLearning, project: StyleLearning) -> Bool {
        if project.muted.contains(c.id) { return false }
        if global.muted.contains(c.id) && !project.unmuted.contains(c.id) { return false }
        return weight(c, global: global, project: project) >= 0.15
    }

    static func norm(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    static let stop: Set<String> = Set("""
    that this with have from they them their there then than were what when where which while your yours would could should been into just like back about over only some even also down more most much here said says asked again know knew felt feel left right still very well because before after around through though thought think something nothing anything everything someone anyone everyone other another these those each every make made making take took come came going gone look looked looking turned turn away being said tell told want wanted need needed time times hand hands head eyes face voice little long last first never always maybe might must shall will can't don't didn't wasn't couldn't wouldn't it's i'm that's what's there's he's she's we're they're i'd i've i'll you're you've let's
    """.split(whereSeparator: { $0.isWhitespace }).map(String.init))

    static func scan(_ text: String, checks: [StyleCheck], names: Set<String> = []) -> [StyleHit] {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var out: [StyleHit] = []
        // Skip headings and the hidden parts of Markdown.
        let skip: [NSRange] = {
            var r: [NSRange] = []
            ns.enumerateSubstrings(in: full, options: .byLines) { s, sr, _, _ in
                if let s, s.hasPrefix("#") { r.append(sr) }
            }
            return r
        }()
        func skipped(_ r: NSRange) -> Bool { skip.contains { NSIntersectionRange($0, r).length > 0 } }

        for c in checks {
            switch c.kind {
            case "words", "phrases":
                let list = (c.words ?? []) + (c.phrases ?? [])
                guard !list.isEmpty else { continue }
                let alts = list.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: "\\s+").replacingOccurrences(of: "'", with: "['’]") }
                guard let re = try? NSRegularExpression(pattern: "\\b(?:\(alts.joined(separator: "|")))\\b", options: [.caseInsensitive]) else { continue }
                for m in re.matches(in: text, range: full) where !skipped(m.range) {
                    out.append(StyleHit(check: c.id, range: m.range, matched: ns.substring(with: m.range), replacement: nil))
                }
            case "pairs":
                guard let pairs = c.pairs, !pairs.isEmpty else { continue }
                let lower = Dictionary(pairs.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
                let alts = pairs.keys.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: "\\s+") }
                guard let re = try? NSRegularExpression(pattern: "\\b(?:\(alts.joined(separator: "|")))\\b", options: [.caseInsensitive]) else { continue }
                for m in re.matches(in: text, range: full) where !skipped(m.range) {
                    let found = ns.substring(with: m.range)
                    guard var rep = lower[found.lowercased().replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)] else { continue }
                    if let f = found.first, f.isUppercase { rep = rep.prefix(1).uppercased() + rep.dropFirst() }
                    out.append(StyleHit(check: c.id, range: m.range, matched: found, replacement: rep))
                }
            case "regex":
                guard let p = c.pattern, let re = try? NSRegularExpression(pattern: p, options: c.caseInsensitive == true ? [.caseInsensitive] : []) else { continue }
                for m in re.matches(in: text, range: full) where m.range.length > 0 && !skipped(m.range) {
                    let rep = c.replace.map { re.replacementString(for: m, in: text, offset: 0, template: $0) }
                    out.append(StyleHit(check: c.id, range: m.range, matched: ns.substring(with: m.range), replacement: rep))
                }
            case "echo":
                out += echoes(text, window: Int(c.param ?? 40), names: names, check: c.id).filter { !skipped($0.range) }
            case "starts":
                out += starts(text, run: Int(c.param ?? 3), check: c.id).filter { !skipped($0.range) }
            case "long-sentence":
                let tok = NLTokenizer(unit: .sentence); tok.string = text
                tok.enumerateTokens(in: text.startIndex..<text.endIndex) { r, _ in
                    let nr = NSRange(r, in: text)
                    if wordCount(String(text[r])) > Int(c.param ?? 40), !skipped(nr) {
                        out.append(StyleHit(check: c.id, range: nr, matched: String(text[r].prefix(60)), replacement: nil))
                    }
                    return true
                }
            case "long-paragraph":
                ns.enumerateSubstrings(in: full, options: .byParagraphs) { s, sr, _, _ in
                    guard let s, !s.hasPrefix(">"), !s.hasPrefix("#"), wordCount(s) > Int(c.param ?? 110) else { return }
                    out.append(StyleHit(check: c.id, range: NSRange(location: sr.location, length: min(sr.length, 80)), matched: String(s.prefix(60)), replacement: nil))
                }
            default: break
            }
        }
        return out.sorted { $0.range.location < $1.range.location }
    }

    static func echoes(_ text: String, window: Int, names: Set<String>, check: String) -> [StyleHit] {
        guard let re = try? NSRegularExpression(pattern: "\\b\\p{L}[\\p{L}'’]{3,}\\b") else { return [] }
        let ns = text as NSString
        var last: [String: Int] = [:]
        var out: [StyleHit] = []
        var i = 0
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        // Words that recur all chapter long are motifs (the dial, the forest), not accidental echoes.
        var freq: [String: Int] = [:]
        for m in matches { freq[ns.substring(with: m.range).lowercased(), default: 0] += 1 }
        for m in matches {
            defer { i += 1 }
            let w = ns.substring(with: m.range)
            guard let f = w.unicodeScalars.first, !CharacterSet.uppercaseLetters.contains(f) else { continue }  // names, sentence starts
            var k = w.lowercased().replacingOccurrences(of: "’", with: "'")
            if k.hasSuffix("'s") { k = String(k.dropLast(2)) }
            if stop.contains(k) || names.contains(k) || k.count < 5 || (freq[w.lowercased()] ?? 0) > 5 { continue }
            if k.hasSuffix("s") && !k.hasSuffix("ss") { k = String(k.dropLast()) }
            if let p = last[k], i - p <= window {
                out.append(StyleHit(check: check, range: m.range, matched: w, replacement: nil))
            }
            last[k] = i
        }
        return out
    }

    static func starts(_ text: String, run: Int, check: String) -> [StyleHit] {
        let tok = NLTokenizer(unit: .sentence); tok.string = text
        var out: [StyleHit] = []
        var prev = "", count = 0
        tok.enumerateTokens(in: text.startIndex..<text.endIndex) { r, _ in
            let s = text[r]
            guard let wr = s.range(of: "\\p{L}[\\p{L}'’]*", options: .regularExpression) else { return true }
            let w = s[wr].lowercased()
            if w == prev { count += 1 } else { prev = w; count = 1 }
            if count >= run { out.append(StyleHit(check: check, range: NSRange(wr, in: text), matched: String(s[wr]), replacement: nil)) }
            return true
        }
        return out
    }

    /// What the author fixed between two versions: flagged matches that are gone afterwards.
    static func fixedCounts(old: [StyleHit], new: [StyleHit]) -> [String: Int] {
        var a: [String: Int] = [:], b: [String: Int] = [:]
        for h in old { a[h.key, default: 0] += 1 }
        for h in new { b[h.key, default: 0] += 1 }
        var out: [String: Int] = [:]
        for (k, n) in a where n > (b[k] ?? 0) {
            let check = String(k.split(separator: "\u{1F}", maxSplits: 1).first ?? "")
            out[check, default: 0] += min(3, n - (b[k] ?? 0))   // capped: deleting a whole scene isn't 20 "fixes"
        }
        return out
    }
}

// MARK: - Store

extension ProjectStore {
    static var globalStyleURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Margin/style-learning.json")
    }

    func loadStyle() {
        styleBaseline = StyleEngine.loadBaseline()?.checks ?? []
        styleLearning = load(StyleLearning.self, "style-learning.json") ?? StyleLearning()
        if let u = Self.globalStyleURL, let d = try? Data(contentsOf: u), let g = try? JSONDecoder().decode(StyleLearning.self, from: d) { globalStyleLearning = g }
        styleCache = [:]
    }

    func saveStyleLearning() {
        store(styleLearning, "style-learning.json")
        if let u = Self.globalStyleURL, let d = try? JSONEncoder().encode(globalStyleLearning) {
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: u, options: .atomic)
        }
        styleCache = [:]
        revision += 1
    }

    func styleWeight(_ c: StyleCheck) -> Double { StyleEngine.weight(c, global: globalStyleLearning, project: styleLearning) }
    var activeStyleChecks: [StyleCheck] { styleBaseline.filter { StyleEngine.isActive($0, global: globalStyleLearning, project: styleLearning) } }

    var roadNames: Set<String> {
        Set(roadmap.nodes.filter(\.kind.isEntity).flatMap { $0.names.flatMap { $0.lowercased().split(separator: " ").map(String.init) } })
    }

    /// Style hits for a chapter, minus what the author has waved through. Cached per text version.
    func styleHits(_ path: String) -> [StyleHit] {
        let t = text(path)
        let h = sha(t)
        if let c = styleCache[path], c.0 == h { return c.1 }
        let ignored = styleLearning.ignoredText.mapValues(Set.init)
        let hits = StyleEngine.scan(t, checks: activeStyleChecks, names: roadNames)
            .filter { !(ignored[$0.check]?.contains(StyleEngine.norm($0.matched)) ?? false) }
        styleCache[path] = (h, hits)
        return hits
    }

    /// Checks Margin is at least this sure about are underlined in the text; the rest are listed in the panel only.
    static let underlineThreshold = 0.5

    var styleHitCount: Int {
        guard let p = activePath, chapters.contains(where: { $0.path == p }) else { return 0 }
        let sure = Set(styleBaseline.filter { styleWeight($0) >= Self.underlineThreshold }.map(\.id))
        return styleHits(p).filter { sure.contains($0.check) }.count
    }

    /// Called on every edit the author makes in Margin: flags that disappeared count as "the author agrees".
    func learnStyle(old: String, new: String) {
        guard !styleBaseline.isEmpty else { return }
        let fixed = StyleEngine.fixedCounts(old: StyleEngine.scan(old, checks: styleBaseline, names: roadNames),
                                            new: StyleEngine.scan(new, checks: styleBaseline, names: roadNames))
        guard !fixed.isEmpty else { return }
        for (c, n) in fixed {
            styleLearning.stats[c, default: StyleStat()].fixed += n
            globalStyleLearning.stats[c, default: StyleStat()].fixed += n
        }
        saveStyleLearning()
    }

    func ignoreStyleHit(_ h: StyleHit) {
        styleLearning.stats[h.check, default: StyleStat()].ignored += 1
        globalStyleLearning.stats[h.check, default: StyleStat()].ignored += 1
        styleLearning.ignoredText[h.check, default: []].append(StyleEngine.norm(h.matched))
        saveStyleLearning()
    }

    func setStyleMuted(_ id: String, _ muted: Bool) {
        if muted {
            if !styleLearning.muted.contains(id) { styleLearning.muted.append(id) }
            styleLearning.unmuted.removeAll { $0 == id }
        } else {
            styleLearning.muted.removeAll { $0 == id }
            if globalStyleLearning.muted.contains(id) { styleLearning.unmuted.append(id) }
        }
        saveStyleLearning()
    }

    func fixStyleHit(_ h: StyleHit, in path: String) {
        guard let rep = h.replacement else { return }
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        let t = text(path) as NSString
        guard NSMaxRange(h.range) <= t.length, t.substring(with: h.range) == h.matched else { toast = "The text changed — rescanning."; styleCache[path] = nil; revision += 1; return }
        drafts[path] = nil
        commit(path, t.replacingCharacters(in: h.range, with: rep), kind: "edit", summary: "Style fix: “\(h.matched)” → “\(rep)”")
    }

    func fixAll(_ check: String, in path: String) {
        let hits = styleHits(path).filter { $0.check == check && $0.replacement != nil }
        guard !hits.isEmpty else { return }
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        let m = NSMutableString(string: text(path))
        for h in hits.sorted(by: { $0.range.location > $1.range.location }) where NSMaxRange(h.range) <= m.length { m.replaceCharacters(in: h.range, with: h.replacement!) }
        drafts[path] = nil
        commit(path, m as String, kind: "edit", summary: "Style fixes: \(hits.count)× \(check)")
    }

    /// The learned picture, compact enough to hand to an AI model as context.
    func styleProfileSummary() -> String {
        let ranked = styleBaseline.map { ($0, styleWeight($0)) }.sorted { $0.1 > $1.1 }
        let cares = ranked.filter { $0.1 >= 0.6 }.map { $0.0.category + ": " + $0.0.id }
        let ignores = ranked.filter { $0.1 < 0.3 }.map(\.0.id) + styleLearning.muted
        var s = "The author cares about: \(cares.isEmpty ? "(still learning)" : cares.joined(separator: ", ")).\n"
        if !ignores.isEmpty { s += "The author deliberately keeps / doesn't want flagged: \(Set(ignores).sorted().joined(separator: ", ")).\n" }
        let pairs = learning.pairs.sorted { $0.value > $1.value }.prefix(12).map { $0.key.replacingOccurrences(of: "\u{1F}", with: " → ") }
        if !pairs.isEmpty { s += "Changes the author makes repeatedly: \(pairs.joined(separator: "; ")).\n" }
        let cuts = learning.struck.sorted { $0.value > $1.value }.prefix(12).map(\.key)
        if !cuts.isEmpty { s += "Phrases the author keeps cutting: \(cuts.joined(separator: ", ")).\n" }
        if let p = targetProfile { s += "Voice: \(p.pov), \(p.tense) tense, \(p.spelling) spelling.\n" }
        return s
    }
}

// MARK: - Editing lessons (.margin/lessons.md)

extension ProjectStore {
    static let lessonsPath = ".margin/lessons.md"

    var editingLessons: String {
        guard let u = url(Self.lessonsPath), let t = try? String(contentsOf: u, encoding: .utf8) else { return "" }
        return t
    }

    func openLessons() {
        guard let u = url(Self.lessonsPath) else { return }
        if !FileManager.default.fileExists(atPath: u.path) {
            try? "# Editing lessons — \(projectName)\n\n_Standing lessons for Claude and the on-device model. One per line._\n\n- \n".write(to: u, atomically: true, encoding: .utf8)
        }
        modes[Self.lessonsPath] = .reader
        openTab(Self.lessonsPath)
    }
}

// MARK: - Panel

struct StylePanel: View {
    @EnvironmentObject var store: ProjectStore
    @State private var open: Set<String> = []

    var body: some View {
        let path = store.activePath.flatMap { p in store.chapters.contains { $0.path == p } ? p : nil }
        let learnedEdits = store.styleLearning.stats.values.reduce(0) { $0 + $1.fixed + $1.ignored }
        let globalEdits = store.globalStyleLearning.stats.values.reduce(0) { $0 + $1.fixed + $1.ignored }
        VStack(alignment: .leading, spacing: 6) {
            Text("\(store.styleBaseline.count) checks from Margin's built-in editing knowledge, tuned by \(learnedEdits) of your decisions in this novel and \(globalEdits) across all your novels. Fix or ignore flags and the checks you don't care about fade out. Underlined in the text: checks with a full bar (≥ 50%); the others are listed here until your edits show you care.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim)
        }.padding(12)

        AISection()

        if let path {
            let hits = store.styleHits(path)
            let byCheck = Dictionary(grouping: hits, by: \.check)
            SectionHeader(title: "This chapter (\(hits.count))")
            if hits.isEmpty { Text("Nothing flagged.").font(Theme.uiSmall).foregroundStyle(Theme.dim).padding(.horizontal, 12) }
            ForEach(store.styleBaseline.filter { byCheck[$0.id] != nil }.sorted { store.styleWeight($0) > store.styleWeight($1) }) { c in
                let hs = byCheck[c.id] ?? []
                VStack(alignment: .leading, spacing: 3) {
                    Button { if open.contains(c.id) { open.remove(c.id) } else { open.insert(c.id) } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: open.contains(c.id) ? "chevron.down" : "chevron.right").font(.system(size: 9)).foregroundStyle(Theme.dim)
                            Text(c.category).font(Theme.uiSmall).foregroundStyle(Theme.dim)
                            Text(c.id.replacingOccurrences(of: "-", with: " ")).font(Theme.ui).foregroundStyle(Theme.text)
                            Spacer()
                            confidence(store.styleWeight(c))
                            if store.styleWeight(c) < ProjectStore.underlineThreshold { Image(systemName: "underline").font(.system(size: 9)).foregroundStyle(Theme.dim.opacity(0.4)).help("Not underlined in the text yet") }
                            Text("\(hs.count)").font(Theme.ui.monospacedDigit()).foregroundStyle(Color(hex: 0xD7BA7D))
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if open.contains(c.id) {
                        Text(c.message).font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            if hs.contains(where: { $0.replacement != nil }) { SmallButton(title: "Fix all \(hs.count)", icon: "wand.and.stars") { store.fixAll(c.id, in: path) } }
                            SmallButton(title: "Don't check this", icon: "eye.slash") { store.setStyleMuted(c.id, true) }
                        }
                        ForEach(hs.prefix(40)) { h in
                            HStack(alignment: .top, spacing: 4) {
                                Button { store.jump(to: path, range: h.range) } label: {
                                    Text(contextSnippet(store.text(path) as NSString, h.range, radius: 34)).font(Theme.uiSmall).foregroundStyle(Theme.text)
                                        .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                                }.buttonStyle(.plain)
                                if let r = h.replacement {
                                    Button { store.fixStyleHit(h, in: path) } label: { Image(systemName: "checkmark.circle") }.buttonStyle(.plain).foregroundStyle(Theme.good)
                                        .help("Replace with “\(r)”")
                                }
                                Button { store.ignoreStyleHit(h) } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                                    .help("Fine as it is — don't flag “\(h.matched)” for this check again in this novel")
                            }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 4)
            }
        } else {
            Text("Open a chapter to check it.").font(Theme.uiSmall).foregroundStyle(Theme.dim).padding(.horizontal, 12)
        }

        let muted = store.styleBaseline.filter { !StyleEngine.isActive($0, global: store.globalStyleLearning, project: store.styleLearning) }
        if !muted.isEmpty {
            SectionHeader(title: "Not checked (\(muted.count))")
            ForEach(muted) { c in
                HStack {
                    Text(c.id.replacingOccurrences(of: "-", with: " ")).font(Theme.uiSmall).foregroundStyle(Theme.dim)
                    Text(store.styleLearning.muted.contains(c.id) ? "you turned it off" : "learned: you keep ignoring it").font(Theme.uiSmall).foregroundStyle(Theme.dim.opacity(0.7))
                    Spacer()
                    Button("Check again") { store.setStyleMuted(c.id, false)
                        if store.styleWeight(c) < 0.15 { store.styleLearning.stats[c.id] = StyleStat(); store.saveStyleLearning() } }
                        .buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule)
                }.padding(.horizontal, 12).padding(.vertical, 2)
            }
        }
        Spacer(minLength: 20)
    }

    func confidence(_ w: Double) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Theme.border).frame(width: 34, height: 4)
            Capsule().fill(Theme.rule).frame(width: 34 * min(1, max(0.05, w)), height: 4)
        }.help(String(format: "How sure Margin is you care about this: %.0f%%", w * 100))
    }
}
