import SwiftUI

// MARK: - Help: everything from the README, in categories, in plain words

struct HelpTopic: Identifiable, Hashable { var id: String { title }; let title: String; let body: String }
struct HelpCategory: Identifiable, Hashable { var id: String { name }; let name: String; let icon: String; let topics: [HelpTopic] }

enum HelpContent {
    static func t(_ title: String, _ body: String) -> HelpTopic { HelpTopic(title: title, body: body) }
    static let all: [HelpCategory] = [
        HelpCategory(name: "Getting started", icon: "flag", topics: [
            t("What Margin is", "Margin is a writing and editing workbench for novels and web serials. You write and edit chapters, Claude can write and revise with you, and Margin keeps everything consistent, safe and ready to publish."),
            t("Your novels folder", "On first start you choose where your novels live — any folder, including iCloud Drive or Dropbox. Change it in Margin › Settings › Saving. Each novel is its own folder inside it."),
            t("Starting a new novel", "File › Start New Novel… (⌥⌘N), or type a working title on the start screen. Margin creates the novel's folder (Chapters, Reference Material, Proofreading, Upload) and opens the planning session before anything else: you brainstorm with Claude one decision at a time. Each card shows the problem (what has to be decided and why it matters), 1–5 suggestions, and a box for your own thoughts — pick, combine, or write something different. If your comment changes the picture, Claude asks the same question again with options rebuilt around it. More ideas, You decide and Draft the rest help when you're stuck. The right side shows what's decided (click any value to edit it), the roadmap as it builds, and the documents being written. Continue later closes the novel; planning picks up where you left it."),
            t("Essentials or complete series plan", "When you start planning you choose how much to plan. Essentials (about 11 topics): bible, style, series spine, arc 1 and the opening chapters — then write and discover the rest. Complete series plan (about 19 topics), for long serials that must not drift over millions of words: scale and word budget, world history and calendar, the full power ladder fixed with its ceiling, the hidden villain plan and every arc's antagonist, relationship arcs, the ending and the load-bearing beats that never change, every mystery with its truth, clues and reveal arc, every arc in detail, planned deaths and exits, interludes, and arc 1 chapter by chapter. Margin checks the order: clues before reveals, nobody acting after their planned death, the power ladder climbing in arc order, everything inside the arcs that exist. The blueprint lands in Series Planning.md, and the parts Claude needs to foreshadow correctly go into the writing brief."),
            t("Planning: coherence before writing", "After every answer Margin checks the plan offline — look-alike names, names nobody introduced, POV characters who aren't in the cast, setups that pay off in arcs that don't exist or are never planted, idle main characters, no antagonist, power without a cost, targets that aren't numbers. Claude flags contradictions and anything it had to guess. Every issue is shown at the top (and in the Story Bible's “Open questions”), Claude deals with them first, and planning can only finish when nothing is open and Claude's final coherence review comes back clean. Warnings you want as they are: Keep as is."),
            t("After planning", "Finishing accepts the planned cast, places, rules and setups into the roadmap, puts the chapter cards on the corkboard, sets the voice-meter targets, and writes .margin/brief.md — a compact writing brief Claude reads instead of the whole bible, so each chapter costs fewer tokens. While you write, the Canon check (Notes panel, orange highlights in the text) catches misspelled names, names that aren't in the bible, style-sheet spellings, banned words and POV slips. When Claude isn't sure about something while writing, it flags the passage instead of guessing — highlighted in orange and listed in Notes."),
            t("Opening an existing novel", "File › New Chapter (⌘N) adds a chapter. To use existing chapters, open their folder: Margin picks the subfolder with the most .md files as the chapters; everything else becomes reference and planning files."),
            t("How chapters are stored", "One plain Markdown file per chapter, e.g. “Chapter 001 - One.md”. The first line “# One: Restless” is the chapter title. *italic*, **bold**, a line with * * * is a scene break, and lines starting with > become a boxed system window. You never have to type these — Write mode does it for you."),
            t("The .margin folder", "Margin's own data (notes, rules, history, the roadmap, learning) lives in a hidden .margin folder inside the novel. You don't need to touch it. Deleting it loses Margin's notes and history, never your chapters."),
            t("The tour again", "Help › Show Tutorial brings back the first-start tour."),
        ]),
        HelpCategory(name: "Writing & editing", icon: "pencil.and.outline", topics: [
            t("Write mode", "Chapters open in Write mode: formatted the way readers see them, and fully editable like a word processor. Margin writes clean Markdown back; paragraphs you didn't touch stay exactly as they were. Switch to raw Markdown with ⌘E or the Write / Markdown switch."),
            t("Formatting", "⌘B bold, ⌘I italic. Format menu: Normal text ⌃⌘0, Chapter title ⌃⌘1, Heading ⌃⌘2, Subheading ⌃⌘3, System window (boxed) ⌃⌘Q, Bulleted list ⌃⌘L, Scene break ⌘⇧↩, em dash ⌥⌘-. Return after a heading continues with normal text; Return on an empty bullet ends the list."),
            t("Find and replace", "⌘F finds in the chapter, ⌥⌘F finds and replaces, ⌘G next match. To search every chapter at once use the Search panel (⌥⌘⇧F) — with whole word, match case and regular expressions; each changed file gets its own History step."),
            t("Spelling, grammar, smart quotes", "Spelling and grammar are checked as you type (red and green underlines) in the novel's own spelling — US or British, from the planning session or the Style Guide — and canon names are never underlined. The Canon check in Notes lists every word in the other spelling (colour → color) with a one-click fix; Claude's chapters are fixed automatically right after it writes them (a step in History). Smart quotes and dashes can be switched on in Settings › Typing."),
            t("E-book view", "The third mode next to Write and Markdown shows the chapter as readers see it on a phone, an e-reader or a tablet: paginated, in your book theme, on paper, sepia or night pages. It is an editor too: click into the text and type, use ⌘B / ⌘I, select and strike (⌘⇧X) or add a note (⌘⇧N) — everything Write mode highlights shows on the page too, and hovering any highlight says why it's there. Pages turn only with ← and → (past the last page you go on to the next chapter). ⌃⌘R reads full screen like Apple Books, with two pages side by side on a wide screen; Esc leaves. ⌘E switches Write ↔ Markdown and ⌘⇧E the E-book view on and off — you land at about the same place."),
            t("Settling roadmap proposals", "Claude's roadmap additions are settled one card at a time, like the planning session: what Claude proposes and why (or what it asks), the node to edit, the wires it plugs in with, and nodes already on the roadmap that look alike. Choose Add, Merge into the existing node, or Leave it out, and add your thoughts — they become a note Claude reads next time. Story Roadmap › Review, or it opens by itself after Claude writes."),
            t("Claude on a token budget", "Margin runs Claude with file tools only — none of your other plugins, skills or settings — and a short system prompt. For the next chapter it hands Claude one packet: the card, the brief trimmed to the current arc, your lessons, the roadmap ids and the end of the previous chapter, so Claude doesn't read every file itself. Roadmap additions come back as a small roadmap-add.json. Pick Opus (best prose) or Sonnet (cheaper) in the Claude panel."),
            t("Comfort", "Settings › Text: font, size, line spacing, line width. ⌘+ / ⌘− change the size. Typewriter scrolling keeps your line centred; focus dimming greys out everything but the current paragraph. ⌘⇧D hides everything but the page."),
            t("Read aloud", "Listen (next to Write / Markdown / E-book) or ⌥⌘R reads the selection, or from the cursor to the end of the chapter, and highlights each word — the best way to catch clunky sentences. A small player under the chapter pauses (⌥⌘P), stops, changes the speed and the voice, and can keep going into the next chapter. “System voice” is the Mac's own voice from System Settings › Accessibility › Spoken Content — pick a Siri voice there and Margin reads with it. Enhanced and Premium voices are listed too (download more under Spoken Content › Manage Voices). The e-book view reads too, without highlighting."),
            t("Renaming a chapter", "Right-click a chapter in the Explorer › Rename…. Type the new title — the number stays — and Margin renames the file, changes the “# heading” inside it if you like, and moves its notes, history, roadmap events, posting dates and flags along. Renamed it in Finder instead? When you come back to Margin it notices and moves everything along the same way, so the chapter never turns up blank."),
            t("Planning a novel you started elsewhere", "Open a novel Margin hasn't planned and the planning session starts on it: Claude reads its planning documents and its chapters, fills in everything they already settle, flags contradictions and guesses, and then asks you only to confirm or fill the rest, one card at a time. The written chapters are canon. Before it starts you can bring the folder to Margin's standard (“Chapter 001 - Title.md” names, a heading in every chapter, the usual folders — every step listed and optional) and let Claude read every chapter and leave suggestions on the passages. Your own documents stay untouched until you finish; then they move to Reference Material › Before Margin. “Work on the chapters first” pauses planning — Explorer › Continue planning picks it up."),
            t("Print or PDF", "⌘P prints the chapter or saves it as a PDF."),
            t("Updates", "Margin checks GitHub for a new version a few seconds after it starts and every few hours, downloads it in the background and offers to restart into it (Margin › Check for Updates… checks right away). Choose Later and it is installed when you quit. Only the app is replaced — your novels and settings stay as they are. While the repository is private, Settings › Updates needs a GitHub access token."),
            t("Word count and goals", "The status bar shows words in the chapter, words selected, and today's words against your daily goal (Settings › Goals). Claude's words are counted separately."),
        ]),
        HelpCategory(name: "Saving & safety", icon: "lock.shield", topics: [
            t("Automatic saving", "You never need ⌘S. Margin saves a few seconds after you stop typing, and whenever you quit, close the window or switch to another app. The status bar shows “Saving…” or “Saved”."),
            t("Crashes and force-quit", "About a second after every change, Margin keeps a safety copy. If the Mac crashes or Margin is force-quit, the next start brings your edits back automatically and says so."),
            t("History", "Every version of every chapter is kept — your edits, Claude's edits, restores. The History panel lists them; open one to see exactly what changed (added words green, removed red) and restore it if you like."),
            t("When a chapter changes elsewhere", "If Claude or another Mac changes a chapter while you're editing it, Margin never overwrites either version. Different paragraphs are merged automatically. If you both changed the same passage, both versions are kept and a banner lets you compare, keep yours, keep the other, or let Claude reconcile them — which happens automatically when you're online (switch this off in Settings › Saving)."),
        ]),
        HelpCategory(name: "Notes & Claude", icon: "sparkles", topics: [
            t("Strikes and notes", "Select text and press ⌘⇧X to strike it (cut or rework) or ⌘⇧N to attach a note. They stay attached even when the text around them changes. The Notes panel lists them. Right-click in a chapter for every action — strike, note, similar spots, roadmap, formatting — with its shortcut next to it."),
            t("Notes window", "⌘⇧P (or right-click › Open Notes Window) opens a separate window for general notes that aren't about one passage — pacing, tone, how the power system should work. Press Ask Claude: Claude answers each note like a chat and suggests changes to the Story Bible, Style Guide, Series Planning, the writing brief, your standing lessons or a chapter passage. Each suggestion is a card: edit it, Apply or Skip. Margin checks every card first (is the text to replace still there? is the chapter real?) and warns instead of guessing. Applied changes are in History. Pin the window to keep it above the others, or put it on a second monitor."),
            t("Story timeline", "The roadmap has a second view: Timeline (switch at the top left of the roadmap). Chapters run left to right; the Story lane shows every event, and each character, place, item or lore entry has its own lane with a dot wherever it takes part — one event's dots are joined by a line. Setups are bars from where they're planted to their payoff, dashed while still open. A † marks a death. Click to select, double-click to open the passage, zoom with the magnifiers, filter lanes by name."),
            t("Panels and monitors", "The bar on the left groups the panels; less-used ones sit behind “…” and appear in the bar by themselves when they have something for you. Right-click an icon to keep it in the bar or move it away, or to open the panel in its own window — handy on a second monitor. The roadmap can get its own window too. Drag the edge of the side panel to make it wider."),
            t("Sending notes to Claude", "Notes panel › Send open items to Claude inbox writes everything Claude needs into one compact file. Easiest: Claude panel › Work through my notes — Claude fixes each item in the chapter and marks it done."),
            t("The Claude panel", "Runs Claude directly in your novel's folder (it uses the Claude desktop app's built-in Claude Code and your login). Tasks: work through notes, map new chapters into the roadmap, continuity-check a chapter, write the next chapter, or ask anything. Claude can only read and edit files in that folder — no shell, no web. Every change shows up in History."),
            t("Editing lessons", "Learned panel › Open editing lessons. Write your standing rules there (“the hunger is hers, never a growl”). Claude and the on-device model read them before every edit."),
            t("Proofreading PDFs", "Marked up a PDF in Preview, Books or on the iPad? Notes panel › Import proofreading PDF. Strike-throughs, typed notes and even handwriting (read on your Mac) become notes on text that's still there, and Margin learns from every mark."),
            t("Similar spots", "Strike a word and press ⌘⇧F: Margin highlights every other form of it in the whole novel (glance, glanced, glancing)."),
        ]),
        HelpCategory(name: "Style check & learning", icon: "text.badge.checkmark", topics: [
            t("What it checks", "Filter words, weak intensifiers, “suddenly”, started-to, clichés and stock phrases, redundancies (with one-click fixes), dialogue-tag habits, echoes, repetitive sentence openings, very long sentences, paragraphs too long for phone readers, and typography (dashes, ellipses, double spaces)."),
            t("How it learns", "Every flag you fix in your own edits raises Margin's confidence that you care; every “fine as it is” lowers it and stops that exact phrase being flagged again. It learns across all your novels and for each novel. Only checks it's at least 50% sure about are underlined; the rest wait in the panel."),
            t("Rules", "Rules fix or flag patterns across many chapters at once — auto (applied immediately), suggest (you accept each) or flag (just marked). Learned from you: fix the same thing twice and Margin offers to make it a rule."),
            t("On-device suggestions", "With Apple Intelligence switched on (macOS 26 or later), Style check › Suggest edits here asks Apple's model on your Mac for line edits — fed with your style flags, lessons and past choices. Nothing leaves your Mac."),
            t("Voice & tone", "Analyse sample texts (or your own best chapters) into a voice profile; every chapter then gets a 0–100 voice-match score with concrete advice."),
        ]),
        HelpCategory(name: "Planning", icon: "rectangle.grid.3x2", topics: [
            t("Corkboard", "Plan › Corkboard shows an index card per chapter (synopsis, status, words, events) and dashed cards for chapters you haven't written yet. Click a card to edit it, double-click a chapter to open it, drag planned cards to reorder them."),
            t("Outline", "A table of the arc: synopsis, point of view, status, beat, words and roadmap events per chapter — edit right in the table."),
            t("Beat sheets", "Choose a template — Save the Cat, Three-Act, Hero's Journey, Story Circle, Seven-Point or a web-serial progression arc — and drag chapters and cards onto beats. Margin shows where each beat should land in your arc and which are still empty."),
            t("Planning with Claude", "Plan panel: Claude can write missing synopses, suggest which chapters hit which beats, or plan the next five chapters as cards. Claude › Write next chapter writes the first planned card."),
        ]),
        HelpCategory(name: "Story roadmap", icon: "point.3.connected.trianglepath.dotted", topics: [
            t("What it is", "A map of the plot drawn like a node graph: events, setups, characters, places, items and lore, wired by causes, enables, prevents, sets up, paid off by, who, where and uses. It's the engine under Plan: Margin and Claude use it to keep the story consistent."),
            t("Continuity checks", "Margin flags effects that happen before their cause, payoffs before setups, characters acting after they died or went missing, setups left open too long, characters who vanished, and passages that changed under a node. Before Claude writes, the Continuity Review window lists every problem with a fix already picked — by an offline rule where the text settles it, otherwise by one short Claude call — and its reason. Change only what feels wrong (1–9, ↑↓, ⌘Z), then Accept and write. “Something else — tell Claude” asks Claude for a fix that follows your note. Send to Claude (in the Continuity header, or right-click one problem) hands the whole list to Claude: it proposes missing wires and comments you settle in Review, and writes a verdict under each problem — with “Ignore it” for the ones it judges fine."),
            t("Claude's proposals", "When Claude maps chapters it adds nodes as proposals (dashed, with a Claude badge). Accept or reject each one; nothing changes the roadmap without your OK."),
            t("Using the canvas", "Drag nodes to move them, drag from a socket on the right to another node to wire it (or into empty space to create one), double-click to jump to the passage. ⌘⇧M turns a selected passage into an event. Scroll to pan, pinch or ⌘-scroll to zoom."),
            t("Names in the text", "Characters, places and items from the roadmap are dotted-underlined in chapters; hover to see what the roadmap knows about them."),
        ]),
        HelpCategory(name: "Publishing & schedule", icon: "paperplane", topics: [
            t("Copy to a platform", "Publish › pick Royal Road, Scribble Hub, Wattpad or AO3, then Copy title and Copy chapter. Pasting into the platform keeps italics, bold, centred scene breaks and boxed system windows."),
            t("Ready to post?", "The checklist shows open notes, unapplied rule fixes, unsaved changes and the word count before you post."),
            t("Schedule and buffer", "Choose your posting days and chapters per day. Margin shows how many chapters you have in the buffer, the date it runs out, and the next chapter to post. Mark chapters as posted."),
            t("Reader feedback", "Open your platform dashboards inside Margin (you log in yourself), capture comments and reviews, and turn the useful ones into notes."),
            t("Upload pages", "Batch export makes one page per chapter with copy buttons — handy on another computer."),
        ]),
        HelpCategory(name: "Book: print & e-book", icon: "book.closed", topics: [
            t("Laying out a book", "Book panel: fill in title, author and front matter, pick a theme and trim size, press Preview. You'll see real two-page spreads."),
            t("Print PDF", "Print PDF… makes a print-ready interior for KDP Print or IngramSpark: trim size = page size, fonts embedded, mirrored margins with the inside margin sized for the page count, justified and hyphenated text, chapters opening on right-hand pages, drop caps, small-caps first words, running heads, page numbers, ornamental scene breaks and boxed system windows."),
            t("E-book", "EPUB… makes an EPUB 3 for Kindle (KDP accepts EPUB), Apple Books, Kobo and Google Play, in the same theme, with title page, copyright, dedication, contents and back matter. A cover image named “…cover….png/jpg” in the novel folder is picked up automatically."),
            t("Long serials", "KDP paperbacks max out at 828 pages. Margin warns you; use the chapter range to split the series into volumes (e.g. one per arc)."),
            t("Front and back matter", "Dedication, epigraph, copyright notice and ISBNs; at the end an author's note (any reference file), Also by, and About the author."),
        ]),
        HelpCategory(name: "Keyboard shortcuts", icon: "keyboard", topics: [
            t("Files", "⌘N new chapter · ⌘O open novel · ⌘S save (automatic anyway) · ⌘P print · ⌘E Write/Markdown"),
            t("Editing", "⌘B bold · ⌘I italic · ⌃⌘0–3 text, chapter title, heading, subheading · ⌃⌘Q system window · ⌃⌘L list · ⌘⇧↩ scene break · ⌥⌘- em dash · ⌘F / ⌥⌘F find / replace · ⌥⌘⇧F search all chapters"),
            t("Proofreading", "⌘⇧X strike · ⌘⇧N note · ⌘⇧F similar spots · ⌘⇧R scan rules · ⌘⇧I send to Claude inbox · ⌥⌘R read aloud · ⌘⇧M add to roadmap · ⌘⇧G open roadmap"),
            t("View", "⌥⌘1…0 switch side panels · ⌘⇧D distraction-free · ⌘+ / ⌘− text size"),
        ]),
        HelpCategory(name: "Privacy & files", icon: "hand.raised", topics: [
            t("What leaves your Mac", "Nothing, unless you use Claude: then the Claude app reads the files Claude works on, under your own Claude account. Style checks, handwriting reading, the roadmap checks and on-device suggestions all run locally. Margin has no account, no analytics and no server."),
            t("Reader platforms", "The feedback browser is an ordinary web view; you log in on the platform's own page and Margin never sees or stores your password."),
            t("Backups", "Your chapters are plain text in your own folder; History keeps every version under .margin/history. Back up the novel folder like any other folder (Time Machine, iCloud)."),
        ]),
    ]
}

struct HelpWindow: View {
    @State private var selection: HelpCategory? = HelpContent.all.first
    @State private var query = ""

    var results: [(HelpCategory, HelpTopic)] {
        let q = query.lowercased()
        return HelpContent.all.flatMap { c in c.topics.filter { $0.title.lowercased().contains(q) || $0.body.lowercased().contains(q) }.map { (c, $0) } }
    }

    var body: some View {
        NavigationSplitView {
            List(HelpContent.all, selection: $selection) { c in
                Label(c.name, systemImage: c.icon).tag(c)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !query.isEmpty {
                        Text("Results for “\(query)”").font(.title2.weight(.semibold))
                        if results.isEmpty { Text("Nothing found. Try another word.").foregroundStyle(.secondary) }
                        ForEach(results, id: \.1.id) { c, t in topic(t, category: c.name) }
                    } else if let c = selection {
                        Label(c.name, systemImage: c.icon).font(.title.weight(.semibold))
                        ForEach(c.topics) { topic($0, category: nil) }
                    }
                }
                .padding(28).frame(maxWidth: 680, alignment: .leading)
            }
            .searchable(text: $query, placement: .toolbar, prompt: "Search help")
        }
        .frame(minWidth: 760, minHeight: 520)
    }

    func topic(_ t: HelpTopic, category: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let category { Text(category.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(.secondary) }
            Text(t.title).font(.headline)
            Text(t.body).font(.system(size: 13)).foregroundStyle(.primary.opacity(0.85)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }
}
