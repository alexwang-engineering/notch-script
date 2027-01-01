import Foundation

extension SelfTest {
    /// Ten Chinese paragraphs of about 100 words each are split into several requests, not sent as one.
    static func checkPolishChunksChinese() -> Int {
        let para = String(repeating: "我们今天要聊的是一个非常有意思的话题。", count: 12)
        return Polisher.chunks(Array(repeating: para, count: 10).joined(separator: "\n\n")).count
    }
}
