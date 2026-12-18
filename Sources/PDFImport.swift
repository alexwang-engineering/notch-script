import AppKit
import PDFKit

extension ScriptLibrary {
    /// The words of a PDF. Read any other way, a dropped PDF became a script of raw PDF bytes.
    static func pdfText(_ url: URL) -> String? {
        guard let text = PDFDocument(url: url)?.string else { return nil }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }
}

extension SelfTest {
    /// A PDF made here, with English and Chinese lines, imports as its words.
    static func checkPDFImport() -> Bool {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ns-pdf-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var box = CGRect(x: 0, y: 0, width: 400, height: 200)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return false }
        ctx.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ("Good evening everyone." as NSString).draw(at: NSPoint(x: 20, y: 150), withAttributes: [.font: NSFont.systemFont(ofSize: 14)])
        ("大家好，今天我们来讲三件事。" as NSString).draw(at: NSPoint(x: 20, y: 110), withAttributes: [.font: NSFont.systemFont(ofSize: 14)])
        NSGraphicsContext.restoreGraphicsState()
        ctx.endPDFPage()
        ctx.closePDF()
        guard let text = ScriptLibrary.readText(url) else { return false }
        return text.contains("Good evening everyone.") && text.contains("大家好") && !text.hasPrefix("%PDF")
    }
}
