import Foundation

extension ScriptLibrary {
    /// Self-test: moving a script onto one of the same name keeps both; removing a folder keeps its scripts.
    static func checkSafeMoves() -> String {
        let chosenBefore = UserDefaults.standard.string(forKey: "selectedScript")
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ns-move-\(UUID().uuidString)", isDirectory: true)
        defer { UserDefaults.standard.set(chosenBefore, forKey: "selectedScript"); try? fm.removeItem(at: folder) }
        try? fm.createDirectory(at: folder.appendingPathComponent("Talks"), withIntermediateDirectories: true)
        try? "Top intro".write(to: folder.appendingPathComponent("Intro.txt"), atomically: true, encoding: .utf8)
        try? "Talks intro".write(to: folder.appendingPathComponent("Talks/Intro.txt"), atomically: true, encoding: .utf8)
        try? "Talks outro".write(to: folder.appendingPathComponent("Talks/Outro.txt"), atomically: true, encoding: .utf8)
        let lib = ScriptLibrary(model: Prompter(loadFromDisk: false), directory: folder)
        lib.move("Talks/Intro", to: "")
        let read = { (name: String) in (try? String(contentsOf: folder.appendingPathComponent(name + ".txt"), encoding: .utf8)) ?? "-" }
        let moved = read("Intro") == "Top intro" && read("Intro 2") == "Talks intro"
        try? "Talks intro again".write(to: folder.appendingPathComponent("Talks/Intro.txt"), atomically: true, encoding: .utf8)
        lib.reload()
        lib.removeFolder("Talks")
        let removed = read("Intro 3") == "Talks intro again" && read("Outro") == "Talks outro"
            && !fm.fileExists(atPath: folder.appendingPathComponent("Talks").path) && !lib.folders.contains("Talks")
        return "\(moved),\(removed),\(ScriptLibrary.freeID("A", in: "F") { $0 == "F/A" }),\(checkDeleteFailKeepsEdits())"
    }
}
