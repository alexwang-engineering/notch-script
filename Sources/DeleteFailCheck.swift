import Foundation

extension ScriptLibrary {
    /// Self-test: a script that can't be moved to the Trash keeps its last edits and stays open.
    /// The Trash step is replaced by one that fails, so nothing ever reaches the real Trash.
    static func checkDeleteFailKeepsEdits() -> Bool {
        let chosenBefore = UserDefaults.standard.string(forKey: "selectedScript")
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ns-delete-\(UUID().uuidString)", isDirectory: true)
        defer { UserDefaults.standard.set(chosenBefore, forKey: "selectedScript"); try? fm.removeItem(at: folder) }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? "Talk".write(to: folder.appendingPathComponent("Talk.txt"), atomically: true, encoding: .utf8)
        let model = Prompter(loadFromDisk: false)
        let lib = ScriptLibrary(model: model, directory: folder)
        model.script = "Talk, with the last words typed"
        lib.trash = { _ in throw CocoaError(.fileWriteNoPermission) }
        lib.delete("Talk")
        lib.flush()
        let saved = try? String(contentsOf: folder.appendingPathComponent("Talk.txt"), encoding: .utf8)
        return saved == "Talk, with the last words typed" && lib.selected == "Talk"
    }
}
