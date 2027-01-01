import AppKit
import Combine
import NaturalLanguage
import Speech

/// One displayed word (with the punctuation that belongs to it).
struct Token {
    var text: String
    var spaceAfter: Bool
    var breaksBefore: Int          // newlines in front of this word (0 = same paragraph)
}

/// The smallest thing speech is matched against: a Latin word, or one CJK character.
struct MatchUnit {
    var key: String
    var token: Int
}

struct ScriptLine {
    var tokens: Range<Int>         // empty range = blank line between paragraphs
}

enum VoiceState: Equatable {
    case off                       // fixed-speed scrolling
    case starting
    case following                 // on-device speech recognition follows the words
    case pace                      // no on-device recognition for this language: scroll while you speak
    case denied(String)
}

enum ScriptParser {
    private static let openers: Set<Character> = ["(", "[", "{", "“", "‘", "\"", "'", "「", "『", "《", "〈", "（", "【", "#", "@", "$", "£", "€", "¿", "¡"]

    static func tokens(_ s: String) -> [Token] {
        var words: [Range<String.Index>] = []
        s.enumerateSubstrings(in: s.startIndex..<s.endIndex, options: [.byWords, .substringNotRequired]) { _, r, _, _ in
            if !s[r].allSatisfy(\.isWhitespace) { words.append(r) }   // an ideographic space (U+3000) is not a word
        }
        guard !words.isEmpty else { return [] }
        var out: [Token] = []
        var pendingLead = ""
        var pendingBreaks = 0
        /// Marks with no word of their own ("- ", "•", a line of "* * *"): what stands in front of the next
        /// word on its line goes with that word, and a line of nothing else is kept as a line.
        func marks(_ rows: ArraySlice<Substring>, endsScript: Bool) {
            for (k, row) in rows.enumerated() {
                if k > 0 { pendingBreaks += 1 }
                let mark = row.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if k == rows.count - 1, !endsScript {
                    pendingLead = mark + (row.last?.isWhitespace == true && !mark.isEmpty ? " " : "")
                } else if !mark.isEmpty {
                    out.append(Token(text: mark, spaceAfter: true, breaksBefore: pendingBreaks))
                    pendingBreaks = 0
                }
            }
        }
        marks(s[s.startIndex..<words[0].lowerBound].split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)[...], endsScript: false)
        for (i, r) in words.enumerated() {
            let gapEnd = i + 1 < words.count ? words[i + 1].lowerBound : s.endIndex
            let gap = s[r.upperBound..<gapEnd]
            let rows = gap.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            if rows.count > 1 {
                let after = rows[0].split(whereSeparator: \.isWhitespace).joined(separator: " ")
                let trail = after.isEmpty || rows[0].first?.isWhitespace != true ? after : " " + after
                out.append(Token(text: pendingLead + String(s[r]) + trail, spaceAfter: true, breaksBefore: pendingBreaks))
                pendingLead = ""; pendingBreaks = 1
                marks(rows[1...], endsScript: i + 1 == words.count)
                continue
            }
            var trail = ""
            var nextLead = ""
            let hasSpace = gap.contains { $0.isWhitespace }
            if hasSpace {
                trail = String(gap.prefix { !$0.isWhitespace })
                let tailRev = gap.reversed().prefix { !$0.isWhitespace }
                nextLead = String(tailRev.reversed())
                // punctuation standing alone between spaces (" - ") stays with the previous word
                let middle = gap.dropFirst(trail.count).dropLast(nextLead.count).filter { !$0.isWhitespace }
                if !middle.isEmpty { trail += " " + String(middle) }
            } else {
                var chars = Array(gap)
                var lead: [Character] = []
                while let last = chars.last, openers.contains(last) { lead.insert(last, at: 0); chars.removeLast() }
                trail = String(chars)
                nextLead = String(lead)
            }
            if i + 1 == words.count { trail += nextLead; nextLead = "" }
            out.append(Token(text: pendingLead + String(s[r]) + trail, spaceAfter: hasSpace, breaksBefore: pendingBreaks))
            pendingLead = nextLead
            pendingBreaks = 0
        }
        return out
    }

    static func isCJK(_ c: Character) -> Bool {
        guard let u = c.unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(u) || (0x3400...0x4DBF).contains(u) || (0x3040...0x30FF).contains(u)
            || (0xAC00...0xD7AF).contains(u) || (0x20000...0x2A6DF).contains(u)
    }

    /// Whether most of the letters at the start of a script are from a right-to-left alphabet.
    static func isRightToLeft(_ text: String) -> Bool {
        let letters = text.unicodeScalars.prefix(2000).filter(\.properties.isAlphabetic)
        let rtl = letters.filter { (0x0590...0x08FF).contains($0.value) || (0xFB1D...0xFDFF).contains($0.value) || (0xFE70...0xFEFF).contains($0.value) }
        return rtl.count * 2 > letters.count
    }

    /// Lower-cased, accent-free letters and digits only. Compatibility forms count as the usual
    /// character, so "⼤" (a radical that text copied from PDFs often holds) follows "大".
    static func keys(_ text: String) -> [String] {
        let folded = text.precomposedStringWithCompatibilityMapping.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let kept = folded.filter { $0.isLetter || $0.isNumber }
        guard !kept.isEmpty else { return [] }
        if kept.contains(where: isCJK) {
            var out: [String] = []
            var run = ""
            for c in kept {
                if isCJK(c) {
                    if !run.isEmpty { out.append(run); run = "" }
                    out.append(String(c))
                } else { run.append(c) }
            }
            if !run.isEmpty { out.append(run) }
            return out.flatMap(numberKeys)
        }
        return numberKeys(String(kept))
    }

    static func units(_ tokens: [Token]) -> [MatchUnit] {
        var out: [MatchUnit] = []
        let notes = noteTokens(tokens)
        for (i, t) in tokens.enumerated() where !notes.contains(i) { for k in keys(t.text) { out.append(MatchUnit(key: k, token: i)) } }
        return out
    }

    static func transcriptKeys(_ s: String) -> [String] {
        var out: [String] = []
        s.enumerateSubstrings(in: s.startIndex..<s.endIndex, options: .byWords) { w, _, _, _ in
            if let w { out.append(contentsOf: keys(w)) }
        }
        return out
    }

    static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard a.count >= 4, b.count >= 4 else { return false }
        // tolerate one wrong/missing/extra letter, or a shared long stem ("presenting"/"presented")
        let common = zip(a, b).prefix { $0 == $1 }.count
        if common >= max(4, min(a.count, b.count) - 2) { return true }
        return editDistanceAtMostOne(Array(a), Array(b))
    }

    private static func editDistanceAtMostOne(_ a: [Character], _ b: [Character]) -> Bool {
        if abs(a.count - b.count) > 1 { return false }
        var i = 0, j = 0, edits = 0
        while i < a.count && j < b.count {
            if a[i] == b[j] { i += 1; j += 1; continue }
            edits += 1
            if edits > 1 { return false }
            if a.count > b.count { i += 1 } else if b.count > a.count { j += 1 } else { i += 1; j += 1 }
        }
        return edits + (a.count - i) + (b.count - j) <= 1
    }

    static func speechLocale(for script: String) -> Locale {
        if let cjk = cjkLocale(for: String(script.prefix(2000))) { return cjk }
        let r = NLLanguageRecognizer()
        r.processString(String(script.prefix(2000)))
        switch r.dominantLanguage {
        case .some(.simplifiedChinese): return Locale(identifier: "zh-CN")
        case .some(.traditionalChinese): return Locale(identifier: "zh-TW")
        case .some(.english), .none:
            let cur = Locale.current
            return cur.language.languageCode?.identifier == "en" ? cur : Locale(identifier: "en-GB")
        case .some(let other): return Locale(identifier: other.rawValue)
        }
    }
}

/// The values that change every frame while the prompter is open.
final class LiveState: ObservableObject {
    @Published var scrollY: CGFloat = 0
    @Published var level: CGFloat = 0
    @Published var phase: Double = 0
}

final class Prompter: ObservableObject {
    // script and layout
    @Published var script: String = "" { didSet { if script != oldValue { rebuild(resetPosition: false); saveScript() } } }
    /// Words in [brackets]: notes to the speaker, drawn fainter than the words to say.
    private(set) var noteTokens: Set<Int> = []
    @Published private(set) var tokens: [Token] = []
    @Published private(set) var lines: [ScriptLine] = []
    private(set) var units: [MatchUnit] = []
    private(set) var lineOfToken: [Int] = []
    /// A word wider than the prompter is drawn smaller, by this much, instead of running out of it.
    private(set) var shrink: [Int: CGFloat] = [:]

    // live state
    /// Values that change on every frame live in `live`, so only the few views that draw them redraw each
    /// frame; the glass, the liquid and the rest of the prompter stay still while the text moves.
    let live = LiveState()
    var scrollY: CGFloat = 0 { didSet { if live.scrollY != scrollY { live.scrollY = scrollY } } }
    @Published var currentToken = 0
    @Published var shown = false
    /// true for the one frame in which the prompter vanishes without its closing animation (restart)
    @Published var instantCut = false
    @Published var paused = false
    @Published var hovering = false
    var level: CGFloat = 0 { didSet { if live.level != level { live.level = level } } }   // eased every frame from rawLevel
    var rawLevel: CGFloat = 0
    @Published var voiceState: VoiceState = .off { didSet { noteVoiceProblem(); if voiceState == .following, oldValue != .following { listenFromHere() } } }
    var phase: Double = 0 { didSet { live.phase = phase } }
    var elapsed: Double = 0                       // seconds the prompter has been open
    @Published var elapsedSeconds = 0
    var onHome: (() -> Void)?
    var onClose: (() -> Void)?
    var onSettings: (() -> Void)?
    /// A word shown in the timer pill for a moment, such as the new speed after a shortcut.
    @Published private(set) var flash: String?
    private var flashWork: DispatchWorkItem?

    func showFlash(_ text: String) {
        flash = text
        flashWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flash = nil }
        flashWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    /// The speed as a share of the usual 20 points a second: "Speed 115%".
    /// The pace in words, which means the same at every text size: "150 words/min".
    var paceLabel: String {
        guard scrollSeconds > 0, spokenWords > 0 else { return Self.speedLabel(speed) }
        return "\(Int((Double(spokenWords) / Double(maxScroll) * speed * 60).rounded())) words/min"
    }
    /// One step faster or slower: the same share of the pace at every text size.
    func changeSpeed(faster: Bool) { speed = Self.onSlider(faster ? speed * 1.15 : speed / 1.15) }

    static func speedLabel(_ speed: Double) -> String { "Speed \(Int((speed / 20 * 100).rounded()))%" }
    /// Rough speaking time of the whole script, at a common presentation pace of 150 words a minute.
    /// how far through the script the reading line is, 0…1
    var progress: Double { maxScroll > 0 ? Double(min(max(scrollY / maxScroll, 0), 1)) : 0 }
    /// The count-in before scrolling: only at a fixed speed, only from the top.
    /// Only while the script scrolls on its own: Follow My Voice off, or on but starting or refused
    /// (then it scrolls at the set speed). Following the words or the speaking pace needs no count-in.
    var countingIn: Bool { voiceState != .following && voiceState != .pace && startDelay > 0 && scrollY == 0 && glideTarget == nil && elapsed < startDelay }
    /// The pointer over the prompter holds the script still, as Pause does.
    var heldByPointer: Bool { shown && hovering && !captions && voiceState.scrollsSteadily && !countingIn && scrollY < maxScroll }
    /// The words to say: without the [notes] and lines of nothing but marks.
    private(set) var spokenWords = 0
    var estimatedSeconds: Int { Int((Double(spokenWords) / 150 * 60).rounded()) }
    /// At a fixed speed the script takes as long as the scroll does, which can be far from the
    /// spoken estimate: the whole script, and what is left from where the reading line is now.
    var scrollSeconds: Int { speed > 0 ? Int((Double(maxScroll) / speed).rounded()) : 0 }
    var scrollSecondsLeft: Int { speed > 0 ? Int((Double(max(maxScroll - scrollY, 0)) / speed).rounded()) : 0 }
    /// The speed at which the script takes the target time; nil without a target, when it does already,
    /// or when no speed on the slider would do it.
    var speedForTarget: Double? {
        guard targetMinutes > 0, maxScroll > 0 else { return nil }
        let wanted = Double(maxScroll) / (targetMinutes * 60)
        return (3...90).contains(wanted) && abs(scrollSeconds - targetSeconds) > 2 ? wanted : nil
    }
    private var unitPos = 0
    private var lastSpoke: TimeInterval = 0
    private var velocity: Double = 0         // points per second, eased so starts and stops are never abrupt
    private var followVelocity: Double = 0

    // settings
    @Published var fontSize: CGFloat { didSet { d.set(Double(fontSize), forKey: "fontSize"); rebuildAtSamePace() } }
    @Published var speed: Double { didSet { d.set(speed, forKey: "speed") } }               // points per second
    /// the three quick sizes in the menu; picking one sets the width
    @Published var sizePreset: Int { didSet { d.set(sizePreset, forKey: "sizePreset"); if didInit { widthPt = Double([380, 446, 560][min(max(sizePreset, 0), 2)]) } } }
    private var didInit = false
    @Published var voiceFollow: Bool { didSet { d.set(voiceFollow, forKey: "voiceFollow"); voiceProblem = nil } }   // turning it off or on again starts afresh
    @Published var ghost: Bool { didSet { d.set(ghost, forKey: "ghost") } }
    @Published var border: Bool { didSet { d.set(border, forKey: "border") } }
    /// the open prompter settles into Liquid Glass instead of solid black
    @Published var glass: Bool { didSet { d.set(glass, forKey: "glass") } }
    /// a small glass panel with reading progress while the prompter is open
    @Published var widget: Bool { didSet { d.set(widget, forKey: "widget") } }
    @Published var fontStyle: Int { didSet { d.set(fontStyle, forKey: "fontStyle"); rebuildAtSamePace() } }   // 0 serif, 1 sans, 2 mono, 3 italic serif, 4 rounded
    /// width of the prompter in points, and how many lines of text it shows
    @Published var widthPt: Double { didSet { d.set(widthPt, forKey: "widthPt"); rebuildAtSamePace() } }
    @Published var lineCount: Int { didSet { d.set(lineCount, forKey: "lineCount") } }
    /// 0 white, 1 green, 2 cyan, 3 yellow, 4 orange, 5 pink
    @Published var textColor: Int { didSet { d.set(textColor, forKey: "textColor") } }
    /// right-to-left scripts (Arabic, Hebrew, Urdu…)
    @Published var rtl: Bool { didSet { d.set(rtl, forKey: "rtl") } }
    /// The open script is mostly Arabic, Hebrew or the like, so it reads from the right without the setting.
    private(set) var scriptIsRTL = false
    var readsRightToLeft: Bool { rtl || scriptIsRTL }
    /// where the prompter opens: false under the notch, true on a screen without one (an external display)
    @Published var externalDisplay: Bool { didSet { d.set(externalDisplay, forKey: "externalDisplay") } }
    /// target length of the talk in minutes; 0 uses the estimate from the word count
    @Published var targetMinutes: Double { didSet { d.set(targetMinutes, forKey: "targetMinutes") } }
    /// hide the prompter after this many seconds with nothing happening; 0 never
    @Published var autoHideSeconds: Double { didSet { d.set(autoHideSeconds, forKey: "autoHideSeconds") } }
    /// presenter clickers: Page Down / Page Up move a page while the prompter is showing
    @Published var clicker: Bool { didSet { d.set(clicker, forKey: "clicker") } }
    /// show the prompter when a camera turns on, hide it again when the camera turns off
    @Published var cameraAutoShow: Bool { didSet { d.set(cameraAutoShow, forKey: "cameraAutoShow") } }
    /// memorise practice: 0 off, 1–3 hide a quarter, half, three quarters of the words, 4 first letters only
    @Published var memorize: Int { didSet { d.set(memorize, forKey: "memorize") } }
    /// seconds to wait before fixed-speed scrolling starts from the top, to settle in; 0 off
    @Published var startDelay: Double { didSet { d.set(startDelay, forKey: "startDelay") } }

    // live captions of what the Mac is playing (the other people in a call)
    @Published var captions = false
    @Published var captionText = "" { didSet { if captionText != oldValue { markActivity() } } }   // captions going on are not idle
    @Published var captionNote: String?

    static let textColors: [(String, NSColor)] = [
        ("White", NSColor(white: 0.93, alpha: 1)), ("Green", .systemGreen), ("Cyan", .systemCyan),
        ("Yellow", .systemYellow), ("Orange", .systemOrange), ("Pink", .systemPink),
    ]
    static let memorizeNames = ["Off", "A quarter hidden", "Half hidden", "Three quarters hidden", "First letters only"]

    private let d: UserDefaults
    private var saveWork: DispatchWorkItem?

    init(loadFromDisk: Bool = true, defaults: UserDefaults = .standard) {
        d = defaults
        persist = loadFromDisk
        d.register(defaults: ["fontSize": 24.0, "speed": 20.0, "sizePreset": 1, "voiceFollow": false, "ghost": true, "border": true, "fontStyle": 0, "glass": true, "widget": true,
                              "lineCount": 3, "textColor": 0, "rtl": false, "targetMinutes": 0.0, "autoHideSeconds": 0.0,
                              "cameraAutoShow": false, "memorize": 0, "clicker": false])
        // the old three-size setting becomes the starting width
        d.register(defaults: ["startDelay": 0.0])
        d.register(defaults: ["widthPt": Double([380, 446, 560][min(max(d.integer(forKey: "sizePreset"), 0), 2)])])
        d.register(defaults: ["externalDisplay": false])
        fontStyle = d.integer(forKey: "fontStyle")
        fontSize = CGFloat(d.double(forKey: "fontSize"))
        speed = d.double(forKey: "speed")
        sizePreset = d.integer(forKey: "sizePreset")
        voiceFollow = d.bool(forKey: "voiceFollow")
        ghost = d.bool(forKey: "ghost")
        border = d.bool(forKey: "border")
        glass = d.bool(forKey: "glass")
        widget = d.bool(forKey: "widget")
        widthPt = d.double(forKey: "widthPt")
        lineCount = d.integer(forKey: "lineCount")
        textColor = d.integer(forKey: "textColor")
        rtl = d.bool(forKey: "rtl")
        externalDisplay = d.bool(forKey: "externalDisplay")
        targetMinutes = d.double(forKey: "targetMinutes")
        autoHideSeconds = d.double(forKey: "autoHideSeconds")
        cameraAutoShow = d.bool(forKey: "cameraAutoShow")
        clicker = d.bool(forKey: "clicker")
        memorize = d.integer(forKey: "memorize")
        startDelay = d.double(forKey: "startDelay")
        if loadFromDisk, let s = try? String(contentsOf: Self.scriptURL, encoding: .utf8) { script = s }
        didInit = true
        rebuild(resetPosition: true)
    }

    static var scriptURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchScript", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("script.txt")
    }

    var persist = true

    /// Why Follow My Voice could not start, kept after the prompter closes so the window can say it.
    @Published private(set) var voiceProblem: String?

    private func noteVoiceProblem() {
        switch voiceState {
        case .denied(let why): if voiceProblem != why { voiceProblem = why }
        case .pace where Self.speechTurnedOff(SFSpeechRecognizer.authorizationStatus()):
            if voiceProblem != Self.speechOff { voiceProblem = Self.speechOff }
        case .following, .pace: if voiceProblem != nil { voiceProblem = nil }
        default: break
        }
    }

    /// The Privacy pane to send someone to, when the problem is a permission they can turn on.
    static func privacySettings(for problem: String) -> URL? {
        let pane = problem.contains("Microphone access") ? "Privacy_Microphone"
            : problem == speechOff ? "Privacy_SpeechRecognition" : nil
        return pane.flatMap { URL(string: "x-apple.systempreferences:com.apple.preference.security?\($0)") }
    }

    /// With the microphone on but Speech Recognition refused, the prompter only keeps pace with your voice.
    static let speechOff = "Speech Recognition is off, so the prompter scrolls while you speak instead of following your words. Turn it on in System Settings › Privacy & Security › Speech Recognition."
    static func speechTurnedOff(_ status: SFSpeechRecognizerAuthorizationStatus) -> Bool { status == .denied || status == .restricted }

    private func saveScript() {
        guard persist else { return }
        saveWork?.cancel()
        let text = script
        let w = DispatchWorkItem { try? text.write(to: Self.scriptURL, atomically: true, encoding: .utf8) }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    // geometry that depends on settings
    var bodyWidth: CGFloat { CGFloat(min(max(widthPt, 300), 680)) }
    var visibleLines: CGFloat { CGFloat(min(max(lineCount, 2), 6)) }
    var lineHeight: CGFloat { ceil(fontSize * 1.36) }
    private var builtLineHeight: CGFloat = 1
    var textWidth: CGFloat { bodyWidth - 54 }
    var bodyHeight: CGFloat { visibleLines * lineHeight + 10 + 30 }
    var nsFont: NSFont {
        switch fontStyle {
        case 2: return NSFont.monospacedSystemFont(ofSize: fontSize, weight: .medium)
        case 1: return NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        case 3:
            let base = NSFont.systemFont(ofSize: fontSize, weight: .bold)
            if let desc = base.fontDescriptor.withDesign(.serif)?.withSymbolicTraits([.italic, .bold]), let f = NSFont(descriptor: desc, size: fontSize) { return f }
            return base
        case 4:
            let base = NSFont.systemFont(ofSize: fontSize, weight: .bold)
            if let desc = base.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: desc, size: fontSize) { return f }
            return base
        default:
            let base = NSFont.systemFont(ofSize: fontSize, weight: .bold)
            if let desc = base.fontDescriptor.withDesign(.serif), let f = NSFont(descriptor: desc, size: fontSize) { return f }
            return base
        }
    }

    /// Goes up whenever the lines are rebuilt, so views know the text itself changed.
    private(set) var layoutRevision = 0

    /// Everything that changes how the lines look, folded into one number.
    var styleKey: Int {
        var h = Hasher()
        h.combine(layoutRevision); h.combine(fontStyle); h.combine(fontSize); h.combine(textColor)
        h.combine(memorize); h.combine(readsRightToLeft); h.combine(wordTracking); h.combine(textWidth)
        return h.finalize()
    }

    /// Larger text or a narrower prompter makes more and higher lines of the same words: the speed
    /// follows, so that the words still pass at the pace you chose.
    private func rebuildAtSamePace() {
        let before = CGFloat(max(lines.count - 1, 0)) * builtLineHeight
        rebuild(resetPosition: false)
        guard didInit, before > 0, maxScroll > 0, before != maxScroll else { return }
        // at the end of the slider the pace wanted is remembered, for when the text gets smaller again
        let pace = wantedSpeed.flatMap { Self.onSlider($0) == speed ? $0 : nil } ?? speed
        let wanted = pace * Double(maxScroll / before)
        wantedSpeed = wanted
        speed = Self.onSlider(wanted)
    }
    private var wantedSpeed: Double?
    private static func onSlider(_ speed: Double) -> Double { min(max(speed, 3), 90) }

    /// How many words further on a word stands after an edit: words added or removed above it move it.
    private static func shift(from old: [Token], to new: [Token], at index: Int) -> Int {
        guard index > 0, old.count != new.count else { return 0 }   // at the start it stays at the start
        let same = zip(old, new).prefix { $0.text == $1.text }.count
        return same > index ? 0 : new.count - old.count
    }

    /// "10:30", "24/7" and addresses are several words to the parser, but are not broken over two lines;
    /// "well-known" and Chinese may be.
    private static func holdsTogether(_ a: Token, _ b: Token) -> Bool {
        !a.spaceAfter && !"-–—…".contains(a.text.last ?? "-") && !a.text.contains(where: ScriptParser.isCJK) && !b.text.contains(where: ScriptParser.isCJK)
    }

    /// The word the last build put on the reading line.
    private var held: (scrollY: CGFloat, token: Int)?

    func rebuild(resetPosition: Bool) {
        layoutRevision += 1
        // scrollY was laid out with the line height of the last build, which a font change has already replaced
        let oldLine = lines.isEmpty ? 0 : Int((scrollY / max(builtLineHeight, 1)).rounded())
        // not scrolled since the last build: the same word as then, or dragging the width would walk back a little each time
        let oldToken = held.flatMap { $0.scrollY == scrollY && $0.token < tokens.count ? $0.token : nil } ?? (oldLine < lines.count ? lines[oldLine].tokens.lowerBound : 0)
        // how far between two lines the text stood; on a blank line that is before the next word's line
        let between = scrollY / max(builtLineHeight, 1) - CGFloat(oldLine) - (oldLine < lines.count && lines[oldLine].tokens.isEmpty ? 1 : 0)
        let glideLine = glideTarget.map { Int(($0 / max(builtLineHeight, 1)).rounded()) }
        let glideToken = glideLine.flatMap { $0 < lines.count ? lines[$0].tokens.lowerBound : nil }
        scriptIsRTL = ScriptParser.isRightToLeft(script)
        let before = tokens
        tokens = ScriptParser.tokens(script)
        let moved = Self.shift(from: before, to: tokens, at: oldToken), movedWord = Self.shift(from: before, to: tokens, at: currentToken)
        units = ScriptParser.units(tokens)
        noteTokens = ScriptParser.noteTokens(tokens)
        spokenWords = tokens.indices.filter { !noteTokens.contains($0) && tokens[$0].text.contains { $0.isLetter || $0.isNumber } }.count
        // greedy line breaking with real glyph widths
        let attrs: [NSAttributedString.Key: Any] = [.font: nsFont]
        let spaceW = (" " as NSString).size(withAttributes: attrs).width
        var out: [ScriptLine] = []
        var map = [Int](repeating: 0, count: tokens.count)
        var start = 0
        var width: CGFloat = 0
        var word = 0, widthAtWord: CGFloat = 0   // where the run of parts without a space between them began
        var widths: [String: CGFloat] = [:]
        shrink = [:]
        for (i, t) in tokens.enumerated() {
            let w: CGFloat   // a word is measured once per build: a long script repeats most of its words
            if let known = widths[t.text] { w = known } else { w = (t.text as NSString).size(withAttributes: attrs).width; widths[t.text] = w }
            let joined = i > 0 && t.breaksBefore == 0 && Self.holdsTogether(tokens[i - 1], t)
            if i > start || !out.isEmpty || i > 0 {
                if t.breaksBefore > 0 {
                    if i > start { out.append(ScriptLine(tokens: start..<i)) }
                    if t.breaksBefore > 1 { out.append(ScriptLine(tokens: i..<i)) }
                    start = i; width = 0
                } else if width + w > textWidth && i > start {
                    if joined && word > start {   // all of "10:30" goes to the next line
                        out.append(ScriptLine(tokens: start..<word))
                        for k in word..<i { map[k] = out.count }
                        start = word; width -= widthAtWord; widthAtWord = 0
                    }
                    if width + w > textWidth || !joined || word == i {
                        out.append(ScriptLine(tokens: start..<i))
                        start = i; width = 0; word = i; widthAtWord = 0
                    }
                }
            }
            if !joined { word = i; widthAtWord = width }
            if w > textWidth { shrink[i] = textWidth / w }
            map[i] = out.count
            width += Self.widthBeforeNext(t, measured: w, attrs: attrs) + (t.spaceAfter ? spaceW : 0)
        }
        if start < tokens.count { out.append(ScriptLine(tokens: start..<tokens.count)) }
        lines = out
        lineOfToken = map
        builtLineHeight = lineHeight
        // a section starts on the first line and on the first line after every blank line
        var starts: [Int] = []
        for (i, l) in out.enumerated() where !l.tokens.isEmpty && (i == 0 || out[i - 1].tokens.isEmpty) { starts.append(i) }
        sectionStarts = starts
        if resetPosition || tokens.isEmpty {
            scrollY = 0; currentToken = 0; unitPos = 0; held = nil
        } else {
            let tok = min(max(oldToken + moved, 0), tokens.count - 1)
            scrollY = min(max((CGFloat(lineOfToken[tok]) + between) * lineHeight, 0), maxScroll)
            held = (scrollY, tok)
            if let glideToken {   // a glide under way still ends at its words
                let goal = min(max(glideToken + Self.shift(from: before, to: tokens, at: glideToken), 0), tokens.count - 1)
                glideTarget = CGFloat(lineOfToken[goal]) * lineHeight
            }
            currentToken = min(max(currentToken + movedWord, 0), tokens.count - 1)
            unitPos = units.firstIndex { $0.token >= currentToken } ?? 0
        }
    }

    /// line numbers where sections (paragraphs separated by a blank line) begin
    private(set) var sectionStarts: [Int] = []
    var onAutoHide: (() -> Void)?
    private var lastActivity: TimeInterval = CACurrentMediaTime()
    /// A talk read from the prompter has no key presses, so macOS would dim the screen in the middle of it.
    /// Ten minutes after the last movement or word the Mac may sleep as usual.
    func keepsScreenOn(now: TimeInterval) -> Bool { shown && now - lastActivity < 600 }
    func markActivity() { lastActivity = CACurrentMediaTime() }

    /// talk length to aim for: the target if one is set, otherwise the estimate
    var targetSeconds: Int { targetMinutes > 0 ? Int((targetMinutes * 60).rounded()) : expectedSeconds }

    /// How long the talk looks like taking: at a fixed speed the time so far plus what the scroll
    /// still takes, so the two add up; following the voice, the spoken estimate.
    var expectedSeconds: Int { voiceState.scrollsSteadily ? elapsedSeconds + scrollSecondsLeft : estimatedSeconds }

    /// Jump to the start of the previous or next section. Going back from inside a section goes to its start first.
    func jumpSection(_ dir: Int) {
        guard !sectionStarts.isEmpty else { return }
        // count from where a glide already under way will end, so quick repeated presses keep moving on
        let here = Int((scrollDestination / max(lineHeight, 1)).rounded())
        let target: Int?
        if dir > 0 {
            target = sectionStarts.first { $0 > here }
        } else {
            let before = sectionStarts.filter { $0 < here }
            target = before.last ?? sectionStarts.first
        }
        guard let line = target else { return }
        if sectionStarts.count > 1, let n = sectionStarts.firstIndex(of: line) { showFlash("Section \(n + 1) of \(sectionStarts.count)") }
        glideTarget = nil
        glide(by: CGFloat(line) * lineHeight - scrollY)
        velocity = 0; followVelocity = 0
    }

    /// whether a word is hidden for memorising practice (the same words stay hidden every time)
    func hidden(_ token: Int) -> Bool {
        guard memorize > 0 else { return false }
        if memorize >= 4 { return true }
        var h = UInt64(token &* 2654435761) ^ 0x9E3779B97F4A7C15
        h = (h ^ (h >> 29)) &* 0xBF58476D1CE4E5B9
        return Int(h % 100) < memorize * 25
    }

    var maxScroll: CGFloat { CGFloat(max(lines.count - 1, 0)) * lineHeight }
    var centreLine: Int { Int((scrollY / max(lineHeight, 1)).rounded()) }
    var wordTracking: Bool { voiceState == .following }

    /// Showing the prompter again carries on the talk timer where the script carries on;
    /// only a script that starts from the top, or was read to the end, starts the timer from 0:00.
    func beginShowing() {
        guard glideTarget == nil else { return }
        if scrollY > 0 && scrollY >= maxScroll { restart() }   // read to the end last time: from the top again
        if scrollY == 0 { elapsed = 0; elapsedSeconds = 0 }
    }

    /// Where the reading has got to, to come back to later; nil at the start, and after the end.
    var place: (token: Int, elapsed: Double)? {
        guard scrollY > 0, scrollY < maxScroll, lines.indices.contains(centreLine) else { return nil }
        return (lines[centreLine].tokens.lowerBound, elapsed)
    }

    func go(to place: (token: Int, elapsed: Double)) {
        restart()
        guard let token = tokens.indices.last.map({ min(place.token, $0) }) else { return }
        scrollY = CGFloat(lineOfToken[token]) * lineHeight
        currentToken = token
        unitPos = units.firstIndex { $0.token >= token } ?? units.count
        elapsed = place.elapsed
        elapsedSeconds = Int(elapsed)
    }

    func restart() { markActivity(); freshFrom = lastHeardCount; glideTarget = nil; glideVelocity = 0; held = nil; scrollY = 0; currentToken = 0; unitPos = 0; paused = false; velocity = 0; followVelocity = 0 }

    /// Back to the start while the prompter is showing: it disappears in a single frame and pours in again
    /// from the notch with the full opening, the way CueNotch replays it.
    func restartWithReplay() {
        restart()
        guard shown else { return }
        instantCut = true
        shown = false
        elapsed = 0; elapsedSeconds = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.instantCut = false
            self.shown = true
        }
    }

    /// Where a key press or section jump is gliding to; the tick eases the text there.
    private var glideTarget: CGFloat?
    var scrollDestination: CGFloat { glideTarget ?? scrollY }
    private var glideVelocity: Double = 0

    /// A page for a presenter clicker: all but one of the lines shown, so the last line read stays in view.
    func page(_ direction: Int) {
        glide(by: CGFloat(direction) * max(visibleLines - 1, 1) * lineHeight)
    }

    /// Move by a line or to a section with an eased glide instead of a jump.
    func glide(by points: CGFloat) {
        markActivity()
        freshFrom = lastHeardCount
        let target = min(max((glideTarget ?? scrollY) + points, 0), maxScroll)
        glideTarget = target
        if wordTracking {
            let line = min(max(Int((target / max(lineHeight, 1)).rounded()), 0), max(lines.count - 1, 0))
            if line < lines.count {
                let tok = lines[line].tokens.lowerBound
                currentToken = min(tok, max(tokens.count - 1, 0))
                unitPos = units.firstIndex { $0.token >= currentToken } ?? units.count
            }
        }
    }

    /// Scrolling at a speed does not keep track of the word: when the words begin to be followed, that is
    /// from the line being read, not from the last word heard (or the first one).
    private func listenFromHere() {
        guard centreLine < lines.count, currentToken >= lineOfToken.count || abs(lineOfToken[currentToken] - centreLine) > 1 else { return }
        currentToken = min(lines[centreLine].tokens.lowerBound, max(tokens.count - 1, 0))
        unitPos = units.firstIndex { $0.token >= currentToken } ?? units.count
    }

    func nudge(by points: CGFloat) {
        markActivity()
        freshFrom = lastHeardCount
        glideTarget = nil
        scrollY = min(max(scrollY + points, 0), maxScroll)
        if wordTracking, centreLine < lines.count {
            // a manual jump moves the listening position too
            let tok = lines[centreLine].tokens.lowerBound
            currentToken = min(tok, max(tokens.count - 1, 0))
            unitPos = units.firstIndex { $0.token >= currentToken } ?? units.count
        }
    }

    func tick(dt: Double, now: TimeInterval) {
        // the colour wave is redrawn whenever phase moves (two blurs a frame); when paused and
        // silent nothing else on screen moves, so it holds still instead of keeping the GPU busy
        if !(paused && level == 0 && rawLevel == 0) { phase += dt }
        if shown {
            elapsed += dt
            let sec = Int(elapsed)
            if sec != elapsedSeconds { elapsedSeconds = sec }
            if rawLevel > 0.12 || hovering || countingIn { lastActivity = now }   // counting in is not idle
            if autoHideSeconds > 0 && now - lastActivity > autoHideSeconds {
                lastActivity = now
                onAutoHide?()
            }
        }
        let eased = level + (rawLevel - level) * CGFloat(1 - exp(-dt * (rawLevel > level ? 22 : 9)))
        if abs(eased - level) > 0.002 { level = eased } else if rawLevel == 0 && level != 0 && level < 0.004 { level = 0 }
        guard shown, !lines.isEmpty else { return }
        if let g = glideTarget {
            // critically damped: quick to start, settles without overshoot
            let k = 60.0, c = 2 * k.squareRoot()
            let y0 = Double(scrollY)
            glideVelocity += (k * (Double(g) - y0) - c * glideVelocity) * dt
            let y1 = y0 + glideVelocity * dt
            if abs(Double(g) - y1) < 0.25 && abs(glideVelocity) < 4 {
                scrollY = g; glideTarget = nil; glideVelocity = 0
            } else {
                scrollY = CGFloat(min(max(y1, 0), Double(maxScroll)))
            }
            velocity = 0; followVelocity = 0
            return
        }
        var y = Double(scrollY)
        if voiceState == .following {
            // critically damped spring towards the line being spoken: no overshoot, no sudden start
            // Aim a little ahead of the spoken word and move through each line continuously, so the
            // word being read stays on the centre line instead of the text jumping a line at a time.
            var target = Double(maxScroll)
            if currentToken < lineOfToken.count {
                let line = lineOfToken[currentToken]
                let range = lines[line].tokens
                let through = range.count > 0 ? Double(currentToken - range.lowerBound + 1) / Double(range.count) : 0
                target = (Double(line) + through - 0.5) * Double(lineHeight)
            }
            let k = 60.0, c = 2 * k.squareRoot()
            followVelocity += (k * (target - y) - c * followVelocity) * dt
            y += followVelocity * dt
            velocity = followVelocity
        } else {
            var wanted = 0.0
            if voiceState == .pace {
                if rawLevel > 0.10 { lastSpoke = now }
                if now - lastSpoke < 0.45 && !paused { wanted = speed }
            } else if !paused && !hovering && !countingIn && !captions {   // the script waits behind the captions
                wanted = speed
            }
            velocity += (wanted - velocity) * (1 - exp(-dt / 0.14))
            if abs(velocity) < 0.01 && wanted == 0 { velocity = 0 }
            y += velocity * dt
            followVelocity = velocity
        }
        let clamped = CGFloat(min(max(y, 0), Double(maxScroll)))
        // text still moving counts as activity, so "Hide when idle" never hides mid-sentence
        if clamped != scrollY { scrollY = clamped; lastActivity = now }
    }

    private var lastHeardCount = 0, freshFrom = 0

    /// The speaker left out a part: where the last words heard stand further on, past the words
    /// `heard` looks at. Only for a run long enough to be meant, that stands in one place only, and was
    /// said since the text was last moved by hand.
    private func aheadMatch(_ keys: [String]) -> Int? {
        onlyMatch(keys, in: (unitPos + 31)..<max(units.count, unitPos + 31), startingAfter: unitPos)
    }

    /// The speaker went back to say a passage again, further back than `heard` looks.
    private func behindMatch(_ keys: [String]) -> Int? {
        onlyMatch(keys, in: max(0, unitPos - 200)..<max(0, unitPos - 3), startingAfter: -1)
    }

    private func onlyMatch(_ keys: [String], in range: Range<Int>, startingAfter first: Int) -> Int? {
        let fresh = keys.dropFirst(freshFrom)
        let needed = fresh.suffix(6).contains { $0.contains(where: ScriptParser.isCJK) } ? 6 : 5
        guard fresh.count >= needed, !range.isEmpty else { return nil }
        let tail = Array(fresh.suffix(needed))
        let found = range.filter { j in
            j - needed + 1 > first && (0..<needed).allSatisfy { units[j - $0].key == tail[needed - 1 - $0] }
        }
        return found.count == 1 ? found[0] : nil
    }

    /// Called with everything recognised so far in the current utterance.
    func heard(_ keys: [String]) {
        guard !units.isEmpty, !paused else { return }   // paused means paused, even when the voice is being followed
        let tail = Array(keys.suffix(5))
        guard let lastKey = tail.last else { return }
        let lo = max(0, unitPos - 3), hi = min(units.count - 1, unitPos + 30)
        guard lo <= hi else { return }
        var bestJ = -1, bestRun = 0
        var bestScore = -Double.infinity
        for j in lo...hi {
            var run = 0
            while run < tail.count, j - run >= 0, ScriptParser.same(units[j - run].key, tail[tail.count - 1 - run]) { run += 1 }
            if run == 0 { continue }
            let score = Double(run) - Double(abs(j - unitPos)) * 0.05
            if score > bestScore { bestScore = score; bestJ = j; bestRun = run }
        }
        if keys.count < lastHeardCount / 2 { freshFrom = 0 }   // the recogniser began a new sentence
        lastHeardCount = keys.count
        if bestRun < 4, let far = aheadMatch(keys) {
            markActivity()
            unitPos = far + 1
            currentToken = unitPos < units.count ? units[unitPos].token : tokens.count
            return
        }
        if bestRun < 4, let back = behindMatch(keys) {
            markActivity()
            unitPos = back + 1
            currentToken = units[unitPos].token
            return
        }
        guard bestJ >= 0 else { return }
        let near = bestJ >= unitPos - 1 && bestJ <= unitPos + 1
        // a number counts like the word or character it stands for ("ten", 三 → "10", "3")
        let strongSingle = bestRun == 1 && near
            && (lastKey.count >= 3 || lastKey.contains(where: ScriptParser.isCJK) || lastKey.allSatisfy(\.isNumber))
        guard bestRun >= 2 || strongSingle else { return }
        markActivity()
        if bestJ + 1 < unitPos && bestRun < 3 { return }          // going back needs real evidence
        unitPos = bestJ + 1
        currentToken = unitPos < units.count ? units[unitPos].token : tokens.count
    }
}
