import Foundation
import SwiftUI

// MARK: - Sending continuity problems to Claude
//
// The sidebar's continuity list (warnings and the "is it plot-relevant?" notes) can go to Claude in one lean run —
// one issue, or all of them. Claude answers in `.margin/roadmap-add.json` as usual: missing wires and node comments
// arrive as proposals you settle one by one, and a verdict per issue ("issues") says what it did or why the issue is
// fine as it is. Verdicts show under each issue; nothing is ignored until you press the button.

struct ClaudeIssueNote: Codable, Hashable {
    var verdict: String      // fix | ignore | author
    var why: String
    var key: String          // hash of the issue text: a changed issue drops the old verdict
}

extension ProjectStore {
    static let issueNotesFile = "issue-notes.json"

    func loadIssueNotes() { claudeIssueNotes = load([String: ClaudeIssueNote].self, Self.issueNotesFile) ?? [:] }

    /// Claude's verdict for an issue, if it still matches the issue's current text.
    func claudeNote(_ issue: RoadIssue) -> ClaudeIssueNote? {
        guard let n = claudeIssueNotes[issue.id], n.key == sha(issue.text) else { return nil }
        return n
    }

    /// Issues Claude judged fine as they are, still showing.
    var claudeSaysFine: [RoadIssue] { roadIssues.filter { claudeNote($0)?.verdict == "ignore" } }

    func ignoreWhatClaudeSaysIsFine() {
        let fine = claudeSaysFine
        for i in fine { ignoreIssue(i.id) }
        toast = "Ignored \(fine.count) issue\(fine.count == 1 ? "" : "s") Claude judged fine. “… ignored — show again” brings them back."
    }

    /// Hands continuity issues to Claude. Without `only`, every issue the sidebar shows (up to 40) goes.
    func sendIssuesToClaude(_ only: [RoadIssue]? = nil) {
        let issues = Array((only ?? roadIssues).prefix(40))
        guard !issues.isEmpty else { toast = "No continuity problems to send."; return }
        activity = .claude
        runClaude(continuityPrompt(issues))
    }

    func continuityPrompt(_ issues: [RoadIssue]) -> String {
        var md = """
        Settle these continuity problems from the story roadmap. Use the excerpts below; open a chapter only when an excerpt doesn't settle it (Grep first, read only that part). Don't edit chapters or roadmap.json.

        Write everything to .margin/roadmap-add.json:
        - A missing wire → "links": [{"from": "<id>", "to": "<id>", "kind": "causes|enables|prevents|plants|paysOff|involves|at|uses"}] (plants = event → setup, paysOff = setup → event). Only wires the text supports.
        - A remark on an existing node → "nodes": [{"id": "<node id>", "comment": "…"}].
        - For EVERY issue a verdict → "issues": [{"id": "<issue id>", "verdict": "fix|ignore|author", "why": "one short sentence, quoting a few words of the text"}]
          fix = you proposed the wires/comments that settle it; ignore = it's fine as it is (e.g. the event is colour, not plot); author = only the author can decide (say what to decide).
        Never invent story facts.


        """
        var seen = Set<String>()
        for i in issues {
            md += "## Issue `\(i.id)`\n\(i.text)\n"
            if let l = i.link.flatMap({ id in roadmap.links.first { $0.id == id } }) { md += "Wire `\(l.id)`: `\(l.from)` \(l.kind.rawValue) `\(l.to)`\n" }
            for id in i.nodes.prefix(3) {
                guard let n = roadmap.node(id) else { continue }
                if seen.contains(id) { md += "- Node `\(n.id)` (see above)\n"; continue }
                seen.insert(id)
                md += "- Node `\(n.id)` (\(n.kind.label)) “\(n.title)”, \(n.chapter.map { "`\($0)`" } ?? "no chapter")"
                if let s = n.status, !s.isEmpty { md += ", status \(s)" }
                if !n.summary.isEmpty { md += ": \(n.summary.prefix(240))" }
                let wires = roadmap.links.filter { $0.from == n.id || $0.to == n.id }.prefix(6)
                if !wires.isEmpty { md += "\n  Wires: " + wires.map { "`\($0.from)` \($0.kind.rawValue) `\($0.to)`" }.joined(separator: "; ") }
                let p = passage(n, radius: 300)
                let head = p.isEmpty ? chapterHead(n) : p
                if !head.isEmpty { md += "\n  Excerpt: “\(head.prefix(600).replacingOccurrences(of: "\n", with: " "))”" }
                md += "\n"
            }
            md += "\n"
        }
        md += roadmapPacket(recent: 4)
        return md
    }

    /// Reads the "issues" verdicts out of Claude's roadmap additions (called before the additions are merged).
    func importIssueVerdicts(_ raw: [String: Any]) {
        guard let list = raw["issues"] as? [[String: Any]], !list.isEmpty else { return }
        let byID = Dictionary(roadIssues.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var notes = claudeIssueNotes
        for e in list {
            guard let id = e["id"] as? String, let issue = byID[id] else { continue }
            let v = (e["verdict"] as? String ?? "author").lowercased()
            notes[id] = ClaudeIssueNote(verdict: ["fix", "ignore", "author"].contains(v) ? v : "author",
                                        why: (e["why"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                        key: sha(issue.text))
        }
        // Verdicts for issues that are gone are dropped.
        let live = Set(roadIssues.map(\.id))
        notes = notes.filter { live.contains($0.key) }
        claudeIssueNotes = notes
        store(notes, Self.issueNotesFile)
    }
}

/// Claude's verdict under an issue in the sidebar.
struct ClaudeVerdictLine: View {
    @EnvironmentObject var store: ProjectStore
    let issue: RoadIssue
    var body: some View {
        if let n = store.claudeNote(issue) {
            HStack(alignment: .top, spacing: 5) {
                Image(systemName: n.verdict == "fix" ? "sparkles" : n.verdict == "ignore" ? "checkmark.circle" : "person.fill.questionmark")
                    .font(.system(size: 10)).foregroundStyle(n.verdict == "author" ? Theme.rule : Theme.good)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Claude: " + (n.why.isEmpty ? (n.verdict == "fix" ? "proposed a fix — see Review." : n.verdict == "ignore" ? "fine as it is." : "needs your decision.") : n.why))
                        .font(Theme.uiSmall).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    if n.verdict == "ignore" {
                        Button("Ignore it") { store.ignoreIssue(issue.id) }.buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule)
                    }
                }
            }
            .padding(.leading, 28).padding(.trailing, 12).padding(.bottom, 4)
        }
    }
}
