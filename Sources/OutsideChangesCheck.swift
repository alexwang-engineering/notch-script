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
        let lib = ScriptLibrary(model: Prompter(loadFromDisk: false), directory: folder)
        try? "Copied in from Finder".write(to: folder.appendingPathComponent("Closing.txt"), atomically: true, encoding: .utf8)
        let before = lib.docs.contains { $0.id == "Closing" }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        return !before && lib.docs.contains { $0.id == "Closing" }
    }
}
