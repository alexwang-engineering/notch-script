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
        return listed && movedOn && checkOutsideEdit(lib, model, folder)
    }

    /// The open script edited in another app is taken over; words that are only on screen are kept.
    private static func checkOutsideEdit(_ lib: ScriptLibrary, _ model: Prompter, _ folder: URL) -> Bool {
        func post(_ name: Notification.Name) { NotificationCenter.default.post(name: name, object: NSApp) }
        let file = folder.appendingPathComponent("Closing.txt")
        func onDisk() -> String? { try? String(contentsOf: file, encoding: .utf8) }
        lib.select("Closing")
        post(NSApplication.didResignActiveNotification)
        try? "Edited elsewhere".write(to: file, atomically: true, encoding: .utf8)
        post(NSApplication.didBecomeActiveNotification)
        model.script += ", then here"
        lib.flush()
        let taken = onDisk() == "Edited elsewhere, then here"
        // changed in both places: what is on screen stays
        post(NSApplication.didResignActiveNotification)
        try? "Edited elsewhere again".write(to: file, atomically: true, encoding: .utf8)
        model.script = "Dictated meanwhile"
        post(NSApplication.didBecomeActiveNotification)
        return taken && model.script == "Dictated meanwhile"
    }
}
