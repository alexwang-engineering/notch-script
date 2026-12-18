import Foundation

extension SelfTest {
    /// Caption permission notes link to their own Privacy pane; other notes link nowhere.
    static func checkCaptionSettings() -> Bool {
        CaptionEngine.settings(for: CaptionEngine.speechOff)?.absoluteString.hasSuffix("Privacy_SpeechRecognition") == true
            && CaptionEngine.settings(for: CaptionEngine.screenOff)?.absoluteString.hasSuffix("Privacy_ScreenCapture") == true
            && CaptionEngine.settings(for: "Starting captions…") == nil
    }
}
