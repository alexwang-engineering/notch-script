import Foundation

extension Polisher {
    /// Paragraphs split at blank lines of any kind: Windows "\r\n\r\n", old Mac "\r\r", and lines
    /// holding only spaces. Splitting on "\n\n" alone sent a script saved on Windows to Polish as
    /// one piece, however long.
    static func paragraphs(_ text: String) -> [String] {
        var out: [String] = []
        var current: [Substring] = []
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if line.allSatisfy(\.isWhitespace) {
                if !current.isEmpty { out.append(current.joined(separator: "\n")); current = [] }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { out.append(current.joined(separator: "\n")) }
        return out.isEmpty ? [text] : out
    }
}

extension SelfTest {
    /// 250 + 250 words split at a Windows blank line and at a blank line holding spaces: 2 pieces each.
    static func checkPolishLineEndings() -> String {
        let a = String(repeating: "word ", count: 250), b = String(repeating: "more ", count: 250)
        return "\(Polisher.chunks(a + "\r\n\r\n" + b).count),\(Polisher.chunks(a + "\n  \n" + b).count)"
    }
}
