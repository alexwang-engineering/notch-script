import Foundation

extension ScriptLibrary {
    /// Self-test: renaming a folder to another folder's name in different case changes nothing,
    /// and a rename that only changes case works.
    static func checkFolderRenameClash() -> String {
        let chosenBefore = UserDefaults.standard.string(forKey: "selectedScript")
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ns-rename-\(UUID().uuidString)", isDirectory: true)
        defer { UserDefaults.standard.set(chosenBefore, forKey: "selectedScript"); try? fm.removeItem(at: folder) }
        for name in ["Play", "Work"] { try? fm.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true) }
        try? "Play script".write(to: folder.appendingPathComponent("Play/A.txt"), atomically: true, encoding: .utf8)
        try? "Work script".write(to: folder.appendingPathComponent("Work/A.txt"), atomically: true, encoding: .utf8)
        let lib = ScriptLibrary(model: Prompter(loadFromDisk: false), directory: folder)
        lib.select("Play/A")
        lib.renaming = "Play"; lib.renameText = "work"; lib.commitRename()
        let blocked = lib.selected == "Play/A" && lib.folders == ["Play", "Work"]
        lib.renaming = "Play"; lib.renameText = "play"; lib.commitRename()
        let caseOnly = lib.selected == "play/A" && lib.folders.contains("play")
        return "\(blocked),\(caseOnly)"
    }
}
