import Foundation

extension ScriptLibrary {
    /// Self-test: a script that can't be moved to the Trash keeps its last edits and stays open.
    /// Its folder is made read-only, so nothing reaches the Trash.
    static func checkDeleteFailKeepsEdits() -> Bool {
        let chosenBefore = UserDefaults.standard.string(forKey: "selectedScript")
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ns-delete-\(UUID().uuidString)", isDirectory: true)
        defer {
            UserDefaults.standard.set(chosenBefore, forKey: "selectedScript")
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? fm.removeItem(at: folder)
        }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? "Talk".write(to: folder.appendingPathComponent("Talk.txt"), atomically: true, encoding: .utf8)
        let model = Prompter(loadFromDisk: false)
        let lib = ScriptLibrary(model: model, directory: folder)
        model.script = "Talk, with the last words typed"
        try? fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        lib.delete("Talk")
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        lib.flush()
        let saved = try? String(contentsOf: folder.appendingPathComponent("Talk.txt"), encoding: .utf8)
        return saved == "Talk, with the last words typed" && lib.selected == "Talk"
    }
}
