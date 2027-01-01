extension ScriptDoc {
    /// " · 3 min" for the sidebar, at the same 150 words a minute the prompter's timer uses;
    /// nothing for a script shorter than half a minute.
    static func speakingTime(words: Int) -> String {
        words < 75 ? "" : " · \(Int((Double(words) / 150).rounded())) min"
    }
}
