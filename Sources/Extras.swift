import AppKit
import AVFoundation
import CoreMediaIO
import ScreenCaptureKit
import Speech
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Camera

/// Notices when any app turns a camera on or off (CoreMediaIO's "running somewhere" flag).
/// Polls every second and a half; nothing is read from the camera itself.
final class CameraWatcher {
    var onChange: ((Bool) -> Void)?
    private var timer: Timer?
    private(set) var inUse = false

    func start() {
        guard timer == nil else { return }
        inUse = Self.cameraInUse()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = Self.cameraInUse()
            if now != self.inUse { self.inUse = now; self.onChange?(now) }
        }
    }

    func stop() { timer?.invalidate(); timer = nil }

    static func cameraInUse() -> Bool {
        var addr = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                             mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                             mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &addr, 0, nil, size, &used, &ids) == noErr else { return false }
        for id in ids {
            var a = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                              mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                              mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            var running: UInt32 = 0
            var got: UInt32 = 0
            if CMIOObjectGetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &got, &running) == noErr, running != 0 {
                return true
            }
        }
        return false
    }
}

// MARK: - Live captions

/// Captions of what the Mac is playing — the other people in a call — shown in the prompter.
/// The sound comes from ScreenCaptureKit (macOS asks once for Screen & System Audio Recording);
/// the words come from Apple's speech recogniser, always on the Mac itself.
final class CaptionEngine: NSObject, SCStreamOutput, SCStreamDelegate {
    static let speechOff = "Turn on Speech Recognition for NotchScript in System Settings › Privacy & Security."
    static let screenOff = "Captions need Screen & System Audio Recording for NotchScript in System Settings › Privacy & Security."
    /// The Privacy pane that fixes a caption note, when the note is about a permission.
    static func settings(for note: String) -> URL? {
        let pane = note == speechOff ? "Privacy_SpeechRecognition" : note == screenOff ? "Privacy_ScreenCapture" : nil
        return pane.flatMap { URL(string: "x-apple.systempreferences:com.apple.preference.security?\($0)") }
    }

    /// Only a recogniser that works on the Mac itself: what other people say in a call is never sent away.
    static func onDeviceRecognizer(for locale: Locale) -> SFSpeechRecognizer? {
        SFSpeechRecognizer(locale: locale).flatMap { $0.supportsOnDeviceRecognition ? $0 : nil }
    }
    static func notOnThisMac(_ locale: Locale) -> String {
        "Captions in \(Locale(identifier: "en").localizedString(forIdentifier: locale.identifier) ?? locale.identifier) can’t be made on this Mac, and NotchScript doesn’t send sound anywhere else."
    }

    var onText: ((String) -> Void)?
    var onNote: ((String?) -> Void)?

    private var stream: SCStream?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let queue = DispatchQueue(label: "notchscript.captions")
    private let lock = NSLock()
    private var running = false
    private var committed = ""
    private var generation = 0

    func start(locale: Locale) {
        guard !running else { return }
        running = true
        committed = ""
        onText?("")
        onNote?("Starting captions…")
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard self.running else { return }
                guard status == .authorized else {
                    self.onNote?(Self.speechOff)
                    return
                }
                guard let recognizer = Self.onDeviceRecognizer(for: locale) else {
                    self.onNote?(Self.notOnThisMac(locale))
                    return
                }
                self.recognizer = recognizer
                Task { await self.startCapture() }
            }
        }
    }

    func stop() {
        running = false
        generation += 1
        task?.cancel(); task = nil
        lock.lock(); request?.endAudio(); request = nil; lock.unlock()
        if let s = stream { Task { try? await s.stopCapture() } }
        stream = nil
    }

    private func startCapture() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first else {
                await MainActor.run { self.onNote?("No display was found to listen to. Connect a display, then turn captions on again.") }
                return
            }
            let cfg = SCStreamConfiguration()
            cfg.capturesAudio = true
            cfg.excludesCurrentProcessAudio = true
            cfg.sampleRate = 48_000
            cfg.channelCount = 1
            // the picture is not used: keep it tiny and slow
            cfg.width = 2
            cfg.height = 2
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: cfg, delegate: self)
            try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try await s.startCapture()
            await MainActor.run {
                guard self.running else { Task { try? await s.stopCapture() }; return }
                // hiding and showing again quickly starts a second capture before the first one is up:
                // keep only one, or the first runs on unseen, feeding the same captions twice
                if let old = self.stream, old !== s { Task { try? await old.stopCapture() } }
                self.stream = s
                self.onNote?(nil)
                self.beginRecognition()
            }
        } catch {
            // only a missing permission gets the permission message; anything else says what went wrong
            let note = CGPreflightScreenCaptureAccess() ? "Captions could not start: \(error.localizedDescription)" : Self.screenOff
            await MainActor.run { self.onNote?(note) }
        }
    }

    /// Recognition runs in segments (the recogniser stops after a pause or about a minute); each new
    /// segment carries on from the text already shown.
    private func beginRecognition() {
        guard running, let recognizer else { return }
        generation += 1
        let gen = generation
        task?.cancel()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        req.requiresOnDeviceRecognition = true
        lock.lock(); request?.endAudio(); request = req; lock.unlock()
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self else { return }
            DispatchQueue.main.async {
                guard self.running, gen == self.generation else { return }
                if let r = result {
                    let text = r.bestTranscription.formattedString
                    self.onText?(Self.tail(self.committed + " " + text))
                    if r.isFinal { self.committed = Self.tail(self.committed + " " + text) }
                }
                if error != nil || result?.isFinal == true {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if gen == self.generation { self.beginRecognition() } }
                }
            }
        }
    }

    /// Keep the last few hundred characters, starting at a word.
    static func tail(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.count > 260 else { return t }
        let cut = t.suffix(260)
        if let sp = cut.firstIndex(of: " ") { return String(cut[cut.index(after: sp)...]) }
        return String(cut)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        lock.lock(); request?.appendAudioSampleBuffer(sampleBuffer); lock.unlock()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            guard self.running else { return }
            self.onNote?("Captions stopped: the Mac stopped sharing its sound.")
        }
    }
}

// MARK: - Polish with Apple Intelligence

/// Rewrites a script in a chosen tone with the on-device Apple Intelligence model.
/// Nothing is sent off the Mac by this code; if the model isn't available, it says why.
enum Polisher {
    static let tones = ["Casual", "Professional", "Academic"]

    static func unavailableReason() -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return nil
            case .unavailable(let why):
                let w = String(describing: why)
                if w.contains("NotEnabled") { return "Turn on Apple Intelligence in System Settings to use Polish." }
                if w.contains("NotReady") { return "Apple Intelligence is still downloading. Try Polish again in a little while." }
                if w.contains("Eligible") { return "This Mac can’t run Apple Intelligence, so Polish isn’t available." }
                return "Apple Intelligence isn’t available right now (\(w))."
            }
        }
        #endif
        return "Polish needs macOS 26 or later with Apple Intelligence."
    }

    /// Paragraph groups of a few hundred words each, so every request stays well inside the model's limit.
    static func chunks(_ text: String) -> [String] {
        let paras = paragraphs(text)
        var out: [String] = []
        var cur: [String] = []
        var words = 0
        for p in paras {
            // counted as words, not as runs between spaces: a Chinese paragraph has no spaces at all
            var n = 0
            p.enumerateSubstrings(in: p.startIndex..<p.endIndex, options: [.byWords, .substringNotRequired]) { _, r, _, _ in
                if !p[r].allSatisfy(\.isWhitespace) { n += 1 }
            }
            if words + n > 300 && !cur.isEmpty { out.append(cur.joined(separator: "\n\n")); cur = []; words = 0 }
            cur.append(p); words += n
        }
        if !cur.isEmpty { out.append(cur.joined(separator: "\n\n")) }
        return out
    }

    static func polish(_ text: String, tone: Int, progress: @escaping (Double) -> Void) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let name = tones[min(max(tone, 0), tones.count - 1)].lowercased()
            let instructions = """
            You edit scripts that a person will read aloud from a teleprompter. Rewrite the text you are given \
            in a \(name) tone so it is clear and easy to say aloud: short sentences, natural spoken rhythm. \
            Keep the meaning, every fact, name and number, and the same language as the text. Keep paragraph \
            breaks. Reply with the rewritten text only, with no title, notes or quotation marks.
            """
            let parts = chunks(text)
            var done: [String] = []
            for (i, part) in parts.enumerated() {
                if part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { done.append(part); continue }
                let session = LanguageModelSession(instructions: instructions)
                let reply = try await session.respond(to: part)
                done.append(reply.content.trimmingCharacters(in: .whitespacesAndNewlines))
                progress(Double(i + 1) / Double(parts.count))
            }
            return done.joined(separator: "\n\n")
        }
        #endif
        throw NSError(domain: "NotchScript", code: 1, userInfo: [NSLocalizedDescriptionKey: unavailableReason() ?? "Polish isn’t available."])
    }
}
