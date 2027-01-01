import AVFoundation
import Speech

/// Microphone level + on-device speech recognition. Nothing leaves the Mac: if the language has no
/// on-device recogniser, recognition is not used at all and the prompter falls back to pace mode.
final class VoiceFollower {
    var onLevel: ((CGFloat) -> Void)?
    var onHeard: (([String]) -> Void)?
    var onState: ((VoiceState) -> Void)?
    /// For the live test: the transcript keys with the audio time (seconds since the source started) at
    /// which the last recognised word ended.
    var onHeardAt: (([String], Double) -> Void)?
    /// live test: called when the audio file starts playing into the recogniser
    var onAudioStart: (() -> Void)?

    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// The language being listened for.
    private(set) var locale: Locale?
    private var running = false
    private var tapInstalled = false
    private var smoothed: Float = 0
    private var failures: [Date] = []
    private let lock = NSLock()
    // live test: audio read from a file at real-time pace instead of the microphone
    private var fileTimer: DispatchSourceTimer?
    private var audioSent: Double = 0          // seconds of audio handed to the recogniser so far
    private var taskAudioStart: Double = 0     // audio time at which the current recognition task began
    /// Counts starts and stops, so a recognition task that was stopped cannot restart itself afterwards.
    private var generation = 0
    private var configObserver: NSObjectProtocol?

    func start(locale: Locale) {
        guard !running else { return }
        running = true
        self.locale = locale
        onState?(.starting)
        let gen = generation   // a quick off-and-on must not let this start's answers begin a second time
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] ok in
            DispatchQueue.main.async {
                guard let self, self.running, gen == self.generation else { return }
                guard ok else { self.fail("Microphone access is off. Turn it on in System Settings › Privacy & Security › Microphone."); return }
                SFSpeechRecognizer.requestAuthorization { status in
                    DispatchQueue.main.async {
                        guard self.running, gen == self.generation else { return }
                        self.begin(locale: locale, speechAllowed: status == .authorized)
                    }
                }
            }
        }
    }

    func stop() {
        running = false
        generation += 1
        fileTimer?.cancel(); fileTimer = nil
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
        guard format.sampleRate > 0, format.channelCount > 0 else { fail("No microphone was found. Connect one, or choose an input in System Settings › Sound."); return }
        if tapInstalled { input.removeTap(onBus: 0) }
        tapInstalled = true
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.process(buffer)
        }
        engine.prepare()
        do { try engine.start() } catch { fail("The microphone could not be started."); return }
        if configObserver == nil {
            configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                                                    queue: .main) { [weak self] _ in self?.microphoneChanged() }
        }

        let rec = SFSpeechRecognizer(locale: locale)
        if speechAllowed, let rec, rec.isAvailable, rec.supportsOnDeviceRecognition {
            recognizer = rec
            startTask()
            onState?(.following)
        } else {
            onState?(.pace)
        }
    }

    /// AirPods or a headset plugged in or out mid-talk: the audio engine stops by itself, and the old
    /// tap no longer matches the microphone. Start over on the microphone there is now.
    private func microphoneChanged() {
        guard running, tapInstalled else { return }
        let locale = recognizer?.locale ?? Locale.current
        let following = recognizer != nil
        stop()
        running = true
        begin(locale: locale, speechAllowed: following)
    }

    /// One block of sound: to the recogniser, and its loudness to the glow.
    private func process(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); request?.append(buffer); lock.unlock()
        guard let ch = buffer.floatChannelData?[0] else { return }
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += ch[i] * ch[i] }
        let rms = n > 0 ? (sum / Float(n)).squareRoot() : 0
        // -50 dB … -12 dB mapped to 0 … 1
        let db = 20 * log10(max(rms, 0.000_01))
        let norm = min(max((db + 50) / 38, 0), 1)
        smoothed += (norm - smoothed) * (norm > smoothed ? 0.55 : 0.18)
        let v = CGFloat(smoothed)
        DispatchQueue.main.async { self.onLevel?(v) }
    }

    /// Live test: plays an audio file into the same pipeline at real-time speed (nothing is heard).
    func startFile(url: URL, locale: Locale) {
        guard !running else { return }
        running = true
        onState?(.starting)
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.running else { return }
                guard status == .authorized, let rec = SFSpeechRecognizer(locale: locale), rec.isAvailable,
                      rec.supportsOnDeviceRecognition, let file = try? AVAudioFile(forReading: url) else {
                    self.onState?(.pace); return
                }
                self.recognizer = rec
                self.audioSent = 0
                self.startTask()
                self.onState?(.following)
                let fmt = file.processingFormat
                let chunk = AVAudioFrameCount(fmt.sampleRate * 0.02)
                let t0 = CACurrentMediaTime()
                var sent: AVAudioFramePosition = 0
                let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
                timer.schedule(deadline: .now(), repeating: .milliseconds(10))
                timer.setEventHandler { [weak self] in
                    guard let self, self.running else { timer.cancel(); return }
                    let due = AVAudioFramePosition((CACurrentMediaTime() - t0) * fmt.sampleRate)
                    while sent < due && sent < file.length {
                        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: chunk),
                              (try? file.read(into: buf, frameCount: chunk)) != nil, buf.frameLength > 0 else { sent = file.length; break }
                        self.process(buf)
                        sent += AVAudioFramePosition(buf.frameLength)
                        self.audioSent = Double(sent) / fmt.sampleRate
                    }
                    if sent >= file.length {
                        timer.cancel()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.lock.lock(); self.request?.endAudio(); self.lock.unlock() }
                    }
                }
                self.fileTimer = timer
                self.onAudioStart?()
                timer.resume()
            }
        }
    }

    private func startTask() {
        guard running, let recognizer else { return }
        taskAudioStart = audioSent
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = true
        lock.lock(); request = req; lock.unlock()
        let gen = generation
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let keys = ScriptParser.transcriptKeys(result.bestTranscription.formattedString)
                let end = self.taskAudioStart + (result.bestTranscription.segments.last.map { $0.timestamp + $0.duration } ?? 0)
                DispatchQueue.main.async {
                    guard self.running, gen == self.generation else { return }
                    self.onHeard?(keys)
                    self.onHeardAt?(keys, end)
                }
            }
            if error != nil || result?.isFinal == true {
                DispatchQueue.main.async { if gen == self.generation { self.taskEnded(failed: error != nil) } }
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
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            if let self, gen == self.generation { self.startTask() }
        }
    }
}
