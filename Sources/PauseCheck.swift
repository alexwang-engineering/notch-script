import Foundation

extension Prompter {
    /// Self-test: words heard while paused do not move the text; after Resume they do again.
    static func checkPauseHoldsVoice() -> String {
        let m = Prompter(loadFromDisk: false)
        m.script = "Good evening everyone and welcome to the quarterly update about our plans for next year."
        m.rebuild(resetPosition: true)
        m.paused = true
        m.heard(ScriptParser.transcriptKeys("good evening everyone and welcome to the quarterly"))
        let whilePaused = m.currentToken
        m.paused = false
        m.heard(ScriptParser.transcriptKeys("good evening everyone and welcome to the quarterly"))
        return "\(whilePaused),\(m.currentToken > whilePaused)"
    }
}
