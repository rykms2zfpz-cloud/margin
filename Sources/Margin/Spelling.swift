import Foundation
import AppKit

// MARK: - US / UK spelling (offline)
//
// A novel uses one spelling variant. Claude tends to drift into British spelling ("colour", "grey") in a
// US novel and the other way round. Margin knows the variant from the planning session or the Style Guide,
// flags every word in the other variant, fixes Claude's chapters right after it writes them, and sets the
// Write-mode spell checker to the same variant.

enum SpellingVariant: String, Codable {
    case us, uk

    var label: String { self == .us ? "US" : "British" }
    var language: String { self == .us ? "en_US" : "en_GB" }
    var examples: String { self == .us ? "color, armor, gray, center, realize, traveled, defense" : "colour, armour, grey, centre, travelled, defence" }

    /// Reads the variant from free text such as "First person, past tense. US spelling (armor, color)".
    static func detect(_ text: String) -> SpellingVariant? {
        let t = text.lowercased()
        let us = ["us spelling", "u.s. spelling", "american spelling", "us english", "american english", "us-english", "spelling: us", "spelling: american"]
        let uk = ["uk spelling", "british spelling", "british english", "uk english", "commonwealth spelling", "spelling: uk", "spelling: british", "australian spelling"]
        let u = us.compactMap { t.range(of: $0)?.lowerBound }.min()
        let k = uk.compactMap { t.range(of: $0)?.lowerBound }.min()
        switch (u, k) {
        case let (u?, k?): return u < k ? .us : .uk
        case (_?, nil): return .us
        case (nil, _?): return .uk
        default: return nil
        }
    }
}

enum Spelling {
    /// British → US, whole words (lowercase). Inflections are listed or generated below.
    static let ukToUS: [String: String] = {
        var m: [String: String] = [:]
        // -our → -or, with their usual endings.
        let our = ["ardour", "armour", "behaviour", "candour", "clamour", "colour", "demeanour", "endeavour", "favour", "fervour",
                   "flavour", "harbour", "honour", "humour", "labour", "neighbour", "odour", "parlour", "rancour", "rigour", "rumour",
                   "saviour", "savour", "splendour", "tumour", "valour", "vapour", "vigour", "succour", "arbour", "glamour"]
        for w in our where w != "glamour" {
            let us = String(w.dropLast(2)) + "r"
            for e in ["", "s", "ed", "ing", "ful", "fully", "less", "able", "ably", "er", "ers", "ite", "ites", "y", "ies", "hood", "hoods", "ings"] {
                m[w + e] = us + e
            }
        }
        m["armoury"] = "armory"; m["armouries"] = "armories"; m["savoury"] = "savory"
        // -re → -er
        for (uk, us) in [("centre", "center"), ("theatre", "theater"), ("metre", "meter"), ("litre", "liter"), ("fibre", "fiber"),
                         ("sombre", "somber"), ("spectre", "specter"), ("sabre", "saber"), ("calibre", "caliber"), ("lustre", "luster"),
                         ("meagre", "meager"), ("sceptre", "scepter"), ("ochre", "ocher"), ("mitre", "miter"), ("sepulchre", "sepulcher")] {
            m[uk] = us; m[uk + "s"] = us + "s"
            m[uk + "d"] = us + "ed"                             // centred → centered
            m[String(uk.dropLast(2)) + "ring"] = us + "ing"     // centring → centering
        }
        m["centrepiece"] = "centerpiece"; m["centrepieces"] = "centerpieces"; m["centreline"] = "centerline"
        for (uk, us) in [("manoeuvre", "maneuver")] {
            m[uk] = us; m[uk + "s"] = us + "s"; m[uk + "d"] = us + "ed"; m["manoeuvring"] = "maneuvering"; m["manoeuvrable"] = "maneuverable"
        }
        // -ise → -ize (verbs only; nouns such as "exercise" or "surprise" are not on the list).
        let ise = ["agonis", "apologis", "authoris", "capitalis", "categoris", "centralis", "characteris", "civilis", "colonis", "criticis",
                   "crystallis", "dramatis", "emphasis", "energis", "equalis", "familiaris", "fantasis", "finalis", "galvanis", "harmonis",
                   "hypnotis", "idealis", "immortalis", "immunis", "jeopardis", "legitimis", "localis", "magnetis", "materialis", "maximis",
                   "memoris", "mesmeris", "minimis", "mobilis", "modernis", "moralis", "neutralis", "normalis", "organis", "ostracis",
                   "paralys", "patronis", "personalis", "polaris", "prioritis", "realis", "recognis", "sanitis", "satiris", "scrutinis",
                   "sensitis", "specialis", "stabilis", "standardis", "sterilis", "summaris", "symbolis", "sympathis", "tantalis",
                   "terroris", "theoris", "utilis", "visualis", "vocalis", "analys", "catalys", "weaponis", "militaris", "demoralis",
                   "brutalis", "fossilis", "itemis", "monopolis", "optimis", "publicis", "rationalis", "revolutionis", "romanticis",
                   "sexualis", "socialis", "vaporis", "vandalis", "victimis", "womanis", "fertilis", "pulveris", "cauteris", "colouris"]
        for s in ise {
            let z = String(s.dropLast()) + "z"
            for e in ["e", "ed", "es", "ing", "ation", "ations", "er", "ers"] {
                if (s == "analys" || s == "paralys" || s == "catalys") && (e == "es" || e == "ation" || e == "ations") { continue }   // analyses = plural of analysis
                m[s + e] = z + e
            }
        }
        m.removeValue(forKey: "colourise"); m["colourise"] = "colorize"; m["colourised"] = "colorized"
        // Doubled l
        for w in ["travel", "cancel", "label", "model", "signal", "quarrel", "fuel", "level", "marvel", "counsel", "dial", "channel",
                  "funnel", "tunnel", "shovel", "snivel", "swivel", "grovel", "revel", "rival", "total", "unravel", "libel", "panel",
                  "pencil", "chisel", "enamel", "equal", "duel", "gravel", "jewel", "spiral", "tassel", "towel", "trammel", "bevel",
                  "cudgel", "dishevel", "drivel", "hovel", "kennel", "marshal", "pummel", "ravel", "refuel", "sentinel", "shrivel", "yodel"] {
            for e in ["ed", "ing", "er", "ers"] { m[w + "l" + e] = w + e }
        }
        m["marvellous"] = "marvelous"; m["marvellously"] = "marvelously"; m["jewellery"] = "jewelry"; m["counsellor"] = "counselor"; m["counsellors"] = "counselors"
        m["woollen"] = "woolen"; m["woolly"] = "wooly"
        // Single words and their forms
        let single: [(String, String)] = [
            ("grey", "gray"), ("greys", "grays"), ("greyed", "grayed"), ("greying", "graying"), ("greyish", "grayish"), ("greyness", "grayness"),
            ("greyer", "grayer"), ("greyest", "grayest"), ("greyly", "grayly"),
            ("defence", "defense"), ("defences", "defenses"), ("defenceless", "defenseless"), ("offence", "offense"), ("offences", "offenses"),
            ("pretence", "pretense"), ("pretences", "pretenses"), ("licence", "license"), ("licences", "licenses"),
            ("plough", "plow"), ("ploughs", "plows"), ("ploughed", "plowed"), ("ploughing", "plowing"), ("ploughshare", "plowshare"),
            ("sceptic", "skeptic"), ("sceptics", "skeptics"), ("sceptical", "skeptical"), ("sceptically", "skeptically"), ("scepticism", "skepticism"),
            ("mould", "mold"), ("moulds", "molds"), ("moulded", "molded"), ("moulding", "molding"), ("mouldy", "moldy"), ("moulder", "molder"),
            ("mouldered", "moldered"), ("mouldering", "moldering"),
            ("smoulder", "smolder"), ("smoulders", "smolders"), ("smouldered", "smoldered"), ("smouldering", "smoldering"),
            ("moustache", "mustache"), ("moustaches", "mustaches"), ("moustached", "mustached"), ("pyjamas", "pajamas"),
            ("tyre", "tire"), ("tyres", "tires"), ("kerb", "curb"), ("kerbs", "curbs"), ("aluminium", "aluminum"),
            ("aeroplane", "airplane"), ("aeroplanes", "airplanes"), ("programme", "program"), ("programmes", "programs"),
            ("catalogue", "catalog"), ("catalogues", "catalogs"), ("catalogued", "cataloged"), ("cataloguing", "cataloging"),
            ("storey", "story"), ("storeys", "stories"), ("gaol", "jail"), ("gaols", "jails"), ("gaoler", "jailer"),
            ("mediaeval", "medieval"), ("encyclopaedia", "encyclopedia"), ("foetus", "fetus"), ("foetal", "fetal"),
            ("sulphur", "sulfur"), ("sulphurous", "sulfurous"), ("judgement", "judgment"), ("judgements", "judgments"),
            ("ageing", "aging"), ("acknowledgement", "acknowledgment"), ("acknowledgements", "acknowledgments"),
            ("enrol", "enroll"), ("enrols", "enrolls"), ("fulfil", "fulfill"), ("fulfils", "fulfills"), ("fulfilment", "fulfillment"),
            ("skilful", "skillful"), ("skilfully", "skillfully"), ("wilful", "willful"), ("wilfully", "willfully"),
            ("instalment", "installment"), ("instalments", "installments"), ("distil", "distill"), ("distils", "distills"),
            ("cosy", "cozy"), ("cosier", "cozier"), ("cosiest", "coziest"), ("cosily", "cozily"), ("cosiness", "coziness"),
            ("anaemia", "anemia"), ("anaemic", "anemic"), ("anaesthetic", "anesthetic"), ("haemorrhage", "hemorrhage"),
            ("oesophagus", "esophagus"), ("artefact", "artifact"), ("artefacts", "artifacts"), ("speciality", "specialty"),
            ("waggon", "wagon"), ("waggons", "wagons"), ("draught", "draft"), ("draughts", "drafts"), ("draughty", "drafty"),
            ("manoeuvres", "maneuvers"), ("cheque", "check"), ("cheques", "checks"), ("axeman", "axman"),
            ("amongst", "among"), ("whilst", "while"), ("learnt", "learned"), ("spelt", "spelled"),
        ]
        for (uk, us) in single { m[uk] = us }
        return m
    }()

    /// Pairs that are a matter of taste or that change meaning when "fixed": flagged in a US novel,
    /// never changed automatically, and not flagged in a British novel.
    static let soft: Set<String> = ["amongst", "whilst", "learnt", "spelt", "draughts"]

    /// US → British for British novels. Only words British English never spells the US way: "check", "tire", "story",
    /// "draft" or "program" stay alone, and -ize stays (Oxford spelling uses it).
    static let usToUK: [String: String] = {
        let skip: Set<String> = ["story", "stories", "check", "checks", "tire", "tires", "draft", "drafts", "drafty", "program", "programs",
                                 "jail", "jails", "jailer", "curb", "curbs", "airplane", "airplanes", "license", "licenses", "medieval",
                                 "encyclopedia", "fetus", "fetal", "sulfur", "sulfurous", "judgment", "judgments", "aging", "acknowledgment",
                                 "acknowledgments", "artifact", "artifacts", "specialty", "wagon", "wagons", "axman", "among", "while",
                                 "learned", "spelled", "mold", "molds", "molded", "molding", "molder", "moldy", "moldered", "moldering"]
        var m: [String: String] = [:]
        for (uk, us) in ukToUS where !soft.contains(uk) && !skip.contains(us) {
            let ize = uk.range(of: "is(e|ed|es|ing|ation|ations|er|ers)$", options: .regularExpression) != nil
            if ize && !(uk.hasPrefix("analys") || uk.hasPrefix("paralys") || uk.hasPrefix("catalys")) { continue }
            m[us] = uk
        }
        return m
    }()

    struct Hit: Hashable { var range: NSRange; var word: String; var fix: String; var soft: Bool }

    /// Every word in the wrong variant. `keep`: canon names and terms (lowercased) that are never touched.
    static func scan(_ text: String, variant: SpellingVariant, keep: Set<String> = []) -> [Hit] {
        let map = variant == .us ? ukToUS : usToUK
        let ns = text as NSString
        guard let re = try? NSRegularExpression(pattern: "\\b[A-Za-z]+\\b") else { return [] }
        var out: [Hit] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let w = ns.substring(with: m.range)
            let lw = w.lowercased()
            guard let fix = map[lw], !keep.contains(lw) else { continue }
            // Part of a hyphenated or apostrophe'd name (Grey-Imperis, O'Grey) or inside a URL/path: leave it.
            if m.range.location > 0 {
                let prev = ns.character(at: m.range.location - 1)
                if prev == 0x2F || prev == 0x5F { continue }   // / _
            }
            out.append(Hit(range: m.range, word: w, fix: matchCase(fix, like: w), soft: variant == .us && soft.contains(lw)))
        }
        return out
    }

    static func matchCase(_ s: String, like w: String) -> String {
        if w == w.uppercased() && w.count > 1 { return s.uppercased() }
        if let f = w.first, f.isUppercase { return s.prefix(1).uppercased() + s.dropFirst() }
        return s
    }

    /// Applies every hard (unambiguous) fix. Returns the new text and how many words changed.
    static func fix(_ text: String, variant: SpellingVariant, keep: Set<String> = [], includeSoft: Bool = false) -> (String, Int) {
        let hits = scan(text, variant: variant, keep: keep).filter { includeSoft || !$0.soft }
        guard !hits.isEmpty else { return (text, 0) }
        let s = NSMutableString(string: text)
        for h in hits.reversed() { s.replaceCharacters(in: h.range, with: h.fix) }
        return (s as String, hits.count)
    }
}

extension ProjectStore {
    /// The novel's spelling variant: Margin setting, else the planning session, else the Style Guide, else the voice profile.
    var spellingVariant: SpellingVariant? {
        if let v = settings.spelling.flatMap(SpellingVariant.init(rawValue:)) { return v }
        if let s = setup, let v = SpellingVariant.detect(s.value("style.pov") + " " + s.value("sheet.punct")) { return v }
        if let g = references.first(where: { $0.path.lowercased().contains("style guide") }), let v = SpellingVariant.detect(text(g.path)) { return v }
        return nil
    }

    /// Canon names and terms in lower case: never "corrected" (a place called Greystone stays Greystone).
    var spellingKeep: Set<String> {
        Set(canon.names.flatMap { $0.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init) })
    }

    func spellingHits(_ path: String) -> [Spelling.Hit] {
        guard let v = spellingVariant else { return [] }
        return Spelling.scan(text(path), variant: v, keep: spellingKeep)
    }

    /// Fixes the clear-cut spelling-variant slips in one chapter (one History step).
    @discardableResult
    func fixSpelling(_ path: String, summary: String = "Spelling made consistent") -> Int {
        guard let v = spellingVariant else { return 0 }
        NotificationCenter.default.post(name: .marginFlushEdits, object: nil)
        if drafts[path] != nil { save(path) }
        let (fixed, n) = Spelling.fix(text(path), variant: v, keep: spellingKeep)
        guard n > 0 else { return 0 }
        commit(path, fixed, kind: "spelling", summary: "\(summary) (\(v.label), \(n) word\(n == 1 ? "" : "s"))")
        canonHitCache[path] = nil
        return n
    }

    /// After Claude wrote: every chapter it changed gets its variant slips fixed at once.
    func fixSpellingAfterClaude(changed paths: [String]) {
        guard spellingVariant != nil else { return }
        var total = 0, files = 0
        for p in paths where chapters.contains(where: { $0.path == p }) {
            let n = fixSpelling(p, summary: "Claude's spelling made consistent")
            if n > 0 { total += n; files += 1 }
        }
        if total > 0 { toast = "Fixed \(total) \(spellingVariant!.label)-spelling slip\(total == 1 ? "" : "s") in Claude's text (\(files) chapter\(files == 1 ? "" : "s")) — see History." }
    }
}
