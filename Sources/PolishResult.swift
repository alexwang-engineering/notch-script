import Foundation

extension Polisher {
    /// The copy kept of a script before it is replaced. Its label is a [note], so it is neither read aloud nor counted.
    static func original(_ script: String) -> String { script + "\n\n[original before polish]" }

    /// A polish keeps running after Cancel. Its result is shown only if the sheet is open again on the
    /// same text: otherwise "Replace Script" would put script A's rewrite into script B.
    static func resultStillFits(source: String, current: String, sheetOpen: Bool) -> Bool {
        sheetOpen && source == current
    }
}

extension SelfTest {
    static func checkPolishResultFits() -> Bool {
        Polisher.resultStillFits(source: "A", current: "A", sheetOpen: true)
            && !Polisher.resultStillFits(source: "A", current: "B", sheetOpen: true)
            && !Polisher.resultStillFits(source: "A", current: "A", sheetOpen: false)
    }
}
