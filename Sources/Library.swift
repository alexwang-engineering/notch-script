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
    @Published var saveProblem: String?                // saving fails: said once ("" once seen), nil when it works again
    private var unsaved: (id: String, problem: String)?  // the open script's last save failed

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
        guard !keepsUnsaved() else { return 0 }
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
        if let problem = Self.save(text, to: url(id)) { saveProblem = problem }   // a new, imported or copied script
        reload()
        return id
    }

    func newScript(in folder: String = "") {
        flush()
        guard !keepsUnsaved() else { return }
        select(create(in: folder))
    }

    var selectedFolder: String { docs.first { $0.id == selected }?.folder ?? "" }

    func duplicate(_ id: String) {
        guard !keepsUnsaved() else { return }   // it saves any pending edit first
        flush()
        let text = (try? String(contentsOf: url(id), encoding: .utf8)) ?? ""
        select(create(text: text, in: docs.first { $0.id == id }?.folder ?? ""))
    }

    func select(_ id: String) {
        guard id != selected || model.script.isEmpty else { return }
        flush()
        guard !keepsUnsaved() else { return }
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
            let problem = Self.save(text, to: target)
            guard let self else { return }
            self.unsaved = problem.map { (id, $0) }
            if problem == nil { self.saveProblem = nil } else if self.saveProblem == nil { self.saveProblem = problem }
            if problem == nil, let i = self.docs.firstIndex(where: { $0.id == id }) { self.docs[i].modified = Date() }
        }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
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
