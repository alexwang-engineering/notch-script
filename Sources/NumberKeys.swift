extension ScriptParser {
    /// The recognizer writes many numbers as digits ("3个", "15 minutes") where a script spells them
    /// ("三个", "fifteen minutes"). Both sides go through here, so a spelled number and its digits match.
    static let numberWords: [String: String] = {
        let english = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                       "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
                       "nineteen", "twenty"]
        var table = Dictionary(uniqueKeysWithValues: english.enumerated().map { ($1, String($0)) })
        for (i, tens) in ["thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"].enumerated() {
            table[tens] = String((i + 3) * 10)
        }
        for (i, digit) in ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"].enumerated() {
            table[digit] = String(i)
        }
        table["〇"] = "0"
        table["两"] = "2"
        return table
    }()

    static func numberKey(_ key: String) -> String { numberWords[key] ?? key }

    /// Self-test: the script's spelled numbers give the keys the recognizer's digits give.
    static func checkNumberKeys() -> Bool {
        let pairs = [("三件事", "3件事"), ("fifteen minutes", "15 minutes"), ("两个人", "2个人"), ("Twenty", "20")]
        return pairs.allSatisfy { units(tokens($0.0)).map(\.key) == transcriptKeys($0.1) }
            && keys("someone") == ["someone"]
    }
}
