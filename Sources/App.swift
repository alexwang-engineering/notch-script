import AppKit
import Carbon.HIToolbox
import SwiftUI
import Speech

// MARK: - Global shortcuts (Carbon hot keys need no Accessibility permission)

final class HotKeys {
    static let shared = HotKeys()
    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            HotKeys.shared.actions[id.id]?()
            return noErr
        }, 1, &spec, nil, nil)
    }

    @discardableResult
    func register(key: Int, modifiers: Int = controlKey | optionKey, _ action: @escaping () -> Void) -> UInt32 {
        let id = nextID; nextID += 1
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x4E534350), id: id)   // 'NSCP'
        if RegisterEventHotKey(UInt32(key), UInt32(modifiers), hkID, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
            refs[id] = ref
            actions[id] = action
        }
        return id
    }

    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        actions.removeValue(forKey: id)
    }
}

// MARK: - The overlay panel

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Script editor

final class EditorController: NSObject, NSTextViewDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var textView: NSTextView?
    private let model: Prompter

    init(model: Prompter) { self.model = model }

    func show() {
        if window == nil { build() }
        textView?.string = model.script
        updateTitle()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 480),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = w.contentLayoutRect
        scroll.autoresizingMask = [.width, .height]
        let tv = scroll.documentView as! NSTextView
        tv.font = NSFont.systemFont(ofSize: 15)
        tv.textContainerInset = NSSize(width: 14, height: 14)
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.delegate = self
        w.contentView = scroll
        window = w
        textView = tv
    }

    func textDidChange(_ notification: Notification) {
        model.script = textView?.string ?? ""
        updateTitle()
    }

    private func updateTitle() {
        let n = model.tokens.count
        window?.title = n == 0 ? "Script" : "Script — \(n) word\(n == 1 ? "" : "s")"
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let model = Prompter(loadFromDisk: SelfTest.dir == nil && SelfTest.speechArgs == nil)
    var frameIntervals: [Double] = []
    var panelForTest: NSPanel? { panel }
    var metricsForTest: StageMetrics { metrics }
    private var panel: NotchPanel?
    private var metrics = StageMetrics(notchW: 180, notchH: 0, bodyW: 460, bodyH: 110)
    private var statusItem: NSStatusItem!
    private lazy var editor = EditorController(model: model)
    private let voice = VoiceFollower()
    private var link: CADisplayLink?
    private var lastTick = CACurrentMediaTime()
    private var readingKeys: [UInt32] = []
    private var scrollMonitor: Any?
    private var bodyRectOnScreen = NSRect.zero

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: "NotchScript")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        HotKeys.shared.register(key: kVK_Space) { [weak self] in self?.toggle() }

        voice.onLevel = { [weak self] v in self?.model.rawLevel = v }
        voice.onHeard = { [weak self] keys in self?.model.heard(keys) }
        voice.onState = { [weak self] s in self?.model.voiceState = s }

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            if let self, e.window === self.panel, self.model.hovering || self.model.shown {
                self.model.nudge(by: -e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 8))
                return nil
            }
            return e
        }
        if SelfTest.dir != nil { SelfTest.run(self); return }
        if SelfTest.speechArgs != nil { SelfTest.runSpeech(self); return }
        if model.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { editor.show() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let ctrlOpt: NSEvent.ModifierFlags = [.control, .option]
        let up = String(UnicodeScalar(NSUpArrowFunctionKey)!), down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        func add(_ title: String, _ sel: Selector, key: String = "", mods: NSEvent.ModifierFlags = [.command], on: Bool? = nil) {
            let item = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            item.target = self
            if let on { item.state = on ? .on : .off }
            menu.addItem(item)
        }
        add(model.shown ? "Hide Prompter" : "Show Prompter", #selector(toggleAction), key: " ", mods: ctrlOpt)
        add("Edit Script…", #selector(editAction))
        add(model.paused ? "Resume" : "Pause", #selector(pauseAction), key: "p", mods: ctrlOpt)
        add("Back to Start", #selector(restartAction), key: "r", mods: ctrlOpt)
        menu.addItem(.separator())
        add("Follow My Voice", #selector(voiceAction), on: model.voiceFollow)
        add("Hide from Screen Sharing", #selector(ghostAction), on: model.ghost)
        add("Voice Glow Border", #selector(borderAction), on: model.border)
        menu.addItem(.separator())
        add("Faster", #selector(fasterAction), key: up, mods: ctrlOpt)
        add("Slower", #selector(slowerAction), key: down, mods: ctrlOpt)
        add("Monospaced Font", #selector(monoAction), on: model.mono)
        add("Larger Text", #selector(largerAction))
        add("Smaller Text", #selector(smallerAction))
        let size = NSMenuItem(title: "Prompter Size", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (i, name) in ["Compact", "Regular", "Wide"].enumerated() {
            let it = NSMenuItem(title: name, action: #selector(sizeAction(_:)), keyEquivalent: "")
            it.target = self; it.tag = i; it.state = model.sizePreset == i ? .on : .off
            sub.addItem(it)
        }
        size.submenu = sub
        menu.addItem(size)
        menu.addItem(.separator())
        add("Quit NotchScript", #selector(quitAction), key: "q")
    }

    @objc private func toggleAction() { toggle() }
    @objc private func editAction() { editor.show() }
    @objc private func restartAction() { model.restart() }
    @objc private func pauseAction() { model.paused.toggle() }
    @objc private func voiceAction() {
        model.voiceFollow.toggle()
        if model.shown { model.voiceFollow ? startVoice() : voice.stop() }
    }
    @objc private func ghostAction() { model.ghost.toggle(); panel?.sharingType = model.ghost ? .none : .readOnly }
    @objc private func borderAction() { model.border.toggle() }
    @objc private func fasterAction() { model.speed = min(model.speed + 3, 90) }
    @objc private func slowerAction() { model.speed = max(model.speed - 3, 3) }
    @objc private func largerAction() { model.fontSize = min(model.fontSize + 2, 44); relayout() }
    @objc private func smallerAction() { model.fontSize = max(model.fontSize - 2, 10); relayout() }
    @objc private func sizeAction(_ sender: NSMenuItem) { model.sizePreset = sender.tag; relayout() }
    @objc private func monoAction() { model.mono.toggle(); relayout() }
    @objc private func quitAction() { NSApp.terminate(nil) }
    @objc private func screensChanged() { if model.shown { relayout() } }

    // MARK: show / hide

    private func targetScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func computeMetrics(for screen: NSScreen) -> StageMetrics {
        var notchW: CGFloat = 180, notchH: CGFloat = 0
        if screen.safeAreaInsets.top > 0 {
            notchH = screen.safeAreaInsets.top
            if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
                notchW = max(screen.frame.width - l.width - r.width, 120)
            }
        }
        return StageMetrics(notchW: notchW, notchH: notchH, bodyW: max(model.bodyWidth, notchW + 80), bodyH: model.bodyHeight)
    }

    private func relayout() {
        guard let screen = targetScreen() else { return }
        metrics = computeMetrics(for: screen)
        let size = metrics.panelSize
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height)
        if panel == nil {
            let p = NotchPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.isMovable = false
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            panel = p
        }
        guard let panel else { return }
        panel.sharingType = model.ghost ? .none : .readOnly
        let root = PrompterRoot(model: model, metrics: metrics, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        panel.contentView = NSHostingView(rootView: root)
        panel.ignoresMouseEvents = true
        bodyRectOnScreen = NSRect(x: screen.frame.midX - metrics.bodyW / 2, y: screen.frame.maxY - metrics.totalH,
                                  width: metrics.bodyW, height: metrics.bodyH)
        panel.setFrame(frame, display: true)
    }

    func toggle() { model.shown ? hide() : show() }

    private func show() {
        relayout()
        guard let panel else { return }
        panel.orderFrontRegardless()
        DispatchQueue.main.async { self.model.shown = true }
        lastTick = CACurrentMediaTime()
        if link == nil {
            // driven by the display's own refresh (60 or 120 Hz), so every frame lands on a screen refresh
            let l = panel.displayLink(target: self, selector: #selector(frame(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }
        if model.voiceFollow { startVoice() }
        if readingKeys.isEmpty {
            readingKeys = [
                HotKeys.shared.register(key: kVK_UpArrow) { [weak self] in self?.fasterAction() },
                HotKeys.shared.register(key: kVK_DownArrow) { [weak self] in self?.slowerAction() },
                HotKeys.shared.register(key: kVK_ANSI_P) { [weak self] in self?.model.paused.toggle() },
                HotKeys.shared.register(key: kVK_ANSI_R) { [weak self] in self?.model.restart() },
            ]
        }
    }

    private func hide() {
        model.shown = false
        model.hovering = false
        panel?.ignoresMouseEvents = true
        voice.stop()
        readingKeys.forEach(HotKeys.shared.unregister); readingKeys = []
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, !self.model.shown else { return }
            self.panel?.orderOut(nil)
            self.link?.invalidate(); self.link = nil
        }
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        if SelfTest.recording { frameIntervals.append(link.timestamp) }
        // The panel lets every click through, except while the pointer is over the prompter itself,
        // so the menu bar and whatever is underneath stay fully usable.
        let inside = model.shown && bodyRectOnScreen.contains(NSEvent.mouseLocation)
        if inside != model.hovering {
            model.hovering = inside
            panel?.ignoresMouseEvents = !inside
        }
        model.tick(dt: min(max(now - lastTick, 0), 0.1), now: now)
        lastTick = now
    }

    private func startVoice() { voice.start(locale: ScriptParser.speechLocale(for: model.script)) }
}

// MARK: - Offline preview (renders the stage to PNG files without showing any window)

enum Preview {
    @MainActor static func render(to dir: String, text: String) {
        let model = Prompter(loadFromDisk: false)
        model.script = text
        model.rebuild(resetPosition: true)
        let m = StageMetrics(notchW: 185, notchH: 32, bodyW: model.bodyWidth, bodyH: model.bodyHeight)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func shot(_ name: String, _ p: CGFloat, _ setup: () -> Void) {
            setup()
            let view = NotchStage(p: p, metrics: m, model: model)
                .background(LinearGradient(colors: [Color(white: 0.55), Color(white: 0.32)], startPoint: .top, endPoint: .bottom))
            let r = ImageRenderer(content: view)
            r.scale = 2
            guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { print("render failed \(name)"); return }
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        for (i, p) in [0.0, 0.15, 0.3, 0.42, 0.55, 0.75, 1.0].enumerated() {
            shot("open-\(i)", CGFloat(p)) { model.scrollY = model.lineHeight * 1.4; model.level = 0.2 }
        }
        shot("manual", 1) { model.scrollY = model.lineHeight * 2; model.level = 0; model.hovering = true }
        shot("voice-loud", 1) {
            model.hovering = false; model.voiceState = .following; model.level = 0.9
            model.currentToken = min(14, max(model.tokens.count - 1, 0)); model.scrollY = model.lineHeight * 2
        }
        shot("empty", 1) { model.voiceState = .off; model.level = 0; model.script = "" }
        print("tokens:", ScriptParser.tokens(text).prefix(12).map(\.text))
    }
}

// MARK: - Self test: runs the real panel on the real screen, with no sound and no microphone

enum SelfTest {
    static var dir: String? = {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--selftest"), i + 1 < a.count { return a[i + 1] }
        return nil
    }()
    static var recording = false
    static var speechArgs: (audio: String, out: String)? = {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--speechtest"), i + 2 < a.count { return (a[i + 1], a[i + 2]) }
        return nil
    }()

    /// Real on-device recognition of a spoken audio file, fed through the same matcher the microphone uses.
    static func runSpeech(_ app: AppDelegate) {
        guard let args = speechArgs else { return }
        let m = app.model
        m.script = script
        m.rebuild(resetPosition: true)
        var report: [String: Any] = ["result": "no answer to the speech-recognition permission prompt"]
        var keep: [Any] = []
        func finish() {
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: args.out))
            }
            NSApp.terminate(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { finish() }
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                report["authorization"] = status.rawValue
                guard status == .authorized else { report["result"] = "speech recognition not authorised"; finish(); return }
                let locale = ScriptParser.speechLocale(for: script)
                report["locale"] = locale.identifier
                guard let rec = SFSpeechRecognizer(locale: locale) else { report["result"] = "no recogniser for locale"; finish(); return }
                report["onDeviceSupported"] = rec.supportsOnDeviceRecognition
                guard rec.isAvailable, rec.supportsOnDeviceRecognition else { report["result"] = "on-device recognition unavailable"; finish(); return }
                let req = SFSpeechURLRecognitionRequest(url: URL(fileURLWithPath: args.audio))
                req.requiresOnDeviceRecognition = true
                req.shouldReportPartialResults = true
                var partials = 0
                let task = rec.recognitionTask(with: req) { result, error in
                    DispatchQueue.main.async {
                        if let result {
                            partials += 1
                            m.heard(ScriptParser.transcriptKeys(result.bestTranscription.formattedString))
                            report["transcript"] = result.bestTranscription.formattedString
                        }
                        if error != nil || result?.isFinal == true {
                            report["result"] = error == nil ? "ok" : "error: \(error!.localizedDescription)"
                            report["partialResults"] = partials
                            report["tokenReached"] = m.currentToken
                            report["nextWord"] = m.currentToken < m.tokens.count ? m.tokens[m.currentToken].text : "(end)"
                            finish()
                        }
                    }
                }
                keep.append(rec); keep.append(task)
            }
        }
    }
    static let script = """
    Good morning everyone, and thank you for joining. Today I want to walk through three things: where the project stands, what we learned last month, and what happens next.

    First, the schedule. We are two weeks ahead on design and one week behind on testing. The testing delay comes from a supplier, not from our own team, and we expect to recover it by the end of the quarter.

    Second, what we learned. Small weekly reviews caught problems much earlier than the monthly ones did, so we are keeping them.
    """

    static func run(_ app: AppDelegate) {
        guard let dir else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let m = app.model
        m.script = script
        m.rebuild(resetPosition: true)
        var report: [String: Any] = [:]
        var shots = 0
        func snap(_ name: String) {
            guard let v = app.panelForTest?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")); shots += 1
            }
        }
        func at(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
        func stats(_ stamps: [Double]) -> [String: Any] {
            let d = zip(stamps.dropFirst(), stamps).map { $0 - $1 }.sorted()
            guard d.count > 10 else { return ["frames": d.count] }
            let median = d[d.count / 2]
            return ["frames": d.count, "medianMs": (median * 1e5).rounded() / 100, "p99Ms": (d[Int(Double(d.count) * 0.99)] * 1e5).rounded() / 100,
                    "maxMs": ((d.last ?? 0) * 1e5).rounded() / 100, "lateFrames": d.filter { $0 > median * 1.5 }.count]
        }

        at(0.4) {
            app.toggle()
            recording = true
            for i in 0..<14 { at(0.02 + Double(i) * 0.06) { snap(String(format: "open-%02d", i)) } }
        }
        at(1.6) {
            let s = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
            let mt = app.metricsForTest
            report["screen"] = "\(s?.frame ?? .zero) safeTop=\(s?.safeAreaInsets.top ?? -1) scale=\(s?.backingScaleFactor ?? 0) maxFPS=\(s?.maximumFramesPerSecond ?? 0)"
            report["metrics"] = "notch \(mt.notchW)x\(mt.notchH) body \(mt.bodyW)x\(mt.bodyH)"
            report["panel"] = "\(app.panelForTest?.frame ?? .zero) visible=\(app.panelForTest?.isVisible ?? false) sharing=\(app.panelForTest?.sharingType.rawValue ?? 99)"
            report["openAnimation"] = stats(app.frameIntervals); app.frameIntervals = []
            report["lines"] = m.lines.count
        }
        at(4.0) { snap("scroll-a"); report["scrollYAt4s"] = Double(m.scrollY) }
        at(5.0) { report["scrolling"] = stats(app.frameIntervals); app.frameIntervals = []; m.paused = true }
        at(5.8) { snap("paused"); report["scrollYPaused1"] = Double(m.scrollY) }
        at(6.4) { report["scrollYPaused2"] = Double(m.scrollY); m.paused = false }
        // simulated speech: what the recogniser would hand over, with a misheard word and a skipped word
        at(7.0) {
            m.restart(); m.voiceState = .following; m.rawLevel = 0.7
            let spoken = "good morning everyone and thank you for joining today i want to talk through three things where the project stands what we learned last month and what happens next first the schedule we are two weeks ahead on design".split(separator: " ").map(String.init)
            for i in 0..<spoken.count {
                at(Double(i) * 0.09) {
                    m.heard(Array(spoken[0...i]))
                    if i == 14 { snap("voice-mid") }
                    if i == spoken.count - 1 {
                        report["voiceTokenReached"] = m.currentToken
                        report["voiceTokenExpected"] = spoken.count      // one misheard word ("talk" for "walk"), same count
                        report["voiceNextWord"] = m.currentToken < m.tokens.count ? m.tokens[m.currentToken].text : "(end)"
                    }
                }
            }
        }
        at(11.4) { snap("voice-end"); report["voiceFollow"] = stats(app.frameIntervals); app.frameIntervals = []; m.rawLevel = 0 }
        at(11.8) {
            let t0 = CACurrentMediaTime()
            app.toggle()
            report["hideCallMs"] = ((CACurrentMediaTime() - t0) * 1e5).rounded() / 100
            for i in 0..<8 { at(0.02 + Double(i) * 0.06) { snap(String(format: "close-%02d", i)) } }
        }
        at(12.9) {
            report["closeAnimation"] = stats(app.frameIntervals)
            report["panelVisibleAfterHide"] = app.panelForTest?.isVisible ?? false
            report["shots"] = shots
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("report.json"))
            }
            NSApp.terminate(nil)
        }
    }
}
