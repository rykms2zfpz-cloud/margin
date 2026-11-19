# Margin

**A proofreading and revision workbench for novelists and web-serial authors.** Native macOS app, works offline, your manuscript stays plain Markdown files you own.

Margin is built for one job: getting a long story from draft to posted chapter without losing the voice, the continuity, or any earlier version.

![Margin icon](Resources/AppIcon.icns)

## Features

| | |
|---|---|
| **Start a new novel** | A guided planning session before the first chapter: brainstorm with Claude one decision at a time — the problem, 1–5 concrete suggestions, and room for your own thoughts (Claude re-asks with new options when your comment changes things). Margin fills the Story Bible, Style Guide and Series Plan and builds the roadmap live. Offline checks after every answer (look-alike or unknown names, POV not in the cast, setups without a real payoff, idle characters, unusable targets) plus Claude's own flags block the finish until a final coherence review comes back clean. Two depths: *Essentials* (bible, style, spine, arc 1, opening chapters) or a *Complete series plan* for multi-million-word serials (scale & word budget, world history, a fixed power ladder, the hidden villain plan and every arc's antagonist, relationship arcs, ending and load-bearing beats, mysteries with truth/clues/reveal arc, every arc, planned fates) — checked for order: clues before reveals, nobody acting after their death, the ladder climbing in arc order. Ends with a compact writing brief (`.margin/brief.md`) so writing chapters costs few tokens. Each turn is a small JSON exchange with no tools and a short system prompt, resumed from the prompt cache. |
| **Existing novels** | Open a novel Margin hasn't planned and the same planning session starts — Claude reads its documents and chapters first, fills what they settle, flags contradictions and guesses, and asks you only to confirm or fill the rest. Optional: bring the folder to Margin's standard (names, headings, folders — each step listed) and have Claude read every chapter and leave suggestions on the passages. Your own documents stay untouched until you finish, then move to *Reference Material › Before Margin*. |
| **Canon check** | While writing, chapters are checked offline against the plan and roadmap: misspelled canon names, names that aren't in the bible, style-sheet spellings, banned words, first-person slips in a third-person story — highlighted in orange. Anything Claude wasn't sure about while writing is flagged on the passage instead of guessed. US/British spelling slips are flagged with a one-click fix, and fixed automatically in Claude's chapters. |
| **E-book view** | A third mode next to Write and Markdown: the chapter paginated as on a phone, e-reader or tablet — or full screen like Apple Books, two pages side by side (⌃⌘R) — in your book theme, on paper, sepia or night pages. Type, format, strike and add notes right on the page; pages turn with ← and →. ⌘E (Write ↔ Markdown) and ⌘⇧E (E-book on/off) switch modes and keep your place. |
| **Write mode** | A real word processor: write and edit chapters formatted exactly as readers see them — bold, italic, chapter titles and headings, boxed system windows, lists, scene breaks — and Margin saves clean Markdown. Untouched paragraphs are written back byte for byte. Spelling & grammar as you type, smart quotes/dashes (optional), Find & Replace (⌘F / ⌥⌘F), undo, read aloud (Listen / ⌥⌘R — word highlighting, pause, speed, Siri voice via the system voice, keeps going into the next chapter), print / PDF (⌘P), font, size, spacing and line-width settings, typewriter scrolling, focus-paragraph dimming and distraction-free mode (⌘⇧D). Toggle to raw Markdown with ⌘E. |
| **Search & replace** | Across every chapter, with whole-word, case and regex options; each changed file gets its own history step. |
| **Style check** | Built-in editing knowledge (filter words, clichés, redundancies, dialogue-tag habits, echoes, rhythm, phone-length paragraphs, typography) that learns from you: every fix raises a check's confidence, every "fine as it is" lowers it — across all your novels and per novel. Only checks Margin is confident you care about are underlined. |
| **On-device suggestions** | With Apple Intelligence on (macOS 26+), Apple's on-device model suggests line edits for a passage, fed with the style flags and everything Margin has learned about you — including which suggestions you took or refused. Nothing leaves the Mac. |
| **Schedule & goals** | Posting days, chapters per day, buffer size and the date it runs out, mark-as-posted, daily word goal and streak (your words and Claude's counted separately). |
| **Track changes** | History shows exactly what changed since any version — added words in green, removed in red — so you can review every edit Claude made. |
| **EPUB** | Export any range of chapters as an e-book (cover picked up from the novel folder). |
| **Strike & note hotkeys** | Select text → ⌘⇧X strikes it, ⌘⇧N attaches a note. Marks stay attached even when the text around them changes. |
| **Right-click everything** | Right-click in a chapter for every proofreading and formatting action, each with its shortcut shown as a reminder. |
| **Notes window** | ⌘⇧P opens a separate (pinnable, second-monitor friendly) window for general notes about the story. Claude answers each one like a chat and proposes changes to the Story Bible, Style Guide, Series Planning, writing brief, standing lessons or a chapter passage — as cards you edit, apply or skip. Margin checks each card offline before applying it; every change lands in History. |
| **Similar spots** | Strike a word or phrase and Margin highlights every other form of it across the whole manuscript (glance → glanced, glancing). Offline, using macOS' language engine. |
| **Rules** | Regex-powered fixes in three modes — *auto*, *suggest* (accept/skip each), *flag*. Write a rule once, apply it to 100 chapters. |
| **Learns from you** | Fix the same thing twice and Margin offers to make it a rule. Phrases you keep cutting get a dotted underline wherever they appear. |
| **Voice & tone** | Analyse sample texts (EPUB, PDF, TXT, MD — reference novels or your own best chapters) into a measurable voice profile: sentence rhythm, paragraph shape, dialogue share, adverbs, contractions, punctuation habits, vocabulary richness, emotional tone, POV, tense, British/American spelling. Every chapter gets a 0–100 voice-match score with concrete advice. The profile is also saved as a readable style sheet. |
| **Story roadmap** | A node graph of the plot, drawn like a ComfyUI workflow: events, setups, characters, places, items and lore as nodes, with wires for *causes / enables / prevents*, *sets up / paid off by* and *who / where / uses*. Laid out in chapter columns; each node links to its passage. Offline continuity checks flag effects before causes, payoffs before setups, characters acting after they died or went missing, setups left open too long, and passages that changed under a node. Send the continuity list to Claude and it proposes the missing wires and says which problems are fine as they are. Claude maps chapters and extends the roadmap whenever it writes — always as proposals you settle one card at a time (add, merge into an existing node, or leave out, with your thoughts for Claude). Planned cast and world rules not yet tied to a chapter sit on a shelf left of chapter 1. A readable digest (`.margin/ROADMAP.md`) keeps Claude from drifting. |
| **Never lose an edit** | Margin saves by itself a few seconds after you stop typing, and whenever you quit, close the window or switch apps. A crash-safe copy is written about a second after every change, so even a force-quit or power cut loses at most a second of typing — the next launch recovers it. If a chapter was changed elsewhere while you edited it (by Claude, or by iCloud from another device), Margin merges both, paragraph by paragraph; where both changed the same passage it keeps both versions, overwrites nothing, and — as soon as the Mac is online — asks Claude to reconcile them and explain what it kept. |
| **Story timeline** | The roadmap's second view: chapters left to right, every event in the Story lane, a lane per character / place / item / lore with a dot wherever it takes part, setups as spans from plant to payoff (dashed while open), deaths marked. Zoom, filter, click to inspect, double-click to open the passage. |
| **Multi-monitor** | Any side panel and the roadmap can open in their own window; the side panel is resizable; less-used panels tuck behind “…” and reappear when they have something for you. |
| **Planning** | Corkboard (index cards per chapter + planned cards you drag to reorder), outline table, and beat sheets — Save the Cat, Three-Act, Hero's Journey, Story Circle, Seven-Point and a web-serial progression arc — with drag-and-drop beats. Stored with the story roadmap, so Claude writes from your plan. |
| **Book: print & e-book** | Print-ready PDF for KDP/IngramSpark (trim sizes, mirrored margins with a page-count-based gutter, justified hyphenated text, chapters on right-hand pages, drop caps, small-caps lead-ins, running heads, page numbers, ornaments, boxed system windows, front & back matter, contents with page numbers) and a matching EPUB 3, in four themes, with a live two-page spread preview. |
| **Tutorial & Help** | A two-minute tour on first launch (it also asks where your novels should live), and a searchable Help window (⌘?) that explains every feature in plain words. |
| **Rename chapters** | Right-click › Rename… changes the title, the file name and the heading at once; notes, history, roadmap and posting dates move with the chapter. Renames made in Finder are picked up the same way. |
| **History** | Every change is a step you can view and restore — including edits made by other apps or AI assistants. The first version of every file is kept forever. |
| **Bible health** | Checks your story bible and style guide against the sections professional series authors keep (timeline, glossary, setups & payoffs, progression ledger…) and helps you fill the gaps. Templates included. |
| **Publish** | One-click copy for Royal Road, Scribble Hub, Wattpad, AO3 — keeps formatting when pasted into their editors. Author's notes, readiness checklist, batch export to upload pages. |
| **Reader feedback** | Built-in browser for your platform dashboards. Log in yourself, capture reviews and comments, turn them into revision notes. |
| **Claude inside Margin** | The Claude panel runs Claude Code (bundled with the Claude desktop app) in the novel's folder — lean: file tools only, no other plugins, a short system prompt, and a compact per-chapter packet instead of every file, so a chapter costs far fewer tokens: work through your notes, map chapters into the roadmap, check a chapter's continuity, write the next chapter, or ask anything. Claude may only read and edit files in that folder — no shell, no web. Every change lands in History. |
| **Proofreading PDF import** | Import marked-up PDFs (Preview, Books, iPad Markup): strike-throughs, typed notes and handwriting (read on-device) become notes on text that's still there, and teach Margin what you cut and change. Standing lessons live in `.margin/lessons.md`, which Claude and the on-device model read before every edit. |
| **AI-ready, AI-optional** | All data is plain files in a `.margin` folder. An inbox export hands open notes to an AI assistant (e.g. Claude) in a compact, token-cheap form; its edits are tracked as history steps. |

## Install

1. Download `Margin-x.y.z.dmg` from the [Releases](../../releases) page.
2. Open it and drag **Margin** into **Applications**.
3. First launch: because the app isn't notarized by Apple yet, macOS will warn you. Right-click Margin → **Open** → **Open**. (Only needed once.)

Requires macOS 14 Sonoma or later. Apple silicon and Intel.

**Updates:** Margin checks the Releases page for a newer version, downloads it in the background and offers to restart into it (or installs it when you quit). *Margin › Check for Updates…* checks right away; *Settings › Updates* turns it off. While the repository is private, updates need a GitHub access token with read access to it (Settings › Updates).

### Publishing a new version (maintainers)

1. Bump the number in `VERSION`, commit and push.
2. `./build.sh publish` — builds the universal app, and creates the GitHub release `v<version>` with `Margin-<version>.zip` (what the updater downloads) and the `.dmg`.

## Your novel folder

On first launch Margin asks where your novels should live (any folder — local, iCloud Drive, Dropbox, an external drive; change it later in Settings). Start a novel from the start screen or File › Start New Novel… (⌥⌘N) — it's planned with you before the first chapter, or point Margin at an existing folder per novel. It picks the subfolder with the most `.md` files as the chapter folder (changeable in `.margin/settings.json`); other Markdown files show up as reference & planning documents.

```
My Novel/
  Chapters/               Chapter 001 - One.md, …
  Reference Material/  Proofreading/  Upload/
  Story Bible.md
  Style Guide.md
  Series Planning.md
  .margin/                brief.md (writing brief), setup.json (planning), …                created by Margin — notes, rules, history, voice profiles
```

### Markdown conventions
- `# Title` — chapter title (used as the post title when publishing)
- `*italic*`, `**bold**`
- `* * *` on its own line — scene break
- `> ` blockquote lines — system windows / letters / status screens (exported as a bordered box)

## Keyboard shortcuts

| Keys | Action |
|---|---|
| ⌥⌘N | Start a new novel (planning session) |
| ⌘N | New chapter |
| ⌘B / ⌘I | Bold / italic |
| ⌃⌘0–3 | Normal text, chapter title, heading, subheading |
| ⌃⌘Q / ⌃⌘L | System window (boxed) / bulleted list |
| ⌘⇧↩ | Scene break |
| ⌘F / ⌥⌘F | Find / find & replace in chapter |
| ⌥⌘⇧F | Search all chapters |
| ⌥⌘R | Read aloud / stop |
| ⌥⌘P | Pause / resume reading |
| ⌘⇧D | Distraction-free |
| ⌘P | Print / save as PDF |
| ⌘O | Open novel folder |
| ⌘E | Write ⇄ Markdown |
| ⌘⇧E | E-book view on/off |
| ⌃⌘R | Read full screen (Esc to leave) |
| ⌘S | Save |
| ⌘⇧X | Strike through selection (again to remove) |
| ⌘⇧N | Note on selection |
| ⌘⇧F | Find similar spots |
| ⌘⇧R | Scan rules in chapter |
| ⌘⇧I | Export open notes to the AI inbox |
| ⌘⇧M | Add selected passage to the story roadmap |
| ⌘⇧G | Open the story roadmap |
| ⌥⌘1…0 | Switch side panels (first ten) |

## Build from source

Needs Xcode 16 or later (no other downloads).

```bash
./build.sh            # local build → build/Margin.app
./build.sh release    # universal .zip + .dmg in build/
swift test            # run the test suite
MARGIN_TEST_NOVEL=/path/to/chapters swift test   # also run the tests that need a real novel
```

To ship a build without the Gatekeeper warning you need an Apple Developer ID ($99/year):
`MARGIN_SIGN_ID="Developer ID Application: …" MARGIN_NOTARY_PROFILE=<profile> ./build.sh release`

## Privacy

Margin has no accounts, no analytics and no server. Everything stays in your novel folder. The reader-feedback browser is an ordinary web view: you log in on the platform's own page, and Margin never reads or stores your password.

## Licence

MIT — see [LICENSE](LICENSE). The style baseline includes word lists from [proselint](https://github.com/amperser/proselint) (BSD licence, see `Resources/Baseline/LICENSE-proselint.txt`).
