import SwiftUI
import WebKit

struct ReaderFeedback: Codable, Identifiable, Hashable {
    var id = UUID()
    var platform: String
    var url: String
    var text: String
    var path: String?
    var date = Date()
    var turnedIntoNote = false
}

/// An embedded browser for Royal Road, Scribble Hub & co. You log in yourself — Margin never sees or stores
/// your password; the login cookie stays in this app's private web storage like in any browser.
final class WebHolder: ObservableObject {
    let view: WKWebView
    @Published var url: String = ""
    @Published var loading = false
    private var obs: [NSKeyValueObservation] = []

    init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        view = WKWebView(frame: .zero, configuration: cfg)
        view.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
        obs.append(view.observe(\.url) { [weak self] v, _ in DispatchQueue.main.async { self?.url = v.url?.absoluteString ?? "" } })
        obs.append(view.observe(\.isLoading) { [weak self] v, _ in DispatchQueue.main.async { self?.loading = v.isLoading } })
    }

    func load(_ s: String) {
        var s = s.trimmingCharacters(in: .whitespaces)
        if !s.hasPrefix("http") { s = "https://" + s }
        if let u = URL(string: s) { view.load(URLRequest(url: u)) }
    }

    /// Selected text if any, otherwise every comment/review block on the page.
    func capture(_ done: @escaping ([String]) -> Void) {
        let js = """
        (() => { const sel = window.getSelection().toString().trim(); if (sel) return JSON.stringify([sel]);
          const q = '[class*="comment-body"],[class*="comment-content"],[class*="review-content"],[class*="review-inner"],.comment,.review,[class*="comment"],[class*="review"]';
          const els = [...document.querySelectorAll(q)];
          const leaf = els.filter(e => !e.querySelector(q));
          return JSON.stringify([...new Set(leaf.map(e => e.innerText.trim()).filter(t => t.length > 40 && t.length < 5000))].slice(0, 100)); })()
        """
        view.evaluateJavaScript(js) { result, _ in
            let items = (result as? String).flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
            done(items)
        }
    }
}

struct WebView: NSViewRepresentable {
    let holder: WebHolder
    func makeNSView(context: Context) -> WKWebView { holder.view }
    func updateNSView(_ v: WKWebView, context: Context) {}
}

struct PlatformBrowser: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject var web: WebHolder
    @State private var address = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { web.view.goBack() } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain)
                Button { web.view.goForward() } label: { Image(systemName: "chevron.right") }.buttonStyle(.plain)
                Button { web.view.reload() } label: { Image(systemName: web.loading ? "xmark" : "arrow.clockwise") }.buttonStyle(.plain)
                TextField("Address", text: $address).textFieldStyle(.roundedBorder).onSubmit { web.load(address) }
                ForEach([Platform.royalRoad, .scribbleHub, .wattpad], id: \.self) { p in
                    SmallButton(title: p.rawValue) { web.load(p.url) }
                }
                SmallButton(title: "Capture feedback", icon: "tray.and.arrow.down", prominent: false) {
                    web.capture { items in store.addFeedback(items, url: web.url) }
                }
                .help("Saves the selected text — or, with nothing selected, every comment and review on this page.")
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 10).frame(height: 38).background(Theme.tabBG)
            Text("Log in on the site yourself. Margin never sees your password; select a comment and press Capture, or capture the whole page.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 4)
            WebView(holder: web)
        }
        .onChange(of: web.url) { _, u in address = u }
        .onAppear { if web.url.isEmpty { web.load(store.feedbackHome) } }
    }
}
