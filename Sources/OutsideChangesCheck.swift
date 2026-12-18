import AppKit

extension ScriptLibrary {
    /// Self-test: a script dropped into the folder in Finder is listed once NotchScript is active again.
    static func checkOutsideChanges() -> Bool {
        let chosenBefore = UserDefaults.standard.string(forKey: "selectedScript")
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ns-outside-\(UUID().uuidString)", isDirectory: true)
        defer { UserDefaults.standard.set(chosenBefore, forKey: "selectedScript"); try? fm.removeItem(at: folder) }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? "Opening".write(to: folder.appendingPathComponent("Opening.txt"), atomically: true, encoding: .utf8)
        let model = Prompter(loadFromDisk: false)
        let lib = ScriptLibrary(model: model, directory: folder)
        try? "Copied in from Finder".write(to: folder.appendingPathComponent("Closing.txt"), atomically: true, encoding: .utf8)
        let before = lib.docs.contains { $0.id == "Closing" }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        let listed = !before && lib.docs.contains { $0.id == "Closing" }
        // the open script renamed in Finder: the library moves on to a script that exists, and does not recreate the old file
        lib.select("Opening")
        try? fm.moveItem(at: folder.appendingPathComponent("Opening.txt"), to: folder.appendingPathComponent("Renamed.txt"))
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        model.script += " and more"
        lib.flush()
        let movedOn = lib.selected != "Opening" && !fm.fileExists(atPath: folder.appendingPathComponent("Opening.txt").path)
        return listed && movedOn
    }
}
