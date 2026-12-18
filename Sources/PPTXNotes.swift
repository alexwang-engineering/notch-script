import Foundation

extension ScriptLibrary {
    /// The speaker notes of a PowerPoint file, one section per slide in slide order.
    /// Read any other way a .pptx became a script of zip bytes.
    static func pptxNotes(_ url: URL) -> String? {
        // One unzip of just the parts needed (no pictures), instead of a process per slide.
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ns-pptx-read-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        unzip(["-qq", "-o", url.path, "ppt/presentation.xml", "ppt/_rels/*", "ppt/slides/_rels/*", "ppt/notesSlides/*.xml", "-d", dir.path])
        func part(_ path: String) -> Data? { try? Data(contentsOf: dir.appendingPathComponent(path)) }
        func targets(_ relsPath: String) -> [String: String] {
            guard let data = part(relsPath) else { return [:] }
            return XMLAttributes.collect(data, element: "Relationship", keys: ["Id", "Target"])
                .reduce(into: [:]) { $0[$1["Id"] ?? ""] = $1["Target"] }
        }
        guard let presentation = part("ppt/presentation.xml") else { return nil }
        let slideRels = targets("ppt/_rels/presentation.xml.rels")
        let slides = XMLAttributes.collect(presentation, element: "p:sldId", keys: ["r:id"]).compactMap { slideRels[$0["r:id"] ?? ""] }
        let sections: [String] = slides.compactMap { slide in
            let name = (slide as NSString).lastPathComponent
            guard let notes = targets("ppt/slides/_rels/\(name).rels").values.first(where: { $0.contains("notesSlide") }),
                  let xml = part("ppt/notesSlides/" + (notes as NSString).lastPathComponent) else { return nil }
            let text = NotesText.body(xml)
            return text.isEmpty ? nil : text
        }
        return sections.isEmpty ? nil : sections.joined(separator: "\n\n")
    }

    /// Runs /usr/bin/unzip and waits. Its exit status is not checked: it is 11 when a deck has no
    /// notes at all, which simply leaves nothing to read.
    private static func unzip(_ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        process.waitUntilExit()
    }
}

/// Attributes of every element with a given name.
private final class XMLAttributes: NSObject, XMLParserDelegate {
    let element: String, keys: [String]
    var found: [[String: String]] = []
    init(element: String, keys: [String]) { self.element = element; self.keys = keys }

    static func collect(_ data: Data, element: String, keys: [String]) -> [[String: String]] {
        let delegate = XMLAttributes(element: element, keys: keys)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.found
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == element { found.append(attributes.filter { keys.contains($0.key) }) }
    }
}

/// The text of the notes placeholder (`<p:ph type="body"/>`), a line per paragraph,
/// leaving out the slide number and header placeholders.
private final class NotesText: NSObject, XMLParserDelegate {
    var paragraphs: [String] = [], shape: [String] = [], line = ""
    var isBody = false, inText = false

    static func body(_ data: Data) -> String {
        let delegate = NotesText()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.paragraphs.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        switch name {
        case "p:sp": shape = []; isBody = false
        case "p:ph": if attributes["type"] == "body" { isBody = true }
        case "a:p": line = ""
        case "a:t": inText = true
        case "a:br": line += "\n"
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { if inText { line += string } }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "a:t": inText = false
        case "a:p": if !line.trimmingCharacters(in: .whitespaces).isEmpty { shape.append(line) }
        case "p:sp": if isBody { paragraphs += shape }
        default: break
        }
    }
}

extension SelfTest {
    /// A small .pptx whose slides are stored out of order: notes come back in slide order,
    /// without slide numbers or empty slides.
    static func checkPPTXNotes() -> String {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ns-pptx-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        let ns = #"xmlns:p="p" xmlns:a="a" xmlns:r="r""#
        func notes(_ body: String) -> String {
            #"<p:notes \#(ns)><p:cSld><p:spTree><p:sp><p:nvSpPr><p:nvPr><p:ph type="sldImg"/></p:nvPr></p:nvSpPr></p:sp><p:sp><p:nvSpPr><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr><p:txBody>\#(body)</p:txBody></p:sp><p:sp><p:nvSpPr><p:nvPr><p:ph type="sldNum" idx="5"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:fld type="slidenum"><a:t>9</a:t></a:fld></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:notes>"#
        }
        func rels(_ pairs: [(String, String)]) -> String {
            "<Relationships>" + pairs.map { #"<Relationship Id="\#($0.0)" Target="\#($0.1)"/>"# }.joined() + "</Relationships>"
        }
        let files: [String: String] = [
            "ppt/presentation.xml": #"<p:presentation \#(ns)><p:sldIdLst><p:sldId id="256" r:id="rId7"/><p:sldId id="257" r:id="rId8"/><p:sldId id="258" r:id="rId9"/></p:sldIdLst></p:presentation>"#,
            "ppt/_rels/presentation.xml.rels": rels([("rId7", "slides/slide2.xml"), ("rId8", "slides/slide1.xml"), ("rId9", "slides/slide3.xml")]),
            "ppt/slides/_rels/slide2.xml.rels": rels([("rId1", "../slideLayouts/slideLayout1.xml"), ("rId2", "../notesSlides/notesSlide2.xml")]),
            "ppt/slides/_rels/slide1.xml.rels": rels([("rId2", "../notesSlides/notesSlide1.xml")]),
            "ppt/slides/_rels/slide3.xml.rels": rels([("rId1", "../slideLayouts/slideLayout1.xml")]),
            "ppt/notesSlides/notesSlide2.xml": notes("<a:p><a:r><a:t>Good evening </a:t></a:r><a:r><a:t>everyone.</a:t></a:r></a:p><a:p></a:p><a:p><a:r><a:t>Thanks for coming.</a:t></a:r></a:p>"),
            "ppt/notesSlides/notesSlide1.xml": notes("<a:p><a:r><a:t>大家好，今天讲三件事。</a:t></a:r></a:p>"),
        ]
        for (path, text) in files {
            let url = dir.appendingPathComponent(path)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        let pptx = dir.appendingPathComponent("Talk.pptx")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = dir
        zip.arguments = ["-qr", pptx.path, "ppt"]
        guard (try? zip.run()) != nil else { return "no zip" }
        zip.waitUntilExit()
        return ScriptLibrary.readText(pptx).map { String($0.prefix(80)) } ?? "nil"
    }
}
