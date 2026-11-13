import Foundation
import AppKit

enum Platform: String, CaseIterable, Codable, Identifiable {
    case royalRoad = "Royal Road", scribbleHub = "Scribble Hub", wattpad = "Wattpad", ao3 = "AO3", generic = "Generic HTML"
    var id: String { rawValue }
    /// Wattpad's editor drops tables, so system boxes become bold blocks there.
    var supportsTables: Bool { self != .wattpad }
    var url: String {
        switch self {
        case .royalRoad: return "https://www.royalroad.com/author-dashboard"
        case .scribbleHub: return "https://www.scribblehub.com/my-series/"
        case .wattpad: return "https://www.wattpad.com/myworks"
        case .ao3: return "https://archiveofourown.org/works/new"
        case .generic: return ""
        }
    }
}

struct ExportSettings: Codable {
    var platform: Platform = .royalRoad
    var preNote = ""                // author's note before the chapter
    var postNote = ""               // author's note after the chapter
    var sceneBreak = "* * *"
    var includeTitleInBody = false
    var boxBorderColor = "#888888"
}

/// Converts chapter Markdown into the HTML that web-serial editors accept when pasted.
enum PlatformExporter {
    struct Chapter {
        var title: String
        var html: String
        var plain: String
        var words: Int
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    /// *italic*, **bold**, ***both*** → <em>/<strong>.
    static func inline(_ s: String) -> String {
        var out = escape(s)
        out = out.replacingOccurrences(of: "\\*\\*\\*(.+?)\\*\\*\\*", with: "<strong><em>$1</em></strong>", options: .regularExpression)
        out = out.replacingOccurrences(of: "\\*\\*(.+?)\\*\\*", with: "<strong>$1</strong>", options: .regularExpression)
        out = out.replacingOccurrences(of: "(?<![\\w*])\\*(?!\\s)(.+?)(?<!\\s)\\*(?![\\w*])", with: "<em>$1</em>", options: .regularExpression)
        out = out.replacingOccurrences(of: "\\\\\\*", with: "*", options: .regularExpression)
        return out
    }

    static func convert(_ raw: String, settings s: ExportSettings) -> Chapter {
        var title = ""
        var html: [String] = []
        var quote: [[String]] = [[]]   // paragraphs inside the current blockquote
        var inQuote = false

        func flushQuote() {
            guard inQuote else { return }
            let paras = quote.filter { !$0.isEmpty }.map { "<p>" + $0.joined(separator: "<br>") + "</p>" }.joined()
            if s.platform.supportsTables {
                html.append("<table border=\"1\" cellpadding=\"10\" style=\"width:100%;border-collapse:collapse;border:1px solid \(s.boxBorderColor);\"><tbody><tr><td style=\"padding:10px 14px;border:1px solid \(s.boxBorderColor);\">\(paras)</td></tr></tbody></table>")
            } else {
                html.append("<blockquote>\(paras)</blockquote>")
            }
            quote = [[]]; inQuote = false
        }

        if !s.preNote.isEmpty { html.append("<p><em>\(inline(s.preNote))</em></p>"); html.append("<hr>") }
        for line in raw.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix(">") {
                inQuote = true
                let body = t.dropFirst().trimmingCharacters(in: .whitespaces)
                if body.isEmpty { quote.append([]) } else { quote[quote.count - 1].append(inline(body)) }
                continue
            }
            flushQuote()
            if t.isEmpty { continue }
            if t.hasPrefix("#") {
                let h = t.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                if title.isEmpty { title = h.replacingOccurrences(of: "*", with: ""); if !s.includeTitleInBody { continue } }
                html.append("<p><strong>\(inline(h))</strong></p>")
            } else if ["* * *", "***", "---", "⁂", "___", "* * * *"].contains(t) {
                html.append("<p style=\"text-align:center;\">\(escape(s.sceneBreak))</p>")
            } else {
                html.append("<p>\(inline(t))</p>")
            }
        }
        flushQuote()
        if !s.postNote.isEmpty { html.append("<hr>"); html.append("<p><em>\(inline(s.postNote))</em></p>") }
        let body = html.joined(separator: "\n")
        let plain = VoiceAnalyzer.stripHTML(body)
        return Chapter(title: title, html: body, plain: plain, words: wordCount(plain))
    }

    /// Puts the chapter on the clipboard as rich text, so pasting into the platform's editor keeps italics, bold and boxes.
    static func copy(_ c: Chapter) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let full = "<meta charset=\"utf-8\">" + c.html
        pb.setString(full, forType: .html)
        if let data = full.data(using: .utf8),
           let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil),
           let rtf = try? attr.data(from: NSRange(location: 0, length: attr.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            pb.setData(rtf, forType: .rtf)
        }
        pb.setString(c.plain, forType: .string)
    }

    static func copyTitle(_ c: Chapter) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(c.title, forType: .string)
    }

    /// A self-contained upload page with copy buttons — open it in any browser next to the platform's editor.
    static func uploadPage(_ c: Chapter, novel: String, index: Int, total: Int, prev: String?, next: String?) -> String {
        let js = c.html.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "`", with: "\\`").replacingOccurrences(of: "${", with: "\\${")
        return """
        <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(escape(c.title))</title><style>
        :root{--bg:#f6f4f1;--panel:#fff;--ink:#1d1b19;--muted:#6b645d;--line:#d9d3cc;--accent:#0078d4}
        @media (prefers-color-scheme:dark){:root{--bg:#1f1f1f;--panel:#252526;--ink:#e6e6e6;--muted:#9a9a9a;--line:#3c3c3c;--accent:#4fc1ff}}
        body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.6 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
        .bar{position:sticky;top:0;background:var(--panel);border-bottom:1px solid var(--line);padding:12px 16px}.wrap{max-width:760px;margin:0 auto}
        .meta{color:var(--muted);font-size:13px}.t{font-size:20px;font-weight:600;margin:2px 0 10px}
        button{font:inherit;font-size:14px;padding:7px 12px;border-radius:6px;border:1px solid var(--line);background:var(--bg);color:var(--ink);cursor:pointer;margin-right:6px}
        button.p{background:var(--accent);border-color:var(--accent);color:#fff}.nav{display:flex;justify-content:space-between;margin-top:10px;font-size:14px}a{color:var(--accent)}
        article{background:var(--panel);border:1px solid var(--line);border-radius:8px;padding:24px 28px;margin:20px auto 60px;font-family:Georgia,serif;font-size:17px}
        #toast{color:var(--accent);font-size:13px;min-height:1.2em}
        </style></head><body><div class="bar"><div class="wrap">
        <div class="meta">\(escape(novel)) · \(index) of \(total) · \(c.words.formatted()) words · made with Margin</div>
        <div class="t">\(escape(c.title))</div>
        <button id="ct">1. Copy title</button><button class="p" id="cc">2. Copy chapter</button><button id="ch">Copy HTML source</button>
        <div id="toast"></div><div class="nav">\(prev.map { "<a href=\"\($0)\">← Previous</a>" } ?? "<span></span>")<a href="index.html">All chapters</a>\(next.map { "<a href=\"\($0)\">Next →</a>" } ?? "<span></span>")</div>
        </div></div><div class="wrap"><article id="chapter">\(c.html)</article></div>
        <script>
        const html=`\(js)`;const say=m=>{document.getElementById('toast').textContent=m};
        function copy(text,h,msg){const f=e=>{e.clipboardData.setData('text/plain',text);if(h)e.clipboardData.setData('text/html',h);e.preventDefault()};
        document.addEventListener('copy',f);const ok=document.execCommand('copy');document.removeEventListener('copy',f);say(ok?msg:'Copy failed — select and press Cmd/Ctrl+C.')}
        ct.onclick=()=>copy(\(jsString(c.title)),null,'Title copied.');
        cc.onclick=()=>copy(document.getElementById('chapter').innerText,html,'Chapter copied — paste into the editor.');
        ch.onclick=()=>copy(html,null,'HTML copied — paste into the Source code view.');
        </script></body></html>
        """
    }

    static func jsString(_ s: String) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        return String(String(decoding: d, as: UTF8.self).dropFirst().dropLast())
    }

    static func indexPage(novel: String, entries: [(file: String, title: String, words: Int)]) -> String {
        let rows = entries.enumerated().map { i, e in "<li><a href=\"\(e.file)\">\(escape(e.title))</a> <span>\(e.words.formatted()) words</span></li>" }.joined()
        return """
        <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>\(escape(novel)) — upload</title>
        <style>body{font:16px/1.7 -apple-system,sans-serif;max-width:720px;margin:40px auto;padding:0 16px;background:#1f1f1f;color:#e6e6e6}a{color:#4fc1ff}span{color:#9a9a9a;font-size:13px}</style></head>
        <body><h1>\(escape(novel))</h1><p>Open a chapter, press “Copy title”, paste it into the platform's title field, then “Copy chapter” and paste into the editor.</p><ol>\(rows)</ol></body></html>
        """
    }
}
