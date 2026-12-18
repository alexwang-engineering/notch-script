import Foundation

extension ScriptLibrary {
    /// Lets Foundation pick the encoding of a text file that is not UTF-8, hinted towards the Chinese
    /// ones. GB18030 alone accepts almost any bytes, so a Big5 (Traditional Chinese) or Shift JIS
    /// (Japanese) file would otherwise come in as nonsense.
    static func detectedText(_ data: Data) -> String? {
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        let big5 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))
        let eucKR = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.EUC_KR.rawValue))   // Korean
        var text: NSString?
        var lossy = ObjCBool(false)
        let found = NSString.stringEncoding(for: data, encodingOptions: [.suggestedEncodingsKey: [gb18030, big5, eucKR], .allowLossyKey: false],
                                            convertedString: &text, usedLossyConversion: &lossy)
        guard found != 0, !lossy.boolValue else { return nil }
        return text as String?
    }
}

extension SelfTest {
    /// The same script saved as Big5, Shift JIS, GB18030, Windows-1252 and EUC-KR imports as the same words.
    static func checkTextEncodings() -> Bool {
        func enc(_ cf: CFStringEncodings) -> String.Encoding {
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cf.rawValue)))
        }
        let samples: [(String, String.Encoding)] = [
            ("我們今天要聊的是一個非常有意思的話題。\n\n很多人一面對鏡頭就會緊張。", enc(.big5)),
            ("今日はとても良い天気ですね。\n\nカメラの前で話すのは難しい。", .shiftJIS),
            ("我们今天要聊的是一个非常有意思的话题。", enc(.GB_18030_2000)),
            ("Café crème, déjà vu à Noël.", .windowsCP1252),
            ("안녕하세요. 오늘은 카메라 앞에서 말하는 법을 이야기하겠습니다.", enc(.EUC_KR)),
        ]
        return samples.allSatisfy { text, encoding in
            let f = FileManager.default.temporaryDirectory.appendingPathComponent("ns-enc-\(UUID().uuidString).txt")
            defer { try? FileManager.default.removeItem(at: f) }
            guard let data = text.data(using: encoding), (try? data.write(to: f)) != nil else { return false }
            return ScriptLibrary.readText(f) == text
        }
    }
}
