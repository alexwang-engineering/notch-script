import AppKit

extension Prompter {
    /// Full-width punctuation (。，、：) is measured narrower at the end of a string than it takes
    /// when more text follows it on the line. A token ending in one, with the next word straight after,
    /// is measured with a following character, so the line it is on is not drawn wider than it fits.
    static func widthBeforeNext(_ token: Token, measured w: CGFloat, attrs: [NSAttributedString.Key: Any]) -> CGFloat {
        guard !token.spaceAfter, let last = token.text.unicodeScalars.last,
              (0x3000...0x303F).contains(last.value) || (0xFF00...0xFF65).contains(last.value) else { return w }
        let next = ("\(token.text)一" as NSString).size(withAttributes: attrs).width - ("一" as NSString).size(withAttributes: attrs).width
        return max(w, next)
    }
}

extension SelfTest {
    /// "紧张，" followed by more Chinese is wider than it measures alone; "hello," and a spaced token are not changed.
    static func checkCJKWidth() -> Bool {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 24, weight: .bold)]
        func w(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: attrs).width }
        let cjk = Token(text: "紧张，", spaceAfter: false, breaksBefore: 0)
        let latin = Token(text: "hello,", spaceAfter: false, breaksBefore: 0)
        let spaced = Token(text: "紧张，", spaceAfter: true, breaksBefore: 0)
        return Prompter.widthBeforeNext(cjk, measured: w(cjk.text), attrs: attrs) > w(cjk.text) + 1
            && Prompter.widthBeforeNext(latin, measured: w(latin.text), attrs: attrs) == w(latin.text)
            && Prompter.widthBeforeNext(spaced, measured: w(spaced.text), attrs: attrs) == w(spaced.text)
    }
}
