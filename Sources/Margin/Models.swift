import Foundation
import CryptoKit

// MARK: - Annotations

enum AnnotationKind: String, Codable { case strike, note }

/// Text anchor that survives edits: the quoted text plus a little context on each side.
struct Anchor: Codable, Hashable {
    var quote: String
    var prefix: String
    var suffix: String
    var hint: Int

    static let contextLength = 32

    init(quote: String, prefix: String, suffix: String, hint: Int) {
        self.quote = quote; self.prefix = prefix; self.suffix = suffix; self.hint = hint
    }
    enum CodingKeys: String, CodingKey { case quote, prefix, suffix, hint }
    /// Only `quote` is required (roadmap anchors written by hand or by Claude are often just the quote).
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        quote = try c.decode(String.self, forKey: .quote)
        prefix = try c.decodeIfPresent(String.self, forKey: .prefix) ?? ""
        suffix = try c.decodeIfPresent(String.self, forKey: .suffix) ?? ""
        hint = try c.decodeIfPresent(Int.self, forKey: .hint) ?? 0
    }

    static func make(range: NSRange, in text: NSString) -> Anchor {
        let pStart = max(0, range.location - contextLength)
        let sEnd = min(text.length, NSMaxRange(range) + contextLength)
        return Anchor(
            quote: text.substring(with: range),
            prefix: text.substring(with: NSRange(location: pStart, length: range.location - pStart)),
            suffix: text.substring(with: NSRange(location: NSMaxRange(range), length: sEnd - NSMaxRange(range))),
            hint: range.location)
    }

    /// Finds the best matching occurrence of the quote in `text`.
    func resolve(in text: NSString) -> NSRange? {
        guard !quote.isEmpty else { return nil }
        var best: NSRange?
        var bestScore = Int.min
        var search = NSRange(location: 0, length: text.length)
        while search.length > 0 {
            let r = text.range(of: quote, options: [], range: search)
            if r.location == NSNotFound { break }
            var matches = 0
            let pLen = (prefix as NSString).length
            let pStart = max(0, r.location - pLen)
            if text.substring(with: NSRange(location: pStart, length: r.location - pStart)) == prefix { matches += 1 }
            let sLen = min((suffix as NSString).length, text.length - NSMaxRange(r))
            if text.substring(with: NSRange(location: NSMaxRange(r), length: sLen)) == suffix { matches += 1 }
            let score = matches * 10_000_000 - abs(r.location - hint)
            if score > bestScore { bestScore = score; best = r }
            let next = r.location + 1
            search = NSRange(location: next, length: text.length - next)
        }
        return best
    }
}

struct Annotation: Codable, Identifiable, Hashable {
    var id = UUID()
    var path: String
    var kind: AnnotationKind
    var anchor: Anchor
    var note: String = ""
    var created = Date()
    var resolved = false
    var exported = false
}

// MARK: - Rules

enum RuleMode: String, Codable, CaseIterable {
    case auto, suggest, flag
    var label: String {
        switch self {
        case .auto: return "auto"
        case .suggest: return "suggest"
        case .flag: return "flag"
        }
    }
}

struct Rule: Codable, Identifiable, Hashable {
    var id: String
    var description: String
    var find: String
    var replace: String?
    var mode: RuleMode
    var caseSensitive: Bool?
    var scope: String?
    var source: String?
    var enabled: Bool?

    var isEnabled: Bool { enabled ?? true }
}

struct RulesFile: Codable { var rules: [Rule] }

struct RuleHit: Identifiable, Hashable {
    let id = UUID()
    let ruleID: String
    let path: String
    let range: NSRange
    let matched: String
    let replacement: String?
    let context: String
}

// MARK: - History

struct Version: Codable, Identifiable, Hashable {
    var id = UUID().uuidString   // a String: history v2 ids also come from Inkwright and from recovered v1 files
    var path: String
    var date: Date
    var kind: String          // baseline, edit, rule, restore, external, conflict, rename, delete, claude
    var summary: String
    var file: String? = nil   // history v1 only (relative to .margin/history); v2 texts are found by hash
    var hash: String
    var wordsAdded: Int = 0
    var wordsRemoved: Int = 0
}

// MARK: - Learning

struct LearningData: Codable {
    var struck: [String: Int] = [:]   // normalized phrase -> times struck
    var pairs: [String: Int] = [:]    // "from\u{1F}to" -> times edited
    var dismissed: [String] = []
}

struct Suggestion: Identifiable, Hashable {
    enum Kind: Hashable { case replace(from: String, to: String), flag(String) }
    var id: String
    var kind: Kind
    var count: Int
    var text: String
}

// MARK: - Settings

struct ProjectSettings: Codable {
    var chapterFolder: String?
    var sentenceMin: Double = 10
    var sentenceMax: Double = 16
    var oneLinerMin: Double = 33
    var oneLinerMax: Double = 50
    var chapterMin: Int = 3500
    var chapterMax: Int = 4500
    var spelling: String?          // "us" or "uk"; nil = read from the planning session / Style Guide
}

// MARK: - Files

struct DocFile: Identifiable, Hashable {
    var id: String { path }
    var path: String          // relative to project root
    var name: String
    var isChapter: Bool
}

struct SimilarHit: Identifiable, Hashable {
    let id = UUID()
    let path: String
    let range: NSRange
    let context: String
}

enum Overlay: Hashable {
    case strike(NSRange, UUID)
    case note(NSRange, UUID)
    case similar(NSRange)
    case rule(NSRange)
    case learned(NSRange)
    case style(NSRange, String)
    case codex(NSRange, String)
    case focus(NSRange)
    case flag(NSRange, String)     // canon check / "not sure" — needs the author's attention
}

func sha(_ s: String) -> String {
    SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
}

func wordCount(_ s: String) -> Int {
    var n = 0
    s.enumerateSubstrings(in: s.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in n += 1 }
    return n
}

/// One-line context around a range, for lists.
func contextSnippet(_ text: NSString, _ r: NSRange, radius: Int = 60) -> String {
    let s = max(0, r.location - radius)
    let e = min(text.length, NSMaxRange(r) + radius)
    var out = text.substring(with: NSRange(location: s, length: e - s))
    out = out.replacingOccurrences(of: "\n", with: " ")
    return (s > 0 ? "…" : "") + out + (e < text.length ? "…" : "")
}
