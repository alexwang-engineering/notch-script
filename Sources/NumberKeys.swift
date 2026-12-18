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

    /// "twentyfive" (from "twenty-five") as "25".
    static func compoundNumber(_ key: String) -> String? {
        for (tensIndex, tens) in ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"].enumerated()
        where key.hasPrefix(tens) {
            let ones = String(key.dropFirst(tens.count))
            guard let value = numberWords[ones].flatMap(Int.init), (1...9).contains(value) else { return nil }
            return String((tensIndex + 2) * 10 + value)
        }
        return nil
    }

    /// A key as the units it is matched by. Numbers from 10 to 99 become their Chinese reading,
    /// so "25", "twenty-five" and 二十五 all give 2,10,5 (and "15", "fifteen" and 十五 give 10,5).
    static func numberKeys(_ key: String) -> [String] {
        let number = numberWords[key] ?? compoundNumber(key) ?? key
        guard number.count == 2, let value = Int(number), (10...99).contains(value) else { return [number] }
        return (value >= 20 ? [String(value / 10)] : []) + ["10"] + (value % 10 > 0 ? [String(value % 10)] : [])
    }

    /// Self-test: the script's spelled numbers give the keys the recognizer's digits give, and a
    /// number heard on its own moves the reading place on, as a word or a character does.
    static func checkNumberKeys(_ m: Prompter) -> Bool {
        let saved = m.script
        m.script = "三件事很重要"
        m.rebuild(resetPosition: true)
        m.heard(transcriptKeys("3"))
        let movedOn = m.currentToken > 0
        m.script = saved
        m.rebuild(resetPosition: true)
        return movedOn && keysAgree()
    }

    static func keysAgree() -> Bool {
        let pairs = [("三件事", "3件事"), ("fifteen minutes", "15 minutes"), ("两个人", "2个人"), ("Twenty", "20"),
                     ("二十五个", "25个"), ("twenty-five years", "25 years"), ("十五", "15"), ("2026年", "2026年")]
        return pairs.allSatisfy { units(tokens($0.0)).map(\.key) == transcriptKeys($0.1) }
            && keys("someone") == ["someone"]
    }
}
