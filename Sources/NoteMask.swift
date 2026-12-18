extension Prompter {
    /// Whether memorise mode hides this word: stage directions in brackets stay readable,
    /// since they are what the speaker must not have to remember.
    func masked(_ token: Int) -> Bool {
        hidden(token) && token != currentToken && !noteTokens.contains(token)
    }

    /// Self-test: with every word hidden, the notes still show and the spoken words do not.
    func checkNotesStayVisible() -> Bool {
        let saved = memorize
        defer { memorize = saved }
        memorize = 4
        let words = (0..<tokens.count).filter { !noteTokens.contains($0) && $0 != currentToken }
        return !noteTokens.isEmpty && noteTokens.allSatisfy { !masked($0) } && words.allSatisfy(masked)
    }
}
