import Foundation

extension ScriptLibrary {
    /// The file a Finder alias or symbolic link points to; any other URL as it is.
    /// A dropped alias ("Talk.txt alias") used to become a script of the alias file's own bytes.
    static func resolvedAlias(_ url: URL) -> URL {
        guard let values = try? url.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey]),
              values.isAliasFile == true || values.isSymbolicLink == true,
              let target = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]) else { return url }
        return target
    }
}

extension SelfTest {
    /// A Finder alias to a text file imports as the file's words.
    static func checkImportAlias() -> String {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ns-alias-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Talk.txt")
        try? "Good evening everyone.".write(to: file, atomically: true, encoding: .utf8)
        let alias = dir.appendingPathComponent("Talk.txt alias")
        guard let bookmark = try? file.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil),
              (try? URL.writeBookmarkData(bookmark, to: alias)) != nil else { return "no alias" }
        return String((ScriptLibrary.readText(alias) ?? "nil").prefix(40))
    }
}
