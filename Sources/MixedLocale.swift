import NaturalLanguage

extension ScriptParser {
    /// A Chinese or Japanese talk full of English terms (Kubernetes, canary release …) can have more
    /// Latin letters than CJK ones, and the language guess then says English: the recogniser would not
    /// follow a word of it. A CJK character is about a syllable and an English word a few, so when the
    /// CJK characters are at least as many as the other words, and some run on for a few characters (a
    /// sentence, not a name), the language is taken from them alone.
    static func cjkLocale(for text: String) -> Locale? {
        let cjk = text.filter(isCJK)
        var otherWords = 0
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { w, _, _, _ in
            if let w, !w.contains(where: isCJK), w.contains(where: \.isLetter) { otherWords += 1 }
        }
        // names in an English line ("Meet 李雷 and 韩梅梅") are short runs; a Chinese sentence has longer ones
        var run = 0, longestRun = 0
        for ch in text { run = isCJK(ch) ? run + 1 : 0; longestRun = max(longestRun, run) }
        guard !cjk.isEmpty, cjk.count >= otherWords, longestRun >= 4 else { return nil }
        if cjk.contains(where: { (0x3040...0x30FF).contains($0.unicodeScalars.first!.value) }) { return Locale(identifier: "ja-JP") }
        if cjk.contains(where: { (0xAC00...0xD7AF).contains($0.unicodeScalars.first!.value) }) { return Locale(identifier: "ko-KR") }
        let r = NLLanguageRecognizer()
        r.languageConstraints = [.simplifiedChinese, .traditionalChinese]
        r.processString(String(cjk))
        return Locale(identifier: r.dominantLanguage == .traditionalChinese ? "zh-TW" : "zh-CN")
    }
}

extension SelfTest {
    /// Mixed Chinese and English talks still listen in Chinese; English with a Chinese name stays English.
    static func checkMixedLocale() -> String {
        [
            "大家好，今天我们来讲 Kubernetes deployment 的 rollout strategy 和 canary release，然后看 Prometheus metrics 与 Grafana dashboard。",
            "大家好，今天我們來講 Kubernetes deployment 的 rollout strategy 和 canary release，然後看 Prometheus metrics 與 Grafana dashboard。",
            "今日は Kubernetes の deployment と rollout strategy について話します。",
            "Today I will talk about the history of the city of 北京 and how it grew over the centuries.",
            "Meet 李雷 and 韩梅梅, who will help me with today's demo.",
        ].map { ScriptParser.speechLocale(for: $0).identifier }.joined(separator: ",")
    }
}
