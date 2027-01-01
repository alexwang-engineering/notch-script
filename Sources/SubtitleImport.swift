import Foundation

extension ScriptLibrary {
    /// The spoken lines of a subtitle file (.srt, .vtt), without cue numbers, times or tags.
    /// Read as plain text, a transcript became a script full of "00:00:01,000 --> 00:00:04,000".
    static func subtitleText(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), let raw = subtitleDecode(data) else { return nil }
        return subtitleLines(raw)
    }

    /// "Tom &amp; Ann&nbsp;said &#39;hi&#39;" as the characters meant.
    static func withoutEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let names = ["nbsp": " ", "hellip": "…", "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "copy": "©"]
        return CFXMLCreateStringByUnescapingEntities(nil, text as CFString, names as CFDictionary) as String? ?? text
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
        let cues: [(text: String, start: Double?, end: Double?)] = blocks.compactMap { block in
            guard let first = block.first, !["WEBVTT", "NOTE", "STYLE", "REGION"].contains(where: first.hasPrefix) else { return nil }
            // Everything up to the timing line is the cue's number or name.
            let timing = block.firstIndex { $0.contains("-->") }
            let spoken = timing.map { Array(block[(block.index(after: $0))...]) } ?? block
            let times = timing.map { block[$0].components(separatedBy: "-->").map(cueSeconds) } ?? []
            let cleaned = spoken.map {
                $0.replacingOccurrences(of: #"<[^>]*>|\{\\[^}]*\}"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }.map(withoutEntities).filter { !$0.isEmpty }
            // Rolling WebVTT captions (YouTube) repeat the previous cue's line before the new one.
            let lines = rolling ? cleaned.filter { !previous.contains($0) } : cleaned
            previous = cleaned
            guard var joined = lines.first else { return nil }
            for line in lines.dropFirst() {
                // No space between lines of Chinese or Japanese.
                let cjk = joined.last.map(isCJKText) == true || line.first.map(isCJKText) == true
                joined += (cjk ? "" : " ") + line
            }
            return (joined, times.first ?? nil, times.count > 1 ? times[1] : nil)
        }
        // A sentence often runs over two or three captions: captions join into one paragraph,
        // and a new one starts only after a sentence ends and the speaker pauses.
        var paragraphs: [String] = []
        var previousCue: (text: String, start: Double?, end: Double?)?
        for cue in cues {
            if let last = previousCue, var paragraph = paragraphs.popLast() {
                let sentenceEnded = last.text.last.map { ".!?。！？…\"”".contains($0) } ?? false
                let pause = (cue.start ?? .infinity) - (last.end ?? 0) >= 1.5
                if sentenceEnded && pause {
                    paragraphs += [paragraph, cue.text]
                } else {
                    let cjk = paragraph.last.map(isCJKText) == true && cue.text.first.map(isCJKText) == true
                    paragraph += (cjk ? "" : " ") + cue.text
                    paragraphs.append(paragraph)
                }
            } else {
                paragraphs.append(cue.text)
            }
            previousCue = cue
        }
        return paragraphs.isEmpty ? nil : paragraphs.joined(separator: "\n\n")
    }

    /// "00:01:02,500", "01:02.500" or "1:02:03.000" in seconds, ignoring any cue settings after it.
    private static func cueSeconds(_ text: String) -> Double? {
        guard let stamp = text.trimmingCharacters(in: .whitespaces).split(separator: " ").first else { return nil }
        let parts = stamp.replacingOccurrences(of: ",", with: ".").split(separator: ":").compactMap { Double($0) }
        guard (2...3).contains(parts.count) else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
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
        // a sentence over two captions stays one paragraph; a new one starts after a pause
        let spans = "1\n00:00:01,000 --> 00:00:02,000\nThis sentence runs\n\n2\n00:00:02,100 --> 00:00:03,000\nover two captions.\n\n3\n00:00:06,000 --> 00:00:07,000\nThen a pause.\n"
        let files: [(String, String, String.Encoding)] = [("a.srt", srt, .utf8), ("b.vtt", vtt, .utf8), ("c.srt", chinese, gbk),
                                                         ("d.srt", chinese, .utf16), ("e.vtt", rollingVTT, .utf8), ("f.srt", spans, .utf8)]
        return files.map { name, text, encoding in
            let url = dir.appendingPathComponent(name)
            try? text.write(to: url, atomically: true, encoding: encoding)
            return ScriptLibrary.readText(url) ?? "nil"
        }.joined(separator: "|")
    }
}
