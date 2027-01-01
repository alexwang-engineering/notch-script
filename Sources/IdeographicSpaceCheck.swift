import Foundation

extension SelfTest {
    /// "你好　世界" (with an ideographic space, as in a Japanese or Traditional Chinese indent) has no blank word.
    static func checkIdeographicSpace() -> String {
        ScriptParser.tokens("你好　世界\n\n　　第二段").map(\.text).joined(separator: "|")
    }
}
