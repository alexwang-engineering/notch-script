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

    private let dir: URL
    private let model: Prompter
    private var bag = Set<AnyCancellable>()
    private var saveWork: DispatchWorkItem?
    private var loading = false

    init(model: Prompter, directory: URL? = nil) {
        self.model = model
        dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchScript/Scripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        reload()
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
    }

    /// The open script as it was on disk when you left NotchScript.
    private var textOnLeaving: String?

    private func noteTextOnDisk() {
        flush()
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

    private func url(_ id: String) -> URL { dir.appendingPathComponent(id + ".txt") }

    static func title(of text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        guard !line.isEmpty else { return "Untitled script" }
        return line.count > 48 ? String(line.prefix(47)) + "…" : line
    }

    private static func wordCount(_ text: String) -> Int {
        var n = 0
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]) { _, _, _, _ in n += 1 }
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
            let text = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let base = f.deletingPathExtension().lastPathComponent
            return ScriptDoc(id: folder.isEmpty ? base : folder + "/" + base, folder: folder,
                             title: Self.title(of: text), words: Self.wordCount(text), modified: date)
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
        guard !new.isEmpty, new != old, !folders.contains(new) else { return }
        flush()
        try? FileManager.default.moveItem(at: dir.appendingPathComponent(old, isDirectory: true), to: dir.appendingPathComponent(new, isDirectory: true))
        if let sel = selected, sel.hasPrefix(old + "/") { selected = new + "/" + sel.dropFirst(old.count + 1) }
        reload()
    }

    /// Removes a folder; its scripts move to the top level, so nothing is lost.
    func removeFolder(_ name: String) {
        flush()
        for d in docs where d.folder == name { move(d.id, to: "") }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(name, isDirectory: true))
        reload()
    }

    func move(_ id: String, to folder: String) {
        flush()
        let base = (id as NSString).lastPathComponent
        let newID = folder.isEmpty ? base : folder + "/" + base
        guard newID != id else { return }
        try? FileManager.default.moveItem(at: url(id), to: url(newID))
        if selected == id { selected = newID; UserDefaults.standard.set(newID, forKey: "selectedScript") }
        reload()
    }

    // MARK: import

    static let importTypes: [UTType] = [.plainText, .utf8PlainText, .rtf, .rtfd,
                                        UTType(filenameExtension: "md") ?? .plainText,
                                        UTType(filenameExtension: "docx") ?? .data]

    /// Reads plain text, Markdown, RTF and Word files as plain text.
    static func readText(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        if ["txt", "md", "markdown", "text"].contains(ext) || ext.isEmpty {
            return (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1))
        }
        var opts: [NSAttributedString.DocumentReadingOptionKey: Any] = [:]
        switch ext {
        case "docx": opts[.documentType] = NSAttributedString.DocumentType.officeOpenXML
        case "doc": opts[.documentType] = NSAttributedString.DocumentType.docFormat
        case "rtf": opts[.documentType] = NSAttributedString.DocumentType.rtf
        case "rtfd": opts[.documentType] = NSAttributedString.DocumentType.rtfd
        default: break
        }
        return (try? NSAttributedString(url: url, options: opts, documentAttributes: nil))?.string
    }

    /// Adds each file as a new script; returns how many could be read.
    @discardableResult
    func importFiles(_ urls: [URL], into folder: String = "") -> Int {
        flush()
        var last: String?
        for u in urls {
            let access = u.startAccessingSecurityScopedResource()
            defer { if access { u.stopAccessingSecurityScopedResource() } }
            guard let text = Self.readText(u), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            last = create(text: text, in: folder)
        }
        if let last { select(last) }
        return last == nil ? 0 : urls.count
    }

    func importWithPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.importTypes
        panel.allowsMultipleSelection = true
        panel.message = "Choose text, Markdown, RTF or Word files to add as scripts."
        panel.prompt = "Import"
        if panel.runModal() == .OK { importFiles(panel.urls) }
    }

    /// Keeps a copy of a text as its own script without switching to it.
    func saveCopy(text: String, folder: String) {
        _ = create(text: text, in: folder)
    }

    @discardableResult
    func create(text: String = "", in folder: String = "") -> String {
        let id = folder.isEmpty ? UUID().uuidString : folder + "/" + UUID().uuidString
        try? text.write(to: url(id), atomically: true, encoding: .utf8)
        reload()
        return id
    }

    func newScript(in folder: String = "") {
        flush()
        select(create(in: folder))
    }

    var selectedFolder: String { docs.first { $0.id == selected }?.folder ?? "" }

    func duplicate(_ id: String) {
        flush()
        let text = (try? String(contentsOf: url(id), encoding: .utf8)) ?? ""
        select(create(text: text, in: docs.first { $0.id == id }?.folder ?? ""))
    }

    func select(_ id: String) {
        guard id != selected || model.script.isEmpty else { return }
        flush()
        selected = id
        UserDefaults.standard.set(id, forKey: "selectedScript")
        loading = true
        model.script = (try? String(contentsOf: url(id), encoding: .utf8)) ?? ""
        model.restart()
        loading = false
    }

    /// Moves the script to the Trash. If it was the last one, a fresh empty script takes its place.
    func delete(_ id: String) {
        if id == selected { saveWork?.cancel() }
        try? FileManager.default.trashItem(at: url(id), resultingItemURL: nil)
        reload()
        if id == selected {
            selected = nil
            if docs.isEmpty { select(create()) } else { select(docs[0].id) }
        }
    }

    private func scriptChanged(_ text: String) {
        guard !loading, let id = selected else { return }
        if let i = docs.firstIndex(where: { $0.id == id }) {
            docs[i].title = Self.title(of: text)
            docs[i].words = Self.wordCount(text)
        }
        saveWork?.cancel()
        let target = url(id)
        let w = DispatchWorkItem { [weak self] in
            try? text.write(to: target, atomically: true, encoding: .utf8)
            if let self, let i = self.docs.firstIndex(where: { $0.id == id }) { self.docs[i].modified = Date() }
        }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }

    /// Writes any pending edit now (before switching scripts or quitting).
    func flush() {
        guard let w = saveWork, !w.isCancelled else { return }
        w.perform()
        w.cancel()
        saveWork = nil
    }
}
