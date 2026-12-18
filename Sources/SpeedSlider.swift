extension VoiceState {
    /// The speed is used unless the prompter is following the words: with Follow My Voice on but
    /// falling back (no recognizer for the language, no permission, still starting) it scrolls at
    /// this speed, so its slider must stay usable.
    var usesSpeed: Bool { self != .following }

    /// Self-test: the speed slider is usable in each state except while following the words.
    static func checkUsesSpeed() -> String {
        let states: [VoiceState] = [.off, .starting, .pace, .denied("no microphone"), .following]
        return states.map { $0.usesSpeed ? "on" : "off" }.joined(separator: ",")
    }
}
