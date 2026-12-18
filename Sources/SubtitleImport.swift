import Foundation

extension ScriptLibrary {
    /// The spoken lines of a subtitle file (.srt, .vtt), without cue numbers, times or tags.
    /// Read as plain text, a transcript became a script full of "00:00:01,000 --> 00:00:04,000".
    static func subtitleText(_ url: URL) -> String? {
        guard let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { return nil }
        return subtitleLines(raw)
    }

    static func subtitleLines(_ raw: String) -> String? {
        var blocks: [[String]] = [[]]
        for line in raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: CharacterSet.whitespaces.union(["\u{FEFF}"]))
            if text.isEmpty { if !(blocks.last?.isEmpty ?? true) { blocks.append([]) } } else { blocks[blocks.count - 1].append(text) }
        }
        let paragraphs: [String] = blocks.compactMap { block in
            guard let first = block.first, !["WEBVTT", "NOTE", "STYLE", "REGION"].contains(where: first.hasPrefix) else { return nil }
            // Everything up to the timing line is the cue's number or name.
            let spoken = block.firstIndex { $0.contains("-->") }.map { Array(block[(block.index(after: $0))...]) } ?? block
            let lines = spoken.map {
                $0.replacingOccurrences(of: #"<[^>]*>|\{\\[^}]*\}"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }.filter { !$0.isEmpty }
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
        return [("a.srt", srt), ("b.vtt", vtt)].map { name, text in
            let url = dir.appendingPathComponent(name)
            try? text.write(to: url, atomically: true, encoding: .utf8)
            return ScriptLibrary.readText(url) ?? "nil"
        }.joined(separator: "|")
    }
}
