import Foundation

extension ScriptLibrary {
    /// The spoken lines of a subtitle file (.srt, .vtt), without cue numbers, times or tags.
    /// Read as plain text, a transcript became a script full of "00:00:01,000 --> 00:00:04,000".
    static func subtitleText(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), let raw = subtitleDecode(data) else { return nil }
        return subtitleLines(raw)
    }

    /// Subtitle files are often saved as UTF-16 or GBK (Chinese subtitles from Windows), not UTF-8.
    static func subtitleDecode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        if let text = String(data: data, encoding: .utf8) { return text }
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        return String(data: data, encoding: gb18030) ?? String(data: data, encoding: .isoLatin1)
    }

    static func subtitleLines(_ raw: String) -> String? {
        var blocks: [[String]] = [[]]
        for line in raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: CharacterSet.whitespaces.union(["\u{FEFF}"]))
            if text.isEmpty { if !(blocks.last?.isEmpty ?? true) { blocks.append([]) } } else { blocks[blocks.count - 1].append(text) }
        }
        var previous: [String] = []
        let rolling = raw.hasPrefix("WEBVTT") || raw.hasPrefix("\u{FEFF}WEBVTT")
        let paragraphs: [String] = blocks.compactMap { block in
            guard let first = block.first, !["WEBVTT", "NOTE", "STYLE", "REGION"].contains(where: first.hasPrefix) else { return nil }
            // Everything up to the timing line is the cue's number or name.
            let spoken = block.firstIndex { $0.contains("-->") }.map { Array(block[(block.index(after: $0))...]) } ?? block
            let cleaned = spoken.map {
                $0.replacingOccurrences(of: #"<[^>]*>|\{\\[^}]*\}"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }.filter { !$0.isEmpty }
            // Rolling WebVTT captions (YouTube) repeat the previous cue's line before the new one.
            let lines = rolling ? cleaned.filter { !previous.contains($0) } : cleaned
            previous = cleaned
            guard var joined = lines.first else { return nil }
            for line in lines.dropFirst() {
                // No space between lines of Chinese or Japanese.
                let cjk = joined.last.map(isCJKText) == true || line.first.map(isCJKText) == true
                joined += (cjk ? "" : " ") + line
            }
            return joined
        }
        return paragraphs.isEmpty ? nil : paragraphs.joined(separator: "\n\n")
    }

    private static func isCJKText(_ c: Character) -> Bool {
        guard let u = c.unicodeScalars.first?.value else { return false }
        return ScriptParser.isCJK(c) || (0x3000...0x303F).contains(u) || (0xFF00...0xFFEF).contains(u)
    }
}

extension SelfTest {
    static func checkSubtitleImport() -> String {
        let srt = "\u{FEFF}1\r\n00:00:01,000 --> 00:00:03,000\r\n<i>Good evening</i> everyone.\r\n\r\n2\r\n00:00:04,000 --> 00:00:06,000\r\n{\\an8}大家好，\r\n今天讲三件事。\r\n"
        let vtt = "WEBVTT\n\nNOTE made by hand\n\nintro\n00:01.000 --> 00:02.000 align:start\n<v Bob>Hello there</v>\n"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ns-subs-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let gbk = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let chinese = "1\r\n00:00:01,000 --> 00:00:02,000\r\n你好，世界。\r\n"
        let rollingVTT = "WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nwe are going\n\n00:00:02.000 --> 00:00:03.000\nwe are going\nto talk today\n"
        let files: [(String, String, String.Encoding)] = [("a.srt", srt, .utf8), ("b.vtt", vtt, .utf8), ("c.srt", chinese, gbk),
                                                         ("d.srt", chinese, .utf16), ("e.vtt", rollingVTT, .utf8)]
        return files.map { name, text, encoding in
            let url = dir.appendingPathComponent(name)
            try? text.write(to: url, atomically: true, encoding: encoding)
            return ScriptLibrary.readText(url) ?? "nil"
        }.joined(separator: "|")
    }
}
