import Foundation

extension ScriptLibrary {
    /// Larger than any script: a file this big is not one, and reading it would hold up the app.
    static let largestImport = 5_000_000

    /// A PowerPoint deck is big because of its pictures; only its speaker notes are read (#54).
    static func isTooLarge(_ url: URL) -> Bool {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return url.pathExtension.lowercased() != "pptx" && size > largestImport
    }

    /// False for a folder, a file too large to be a script, or a picture or archive renamed to .txt,
    /// which would otherwise come in as a script of junk.
    static func looksImportable(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
        guard !isTooLarge(url) else { return false }
        // An .rtfd is a folder on disk, and the only one that is a document.
        guard ext == "rtfd" || values?.isDirectory != true else { return false }
        guard ["txt", "md", "markdown", "text", ""].contains(ext) else { return true }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 4096)) ?? Data()
        let utf16 = head.starts(with: [0xFF, 0xFE]) || head.starts(with: [0xFE, 0xFF])
        return utf16 || !head.contains(0)   // text has no zero bytes, except UTF-16
    }

    static func checkLooksImportable() -> String {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ns-import-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        func file(_ name: String, _ data: Data) -> URL { let u = dir.appendingPathComponent(name); try? data.write(to: u); return u }
        let text = looksImportable(file("a.txt", Data("Hello there".utf8)))
        let utf16 = looksImportable(file("b.txt", "Hello".data(using: .utf16)!))   // with its byte-order mark
        let png = looksImportable(file("c.txt", Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D])))
        let big = looksImportable(file("d.txt", Data(repeating: 0x61, count: largestImport + 1)))
        let folder = looksImportable(dir)
        let bigDeck = looksImportable(file("e.pptx", Data(repeating: 0x61, count: largestImport + 1)))
        let bigDoc = looksImportable(file("f.docx", Data(repeating: 0x61, count: largestImport + 1)))
        let rtfd = dir.appendingPathComponent("g.rtfd", isDirectory: true)
        try? fm.createDirectory(at: rtfd, withIntermediateDirectories: true)
        return "\(text),\(utf16),\(png),\(big),\(folder),\(bigDeck),\(bigDoc),\(looksImportable(rtfd)),\(checkSkippedImports())"
    }
}
