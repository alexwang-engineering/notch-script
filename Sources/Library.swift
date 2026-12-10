import AppKit
import Combine

/// One script in the library: a plain text file in Application Support/NotchScript/Scripts.
struct ScriptDoc: Identifiable, Equatable {
    let id: String                 // file name without extension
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
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        docs = files.filter { $0.pathExtension == "txt" }.map { f in
            let text = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return ScriptDoc(id: f.deletingPathExtension().lastPathComponent, title: Self.title(of: text),
                             words: Self.wordCount(text), modified: date)
        }
        .sorted { $0.modified > $1.modified }
    }

    @discardableResult
    func create(text: String = "") -> String {
        let id = UUID().uuidString
        try? text.write(to: url(id), atomically: true, encoding: .utf8)
        reload()
        return id
    }

    func newScript() {
        flush()
        select(create())
    }

    func duplicate(_ id: String) {
        flush()
        let text = (try? String(contentsOf: url(id), encoding: .utf8)) ?? ""
        select(create(text: text))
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
