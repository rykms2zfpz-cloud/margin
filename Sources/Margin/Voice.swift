import Foundation
import NaturalLanguage
import PDFKit

// MARK: - Voice profile: a measurable fingerprint of a writing style

struct VoiceMetric: Codable, Hashable, Identifiable {
    var id: String
    var label: String
    var value: Double
    var unit: String
    /// How far a chapter may drift (relative) before it's flagged.
    var tolerance: Double
    var explain: String
}

struct VoiceProfile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var sources: [String]
    var words: Int
    var created = Date()
    var pov: String
    var tense: String
    var spelling: String
    var metrics: [VoiceMetric]
    var signatureWords: [String]
    var isTarget = false

    func metric(_ id: String) -> VoiceMetric? { metrics.first { $0.id == id } }
}

struct DriftRow: Identifiable, Hashable {
    var id: String
    var label: String
    var target: Double
    var actual: Double
    var unit: String
    var deviation: Double   // relative, signed
    var ok: Bool
    var advice: String
}

struct ChapterDrift: Identifiable, Hashable {
    var id: String { path }
    var path: String
    var score: Int          // 0–100, 100 = identical voice
    var rows: [DriftRow]
    var povMismatch: String?
    var tenseMismatch: String?
}

enum VoiceAnalyzer {
    static let speechVerbs = ["said", "asked", "whispered", "shouted", "muttered", "replied", "murmured", "yelled", "snapped", "hissed",
                              "growled", "exclaimed", "breathed", "sighed", "laughed", "called", "answered", "added", "demanded", "cried"]
    static let britishMarkers = ["colour", "colours", "favour", "honour", "grey", "realise", "realised", "recognise", "recognised", "apologise",
                                 "organise", "travelled", "centre", "defence", "neighbour", "neighbours", "favourite", "behaviour", "armour", "harbour",
                                 "labour", "rumour", "flavour", "tyre_unused_b", "cheque_unused_b", "jewellery", "pyjamas", "programme", "catalogue", "analyse"]
    static let americanMarkers = ["color", "colors", "favor", "honor", "gray", "realize", "realized", "recognize", "recognized", "apologize",
                                  "organize", "traveled", "center", "defense", "neighbor", "neighbors", "favorite", "behavior", "armor", "harbor",
                                  "labor", "rumor", "flavor", "tyre_unused", "cheque_unused", "jewelry", "pajamas", "program", "catalog", "analyze"]
    static let stopwords: Set<String> = ["the", "a", "an", "and", "or", "but", "of", "to", "in", "on", "at", "for", "with", "it", "is", "was",
                                         "i", "you", "he", "she", "they", "we", "my", "his", "her", "their", "me", "him", "them", "that", "this",
                                         "be", "had", "have", "as", "not", "so", "if", "from", "by", "up", "out", "what", "all", "were", "are",
                                         "there", "one", "do", "did", "just", "like", "no", "about", "then", "could", "would", "into", "said",
                                         "been", "back", "down", "over", "its", "it's", "i'd", "i'm", "don't", "didn't", "your", "when", "only"]

    // MARK: Reading sources

    /// Reads .md, .txt, .html, .epub and .pdf into plain prose.
    static func readSource(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "md", "markdown", "txt":
            let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            return MarkdownRenderer.plain(raw)
        case "html", "htm", "xhtml":
            return stripHTML((try? String(contentsOf: url, encoding: .utf8)) ?? "")
        case "pdf":
            return PDFDocument(url: url)?.string ?? ""
        case "epub":
            return readEpub(url)
        default:
            return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        }
    }

    static func readEpub(_ url: URL) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-p", url.path, "*.xhtml", "*.html", "*.htm"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return stripHTML(String(decoding: data, as: UTF8.self))
    }

    static func stripHTML(_ html: String) -> String {
        var s = html
        for (pat, rep) in [("(?is)<(script|style|head)[^>]*>.*?</\\1>", ""), ("(?i)</(p|div|h[1-6]|li|br|tr)>|<br\\s*/?>", "\n"),
                           ("<[^>]+>", ""), ("&nbsp;", " "), ("&amp;", "&"), ("&quot;", "\""), ("&#8217;|&rsquo;", "’"),
                           ("&#8220;|&ldquo;", "“"), ("&#8221;|&rdquo;", "”"), ("&#8212;|&mdash;", "—"), ("&#8230;|&hellip;", "…"),
                           ("&[a-z#0-9]+;", ""), ("[ \\t]+", " "), ("\\n\\s*\\n+", "\n")] {
            s = s.replacingOccurrences(of: pat, with: rep, options: .regularExpression)
        }
        return s
    }

    // MARK: Measuring

    struct Raw {
        var words = 0, sentences = 0, paragraphs = 0, oneLiners = 0, dialogueParas = 0
        var sentenceLengths: [Int] = []
        var firstPerson = 0, thirdPerson = 0, pastMarkers = 0, presentMarkers = 0
        var adverbs = 0, adjectives = 0, lyWords = 0
        var said = 0, otherTags = 0
        var contractions = 0, exclaims = 0, questions = 0, dashes = 0, ellipses = 0, semicolons = 0
        var british = 0, american = 0
        var sentimentSum = 0.0, sentimentN = 0
        var freq: [String: Int] = [:]
        var mattr = 0.0
    }

    /// Analyses at most `limit` words (keeps big epubs fast).
    static func measure(_ text: String, limit: Int = 60_000) -> Raw {
        var r = Raw()
        let paras = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count > 1 }
        let sentTok = NLTokenizer(unit: .sentence)
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .sentimentScore])
        var window: [String] = []
        var ttrSum = 0.0, ttrN = 0

        for p in paras {
            if r.words >= limit { break }
            r.paragraphs += 1
            let hasDialogue = p.contains("\"") || p.contains("“")
            if hasDialogue { r.dialogueParas += 1 }
            sentTok.string = p
            var n = 0
            sentTok.enumerateTokens(in: p.startIndex..<p.endIndex) { range, _ in
                n += 1
                r.sentenceLengths.append(wordCount(String(p[range])))
                return true
            }
            r.sentences += max(n, 1)
            if n <= 1 { r.oneLiners += 1 }

            tagger.string = p
            let (stag, _) = tagger.tag(at: p.startIndex, unit: .paragraph, scheme: .sentimentScore)
            if let s = stag.flatMap({ Double($0.rawValue) }) { r.sentimentSum += s; r.sentimentN += 1 }
            // Narration only (outside quotes) for POV and tense.
            let narration = p.replacingOccurrences(of: "[\"“][^\"”]*[\"”]", with: " ", options: .regularExpression)
            tagger.string = p
            tagger.enumerateTags(in: p.startIndex..<p.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]) { tag, range in
                let w = p[range].lowercased()
                r.words += 1
                if tag == .adverb { r.adverbs += 1 }
                if tag == .adjective { r.adjectives += 1 }
                if w.hasSuffix("ly") && w.count > 4 && tag == .adverb { r.lyWords += 1 }
                if w.contains("'") || w.contains("’") { r.contractions += 1 }
                if speechVerbs.contains(w) { if w == "said" { r.said += 1 } else { r.otherTags += 1 } }
                if britishMarkers.contains(w) { r.british += 1 }
                if americanMarkers.contains(w) { r.american += 1 }
                if !stopwords.contains(w), w.count > 3 { r.freq[w, default: 0] += 1 }
                window.append(w)
                if window.count == 500 { ttrSum += Double(Set(window).count) / 500; ttrN += 1; window.removeAll(keepingCapacity: true) }
                return true
            }
            for w in narration.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }) {
                switch w {
                case "i", "me", "my", "i'm", "i'd", "myself": r.firstPerson += 1
                case "he", "she", "him", "her", "his", "himself", "herself": r.thirdPerson += 1
                case "was", "were", "had", "did", "went", "said", "looked": r.pastMarkers += 1
                case "is", "are", "has", "does", "goes", "says", "looks", "am": r.presentMarkers += 1
                default: break
                }
            }
            r.exclaims += p.filter { $0 == "!" }.count
            r.questions += p.filter { $0 == "?" }.count
            r.dashes += p.filter { $0 == "—" }.count + p.components(separatedBy: " - ").count - 1
            r.ellipses += p.components(separatedBy: "…").count - 1 + p.components(separatedBy: "...").count - 1
            r.semicolons += p.filter { $0 == ";" }.count
        }
        r.mattr = ttrN > 0 ? ttrSum / Double(ttrN) : 0
        return r
    }

    static func metrics(_ r: Raw) -> [VoiceMetric] {
        let w = Double(max(r.words, 1)), per1k = 1000 / w
        let lens = r.sentenceLengths.sorted()
        func pct(_ q: Double) -> Double { lens.isEmpty ? 0 : Double(lens[min(lens.count - 1, Int(Double(lens.count) * q))]) }
        let mean = Double(r.words) / Double(max(r.sentences, 1))
        let sd = lens.isEmpty ? 0 : sqrt(lens.map { pow(Double($0) - mean, 2) }.reduce(0, +) / Double(lens.count))
        let tags = Double(max(r.said + r.otherTags, 1))
        return [
            .init(id: "sentence", label: "Average sentence", value: mean, unit: "words", tolerance: 0.18, explain: "Longer than the voice: split sentences, use fragments for impact. Shorter: let calmer passages breathe."),
            .init(id: "rhythm", label: "Sentence variety", value: sd, unit: "σ words", tolerance: 0.30, explain: "How much sentence length varies — low means monotone rhythm."),
            .init(id: "short", label: "Short sentences (≤5)", value: 100 * Double(lens.filter { $0 <= 5 }.count) / Double(max(lens.count, 1)), unit: "%", tolerance: 0.35, explain: "Punchy fragments and one-word beats."),
            .init(id: "long", label: "Long sentences (90th pct)", value: pct(0.9), unit: "words", tolerance: 0.25, explain: "How long the longest sentences run."),
            .init(id: "paragraph", label: "Words per paragraph", value: Double(r.words) / Double(max(r.paragraphs, 1)), unit: "words", tolerance: 0.25, explain: "Paragraph density — web readers prefer shorter."),
            .init(id: "oneliners", label: "One-sentence paragraphs", value: 100 * Double(r.oneLiners) / Double(max(r.paragraphs, 1)), unit: "%", tolerance: 0.25, explain: "Share of single-line paragraphs."),
            .init(id: "dialogue", label: "Dialogue paragraphs", value: 100 * Double(r.dialogueParas) / Double(max(r.paragraphs, 1)), unit: "%", tolerance: 0.40, explain: "How much of the text is speech."),
            .init(id: "said", label: "“said” among speech tags", value: 100 * Double(r.said) / tags, unit: "%", tolerance: 0.30, explain: "Low means many fancy tags (whispered, hissed…)."),
            .init(id: "adverbs", label: "Adverbs", value: Double(r.adverbs) * per1k, unit: "/1k words", tolerance: 0.25, explain: "Too many: replace with stronger verbs."),
            .init(id: "ly", label: "-ly adverbs", value: Double(r.lyWords) * per1k, unit: "/1k words", tolerance: 0.35, explain: "The classic weak-modifier marker."),
            .init(id: "adjectives", label: "Adjectives", value: Double(r.adjectives) * per1k, unit: "/1k words", tolerance: 0.25, explain: "Description density."),
            .init(id: "contractions", label: "Contractions", value: Double(r.contractions) * per1k, unit: "/1k words", tolerance: 0.35, explain: "Casual vs formal register."),
            .init(id: "questions", label: "Questions", value: Double(r.questions) * per1k, unit: "/1k words", tolerance: 0.5, explain: "Inner questioning and dialogue questions."),
            .init(id: "exclaims", label: "Exclamations", value: Double(r.exclaims) * per1k, unit: "/1k words", tolerance: 0.6, explain: "Energy — or overacting."),
            .init(id: "dashes", label: "Dashes", value: Double(r.dashes) * per1k, unit: "/1k words", tolerance: 0.5, explain: "Interruptions and asides."),
            .init(id: "ellipses", label: "Ellipses", value: Double(r.ellipses) * per1k, unit: "/1k words", tolerance: 0.6, explain: "Trailing-off thoughts."),
            .init(id: "semicolons", label: "Semicolons", value: Double(r.semicolons) * per1k, unit: "/1k words", tolerance: 0.7, explain: "Literary vs conversational punctuation."),
            .init(id: "richness", label: "Vocabulary richness", value: 100 * r.mattr, unit: "% unique / 500 words", tolerance: 0.06, explain: "Unique words per 500. Lower = more repetition."),
            .init(id: "sentiment", label: "Emotional tone", value: r.sentimentN > 0 ? 100 * r.sentimentSum / Double(r.sentimentN) : 0, unit: "(−100 dark … +100 bright)", tolerance: 0, explain: "Average sentiment of paragraphs. Compared in absolute points."),
        ]
    }

    static func pov(_ r: Raw) -> String {
        let total = max(r.firstPerson + r.thirdPerson, 1)
        if Double(r.firstPerson) / Double(total) > 0.45 { return "first person" }
        return "third person"
    }
    static func tense(_ r: Raw) -> String { r.presentMarkers > r.pastMarkers ? "present" : "past" }
    static func spelling(_ r: Raw) -> String {
        if r.british + r.american < 5 { return "unclear" }
        return r.british > r.american ? "British" : "American"
    }

    static func profile(name: String, sources: [URL]) -> VoiceProfile {
        let text = sources.map(readSource).joined(separator: "\n")
        let r = measure(text, limit: 120_000)
        let sig = r.freq.filter { $0.value >= 4 }.sorted { $0.value > $1.value }.prefix(40).map(\.key)
        return VoiceProfile(name: name, sources: sources.map(\.lastPathComponent), words: r.words, pov: pov(r), tense: tense(r),
                            spelling: spelling(r), metrics: metrics(r), signatureWords: Array(sig))
    }

    static func drift(path: String, raw: String, against p: VoiceProfile) -> ChapterDrift {
        let r = measure(MarkdownRenderer.plain(raw))
        let m = metrics(r)
        var rows: [DriftRow] = []
        var penalty = 0.0, weights = 0.0
        let sparse: Set<String> = ["questions", "exclaims", "dashes", "ellipses", "semicolons", "ly"]
        for x in m {
            guard let t = p.metric(x.id) else { continue }
            let dev: Double, ok: Bool
            let w = sparse.contains(x.id) ? 0.4 : 1.0
            var severity = 0.0
            if x.id == "sentiment" {
                dev = (x.value - t.value) / 100
                ok = abs(x.value - t.value) <= 15
                severity = ok ? 0 : min(abs(x.value - t.value) / 15 - 1, 2)
            } else {
                dev = t.value == 0 ? (x.value == 0 ? 0 : 1) : (x.value - t.value) / t.value
                ok = abs(dev) <= t.tolerance || abs(x.value - t.value) < (sparse.contains(x.id) ? 1.5 : 0.6)
                severity = ok ? 0 : min(abs(dev) / max(t.tolerance, 0.05) - 1, 2)
            }
            penalty += w * severity; weights += w
            rows.append(DriftRow(id: x.id, label: x.label, target: t.value, actual: x.value, unit: x.unit, deviation: dev, ok: ok, advice: x.explain))
        }
        let povNow = pov(r), tenseNow = tense(r)
        let povMis = r.words > 300 && povNow != p.pov ? "Reads as \(povNow); the voice is \(p.pov)." : nil
        let tenseMis = r.words > 300 && tenseNow != p.tense ? "Reads as \(tenseNow) tense; the voice is \(p.tense)." : nil
        var score = 100 - penalty / max(weights, 1) * 125
        if povMis != nil { score -= 25 }
        if tenseMis != nil { score -= 25 }
        let finalScore = max(0, min(100, Int(score.rounded())))
        return ChapterDrift(path: path, score: finalScore, rows: rows, povMismatch: povMis, tenseMismatch: tenseMis)
    }

    /// The human-readable style sheet saved next to the manuscript.
    static func styleSheet(_ p: VoiceProfile) -> String {
        func f(_ v: Double) -> String { String(format: v < 10 ? "%.1f" : "%.0f", v) }
        var md = "# Voice Profile — \(p.name)\n\n"
        md += "> Measured by Margin from \(p.words.formatted()) words of: \(p.sources.joined(separator: ", ")).\n"
        md += "> Margin checks every chapter against these numbers (Voice panel). Edit the prose notes freely; the numbers are re-measured when you rebuild the profile.\n\n"
        md += "## At a glance\n- **POV:** \(p.pov)\n- **Tense:** \(p.tense)\n- **Spelling:** \(p.spelling)\n\n"
        md += "## Measured voice\n| Trait | Value | What it means |\n|---|---|---|\n"
        for m in p.metrics { md += "| \(m.label) | \(f(m.value)) \(m.unit) | \(m.explain) |\n" }
        md += "\n## Signature vocabulary\nWords this voice reaches for most (excluding common words):\n\n\(p.signatureWords.joined(separator: ", "))\n\n"
        md += "## Notes on tone (fill in, or ask Claude to)\n- Narrative distance:\n- Humour:\n- How emotion is shown:\n- What the narrator notices first:\n"
        return md
    }
}
