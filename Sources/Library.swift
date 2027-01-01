import AppKit
import Combine

import UniformTypeIdentifiers

/// One script in the library: a plain text file in Application Support/NotchScript/Scripts,
/// either at the top or inside a folder there.
struct ScriptDoc: Identifiable, Equatable {
    let id: String                 // path inside Scripts without extension: "uuid" or "Folder/uuid"
    var folder: String             // "" for the top level
    var title: String
    var words: Int
    var modified: Date
    var text = ""                  // the whole script, so a search finds words anywhere in it

    /// Whether a search matches: every word of it is in the title or the text, in any order, ignoring case and accents.
    func matches(_ query: String) -> Bool {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { title.range(of: $0, options: options) != nil || text.range(of: $0, options: options) != nil }
    }
}

/// Keeps several scripts on disk and feeds the selected one to the prompter.
/// Edits are saved shortly after typing stops; deleted scripts go to the Trash, so they can be recovered.
final class ScriptLibrary: ObservableObject {
    @Published private(set) var docs: [ScriptDoc] = []
    @Published private(set) var selected: String?
    @Published var pendingDelete: ScriptDoc?          // asked to delete, waiting for confirmation
    @Published private(set) var folders: [String] = []
    @Published var renaming: String?                   // folder being renamed
    @Published var renameText = ""
    @Published var saveProblem: String?                // saving fails: said once ("" once seen), nil when it works again
    private var unsaved: (id: String, problem: String)?  // the open script's last save failed

    private let dir: URL
    private let model: Prompter
    private var bag = Set<AnyCancellable>()
    private var saveWork: DispatchWorkItem?
    private var loading = false
    /// How far each script was read, for when you come back to it, also after quitting.
    private var places: [String: (token: Int, elapsed: Double)] = [:]

    init(model: Prompter, directory: URL? = nil) {
        self.model = model
        dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchScript/Scripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        reload()
        loadPlaces()
        if docs.isEmpty {
            // first run with the library: keep whatever was in the single script from before
            let id = create(text: model.script)
            select(id)
        } else {
            let last = UserDefaults.standard.string(forKey: "selectedScript")
            select(docs.first { $0.id == last }?.id ?? docs[0].id)
        }
        model.$script.dropFirst().sink { [weak self] text in self?.scriptChanged(text) }.store(in: &bag)
        // Scripts added, renamed or removed in Finder show up when you come back to NotchScript.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.reloadFromOutside() }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .sink { [weak self] _ in self?.noteTextOnDisk() }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in self?.savePlaces() }.store(in: &bag)
    }

    private var placesFile: URL { dir.appendingPathComponent(".places.json") }

    private func loadPlaces() {
        guard let data = try? Data(contentsOf: placesFile), let saved = try? JSONDecoder().decode([String: [Double]].self, from: data) else { return }
        for (id, p) in saved where p.count == 2 && p[0] >= 0 && p[0] < 1e9 && p[1] >= 0 && p[1] < 1e9 && docs.contains(where: { $0.id == id }) { places[id] = (Int(p[0]), p[1]) }
    }

    /// Lost places are only a nuisance, so a disk that refuses them is not reported.
    private func savePlaces() {
        if let selected { places[selected] = model.place }
        let known = places.filter { place in docs.contains { $0.id == place.key } }.mapValues { [Double($0.token), $0.elapsed] }
        try? JSONEncoder().encode(known).write(to: placesFile, options: .atomic)
    }

    /// The open script as it was on disk when you left NotchScript.
    private var textOnLeaving: String?

    private func noteTextOnDisk() {
        flush()
        savePlaces()
        textOnLeaving = selected.flatMap { try? String(contentsOf: url($0), encoding: .utf8) }
    }

    /// The open script was edited in another app meanwhile: show that text, or the next keystroke
    /// would save the old one over it. Words that are only on screen (a save that failed, or text
    /// added while away) are never replaced.
    private func takeOutsideEdit() {
        defer { textOnLeaving = nil }
        guard let sel = selected, let before = textOnLeaving, model.script == before,
              let now = try? String(contentsOf: url(sel), encoding: .utf8), now != before else { return }
        loading = true
        model.script = now
        loading = false
    }

    /// The open script was renamed or deleted in Finder: open another one, rather than
    /// writing the old file back on the next keystroke.
    private func reloadFromOutside() {
        takeOutsideEdit()
        reload()
        guard let sel = selected, !docs.contains(where: { $0.id == sel }),
              !FileManager.default.fileExists(atPath: url(sel).path) else { return }
        saveWork?.cancel(); saveWork = nil
        if let first = docs.first { select(first.id) } else { select(create()) }
    }

    var folderForTest: URL { dir }
    private func url(_ id: String) -> URL { dir.appendingPathComponent(id + ".txt") }

    /// Shows a script's text file in the Finder, saved first; with no script, the scripts folder itself.
    func showInFinder(_ id: String? = nil) {
        flush()
        guard let id else { NSWorkspace.shared.open(dir); return }   // the folder itself, opened
        NSWorkspace.shared.activateFileViewerSelecting([Self.finderTarget(url(id))])
    }

    /// What the Finder selects: the file if it is there, otherwise the nearest folder that is.
    static func finderTarget(_ wanted: URL) -> URL {
        var u = wanted
        while !FileManager.default.fileExists(atPath: u.path) && u.pathComponents.count > 1 { u = u.deletingLastPathComponent() }
        return u
    }

    static func title(of text: String) -> String {
        let all = text.prefix(4000).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // not "[Slide 1]" or "# ", when there are words to say
        let words = all.lazy.map {
            $0.replacingOccurrences(of: #"\[[^\]]*\]|【[^】]*】"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"^(#{1,6}|[-*+•–—>]+)[ \t]+"#, with: "", options: .regularExpression)
        }
        let line = words.first { $0.contains { $0.isLetter || $0.isNumber } } ?? all.first ?? ""
        guard !line.isEmpty else { return "Untitled script" }
        return line.count > 48 ? String(line.prefix(47)) + "…" : line
    }

    /// The words to say: [notes] are not counted, as in the prompter's own timer.
    private static func wordCount(_ script: String) -> Int {
        let text = script.replacingOccurrences(of: #"\[[^\]\n]*\]?|【[^】\n]*】?"#, with: " ", options: .regularExpression)
        var n = 0
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]) { _, r, _, _ in
            if !text[r].allSatisfy(\.isWhitespace) { n += 1 }
        }
        return n
    }

    func reload() {
        let fm = FileManager.default
        let top = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey])) ?? []
        var found: [(URL, String)] = []
        var dirs: [String] = []
        for u in top {
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                let name = u.lastPathComponent
                dirs.append(name)
                for f in (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] { found.append((f, name)) }
            } else {
                found.append((u, ""))
            }
        }
        folders = dirs.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        docs = found.filter { $0.0.pathExtension == "txt" }.map { f, folder in
            let text = Self.decode(f) ?? ""
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let base = f.deletingPathExtension().lastPathComponent
            return ScriptDoc(id: folder.isEmpty ? base : folder + "/" + base, folder: folder,
                             title: Self.title(of: text), words: Self.wordCount(text), modified: date, text: text)
        }
        .sorted { $0.modified > $1.modified }
    }

    // MARK: folders

    func newFolder() {
        var name = "New Folder"
        var n = 2
        while folders.contains(name) { name = "New Folder \(n)"; n += 1 }
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent(name, isDirectory: true), withIntermediateDirectories: true)
        reload()
        renaming = name
        renameText = name
    }

    func commitRename() {
        guard let old = renaming else { return }
        renaming = nil
        let new = renameText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        // The disk treats "Work" and "work" as one name, so any other folder of the same name blocks it.
        guard !new.isEmpty, new != old, !folders.contains(where: { $0 != old && $0.compare(new, options: [.caseInsensitive]) == .orderedSame }) else { return }
        flush()
        guard (try? FileManager.default.moveItem(at: dir.appendingPathComponent(old, isDirectory: true), to: dir.appendingPathComponent(new, isDirectory: true))) != nil else {
            reload(); return   // not renamed: keep editing the script that is on screen, where it is
        }
        for (id, place) in places where id.hasPrefix(old + "/") {
            places[id] = nil
            places[new + "/" + id.dropFirst(old.count + 1)] = place
        }
        if let sel = selected, sel.hasPrefix(old + "/") {
            selected = new + "/" + sel.dropFirst(old.count + 1)
            UserDefaults.standard.set(selected, forKey: "selectedScript")
        }
        reload()
    }

    /// Removes a folder; its scripts move to the top level, so nothing is lost.
    func removeFolder(_ name: String) {
        flush()
        for d in docs where d.folder == name { move(d.id, to: "") }
        // Anything still inside (a script that could not be moved, or files that are not scripts)
        // goes to the Trash with the folder, where it can be got back, instead of being deleted.
        let folder = dir.appendingPathComponent(name, isDirectory: true)
        if ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter({ $0 != ".DS_Store" }).isEmpty {
            try? FileManager.default.removeItem(at: folder)
        } else {
            try? FileManager.default.trashItem(at: folder, resultingItemURL: nil)
        }
        reload()
    }

    func move(_ id: String, to folder: String) {
        flush()
        let base = (id as NSString).lastPathComponent
        guard (folder.isEmpty ? base : folder + "/" + base) != id else { return }
        // A script of the same name may already be there (copied in from Finder): never replace it.
        let newID = Self.freeID(base, in: folder) { FileManager.default.fileExists(atPath: url($0).path) }
        guard (try? FileManager.default.moveItem(at: url(id), to: url(newID))) != nil else { reload(); return }
        places[newID] = places.removeValue(forKey: id)
        if selected == id { selected = newID; UserDefaults.standard.set(newID, forKey: "selectedScript") }
        reload()
    }

    /// "Intro", or "Intro 2", "Intro 3"… when the name is taken in that folder.
    static func freeID(_ base: String, in folder: String, taken: (String) -> Bool) -> String {
        let prefix = folder.isEmpty ? "" : folder + "/"
        var candidate = prefix + base, n = 2
        while taken(candidate) { candidate = prefix + base + " \(n)"; n += 1 }
        return candidate
    }

    // MARK: import

    static let importTypes: [UTType] = [.plainText, .utf8PlainText, .rtf, .rtfd,
                                        UTType(filenameExtension: "md") ?? .plainText,
                                        UTType(filenameExtension: "docx") ?? .data,
                                        UTType(filenameExtension: "doc") ?? .data, UTType(filenameExtension: "odt") ?? .data,
                                        .html, .pdf] + ["pptx", "srt", "vtt"].compactMap { UTType(filenameExtension: $0) }

    /// Markdown as it should be read aloud: no heading marks, rules, list markers,
    /// emphasis stars or link targets. Rules become blank lines, so they still split sections.
    static func plainMarkdown(_ written: String) -> String {
        // \\* is a star to keep: out of the rules' way until they are done
        let kept = Array("\\`*_{}[]()#+-.!|>~")
        func stand(_ i: Int) -> String { String(UnicodeScalar(UInt32(0xE000 + i))!) }
        var md = written.replacingOccurrences(of: "\r\n", with: "\n")
        for (i, c) in kept.enumerated() { md = md.replacingOccurrences(of: "\\\(c)", with: stand(i)) }
        // | Name | Age | is read as "Name, Age"
        md = md.components(separatedBy: "\n").compactMap { line -> String? in
            let row = line.trimmingCharacters(in: .whitespaces)
            guard row.count > 1, row.hasPrefix("|"), row.hasSuffix("|") else { return line }
            if row.allSatisfy({ "|-: ".contains($0) }) { return nil }
            return row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
        }.joined(separator: "\n")
        // [text][1] is a link only when the file says further down where [1] goes; "[pause][click]" are notes
        let places = #"(?m)^[ \t]{0,3}\[[^\]^]+\]:[ \t]*<?(?:https?://|mailto:|[/#.]).*\n?"#
        if md.range(of: places, options: .regularExpression) != nil {
            md = md.replacingOccurrences(of: places, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"!?\[([^\]]+)\]\[[^\]]*\]"#, with: "$1", options: .regularExpression)
        }
        let rules: [(String, String)] = [
            (#"\A---[ \t]*\n(?:[\w-]+:.*\n|[ \t]+.*\n)+---[ \t]*(?:\n|\z)"#, ""),   // title: … at the top of a notes file
            (#"(?m)^\[\^[^\]]+\]:.*\n?"#, ""), (#"\[\^[^\]]+\]"#, ""),      // [^1] footnotes
            (#"(?m)^[ \t]*(?:```|~~~).*\n?"#, ""),                          // ``` around code
            (#"(?<=\S)\n=+[ \t]*(?=\n|\z)"#, ""),                          // a heading underlined with ====
            (#"(?i)<br[ \t]*/?>"#, "\n"),
            (#"<((?:https?://|mailto:)[^>\s]+)>"#, "$1"),                   // <https://…>
            (#"(?i)</?(?:a|b|i|u|s|em|strong|sub|sup|kbd|mark|small|span|div|p|center|img|font|details|summary|h[1-6])(?:\s[^>]*)?/?>"#, ""),
            (#"(?s)<!--.*?-->"#, ""),                                       // <!-- comment -->
            (#"(?m)^([ \t]*(?:[-*+][ \t]+)?)\[[ xX]\][ \t]+"#, "$1"),       // - [ ] task
            (#"(?m)^[ \t]*([-*_])([ \t]*\1){2,}[ \t]*$"#, ""),          // --- *** ___
            (#"(?m)^[ \t]{0,3}#{1,6}[ \t]+(.*?)[ \t#]*$"#, "$1"),        // # Heading ##
            (#"(?m)^([ \t]*)(?:[-*+]|\d{1,2}[.)])[ \t]+"#, "$1"),        // - item, 1. item (not "1999. That year…")
            (#"(?m)^[ \t]*>[ \t]?"#, ""),                                  // > quote
            (#"!?\[([^\]]*)\]\([^)]*\)"#, "$1"),                         // [text](url)
            (#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#, "$2"),                   // **bold**
            (#"(?<![*\w])\*(?=\S)(.+?)(?<=\S)\*(?![*\w])"#, "$1"),        // *italic*
            (#"(?<![_\p{L}\p{N}])_(?=\S)([^_\n]+?)(?<=\S)_(?![_\p{L}\p{N}])"#, "$1"),   // _italic_, not snake_case
            (#"~~(?=\S)(.+?)(?<=\S)~~"#, "$1"),                            // ~~struck~~
            (#"`([^`]*)`"#, "$1"),                                          // `code`
        ]
        let plain = withoutEntities(rules.reduce(md) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) })
        return kept.enumerated().reduce(plain) { $0.replacingOccurrences(of: stand($1.offset), with: String($1.element)) }
    }

    /// Reads plain text, Markdown, RTF and Word files as plain text.
    static func readText(_ url: URL) -> String? {
        let url = resolvedAlias(url)
        let ext = url.pathExtension.lowercased()
        if ext == "pptx" { return pptxNotes(url) }
        if ["txt", "md", "markdown", "text"].contains(ext) || ext.isEmpty {
            let text = decode(url)
            return ["md", "markdown"].contains(ext) ? text.map(plainMarkdown) : text
        }
        if ext == "srt" || ext == "vtt" { return subtitleText(url) }
        var opts: [NSAttributedString.DocumentReadingOptionKey: Any] = [:]
        if ext == "pdf" { return pdfText(url) }
        switch ext {
        case "docx": opts[.documentType] = NSAttributedString.DocumentType.officeOpenXML
        case "doc": opts[.documentType] = NSAttributedString.DocumentType.docFormat
        case "odt": opts[.documentType] = NSAttributedString.DocumentType.openDocument
        case "rtf": opts[.documentType] = NSAttributedString.DocumentType.rtf
        case "rtfd": opts[.documentType] = NSAttributedString.DocumentType.rtfd
        default: break
        }
        guard let text = readOther(url, options: opts) else { return nil }
        return paragraphsAsSections(text)
    }

    /// Word and RTF separate paragraphs with one line break, where a script separates
    /// sections with a blank line: give every paragraph its own blank line.
    static func paragraphsAsSections(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\u{FFFC}", with: "")   // where a picture stood
            // a list item comes as "\t•\tTime" or "\t1.\tTime"; only the words are read
            .replacingOccurrences(of: #"(?m)^[ ]*\t+(?:[•◦▪■○●‣⁃·\-–—*]|\d{1,3}[.)]?|[A-Za-z][.)])\t"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\n", with: "\n\n")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
    }

    /// UTF-8, then UTF-16 or anything else with a byte-order mark, then GB18030
    /// (Chinese text saved on Windows), and Latin-1 last, which never fails.
    static func decode(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let s = String(data: data, encoding: .utf8) { return s }
        var used: String.Encoding = .utf8
        if let s = try? String(contentsOf: url, usedEncoding: &used) { return s }
        if let s = detectedText(data) { return s }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let s = String(data: data, encoding: gb) { return s }
        return String(data: data, encoding: .isoLatin1)
    }

    /// Files the last import left out, for `importAndReport`.
    var skippedImports: [URL] = []

    /// Adds each file as a new script; returns how many could be read.
    @discardableResult
    func importFiles(_ urls: [URL], into folder: String = "") -> Int {
        flush()
        guard !keepsUnsaved() else { return 0 }
        var last: String?
        var made = 0
        for u in urls {
            let access = u.startAccessingSecurityScopedResource()
            defer { if access { u.stopAccessingSecurityScopedResource() } }
            if folder.isEmpty, let inside = Self.filesInside(u) {
                let id = importFolder(u.lastPathComponent, inside)
                if let id { last = id.last; made += id.made } else { skippedImports.append(u) }
                continue
            }
            guard Self.looksImportable(u), let text = Self.readText(u), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { skippedImports.append(u); continue }
            last = create(text: text, in: folder)
            made += 1
        }
        if let last { select(last) }
        return made
    }

    /// The files in a folder, by name; nil for anything that is not a folder (an .rtfd is a document).
    private static func filesInside(_ url: URL) -> [URL]? {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey]
        guard let v = try? url.resourceValues(forKeys: keys), v.isDirectory == true, v.isPackage != true, url.pathExtension.lowercased() != "rtfd" else { return nil }
        let all = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        return all.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// A folder of files becomes a folder of scripts; nil when none of them could be read. What lies
    /// beside the scripts in it (pictures, more folders) is not mentioned; a document that could not be read is.
    private func importFolder(_ name: String, _ files: [URL]) -> (made: Int, last: String)? {
        let texts = files.compactMap { f -> String? in
            if Self.looksImportable(f), let text = Self.readText(f), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
            if let type = UTType(filenameExtension: f.pathExtension), Self.importTypes.contains(where: type.conforms) { skippedImports.append(f) }
            return nil
        }
        guard !texts.isEmpty else { return nil }
        let folder = folders.first { $0.compare(name, options: .caseInsensitive) == .orderedSame } ?? name
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent(folder, isDirectory: true), withIntermediateDirectories: true)
        let ids = texts.reversed().map { create(text: $0, in: folder) }   // the newest stands first in the list
        return (ids.count, ids[ids.count - 1])
    }

    func importWithPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.importTypes
        panel.allowsMultipleSelection = true
        panel.message = "Choose text, Markdown, Word, PDF, PowerPoint (its notes), subtitle or web page files to add as scripts."
        panel.prompt = "Import"
        if panel.runModal() == .OK { importAndReport(panel.urls) }
    }

    /// Keeps a copy of a text as its own script without switching to it.
    func saveCopy(text: String, folder: String) {
        _ = create(text: text, in: folder)
    }

    @discardableResult
    func create(text: String = "", in folder: String = "") -> String {
        let id = folder.isEmpty ? UUID().uuidString : folder + "/" + UUID().uuidString
        if let problem = Self.save(text, to: url(id)) { saveProblem = problem }   // a new, imported or copied script
        reload()
        return id
    }

    func newScript(in folder: String = "") {
        flush()
        guard !keepsUnsaved() else { return }
        if let selected, model.script.isEmpty { move(selected, to: folder); return }   // the open one is still new
        select(create(in: folder))
    }

    var selectedFolder: String { docs.first { $0.id == selected }?.folder ?? "" }

    func duplicate(_ id: String) {
        guard !keepsUnsaved() else { return }   // it saves any pending edit first
        flush()
        let text = Self.decode(url(id)) ?? ""
        select(create(text: text, in: docs.first { $0.id == id }?.folder ?? ""))
    }

    func select(_ id: String) {
        guard id != selected || model.script.isEmpty else { return }
        flush()
        guard !keepsUnsaved() else { return }
        if let selected { places[selected] = model.place }
        selected = id
        UserDefaults.standard.set(id, forKey: "selectedScript")
        loading = true
        model.script = Self.decode(url(id)) ?? ""   // not only UTF-8, or an edit would save over it as empty
        if let place = places[id] { model.go(to: place) } else { model.restart() }
        loading = false
    }

    /// Moves the script to the Trash. If it was the last one, a fresh empty script takes its place.
    /// Moves a file to the Trash; the self-test swaps in one that fails, so it never reaches the real Trash.
    var trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    /// A script's title as a name the disk takes, without an extension.
    static func fileName(for text: String) -> String {
        let name = title(of: text).replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression)
            .replacingOccurrences(of: #"^\.+"#, with: "", options: .regularExpression)
        return name.isEmpty ? "Script" : name
    }

    var exportName: String { Self.fileName(for: model.script) + ".txt" }

    /// Writes the open script to a file of your own; nil when it worked, otherwise what went wrong.
    func export(to url: URL) -> String? { Self.save(model.script, to: url) }

    func exportWithPanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = exportName
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let url = panel.url, let problem = export(to: url) else { return }
        let alert = NSAlert()
        alert.messageText = "The script could not be exported"
        alert.informativeText = problem
        alert.runModal()
    }

    /// The library's own files have a code for a name; in the Trash the script's title says which one it is.
    private func trashNamed(_ file: URL) -> Bool {
        let fm = FileManager.default, old = file.deletingPathExtension().lastPathComponent
        guard UUID(uuidString: old) != nil, let text = Self.decode(file) else { return (try? trash(file)) != nil }
        let title = Self.fileName(for: text)
        let folder = file.deletingLastPathComponent()
        let name = Self.freeID(title, in: "") { fm.fileExists(atPath: folder.appendingPathComponent($0 + ".txt").path) }
        let named = folder.appendingPathComponent(name + ".txt")
        guard (try? fm.moveItem(at: file, to: named)) != nil else { return (try? trash(file)) != nil }
        if (try? trash(named)) != nil { return true }
        try? fm.moveItem(at: named, to: file)   // it stays in the library, under its own name
        return false
    }

    func delete(_ id: String) {
        // If it can't go to the Trash (a locked file, no permission), it stays open with its
        // last edits still to be saved, rather than being left behind without them.
        let file = url(id)
        if FileManager.default.fileExists(atPath: file.path) {   // already gone (removed in Finder): just drop it
            guard trashNamed(file) else { return }
        }
        if id == selected { saveWork?.cancel() }
        // the one that takes its place in the list opens, or the one above it
        let list = docs.filter { [folder = docs.first { $0.id == id }?.folder] in $0.folder == folder }.map(\.id)
        let i = list.firstIndex(of: id)
        let near = i.flatMap { $0 + 1 < list.count ? list[$0 + 1] : $0 > 0 ? list[$0 - 1] : nil }
        reload()
        if id == selected {
            selected = nil
            if docs.isEmpty { select(create()) } else { select(docs.first { $0.id == near }?.id ?? docs[0].id) }
        }
    }

    private func scriptChanged(_ text: String) {
        guard !loading, let id = selected else { return }
        if let i = docs.firstIndex(where: { $0.id == id }) {
            docs[i].title = Self.title(of: text)
            docs[i].words = Self.wordCount(text)
            docs[i].text = text
        }
        saveWork?.cancel()
        let target = url(id)
        let w = DispatchWorkItem { [weak self] in
            let problem = Self.save(text, to: target)
            guard let self else { return }
            self.unsaved = problem.map { (id, $0) }
            if problem == nil { self.saveProblem = nil } else if self.saveProblem == nil { self.saveProblem = problem }
            if problem == nil, let i = self.docs.firstIndex(where: { $0.id == id }) { self.docs[i].modified = Date() }
        }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard !w.isCancelled else { return }
            w.perform()
            w.cancel()   // it has run: a later flush() must not write this older text again
        }
    }

    /// True when the open script's words exist only on screen, so it must stay open: switching would throw
    /// them away. Saving is tried once more first; the warning comes back when it still fails.
    private func keepsUnsaved() -> Bool {
        flush()
        guard let u = unsaved, u.id == selected, FileManager.default.fileExists(atPath: url(u.id).path) else { return false }
        if Self.save(model.script, to: url(u.id)) == nil { unsaved = nil; saveProblem = nil; return false }
        if (try? String(contentsOf: url(u.id), encoding: .utf8)) == model.script { unsaved = nil; return false }   // nothing to lose
        saveProblem = u.problem
        return true
    }

    /// Writes a script; nil when it worked, otherwise what went wrong, in words.
    static func save(_ text: String, to url: URL) -> String? {
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return nil
        } catch {
            return (error as NSError).localizedFailureReason ?? error.localizedDescription
        }
    }

    /// Writes any pending edit now (before switching scripts or quitting).
    func flush() {
        guard let w = saveWork, !w.isCancelled else { return }
        w.perform()
        w.cancel()
        saveWork = nil
    }
}
