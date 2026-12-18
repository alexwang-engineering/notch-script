import Foundation

extension ScriptLibrary {
    /// Self-test: once an edit has been saved, a later flush (switching scripts, quitting)
    /// does not write that older text again over a change made in another editor.
    static func checkAutosaveOnce() -> Bool {
        let chosenBefore = UserDefaults.standard.string(forKey: "selectedScript")
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ns-autosave-\(UUID().uuidString)", isDirectory: true)
        defer { UserDefaults.standard.set(chosenBefore, forKey: "selectedScript"); try? fm.removeItem(at: folder) }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Talk.txt")
        try? "First draft".write(to: file, atomically: true, encoding: .utf8)
        let model = Prompter(loadFromDisk: false)
        let lib = ScriptLibrary(model: model, directory: folder)
        model.script = "Typed in NotchScript"
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))   // the autosave runs
        let saved = (try? String(contentsOf: file, encoding: .utf8)) == "Typed in NotchScript"
        try? "Changed in another editor".write(to: file, atomically: true, encoding: .utf8)
        lib.flush()
        return saved && (try? String(contentsOf: file, encoding: .utf8)) == "Changed in another editor"
    }
}
