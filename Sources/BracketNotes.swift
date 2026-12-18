extension ScriptParser {
    /// Words in [square brackets] or 【】 are notes to the speaker ("[pause]", "[click]", "【看观众】"),
    /// not words to say, so Follow My Voice does not wait for them. A bracket left open ends at the line.
    static func noteTokens(_ tokens: [Token]) -> Set<Int> {
        var notes = Set<Int>()
        var inside = false
        for (i, t) in tokens.enumerated() {
            if t.breaksBefore > 0 { inside = false }
            for c in t.text {
                if c == "[" || c == "【" { inside = true; notes.insert(i) }
                if inside { notes.insert(i) }
                if c == "]" || c == "】" { inside = false }
            }
        }
        return notes
    }

    /// Self-test: the notes give no keys; the spoken words around them still do; an open bracket ends at the line.
    static func checkBracketNotes() -> String {
        [
            "Good evening [pause] everyone [click to slide 2] tonight",
            "大家好【看观众】今天",
            "Open [bracket here\nnext line",
        ].map { units(tokens($0)).map(\.key).joined(separator: ",") }
        .joined(separator: "|")
    }
}
