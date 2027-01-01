import AppKit
import NaturalLanguage
import PDFKit

extension ScriptLibrary {
    /// The words of a PDF. Read any other way, a dropped PDF became a script of raw PDF bytes.
    static func pdfText(_ url: URL) -> String? {
        guard let text = PDFDocument(url: url)?.string,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return unwrapped(standardCJK(text))
    }

    /// PDFs made with Chinese fonts such as PingFang often give some characters back as look-alike
    /// radicals ("⼤" U+2F24 for "大", "⼯" for "工"). They look right but are other characters,
    /// so speech never matches them. Those, and half-width "｡", become the usual characters.
    static func standardCJK(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x2E80...0x2EFF, 0x2F00...0x2FDF, 0xFF61...0xFF64:
                out.append(contentsOf: String(scalar).precomposedStringWithCompatibilityMapping.unicodeScalars)
            default:
                out.append(scalar)
            }
        }
        return String(out)
    }

    /// A PDF breaks every printed line, mid-sentence. Lines are joined back into paragraphs, and a
    /// paragraph ends at a short line (under three quarters of a full one), as a paragraph's last line
    /// usually is. Paragraphs are separated by a blank line, so they become sections.
    static func unwrapped(_ text: String) -> String {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        func width(_ line: String) -> Int { line.reduce(0) { $0 + (isWide($1) ? 2 : 1) } }
        let widths = lines.filter { !$0.isEmpty }.map(width).sorted()
        guard !widths.isEmpty else { return text }
        let full = widths[(widths.count - 1) * 9 / 10]
        let language = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue   // else any language's word would do
        var paragraphs: [String] = [], current = ""
        for line in lines {
            if line.isEmpty {
                if !current.isEmpty { paragraphs.append(current); current = "" }
                continue
            }
            if let whole = withoutHyphen(current, line, language) {
                current = whole
            } else if let last = current.last, let first = line.first {
                current += (isWide(last) || isWide(first) ? "" : " ") + line
            } else { current = line }
            if width(line) * 4 < full * 3 { paragraphs.append(current); current = "" }
        }
        if !current.isEmpty { paragraphs.append(current) }
        return paragraphs.joined(separator: "\n\n")
    }

    /// "presen-" and "tation …" as "presentation …"; "well-" and "known …" keep their hyphen. nil when no word is divided.
    private static func withoutHyphen(_ text: String, _ next: String, _ language: String?) -> String? {
        guard let mark = text.last, mark == "-" || mark == "\u{2010}" || mark == "\u{AD}", next.first?.isLowercase == true else { return nil }
        let front = text.dropLast()
        let head = String(front.reversed().prefix(while: \.isLetter).reversed()), tail = String(next.prefix(while: \.isLetter))
        guard !head.isEmpty else { return nil }
        let known = mark == "\u{AD}" || NSSpellChecker.shared.checkSpelling(of: head + tail, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        return (known ? String(front) : text) + next
    }

    private static func isWide(_ c: Character) -> Bool {
        guard let u = c.unicodeScalars.first?.value else { return false }
        return ScriptParser.isCJK(c) || (0x3000...0x303F).contains(u) || (0xFF00...0xFFEF).contains(u)
    }
}

extension SelfTest {
    /// A PDF made here, with an English paragraph wrapped over several lines and a Chinese one,
    /// imports as two paragraphs with no line breaks inside them.
    static func checkPDFImport() -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ns-pdf-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var box = CGRect(x: 0, y: 0, width: 400, height: 400)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return "no pdf" }
        ctx.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let font: [NSAttributedString.Key: Any] = [.font: NSFont(name: "PingFang SC", size: 14) ?? NSFont.systemFont(ofSize: 14)]
        ("Good evening everyone. Tonight I want to talk about three things that changed how our team works this year." as NSString)
            .draw(in: NSRect(x: 20, y: 250, width: 240, height: 130), withAttributes: font)
        ("大家好，今天我们来讲三件事，这三件事改变了我们团队今年的工作方式。" as NSString)
            .draw(in: NSRect(x: 20, y: 100, width: 240, height: 130), withAttributes: font)
        NSGraphicsContext.restoreGraphicsState()
        ctx.endPDFPage()
        ctx.closePDF()
        return ScriptLibrary.readText(url) ?? "nil"
    }
}
