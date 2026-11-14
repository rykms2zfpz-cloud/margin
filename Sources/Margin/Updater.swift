import AppKit
import SwiftUI

/// Keeps Margin up to date from the GitHub repository's releases.
///
/// Margin checks a few seconds after launch and every few hours. When a newer release has a `Margin-x.y.z.zip`
/// asset, it is downloaded in the background, unpacked and checked (same bundle identifier, matching version, valid
/// code signature). Then Margin offers to restart into it; if you choose "Later", the new version is put in place
/// when you quit. Your chapters and settings are never touched: only the app bundle is replaced.
///
/// While the repository is private, GitHub needs an access token to see its releases. Margin keeps one in your
/// login keychain (Settings › Updates); "Use my GitHub CLI sign-in" copies the token the `gh` tool already stored.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    static let repo = "rykms2zfpz-cloud/margin"
    static let releaseBundleID = "app.margin.writer"
    private static let keychainService = "app.margin.updates"

    enum State: Equatable {
        case idle, checking, upToDate(Date), downloading(String), ready(String), failed(String)
    }

    @Published var state: State = .idle
    @Published var hasToken = false
    @AppStorage("autoUpdate") var autoUpdate = true

    private var staged: (app: URL, version: String)?
    private var timer: Timer?
    private var quitObserver: NSObjectProtocol?

    var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// Only the real, installed app updates itself — not the test copy (`app.margin.writer.test`) and not `swift run`.
    var canUpdate: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier == Self.releaseBundleID
    }

    func start() {
        hasToken = Self.readToken() != nil
        guard canUpdate else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            MainActor.assumeIsolated { if self?.autoUpdate == true { self?.check(userInitiated: false) } }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 4 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.autoUpdate == true { self?.check(userInitiated: false) } }
        }
    }

    // MARK: Check & download

    struct Release: Decodable {
        struct Asset: Decodable { let id: Int; let name: String; let url: String; let browser_download_url: String }
        let tag_name: String
        let name: String?
        let body: String?
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    func check(userInitiated: Bool) {
        guard canUpdate else {
            state = .failed("Updates only run in the installed Margin app.")
            return
        }
        if case .downloading = state { return }
        if case .ready(let v) = state { if userInitiated { offerRestart(version: v, notes: nil) }; return }
        state = .checking
        Task {
            do {
                let token = Self.readToken()
                var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                req.setValue("Margin-Updater", forHTTPHeaderField: "User-Agent")
                if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
                let (data, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 404 || code == 401 {
                    throw Failure(token == nil
                        ? "GitHub didn't show the releases. While the repository is private, add an access token in Settings › Updates."
                        : "GitHub refused the access token (it may have expired). Add a new one in Settings › Updates.")
                }
                guard code == 200 else { throw Failure("GitHub answered \(code).") }
                let rel = try JSONDecoder().decode(Release.self, from: data)
                let version = rel.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                guard !rel.draft, !rel.prerelease, Self.isNewer(version, than: currentVersion) else {
                    state = .upToDate(Date()); return
                }
                guard let asset = rel.assets.first(where: { $0.name == "Margin-\(version).zip" }) else {
                    throw Failure("Release \(version) has no Margin-\(version).zip.")
                }
                state = .downloading(version)
                let app = try await download(asset: asset, version: version, token: token)
                staged = (app, version)
                state = .ready(version)
                armInstallOnQuit()
                offerRestart(version: version, notes: rel.body)
            } catch let f as Failure {
                state = .failed(f.message)
            } catch {
                state = .failed(userInitiated ? error.localizedDescription : "Couldn't check for updates (offline?).")
            }
        }
    }

    struct Failure: Error { let message: String; init(_ m: String) { message = m } }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private func download(asset: Release.Asset, version: String, token: String?) async throws -> URL {
        // Private repositories: the API asset URL with Accept: octet-stream redirects to a signed storage URL,
        // which must be fetched *without* the GitHub token.
        var req = URLRequest(url: URL(string: token == nil ? asset.browser_download_url : asset.url)!)
        req.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        req.setValue("Margin-Updater", forHTTPHeaderField: "User-Agent")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let session = URLSession(configuration: .ephemeral, delegate: StripAuthOnRedirect(), delegateQueue: nil)
        let (tmp, resp) = try await session.download(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("The download failed (\((resp as? HTTPURLResponse)?.statusCode ?? 0)).") }

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("margin-update-\(version)-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let zip = dir.appendingPathComponent("Margin.zip")
        try fm.moveItem(at: tmp, to: zip)
        try await Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, dir.appendingPathComponent("unpacked").path])
        let app = dir.appendingPathComponent("unpacked/Margin.app")
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Self.releaseBundleID,
              info["CFBundleShortVersionString"] as? String == version else {
            throw Failure("The downloaded file isn't Margin \(version) — not installed.")
        }
        do { try await Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) }
        catch { throw Failure("The downloaded Margin \(version) failed its signature check — not installed.") }
        return app
    }

    private final class StripAuthOnRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            var r = request
            if r.url?.host != "api.github.com" { r.setValue(nil, forHTTPHeaderField: "Authorization") }
            completionHandler(r)
        }
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String], input: String? = nil) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
            let inPipe = Pipe()
            if input != nil { p.standardInput = inPipe }
            p.terminationHandler = { proc in
                let s = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                proc.terminationStatus == 0 ? cont.resume(returning: s) : cont.resume(throwing: Failure("\(tool) failed"))
            }
            do {
                try p.run()
                if let input { inPipe.fileHandleForWriting.write(Data(input.utf8)); try? inPipe.fileHandleForWriting.close() }
            } catch { cont.resume(throwing: error) }
        }
    }

    // MARK: Install

    private func offerRestart(version: String, notes: String?) {
        let a = NSAlert()
        a.messageText = "Margin \(version) is ready"
        var info = "It was downloaded in the background. Restart now to use it — everything is saved first."
        if let notes, !notes.isEmpty { info += "\n\nWhat's new:\n" + String(notes.prefix(900)) }
        a.informativeText = info + "\n\nIf you choose Later, it's installed when you quit Margin."
        a.addButton(withTitle: "Restart Now")
        a.addButton(withTitle: "Later")
        if a.runModal() == .alertFirstButtonReturn { installAndRelaunch() }
    }

    private func armInstallOnQuit() {
        guard quitObserver == nil else { return }
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.launchSwapper(relaunch: false) }
        }
    }

    func installAndRelaunch() {
        launchSwapper(relaunch: true)
        if let q = quitObserver { NotificationCenter.default.removeObserver(q); quitObserver = nil }
        NSApp.terminate(nil)   // Margin's quit handler saves every open edit first
    }

    /// A tiny helper that waits for Margin to exit, swaps the app bundle (keeping the old one until the new one is
    /// in place), and optionally reopens Margin.
    private func launchSwapper(relaunch: Bool) {
        guard let staged else { return }
        let dest = Bundle.main.bundleURL.path
        guard FileManager.default.isWritableFile(atPath: (dest as NSString).deletingLastPathComponent) else {
            state = .failed("Margin can't replace itself in \((dest as NSString).deletingLastPathComponent) — drag the new version there yourself.")
            NSWorkspace.shared.activateFileViewerSelecting([staged.app]); return
        }
        let script = """
        while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.3; done
        /bin/rm -rf "$2.updating-old"
        if /bin/mv "$2" "$2.updating-old" && /bin/mv "$3" "$2"; then
          /bin/rm -rf "$2.updating-old"
        elif [ -d "$2.updating-old" ] && [ ! -d "$2" ]; then
          /bin/mv "$2.updating-old" "$2"
        fi
        /usr/bin/xattr -dr com.apple.quarantine "$2" 2>/dev/null
        [ "$4" = 1 ] && /usr/bin/open "$2"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", script, "margin-update", String(ProcessInfo.processInfo.processIdentifier), dest, staged.app.path, relaunch ? "1" : "0"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run()
        self.staged = nil
    }

    // MARK: Token (login keychain, via /usr/bin/security so it keeps working after every update of Margin)

    static func readToken() -> String? {
        if let env = ProcessInfo.processInfo.environment["MARGIN_GITHUB_TOKEN"], !env.isEmpty { return env }
        return securityOutput(["find-generic-password", "-s", keychainService, "-a", "github", "-w"])
    }

    func saveToken(_ token: String) {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty {
            _ = Self.securityOutput(["delete-generic-password", "-s", Self.keychainService, "-a", "github"])
        } else {
            _ = Self.securityOutput(["add-generic-password", "-U", "-s", Self.keychainService, "-a", "github", "-l", "Margin updates (GitHub)", "-w", t])
        }
        hasToken = Self.readToken() != nil
    }

    /// Copies the token the GitHub CLI (`gh auth login`) stored — only when the author clicks the button.
    func importGitHubCLIToken() -> Bool {
        guard var t = Self.securityOutput(["find-generic-password", "-s", "gh:github.com", "-w"]) else { return false }
        let prefix = "go-keyring-base64:"
        if t.hasPrefix(prefix), let d = Data(base64Encoded: String(t.dropFirst(prefix.count))), let s = String(data: d, encoding: .utf8) { t = s }
        saveToken(t)
        return hasToken
    }

    private static func securityOutput(_ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        let s = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return s?.isEmpty == false ? s : nil
    }
}

/// Settings › Updates.
struct UpdateSettingsSection: View {
    @ObservedObject var updater = Updater.shared
    @State private var token = ""
    @State private var note: String?

    var body: some View {
        Section("Updates") {
            Toggle("Download new versions from GitHub automatically", isOn: $updater.autoUpdate)
            HStack {
                Text("Margin \(updater.currentVersion)")
                Text(statusText).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("Check Now") { updater.check(userInitiated: true) }
                    .disabled(updater.state == .checking)
            }
            if !updater.hasToken {
                Text("The Margin repository on GitHub is private, so updates need an access token (read-only access to the repository is enough).")
                    .foregroundStyle(.secondary).font(.caption)
                HStack {
                    SecureField("GitHub access token", text: $token)
                    Button("Save") { updater.saveToken(token); token = ""; note = updater.hasToken ? "Saved in your keychain." : "Couldn't save it." }
                        .disabled(token.isEmpty)
                }
                Button("Use my GitHub CLI sign-in") { note = updater.importGitHubCLIToken() ? "Token copied from the GitHub CLI." : "No GitHub CLI sign-in found." }
            } else {
                HStack {
                    Text("GitHub access token saved in your keychain.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Remove") { updater.saveToken(""); note = nil }
                }
            }
            if let note { Text(note).foregroundStyle(.secondary).font(.caption) }
        }
    }

    var statusText: String {
        switch updater.state {
        case .idle: return ""
        case .checking: return "Checking…"
        case .upToDate(let d): return "Up to date (checked \(d.formatted(date: .omitted, time: .shortened)))"
        case .downloading(let v): return "Downloading \(v)…"
        case .ready(let v): return "\(v) ready — installs when you quit"
        case .failed(let m): return m
        }
    }
}
