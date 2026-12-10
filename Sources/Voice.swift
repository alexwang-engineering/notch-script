import AVFoundation
import Speech

/// Microphone level + on-device speech recognition. Nothing leaves the Mac: if the language has no
/// on-device recogniser, recognition is not used at all and the prompter falls back to pace mode.
final class VoiceFollower {
    var onLevel: ((CGFloat) -> Void)?
    var onHeard: (([String]) -> Void)?
    var onState: ((VoiceState) -> Void)?

    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var running = false
    private var tapInstalled = false
    private var smoothed: Float = 0
    private var failures: [Date] = []
    private let lock = NSLock()

    func start(locale: Locale) {
        guard !running else { return }
        running = true
        onState?(.starting)
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] ok in
            DispatchQueue.main.async {
                guard let self, self.running else { return }
                guard ok else { self.fail("Microphone access is off. Turn it on in System Settings › Privacy & Security › Microphone."); return }
                SFSpeechRecognizer.requestAuthorization { status in
                    DispatchQueue.main.async {
                        guard self.running else { return }
                        self.begin(locale: locale, speechAllowed: status == .authorized)
                    }
                }
            }
        }
    }

    func stop() {
        running = false
        task?.cancel(); task = nil
        lock.lock(); request?.endAudio(); request = nil; lock.unlock()
        // Only touch the audio engine if it was actually used: asking for its input node opens the
        // microphone hardware, which is slow and would happen on every hide otherwise.
        if tapInstalled {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        onLevel?(0)
        onState?(.off)
    }

    private func fail(_ message: String) {
        running = false
        onState?(.denied(message))
    }

    private func begin(locale: Locale, speechAllowed: Bool) {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { fail("No microphone was found."); return }
        if tapInstalled { input.removeTap(onBus: 0) }
        tapInstalled = true
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.lock.lock(); self.request?.append(buffer); self.lock.unlock()
            guard let ch = buffer.floatChannelData?[0] else { return }
            let n = Int(buffer.frameLength)
            var sum: Float = 0
            for i in 0..<n { sum += ch[i] * ch[i] }
            let rms = n > 0 ? (sum / Float(n)).squareRoot() : 0
            // -50 dB … -12 dB mapped to 0 … 1
            let db = 20 * log10(max(rms, 0.000_01))
            let norm = min(max((db + 50) / 38, 0), 1)
            self.smoothed += (norm - self.smoothed) * (norm > self.smoothed ? 0.55 : 0.18)
            let v = CGFloat(self.smoothed)
            DispatchQueue.main.async { self.onLevel?(v) }
        }
        engine.prepare()
        do { try engine.start() } catch { fail("The microphone could not be started."); return }

        let rec = SFSpeechRecognizer(locale: locale)
        if speechAllowed, let rec, rec.isAvailable, rec.supportsOnDeviceRecognition {
            recognizer = rec
            startTask()
            onState?(.following)
        } else {
            onState?(.pace)
        }
    }

    private func startTask() {
        guard running, let recognizer else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = true
        lock.lock(); request = req; lock.unlock()
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let keys = ScriptParser.transcriptKeys(result.bestTranscription.formattedString)
                DispatchQueue.main.async { if self.running { self.onHeard?(keys) } }
            }
            if error != nil || result?.isFinal == true {
                DispatchQueue.main.async { self.taskEnded(failed: error != nil) }
            }
        }
    }

    private func taskEnded(failed: Bool) {
        guard running else { return }
        task = nil
        if failed {
            let now = Date()
            failures = failures.filter { now.timeIntervalSince($0) < 8 } + [now]
            if failures.count >= 4 {           // recognition keeps failing: keep scrolling by pace instead
                lock.lock(); request = nil; lock.unlock()
                recognizer = nil
                onState?(.pace)
                return
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.startTask() }
    }
}
