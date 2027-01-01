import AppKit
import PDFKit

extension ScriptLibrary {
    /// Imports, then says which files were left out and why, instead of seeming to do nothing.
    func importAndReport(_ urls: [URL]) {
        skippedImports = []
        importFiles(urls)
        guard let message = Self.skippedMessage(skippedImports) else { return }
        let alert = NSAlert()
        alert.messageText = message.title
        alert.informativeText = message.detail
        alert.runModal()
    }

    /// The usual reason a file of this kind gives no text, so it is clear what to do about it.
    private static func whyUnreadable(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "pptx": return "No speaker notes were found in it."
        case "pdf":
            guard let pdf = PDFDocument(url: url) else { break }
            return pdf.isLocked ? "It is locked with a password." : "Its pages are pictures, without text."
        default: break
        }
        return "No text could be read from it."
    }

    /// nil when nothing was left out.
    static func skippedMessage(_ skipped: [URL]) -> (title: String, detail: String)? {
        guard let first = skipped.first else { return nil }
        let title = skipped.count == 1 ? "“\(first.lastPathComponent)” wasn’t imported" : "\(skipped.count) files weren’t imported"
        let longest = 8   // a hundred names would push the OK button off the screen
        var lines = skipped.prefix(longest).map { url in
            let reason = isTooLarge(url) ? "It is larger than 5 MB." : whyUnreadable(url)
            return skipped.count == 1 ? reason : "\(url.lastPathComponent): \(reason)"
        }
        if skipped.count > longest { lines.append("And \(skipped.count - longest) more.") }
        return (title, lines.joined(separator: "\n"))
    }

    /// Self-test: one good, one empty and one large file. The good one is added, the others are named with their reason.
    static func checkSkippedImports() -> Bool {
        let chosenBefore = UserDefaults.standard.string(forKey: "selectedScript")
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ns-skipped-\(UUID().uuidString)", isDirectory: true)
        let scripts = dir.appendingPathComponent("library", isDirectory: true)
        defer { UserDefaults.standard.set(chosenBefore, forKey: "selectedScript"); try? fm.removeItem(at: dir) }
        try? fm.createDirectory(at: scripts, withIntermediateDirectories: true)
        func file(_ name: String, _ data: Data) -> URL { let u = dir.appendingPathComponent(name); try? data.write(to: u); return u }
        let good = file("good.txt", Data("Hello there".utf8))
        let empty = file("空.txt", Data())
        let large = file("large.txt", Data(repeating: 0x61, count: largestImport + 1))
        let library = ScriptLibrary(model: Prompter(loadFromDisk: false), directory: scripts)
        let added = library.importFiles([good, empty, large])
        let both = skippedMessage(library.skippedImports)
        return added == 1 && both?.title == "2 files weren’t imported"
            && both?.detail == "空.txt: No text could be read from it.\nlarge.txt: It is larger than 5 MB."
            && skippedMessage([large])?.detail == "It is larger than 5 MB."
            && skippedMessage([]) == nil
    }
}
