extension SelfTest {
    /// Text copied from a PDF made with PingFang holds radicals such as "⼤" (U+2F24) for "大".
    static func checkRadicalKeys() -> String {
        ScriptParser.keys("⼤家好，⼯作⽅式").joined(separator: ",")
    }
}
