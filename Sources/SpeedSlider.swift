extension VoiceState {
    /// The speed is used unless the prompter is following the words: with Follow My Voice on but
    /// falling back (no recognizer for the language, no permission, still starting) it scrolls at
    /// this speed, so its slider must stay usable.
    var usesSpeed: Bool { self != .following }

    /// Scrolls on its own at the set speed, start to end: Follow My Voice off, or on but not yet
    /// started or refused. (In pace mode it moves at that speed only while you speak.)
    var scrollsSteadily: Bool {
        switch self {
        case .following, .pace: return false
        case .off, .starting, .denied: return true
        }
    }

}

extension Prompter {
    /// Whether the script scrolls at the set speed: Follow My Voice off, or on but not able to follow.
    var scrollsAtSpeed: Bool { !voiceFollow || (voiceState != .off && voiceState.scrollsSteadily) }
}

extension VoiceState {
    /// Self-test: the speed slider is usable in each state except while following the words.
    static func checkUsesSpeed() -> String {
        let states: [VoiceState] = [.off, .starting, .pace, .denied("no microphone"), .following]
        return states.map { ($0.usesSpeed ? "on" : "off") + ($0.scrollsSteadily ? "/timed" : "") }.joined(separator: ",")
    }
}
