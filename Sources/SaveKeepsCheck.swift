import Foundation

extension ScriptLibrary {
    /// Switching away from a script whose save failed keeps it open, words and all; once saving works, it switches.
    static func checkSaveKeepsWords() -> String {
        let chosenBefore = UserDefaults.standard.string(forKey: "selectedScript")
        defer { UserDefaults.standard.set(chosenBefore, forKey: "selectedScript") }
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ns-keep-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path); try? fm.removeItem(at: folder) }
        let scratch = Prompter(loadFromDisk: false)
        let lib = ScriptLibrary(model: scratch, directory: folder)
        let other = lib.create(text: "The other script")
        guard let first = lib.selected, first != other else { return "no scripts" }
        try? fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        scratch.script = "Words that could not be saved"
        lib.select(other)
        let kept = lib.selected == first && scratch.script == "Words that could not be saved" && !(lib.saveProblem ?? "").isEmpty
        let count = lib.docs.count
        lib.newScript()
        let noOrphan = lib.docs.count == count && lib.selected == first
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        lib.select(other)   // the folder works again, with no new edit: saved, then switched
        let switched = lib.selected == other && scratch.script == "The other script"
        // undoing back to what is on disk, while saving still fails, leaves nothing to lose
        try? fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        scratch.script = "The other script, edited"
        lib.flush()
        scratch.script = "The other script"
        lib.select(first)
        let undone = lib.selected == first
        return "\(kept),\(noOrphan),\(switched),\(undone)"
    }
}
