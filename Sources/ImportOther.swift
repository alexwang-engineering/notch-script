import AppKit
import UniformTypeIdentifiers

extension ScriptLibrary {
    /// Files of other kinds. A picture, program or archive dropped on the library used to become a
    /// script of junk characters, and a UTF-8 web page without a charset tag came in as "ä½ å¥½".
    static func readOther(_ url: URL, options: [NSAttributedString.DocumentReadingOptionKey: Any]) -> String? {
        var opts = options
        if opts[.documentType] == nil {
            let type = UTType(filenameExtension: url.pathExtension.lowercased())
            if type?.conforms(to: .html) == true {
                opts[.documentType] = NSAttributedString.DocumentType.html
                if let data = try? Data(contentsOf: url), String(data: data, encoding: .utf8) != nil,
                   !String(decoding: data.prefix(2048), as: UTF8.self).lowercased().contains("charset") {
                    opts[.characterEncoding] = String.Encoding.utf8.rawValue
                }
            } else if type?.conforms(to: .webArchive) != true {
                // A type macOS knows is not text (a picture, archive, program): skip it. Text, and
                // names macOS has no type for (.fountain, .org), are read like a .txt, with the same
                // encodings (GBK, Big5…), unless the bytes hold zeros, as binary files do.
                if let type, !type.isDynamic, !type.conforms(to: .text) { return nil }
                guard let head = try? FileHandle(forReadingFrom: url).read(upToCount: 4096) else { return nil }
                let utf16 = head.starts(with: [0xFF, 0xFE]) || head.starts(with: [0xFE, 0xFF])
                return !utf16 && head.contains(0) ? nil : decode(url)
            }
        }
        return (try? NSAttributedString(url: url, options: opts, documentAttributes: nil))?.string
    }
}

extension SelfTest {
    /// A picture is not imported; a UTF-8 web page and a CSV come in as their words.
    static func checkImportOther() -> String {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ns-other-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        func read(_ name: String, _ data: Data) -> String {
            let u = dir.appendingPathComponent(name)
            try? data.write(to: u)
            return ScriptLibrary.readText(u)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "nil"
        }
        let png = read("a.png", Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, 0x44, 0x52]))
        let html = read("b.html", Data("<html><body><p>大家好 hello</p></body></html>".utf8))
        let csv = read("c.csv", Data("你好,world".utf8))
        let gbkCSV = read("d.csv", "你好,world".data(using: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))) ?? Data())
        let fountain = read("e.fountain", Data("INT. STAGE - NIGHT".utf8))
        let binary = read("f.fountain", Data([0x00, 0x01, 0x02, 0x41]))
        return [png, html, csv, gbkCSV, fountain, binary].joined(separator: "|")
    }
}
