import QuartzCore

extension Prompter {
    /// With "Hide when idle" as long as the count-in, the prompter is not hidden before the text starts to move.
    func checkCountInNotIdle() -> Bool {
        let was = (shown, paused, startDelay, voiceState, elapsed, autoHideSeconds, onAutoHide)
        defer { (shown, paused, startDelay, voiceState, elapsed, autoHideSeconds, onAutoHide) = was; restart() }
        restart()
        voiceState = .off; paused = false; shown = true; startDelay = 5; elapsed = 0; autoHideSeconds = 4
        var hidden = false
        onAutoHide = { hidden = true }
        markActivity()
        var t = CACurrentMediaTime()
        for _ in 0..<270 { t += 1.0 / 60; tick(dt: 1.0 / 60, now: t) }   // 4.5 s, still counting in
        let counted = { (state: VoiceState) -> Bool in self.voiceState = state; self.elapsed = 0; return self.countingIn }
        let byState = counted(.denied("no microphone")) && counted(.starting) && !counted(.following) && !counted(.pace)
        return !hidden && byState
    }
}
