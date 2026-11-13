import SwiftUI

// MARK: - Voice & tone

struct VoicePanel: View {
    @EnvironmentObject var store: ProjectStore
    @State private var name = ""
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Learn a voice from sample texts, save it as a style sheet, and check every chapter against it — offline.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim)
            TextField("Profile name (e.g. “My v1 voice”)", text: $name).textFieldStyle(.roundedBorder)
            SmallButton(title: "Analyse sample files…", icon: "doc.text.magnifyingglass", prominent: true) {
                store.chooseSamples(name: name.isEmpty ? "Reference voice" : name, makeTarget: true)
            }
            SmallButton(title: "Use my first 10 chapters as the voice", icon: "person.text.rectangle") {
                store.profileFromChapters(Array(store.chapters.prefix(10).map(\.path)), name: name.isEmpty ? "My voice (ch. 1–10)" : name)
            }
            if let a = store.analyzing { HStack { ProgressView().controlSize(.small); Text(a).font(Theme.uiSmall).foregroundStyle(Theme.dim) } }
        }.padding(12)

        if !store.profiles.isEmpty {
            SectionHeader(title: "Profiles")
            ForEach(store.profiles) { p in
                HStack {
                    Image(systemName: p.isTarget ? "target" : "circle").foregroundStyle(p.isTarget ? Theme.good : Theme.dim)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name).font(Theme.ui).foregroundStyle(Theme.text)
                        Text("\(p.pov) · \(p.tense) · \(p.spelling) · \(p.words.formatted()) words").font(Theme.uiSmall).foregroundStyle(Theme.dim)
                    }
                    Spacer()
                    if !p.isTarget { Button("Use") { store.setTarget(p) }.buttonStyle(.plain).foregroundStyle(Theme.rule) }
                    Button { store.deleteProfile(p) } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                }.padding(.horizontal, 12).padding(.vertical, 3)
            }
        }

        if let path = store.activePath, !store.isVirtual(path), let d = store.drift(for: path) {
            SectionHeader(title: "This chapter · \(d.score)/100")
            if let m = d.povMismatch { warn(m) }
            if let m = d.tenseMismatch { warn(m) }
            ForEach(d.rows.filter { showAll || !$0.ok }) { r in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Image(systemName: r.ok ? "checkmark.circle" : (r.deviation > 0 ? "arrow.up.circle" : "arrow.down.circle"))
                            .foregroundStyle(r.ok ? Theme.good : Theme.similar)
                        Text(r.label).font(Theme.ui).foregroundStyle(Theme.text)
                        Spacer()
                        Text("\(fmt(r.actual)) vs \(fmt(r.target))").font(Theme.uiSmall).foregroundStyle(Theme.dim)
                    }
                    if !r.ok { Text(r.advice).font(Theme.uiSmall).foregroundStyle(Theme.dim) }
                }.padding(.horizontal, 12).padding(.vertical, 3)
            }
            Toggle("Show matching traits too", isOn: $showAll).toggleStyle(.checkbox).font(Theme.uiSmall).padding(.horizontal, 12)
        }

        if !store.drifts.isEmpty {
            SectionHeader(title: "Chapters drifting most")
            ForEach(store.drifts.values.sorted { $0.score < $1.score }.prefix(12)) { d in
                Row(active: d.path == store.activePath, action: { store.openTab(d.path) }) {
                    Text(store.displayName(d.path)).font(Theme.ui).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer()
                    Text("\(d.score)").font(Theme.ui.monospacedDigit()).foregroundStyle(d.score >= 80 ? Theme.good : (d.score >= 60 ? Theme.note : Theme.strike))
                }
            }
        }
    }

    func warn(_ s: String) -> some View {
        HStack { Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.strike); Text(s).font(Theme.ui).foregroundStyle(Theme.text) }
            .padding(.horizontal, 12).padding(.vertical, 3)
    }
    func fmt(_ v: Double) -> String { String(format: abs(v) < 10 ? "%.1f" : "%.0f", v) }
}

// MARK: - Publish

struct PublishPanel: View {
    @EnvironmentObject var store: ProjectStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Platform", selection: Binding(get: { store.exportSettings.platform }, set: { store.exportSettings.platform = $0; store.saveExportSettings() })) {
                ForEach(Platform.allCases) { Text($0.rawValue).tag($0) }
            }
            Text("Copies keep italics, bold, centred scene breaks and boxed system windows when pasted into the platform's chapter editor.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim)
        }.padding(12)

        if let p = store.activePath, !store.isVirtual(p) {
            SectionHeader(title: "Ready to post?")
            ForEach(Array(store.readiness(p).enumerated()), id: \.offset) { _, r in
                HStack { Image(systemName: r.ok ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(r.ok ? Theme.good : Theme.similar)
                    Text(r.text).font(Theme.ui).foregroundStyle(Theme.text) }
                    .padding(.horizontal, 12).padding(.vertical, 2)
            }
            HStack {
                SmallButton(title: "1. Copy title") { store.copyTitle(p) }
                SmallButton(title: "2. Copy chapter", icon: "doc.on.clipboard", prominent: true) { store.copyForPlatform(p) }
            }.padding(12)
            SmallButton(title: "Open \(store.exportSettings.platform.rawValue) dashboard", icon: "globe") {
                store.web.load(store.exportSettings.platform.url.isEmpty ? Platform.royalRoad.url : store.exportSettings.platform.url)
                store.openBrowser()
            }.padding(.horizontal, 12)
        }

        ScheduleSection()

        SectionHeader(title: "Author's notes")
        VStack(alignment: .leading, spacing: 6) {
            Text("Before the chapter").font(Theme.uiSmall).foregroundStyle(Theme.dim)
            TextField("", text: Binding(get: { store.exportSettings.preNote }, set: { store.exportSettings.preNote = $0; store.saveExportSettings() }), axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...4)
            Text("After the chapter").font(Theme.uiSmall).foregroundStyle(Theme.dim)
            TextField("e.g. Patreon link, schedule", text: Binding(get: { store.exportSettings.postNote }, set: { store.exportSettings.postNote = $0; store.saveExportSettings() }), axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...4)
            HStack {
                Text("Scene break").font(Theme.uiSmall).foregroundStyle(Theme.dim)
                TextField("", text: Binding(get: { store.exportSettings.sceneBreak }, set: { store.exportSettings.sceneBreak = $0; store.saveExportSettings() }))
                    .textFieldStyle(.roundedBorder).frame(width: 90)
            }
        }.padding(.horizontal, 12)

        SectionHeader(title: "Batch export")
        VStack(alignment: .leading, spacing: 6) {
            SmallButton(title: "Export all chapters as upload pages…", icon: "square.and.arrow.up") { store.exportUploadPages(store.chapters.map(\.path)) }
            Text("One page per chapter with Copy title / Copy chapter buttons, plus an index — works on any computer, even offline.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim)
        }.padding(.horizontal, 12).padding(.bottom, 12)
    }
}

// MARK: - Reader feedback

struct FeedbackPanel: View {
    @EnvironmentObject var store: ProjectStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Open your Royal Road or Scribble Hub pages inside Margin, log in there yourself, and capture reviews and comments. Turn the useful ones into notes for the next edit.")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim)
            SmallButton(title: "Open reader platforms", icon: "globe", prominent: true) { store.openBrowser() }
        }.padding(12)

        if store.feedback.isEmpty {
            Text("No feedback captured yet.").font(Theme.ui).foregroundStyle(Theme.dim).padding(.horizontal, 12)
        }
        ForEach(store.feedback) { f in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(f.platform).font(Theme.uiSmall).foregroundStyle(Theme.rule)
                    Text(f.date.formatted(date: .abbreviated, time: .omitted)).font(Theme.uiSmall).foregroundStyle(Theme.dim)
                    if f.turnedIntoNote { Text("noted").font(Theme.uiSmall).foregroundStyle(Theme.good) }
                    Spacer()
                    Button { store.deleteFeedback(f) } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                }
                Text(f.text).font(Theme.ui).foregroundStyle(Theme.text).lineLimit(8).textSelection(.enabled)
                HStack {
                    Picker("", selection: Binding(get: { f.path ?? "" }, set: { store.setFeedbackChapter(f, $0.isEmpty ? nil : $0) })) {
                        Text("No chapter").tag("")
                        ForEach(store.chapters) { Text($0.name).tag($0.path) }
                    }.labelsHidden().controlSize(.small)
                    SmallButton(title: "Make note") { store.feedbackToNote(f) }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            Divider().overlay(Theme.border)
        }
    }
}
