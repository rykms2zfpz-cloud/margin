import Foundation
import PDFKit
import Vision
import AppKit

// MARK: - Importing proofreading marks from PDFs
//
// Reads what the author marked in a proofreading PDF (Preview, Books, iPad Markup…): strike-throughs,
// highlights, typed notes, and handwriting (read on-device with Vision). Marks whose text is still in a
// chapter become Margin notes/strikes; every mark also teaches Margin's learning (what you cut, what you
// change it to, which style checks you care about).

struct PDFMark: Identifiable, Hashable {
    enum Kind: String { case strike, highlight, note, handwriting }
    let id = UUID()
    var page: Int
    var kind: Kind
    var marked: String      // the text under the mark
    var note: String        // typed or handwritten comment
    var y: CGFloat          // vertical position on the page, for pairing a strike with its note
}

enum PDFProofreading {
    static func extract(_ url: URL, ocr: Bool = true) -> [PDFMark] {
        guard let doc = PDFDocument(url: url) else { return [] }
        var out: [PDFMark] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            for a in page.annotations {
                let t = a.type ?? ""
                switch t {
                case "StrikeOut", "Highlight", "Underline", "Squiggly":
                    let text = markedText(a, on: page)
                    guard !text.isEmpty else { continue }
                    out.append(PDFMark(page: i + 1, kind: t == "StrikeOut" ? .strike : .highlight, marked: text, note: a.contents ?? "", y: a.bounds.midY))
                case "FreeText", "Text":
                    let note = (a.contents ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !note.isEmpty else { continue }
                    out.append(PDFMark(page: i + 1, kind: .note, marked: nearbyLine(a.bounds, on: page), note: note, y: a.bounds.midY))
                case "Stamp", "Ink":
                    guard ocr else { continue }
                    let written = recognize(a, page: page)
                    let under = page.selection(for: a.bounds)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if written.isEmpty && under.isEmpty { continue }
                    out.append(PDFMark(page: i + 1, kind: .handwriting, marked: String(under.prefix(300)), note: written, y: a.bounds.midY))
                default: continue
                }
            }
        }
        return out
    }

    static func markedText(_ a: PDFAnnotation, on page: PDFPage) -> String {
        guard let qv = a.quadrilateralPoints, qv.count >= 4 else { return page.selection(for: a.bounds)?.string ?? "" }
        let q = qv.map(\.pointValue)
        var parts: [String] = []
        for k in stride(from: 0, to: q.count - 3, by: 4) {
            let pts = q[k..<k + 4].map { CGPoint(x: $0.x + a.bounds.minX, y: $0.y + a.bounds.minY) }
            let xs = pts.map(\.x), ys = pts.map(\.y)
            let r = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            parts.append(page.selection(for: r.insetBy(dx: 0.5, dy: r.height * 0.2))?.string ?? "")
        }
        return parts.joined(separator: " ").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }

    static func nearbyLine(_ b: CGRect, on page: PDFPage) -> String {
        let probe = CGRect(x: page.bounds(for: .mediaBox).minX, y: b.minY - 16, width: page.bounds(for: .mediaBox).width, height: b.height + 32)
        return (page.selection(for: probe)?.string ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Reads handwriting: renders just the annotation (no page text) and runs on-device text recognition.
    static func recognize(_ a: PDFAnnotation, page: PDFPage) -> String {
        let b = a.bounds
        guard b.width > 8, b.height > 8, b.width < 2000, b.height < 2000 else { return "" }
        let scale: CGFloat = 3
        let size = NSSize(width: b.width * scale, height: b.height * scale)
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -b.minX, y: -b.minY)
            a.draw(with: .mediaBox, in: ctx)
        }
        img.unlockFocus()
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return "" }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: cg).perform([req])
        let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence > 0.3 }.map(\.string)
        return lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A strike and a short note next to it on the same line are one replacement: "gold light" → "golden light".
    static func replacements(_ marks: [PDFMark]) -> [(from: String, to: String)] {
        var out: [(String, String)] = []
        for s in marks where s.kind == .strike {
            if !s.note.isEmpty { out.append((s.marked, s.note)); continue }
            let near = marks.filter { ($0.kind == .note || $0.kind == .handwriting) && $0.page == s.page && abs($0.y - s.y) < 40 && !$0.note.isEmpty }
                .min { abs($0.y - s.y) < abs($1.y - s.y) }
            if let n = near, n.note.split(separator: " ").count <= 8 { out.append((s.marked, n.note)) }
        }
        return out
    }
}

extension ProjectStore {
    struct ProofreadReport { var marks = 0; var notesAdded = 0; var alreadyFixed = 0; var lessons = 0 }

    func chooseProofreadingPDFs() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.pdf]
        panel.directoryURL = root
        panel.message = "Pick proofreading PDFs you marked up (strike-throughs, notes, handwriting). Margin turns open marks into notes and learns from all of them."
        panel.prompt = "Import"
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        toast = "Reading \(urls.count) PDF\(urls.count == 1 ? "" : "s")…"
        Task.detached(priority: .userInitiated) {
            let marks = urls.flatMap { PDFProofreading.extract($0) }
            await MainActor.run { self.importProofreading(marks) }
        }
    }

    /// Turns marks into Margin notes (where the text still exists) and learning (always).
    @discardableResult
    func importProofreading(_ marks: [PDFMark]) -> ProofreadReport {
        var r = ProofreadReport(marks: marks.count)
        let docs = chapters.map { ($0.path, text($0.path) as NSString) }
        func locate(_ s: String) -> (String, NSRange)? {
            let q = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard q.count >= 4 else { return nil }
            for (p, t) in docs { let range = t.range(of: q); if range.location != NSNotFound { return (p, range) } }
            return nil
        }
        let existing = Set(annotations.map { "\($0.path)|\($0.anchor.quote)|\($0.note)" })
        for m in marks {
            let target = m.kind == .note ? nil : locate(m.marked)
            if let (p, range) = target {
                let t = text(p) as NSString
                let note = m.note.isEmpty ? "" : "From proofreading PDF (p.\(m.page)): \(m.note)"
                let a = Annotation(path: p, kind: m.kind == .strike && m.note.isEmpty ? .strike : .note, anchor: Anchor.make(range: range, in: t), note: note)
                if !existing.contains("\(a.path)|\(a.anchor.quote)|\(a.note)") { annotations.append(a); r.notesAdded += 1 }
            } else if m.kind == .strike || m.kind == .handwriting {
                r.alreadyFixed += 1
            }
        }
        // Learning: what was cut, what it became, which checks it touched.
        for s in marks where s.kind == .strike {
            let k = EditLearner.clean(s.marked)
            if !k.isEmpty, k.split(separator: " ").count <= 6 { learning.struck[k, default: 0] += 1 }
        }
        for (f, t) in PDFProofreading.replacements(marks) {
            let a = EditLearner.clean(f), b = EditLearner.clean(t)
            if !a.isEmpty, !b.isEmpty, a != b { learning.pairs["\(a)\u{1F}\(b)", default: 0] += 1; r.lessons += 1 }
        }
        let fixedChecks = StyleEngine.scan(marks.filter { $0.kind == .strike }.map(\.marked).joined(separator: "\n"), checks: styleBaseline)
        for h in fixedChecks {
            styleLearning.stats[h.check, default: StyleStat()].fixed += 1
            globalStyleLearning.stats[h.check, default: StyleStat()].fixed += 1
        }
        store(learning, "learning.json")
        saveAnnotations()
        saveStyleLearning()
        toast = "Imported \(r.marks) marks: \(r.notesAdded) new notes on text that's still there, \(r.alreadyFixed) already changed, \(r.lessons) replacements learned."
        activity = .notes
        return r
    }
}
