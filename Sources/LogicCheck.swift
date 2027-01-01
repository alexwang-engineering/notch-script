import PDFKit
import UniformTypeIdentifiers
import AppKit

/// `NotchScript --check`: the parts that can be checked without showing a window, so it can run while
/// the Mac is in use. Prints what failed; the exit code is 1 then.
enum LogicCheck {
    static func run() -> Int32 {
        var failed = 0, passed = 0
        func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failed += 1; print("FAILED:", what) } }
        let suite = "com.alexwang.notchscript.check"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        func prompter(_ text: String) -> Prompter {
            UserDefaults().removePersistentDomain(forName: suite)
            let m = Prompter(loadFromDisk: false, defaults: UserDefaults(suiteName: suite) ?? .standard)
            m.script = text
            m.rebuild(resetPosition: true)
            return m
        }
        func lines(_ m: Prompter) -> [String] {
            m.lines.map { $0.tokens.map { m.tokens[$0].text + (m.tokens[$0].spaceAfter ? " " : "") }.joined().trimmingCharacters(in: .whitespaces) }
        }

        check(lines(prompter("- one\n- two\n\n* * *\n\n• three 🎉 four\n🎉")) == ["- one", "- two", "", "* * *", "", "• three 🎉 four", "🎉"],
              "list marks and symbols stay on their own line")
        let skipping = prompter("Welcome to the talk. " + (0..<60).map { "part\($0)" }.joined(separator: " ") + " Finally we reach the closing summary together.")
        skipping.voiceState = .following
        let said = ScriptParser.transcriptKeys("welcome to the talk finally we reach the closing summary")
        skipping.heard(Array(said.prefix(4)))
        skipping.heard(said)
        check(skipping.currentToken == 70, "after a part is left out, the text catches up")
        skipping.restart()
        skipping.heard(said)
        check(skipping.currentToken == 0, "words said before going back to the start do not pull the text ahead")
        check(MainActor.assumeIsolated { Preview.textSide(of: "مساء الخير") } == "right" && MainActor.assumeIsolated { Preview.textSide(of: "Good evening") } == "left",
              "right-to-left lines stand at the right edge")
        check(prompter("שלום לכולם, welcome").readsRightToLeft && !prompter("The word שלום means peace").readsRightToLeft, "the script decides the reading direction")
        let finished = prompter((0..<80).map { "word\($0)" }.joined(separator: " "))
        finished.scrollY = finished.maxScroll
        finished.beginShowing()
        check(finished.scrollY == 0, "a script read to the end starts at the top when it is shown again")
        let german = prompter("Die Kraftfahrzeughaftpflichtversicherungsgesellschaften zahlen")
        let longWord = (german.tokens[1].text as NSString).size(withAttributes: [.font: german.nsFont]).width
        check(longWord > german.textWidth && longWord * (german.shrink[1] ?? 1) <= german.textWidth + 0.5 && german.lineOfToken == [0, 1, 2], "a word wider than the prompter is drawn smaller")
        check(ScriptLibrary.plainMarkdown("---\ntitle: Talk\ntags: [a]\n---\nHello _really_ ~~old~~ snake_case_name<!-- note\nmore -->\n- [ ] one\n- [x] two\n\n---\n\nThe end")
              == "Hello really old snake_case_name\none\ntwo\n\n\n\nThe end", "Markdown marks are not read aloud")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("notchscript-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let chosen = UserDefaults.standard.string(forKey: "selectedScript")
        defer { UserDefaults.standard.set(chosen, forKey: "selectedScript") }
        let library = ScriptLibrary(model: prompter(""), directory: tmp)
        let speech = library.create(text: "Q1/Q2 results\nHello")
        var trashed = ""
        library.trash = { _ in throw CocoaError(.fileWriteNoPermission) }
        library.delete(speech)
        let stillThere = library.docs.contains { $0.id == speech }
        library.trash = { trashed = $0.lastPathComponent; try FileManager.default.removeItem(at: $0) }
        library.delete(speech)
        check(stillThere && trashed == "Q1-Q2 results.txt", "a deleted script has its title for a name in the Trash")
        let noted = "Hello everyone [pause, look around the room] welcome back【看观众】\n* * *\n[left open"
        let notedID = library.create(text: noted)
        check(prompter(noted).spokenWords == 4 && library.docs.first { $0.id == notedID }?.words == 4, "notes to the speaker do not count as words to say")
        let edited = prompter((0..<200).map { "word\($0)" }.joined(separator: " "))
        edited.scrollY = edited.lineHeight * 10
        let reading = edited.tokens[edited.lines[10].tokens.lowerBound].text
        func atLine() -> [String] { edited.lines[edited.centreLine].tokens.map { edited.tokens[$0].text } }
        edited.script = "A new first sentence, with quite a few more words than one line holds. " + edited.script
        let afterAbove = atLine().contains(reading)
        edited.script += " and more at the end"
        check(afterAbove && atLine().contains(reading), "editing the script keeps the reading place")
        let reader = prompter("")
        let shelf = ScriptLibrary(model: reader, directory: tmp.appendingPathComponent("places"))
        let long = shelf.create(text: (0..<300).map { "word\($0)" }.joined(separator: " ")), other = shelf.create(text: "Other")
        shelf.select(long)
        reader.scrollY = reader.lineHeight * 12
        shelf.select(other)
        let atStart = reader.scrollY == 0
        shelf.select(long)
        check(atStart && reader.scrollY == reader.lineHeight * 12, "each script keeps its reading place")
        check(ScriptLibrary.plainMarkdown("| Name | Age |\n|:--|--:|\n| Ann | 3 |\n\nText[^1]<br>B \\*not\\*\n\n[^1]: a footnote\n") == "Name, Age\nAnn, 3\n\nText\nB *not*\n\n", "Markdown tables and footnotes")
        check(["[Slide 1]\nWelcome", "# Heading\nx", "- one", "[pause]", "【开场】大家好", ""].map(ScriptLibrary.title) == ["Welcome", "Heading", "one", "[pause]", "大家好", "Untitled script"],
              "a script is named after its first words to say")
        reader.script = "Q1/Q2: results\nHello"
        let exported = tmp.appendingPathComponent(shelf.exportName)
        check(shelf.export(to: exported) == nil && exported.lastPathComponent == "Q1-Q2- results.txt" && (try? String(contentsOf: exported, encoding: .utf8)) == reader.script,
              "a script can be exported under its title")
        let timed = prompter((0..<400).map { "word\($0)" }.joined(separator: " "))
        timed.targetMinutes = 3
        timed.speed = timed.speedForTarget ?? 0
        let fits = abs(timed.scrollSeconds - 180) <= 2 && timed.speedForTarget == nil
        timed.targetMinutes = 120
        check(fits && timed.speedForTarget == nil, "the speed can be set from the target time")
        let paced = prompter((0..<400).map { "word\($0)" }.joined(separator: " "))
        let usual = paced.scrollSeconds
        paced.fontSize = 34
        let larger = paced.scrollSeconds
        paced.fontSize = 24; paced.widthPt = 600
        check(abs(larger - usual) < 8 && abs(paced.scrollSeconds - usual) < 8, "the words pass at the same pace at another text size or width")
        check(CaptionEngine.onDeviceRecognizer(for: Locale(identifier: "xx-XX")) == nil && CaptionEngine.notOnThisMac(Locale(identifier: "el-GR")).hasPrefix("Captions in Greek"),
              "captions are made on the Mac or not at all")
        check(Set(["srt", "vtt", "pptx", "html", "pdf", "docx"]).isSubset(of: ScriptLibrary.importTypes.flatMap { $0.tags[.filenameExtension] ?? [] }), "the Import window takes what a drop takes")
        let pasted = prompter("")
        pasted.script = (0..<200).map { "word\($0)" }.joined(separator: " ")
        let top = pasted.scrollY == 0 && pasted.currentToken == 0
        pasted.script = "Typed in front. " + pasted.script
        check(top && pasted.scrollY == 0 && pasted.currentToken == 0, "a script at its start stays there when words are added")
        let again = prompter("alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima mike november oscar papa quebec romeo sierra tango uniform victor whiskey")
        again.voiceState = .following
        let letters = again.units.map(\.key)
        for i in 1...20 { again.heard(Array(letters.prefix(i))) }
        let reached = again.currentToken
        for i in 5...11 { again.heard(Array(letters.prefix(20)) + letters[4..<i]) }
        check(reached == 20 && again.currentToken == 11, "Follow My Voice goes back with a speaker who says a passage again")
        for width in [300, 380, 446, 560] as [CGFloat] {
            let bar = TopBar.Arrangement(StageMetrics(notchW: 185, notchH: 32, bodyW: width, bodyH: 100))
            let time = bar.text(["12:34 / 45:00", "12:34"])
            check(bar.pause + 12 <= bar.room && !time.isEmpty && bar.pill + TopBar.pillWidth(time) <= bar.room, "the timer and the buttons stand beside the notch, \(Int(width)) points wide")
        }
        paced.widthPt = 446; paced.speed = 40
        paced.fontSize = 44; paced.fontSize = 24
        check(abs(paced.speed - 40) < 0.5, "the pace comes back after a text size that needed more than the top speed")
        let broken = (1...40).filter { n in
            let times = prompter(String(repeating: "i", count: n) + " we will meet today at 10:30 and it is open 24/7 for all")
            return times.lines.contains { $0.tokens.last.map { times.tokens[$0].text == "10:" || times.tokens[$0].text == "24/" } ?? false }
                || times.lineOfToken.enumerated().contains { !times.lines[$1].tokens.contains($0) }
        }
        check(broken.isEmpty, "10:30 is not broken over two lines")
        check(ScriptLibrary.plainMarkdown("Title\n====\n\nSee [it][1] <b>now</b>\n```swift\nlet a\n```\n[1]: https://a.com \"A\"\n") == "Title\n\nSee it now\nlet a\n"
              && ScriptLibrary.plainMarkdown("Hi [pause][click]") == "Hi [pause][click]", "Markdown links, code marks and underlined headings")
        check(ScriptLibrary.plainMarkdown("Tom &amp; Ann&nbsp;& 3 < 5, AT&T; &#39;ok&#39;") == "Tom & Ann & 3 < 5, AT&T; 'ok'"
              && ScriptLibrary.subtitleLines("WEBVTT\n\n00:01.000 --> 00:02.000\nTom &amp; Ann &lt;3\n") == "Tom & Ann <3", "&amp; is read as &")
        let found = ScriptDoc(id: "a", folder: "", title: "Quarterly budget", words: 0, modified: Date(), text: "Then the annual review")
        check(found.matches("review budget") && found.matches(" ") && !found.matches("review zebra"), "a search finds its words in any order")
        let talks = tmp.appendingPathComponent("Talks")
        try? FileManager.default.createDirectory(at: talks, withIntermediateDirectories: true)
        shelf.skippedImports = []
        for (name, text) in [("1.txt", "One"), ("2.md", "# Two"), ("3.png", "\0\0"), ("4.txt", "")] { try? text.write(to: talks.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        check(shelf.importFiles([talks]) == 2 && shelf.folders == ["Talks"] && Set(shelf.docs.filter { $0.folder == "Talks" }.map(\.title)) == ["One", "Two"] && reader.script == "One"
              && shelf.skippedImports.map(\.lastPathComponent) == ["4.txt"],
              "a dropped folder becomes a folder of scripts")
        let moving = shelf.create(text: (0..<300).map { "word\($0)" }.joined(separator: " "))
        shelf.select(moving)
        reader.scrollY = reader.lineHeight * 9
        shelf.select(other)
        shelf.move(moving, to: "Talks")
        shelf.renaming = "Talks"; shelf.renameText = "Speeches"; shelf.commitRename()
        shelf.select("Speeches/" + moving)
        check(reader.scrollY == reader.lineHeight * 9, "a script keeps its reading place when it is moved or its folder renamed")
        check(prompter(Polisher.original("One two")).spokenWords == 2, "the label on the copy kept by Polish is not read aloud")
        let onScreen = prompter("One two three")
        let moment = CACurrentMediaTime()
        let hiddenSleeps = !onScreen.keepsScreenOn(now: moment)
        onScreen.shown = true; onScreen.markActivity()
        check(hiddenSleeps && onScreen.keepsScreenOn(now: moment + 300) && !onScreen.keepsScreenOn(now: moment + 700), "the screen stays on while the prompter is read")
        let midway = prompter((0..<400).map { "word\($0)" }.joined(separator: " "))
        midway.shown = true
        midway.scrollY = midway.lineHeight * 20
        midway.voiceState = .following
        for i in 0..<60 { midway.tick(dt: 0.05, now: Double(i) * 0.05) }
        check(midway.centreLine >= 19 && midway.centreLine <= 21, "Follow My Voice turned on half-way goes on from there")
        midway.voiceState = .off; midway.captions = true
        let waiting = midway.scrollY
        for i in 60..<120 { midway.tick(dt: 0.05, now: Double(i) * 0.05) }
        check(abs(midway.scrollY - waiting) < 1, "the script waits while captions are shown")
        let steps = [24, 40].map { size -> Double in
            let m = prompter((0..<400).map { "word\($0)" }.joined(separator: " "))
            m.fontSize = size
            let before = Double(m.scrollSeconds)
            m.changeSpeed(faster: true)
            return before / Double(m.scrollSeconds)
        }
        check(steps.allSatisfy { abs($0 - 1.15) < 0.02 } && prompter((0..<400).map { "word\($0)" }.joined(separator: " ")).paceLabel.hasSuffix(" words/min"), "Faster is the same step at every text size")
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let holder = NSWindow(contentRect: field.frame, styleMask: [], backing: .buffered, defer: true)   // never shown; it holds the undo
        holder.contentView = field
        field.allowsUndo = true
        field.string = "# Title\n\n**Hello** there"
        EditorController.removeMarkdown(in: field)
        let plain = field.string
        field.undoManager?.undo()
        check(plain == "Title\n\nHello there" && field.string == "# Title\n\n**Hello** there", "Markdown marks can be removed from a pasted script, and brought back")
        if let kinds = Bundle.main.infoDictionary?["CFBundleDocumentTypes"] as? [[String: Any]] {   // only in the built app
            let opens = kinds.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }.compactMap { UTType($0) }
            check(ScriptLibrary.importTypes.allSatisfy { kind in kind.isDynamic || opens.contains { kind.conforms(to: $0) } }, "the Finder offers NotchScript for what it can import")
        }
        let parts = prompter("One\n\nTwo\n\nThree")
        parts.jumpSection(1)
        let second = parts.flash
        parts.jumpSection(1)
        check(second == "Section 2 of 3" && parts.flash == "Section 3 of 3", "a jump says which section it went to")
        let pointed = prompter((0..<400).map { "word\($0)" }.joined(separator: " "))
        pointed.shown = true
        let free = pointed.heldByPointer
        pointed.hovering = true
        let held = pointed.heldByPointer
        pointed.voiceState = .following
        check(!free && held && !pointed.heldByPointer, "the prompter says Paused when the pointer holds it")
        let halfRead = shelf.create(text: (0..<300).map { "word\($0)" }.joined(separator: " "))
        shelf.select(halfRead)
        reader.scrollY = reader.lineHeight * 7
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        let nextDay = prompter("")
        let reopened = ScriptLibrary(model: nextDay, directory: shelf.folderForTest)
        reopened.select(halfRead)
        check(nextDay.scrollY == nextDay.lineHeight * 7, "the reading place is kept after quitting")
        let scan = tmp.appendingPathComponent("scan.pdf")
        let blank = PDFDocument()
        blank.insert(PDFPage(), at: 0)
        blank.write(to: scan)
        check(ScriptLibrary.skippedMessage([scan])?.detail == "Its pages are pictures, without text."
              && ScriptLibrary.skippedMessage([tmp.appendingPathComponent("a.pptx")])?.detail == "No speaker notes were found in it.", "an import says why a scanned PDF or a deck without notes was left out")
        check(ScriptLibrary.paragraphsAsSections("Things\n\t•\tTime\n\t2.\tMoney\n\tIndented\t5") == "Things\n\nTime\n\nMoney\n\n\tIndented\t5", "list marks in a Word file are not read aloud")
        check(ScriptLibrary.paragraphsAsSections("One\n\u{FFFC}\nTwo") == "One\n\nTwo", "a picture in a document leaves no mark in the script")
        check(ScriptLibrary.unwrapped("Good evening and thank you for the presen-\ntation which was given by a very well-\nknown speaker from a far place")
              == "Good evening and thank you for the presentation which was given by a very well-known speaker from a far place", "a word divided at the end of a PDF's line is one word")
        let dragged = prompter((0..<400).map { "word\($0)" }.joined(separator: " "))
        dragged.scrollY = dragged.lineHeight * 30
        let wordRead = dragged.lines[30].tokens.lowerBound
        for _ in 0..<10 { for width in [460, 500, 530, 446] as [Double] { dragged.widthPt = width } }
        check(dragged.lines[dragged.centreLine].tokens.contains(wordRead), "the place stays while the width is dragged")
        let typedIn = prompter((0..<400).map { "word\($0)" }.joined(separator: " ") + "\n\nThe end")
        let places = [5.4, CGFloat(typedIn.lines.count) - 2].map { line -> Bool in
            typedIn.scrollY = typedIn.lineHeight * line
            let y = typedIn.scrollY
            typedIn.script += " more"
            return abs(typedIn.scrollY - y) < 0.5
        }
        check(places == [true, true], "typing elsewhere in the script does not nudge the text being read")
        let gliding = prompter((0..<400).map { "word\($0)" }.joined(separator: " "))
        gliding.glide(by: gliding.lineHeight * 25)
        let goal = gliding.lines[25].tokens.lowerBound
        gliding.fontSize = 44
        check(gliding.lines[Int(gliding.scrollDestination / gliding.lineHeight)].tokens.contains(goal), "a page or section jump still arrives when the text size changes on the way")
        let emptiesBefore = shelf.docs.filter(\.text.isEmpty).count
        shelf.newScript(); shelf.newScript(); shelf.newScript()
        check(shelf.docs.filter { $0.text.isEmpty && $0.id == shelf.selected }.count == 1 && shelf.docs.filter(\.text.isEmpty).count <= emptiesBefore + 1, "New Script does not pile up empty scripts")
        for text in ["Ann", "Ben", "Cid"] { _ = shelf.create(text: text); Thread.sleep(forTimeInterval: 0.02) }
        shelf.reload()
        let listed = shelf.docs.filter { $0.folder.isEmpty }
        let trashBefore = shelf.trash
        shelf.trash = { try FileManager.default.removeItem(at: $0) }
        shelf.select(listed[1].id)
        shelf.delete(listed[1].id)
        shelf.trash = trashBefore
        check(shelf.selected == listed[2].id, "after a script is deleted the next one in the list opens")
        // next check

        print(failed == 0 ? "All \(passed) checks passed." : "\(failed) of \(failed + passed) checks failed.")
        return failed == 0 ? 0 : 1
    }
}
