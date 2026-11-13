import SwiftUI

// MARK: - Search & replace across chapters

struct SearchPanel: View {
    @EnvironmentObject var store: ProjectStore
    @State private var confirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Find in all chapters", text: $store.searchQuery).textFieldStyle(.roundedBorder).onSubmit { store.runSearch() }
            TextField("Replace with", text: $store.searchReplacement).textFieldStyle(.roundedBorder)
            HStack(spacing: 10) {
                Toggle("Aa", isOn: $store.searchOptions.caseSensitive).help("Match case")
                Toggle("Whole word", isOn: $store.searchOptions.wholeWord)
                Toggle(".*", isOn: $store.searchOptions.regex).help("Regular expression ($1 works in Replace)")
            }.toggleStyle(.checkbox).font(Theme.uiSmall)
            Toggle("Include reference & planning files", isOn: $store.searchOptions.includeReferences).toggleStyle(.checkbox).font(Theme.uiSmall)
            HStack {
                SmallButton(title: "Find", icon: "magnifyingglass", prominent: true) { store.runSearch() }
                SmallButton(title: "Replace all", icon: "arrow.2.squarepath") { confirm = true }.disabled(store.searchHits.isEmpty)
            }
            Text("Within one chapter: ⌘F find, ⌥⌘F find & replace.").font(Theme.uiSmall).foregroundStyle(Theme.dim)
        }
        .padding(12)
        .onChange(of: store.searchOptions) { store.runSearch() }
        .confirmationDialog("Replace \(store.searchHits.count) matches in \(Set(store.searchHits.map(\.path)).count) files?", isPresented: $confirm) {
            Button("Replace all") { store.replace(store.searchHits, with: store.searchReplacement) }
        } message: { Text("Every file gets its own history step, so you can restore any of them.") }

        let groups = Dictionary(grouping: store.searchHits, by: \.path)
        if !store.searchHits.isEmpty {
            SectionHeader(title: "\(store.searchHits.count) matches in \(groups.count) files")
        }
        ForEach(store.allDocs.filter { groups[$0.path] != nil }) { d in
            let hs = groups[d.path] ?? []
            HStack {
                Text(d.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                Text("\(hs.count)").font(Theme.uiSmall).foregroundStyle(Theme.dim)
                Spacer()
                Button("Replace in file") { store.replace(hs, with: store.searchReplacement) }.buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule)
            }.padding(.horizontal, 12).padding(.top, 6)
            ForEach(hs.prefix(100)) { h in
                Row(action: { store.jump(to: h.path, range: h.range) }) {
                    Text("\(h.line)").font(Theme.uiSmall.monospacedDigit()).foregroundStyle(Theme.dim).frame(width: 28, alignment: .trailing)
                    Text(h.context).font(Theme.uiSmall).foregroundStyle(Theme.text).lineLimit(2)
                    Spacer(minLength: 0)
                    Button { store.replace([h], with: store.searchReplacement) } label: { Image(systemName: "arrow.2.squarepath") }
                        .buttonStyle(.plain).foregroundStyle(Theme.dim).help("Replace this one")
                }
            }
        }
        Spacer(minLength: 20)
    }
}

// MARK: - Posting schedule & buffer (in the Publish panel)

struct ScheduleSection: View {
    @EnvironmentObject var store: ProjectStore
    let weekdays = Calendar.current.veryShortWeekdaySymbols   // S M T W T F S

    var body: some View {
        let buffer = store.bufferChapters
        let planned = store.plannedDates()
        let last = buffer.compactMap { planned[$0] }.max()
        SectionHeader(title: "Schedule & buffer")
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 3) {
                ForEach(1...7, id: \.self) { d in
                    let on = store.schedule.days.contains(d)
                    Button { var s = store.schedule; if on { s.days.removeAll { $0 == d } } else { s.days.append(d) }; store.schedule = s } label: {
                        Text(weekdays[d - 1]).font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 22)
                            .background(RoundedRectangle(cornerRadius: 3).fill(on ? Theme.accent : Color(hex: 0x313131))).foregroundStyle(.white)
                    }.buttonStyle(.plain)
                }
                Stepper("\(store.schedule.perDay)/day", value: Binding(get: { store.schedule.perDay }, set: { var s = store.schedule; s.perDay = $0; store.schedule = s }), in: 1...5)
                    .font(Theme.uiSmall).controlSize(.small)
            }
            HStack(alignment: .firstTextBaseline) {
                Text("\(buffer.count)").font(.system(size: 22, weight: .semibold)).foregroundStyle(buffer.count >= 5 ? Theme.good : (buffer.count >= 2 ? Theme.note : Theme.strike))
                VStack(alignment: .leading) {
                    Text("chapters in the buffer").font(Theme.uiSmall).foregroundStyle(Theme.text)
                    if let last { Text("lasts until \(last.formatted(date: .abbreviated, time: .omitted))").font(Theme.uiSmall).foregroundStyle(Theme.dim) }
                }
            }
            if let next = buffer.first {
                HStack {
                    Text("Next: \(store.displayName(next))").font(Theme.uiSmall).foregroundStyle(Theme.text).lineLimit(1)
                    if let d = planned[next] { Text(d.formatted(.dateTime.weekday(.abbreviated).day().month())).font(Theme.uiSmall).foregroundStyle(Theme.dim) }
                    Spacer()
                    Button("Mark posted") { store.markPosted(next) }.buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule)
                }
            }
            if let p = store.activePath, store.chapters.contains(where: { $0.path == p }), p != buffer.first {
                let posted = store.schedule.posted[p] != nil
                Button(posted ? "This chapter: posted ✓ (undo)" : "Mark this chapter posted") { store.markPosted(p, !posted) }
                    .buttonStyle(.plain).font(Theme.uiSmall).foregroundStyle(Theme.rule)
            }
            let today = store.wordsToday()
            Text("Today: \(today.mine) words by you\(today.outside != 0 ? ", \(today.outside) by Claude" : "") · streak \(store.writingStreak()) days")
                .font(Theme.uiSmall).foregroundStyle(Theme.dim)
            SmallButton(title: "Book: print & e-book layout…", icon: "book") { store.activity = .book }
        }.padding(.horizontal, 12)
    }
}

// MARK: - Compare a history version with the current text (track changes)

struct VersionCompare: View {
    @EnvironmentObject var store: ProjectStore
    let version: Version
    var body: some View {
        let old = store.versionText(version) ?? ""
        let r = DiffRenderer.attributed(old: old, new: store.text(version.path))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Label("\(r.added) words added since", systemImage: "plus").foregroundStyle(Theme.good)
                Label("\(r.removed) removed", systemImage: "minus").foregroundStyle(Theme.strike)
                Spacer()
            }.font(Theme.uiSmall).padding(.horizontal, 14).padding(.vertical, 6)
            DiffTextView(text: r.text)
        }
    }
}
