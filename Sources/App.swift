import AppKit
import Carbon.HIToolbox
import SwiftUI
import Combine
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

/// The prompter never becomes the key window, so without this the first click on a button
/// would only try to focus the panel and the button would not react.
final class FirstClickHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Main window: the script and the controls

/// A small rounded tile with a white symbol, the way System Settings marks its rows.
struct SidebarTile: View {
    var symbol: String
    var color: Color

    static let palette: [Color] = [.blue, .purple, .pink, .orange, .green, .teal, .indigo]
    static func color(for id: String) -> Color {
        palette[Int(id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff }) % palette.count]
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.gradient))
            .accessibilityHidden(true)
    }
}

extension View {
    /// Liquid Glass buttons on macOS 26 and later; the usual bordered look before that.
    @ViewBuilder func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
        }
    }
}

/// What the main window remembers while it is open (this build has no SwiftUI @State macro).
final class WindowState: ObservableObject {
    @Published var showInspector = true
    @Published var query = ""
}

/// The main window, laid out the way Mac apps are: a source-list sidebar of scripts on the leading side,
/// the script itself in the middle, and an inspector for the prompter on the trailing side. The window
/// title and subtitle name the script; actions live in the toolbar.
struct MainView: View {
    @ObservedObject var model: Prompter
    @ObservedObject var library: ScriptLibrary
    @ObservedObject var ui: WindowState
    var toggle: () -> Void

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            editor
                .inspector(isPresented: $ui.showInspector) {
                    inspector
                        .inspectorColumnWidth(min: 270, ideal: 300, max: 360)
                }
        }
        .navigationTitle(ScriptLibrary.title(of: model.script))
        .navigationSubtitle(summary)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: toggle) {
                    Label(model.shown ? "Hide Prompter" : "Start Prompter",
                          systemImage: model.shown ? "stop.fill" : "play.fill")
                }
                .help(model.shown ? "Hide the prompter (⌃⌥Space)" : "Show the prompter at the notch (⌃⌥Space)")
                .glassButton(prominent: true)
                .disabled(model.tokens.isEmpty && !model.shown)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { ui.showInspector.toggle() } label: {
                    Label("Inspector", systemImage: "sidebar.trailing")
                }
                .help(ui.showInspector ? "Hide the inspector" : "Show the inspector")
            }
        }
        .frame(minWidth: 820, minHeight: 520)
        .alert("Delete “\(library.pendingDelete?.title ?? "")”?", isPresented: Binding(get: { library.pendingDelete != nil }, set: { if !$0 { library.pendingDelete = nil } })) {
            Button("Move to Trash", role: .destructive) { if let d = library.pendingDelete { library.delete(d.id) }; library.pendingDelete = nil }
            Button("Cancel", role: .cancel) { library.pendingDelete = nil }
        } message: {
            Text("You can get it back from the Trash.")
        }
    }

    // MARK: sidebar

    private var shownDocs: [ScriptDoc] {
        let q = ui.query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? library.docs : library.docs.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    private var sidebar: some View {
        List(selection: Binding(get: { library.selected }, set: { if let id = $0 { library.select(id) } })) {
            Section("Scripts") {
                ForEach(shownDocs) { doc in
                    HStack(spacing: 9) {
                        SidebarTile(symbol: "text.alignleft", color: SidebarTile.color(for: doc.id))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(doc.title).lineLimit(1)
                            Text("\(doc.words) word\(doc.words == 1 ? "" : "s") · \(doc.modified.formatted(.relative(presentation: .named)))")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(doc.id)
                    .contextMenu {
                        Button("Duplicate") { library.duplicate(doc.id) }
                        Divider()
                        Button("Move to Trash", role: .destructive) { library.pendingDelete = doc }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(BehindWindowBlur(material: .sidebar).ignoresSafeArea())
        .searchable(text: $ui.query, placement: .sidebar, prompt: "Search")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Button { library.newScript() } label: { Label("New Script", systemImage: "plus") }
                    .glassButton()
                    .help("New script (⌘N)")
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
    }

    // MARK: script

    private var editor: some View {
        Group {
            if library.docs.isEmpty {
                ContentUnavailableView {
                    Label("No Scripts", systemImage: "text.alignleft")
                } description: {
                    Text("Write what you want to say, then show it at the notch.")
                } actions: {
                    Button("New Script") { library.newScript() }
                }
            } else {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $model.script)
                        .font(.body)
                        .lineSpacing(4)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 16).padding(.top, 8)
                    if model.script.isEmpty {
                        Text("Type or paste your script. It stays on this Mac.")
                            .font(.body).foregroundStyle(.tertiary)
                            .padding(.horizontal, 21).padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                }
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
    }

    private var summary: String {
        let n = model.tokens.count
        guard n > 0 else { return "Empty" }
        let minutes = Double(n) / 150                       // a common presentation pace
        let time = minutes < 1 ? "under a minute" : "about \(Int(minutes.rounded())) min"
        return "\(n) word\(n == 1 ? "" : "s") · \(time) aloud"
    }

    // MARK: inspector

    private var inspector: some View {
        Form {
            Section {
                preview
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            }
            Section("Scrolling") {
                Toggle("Follow my voice", isOn: $model.voiceFollow)
                LabeledContent("Speed") {
                    Slider(value: $model.speed, in: 3...90) {
                        Text("Speed")
                    } minimumValueLabel: { Image(systemName: "tortoise") } maximumValueLabel: { Image(systemName: "hare") }
                    .labelsHidden()
                }
                .disabled(model.voiceFollow)
            }
            Section("Text") {
                Picker("Font", selection: $model.fontStyle) {
                    Text("Serif").tag(0); Text("Sans Serif").tag(1); Text("Monospaced").tag(2)
                }
                LabeledContent("Size") {
                    Slider(value: Binding(get: { Double(model.fontSize) }, set: { model.fontSize = CGFloat($0.rounded()) }), in: 12...44) {
                        Text("Size")
                    } minimumValueLabel: { Image(systemName: "textformat.size.smaller") } maximumValueLabel: { Image(systemName: "textformat.size.larger") }
                    .labelsHidden()
                }
            }
            Section("Prompter") {
                Picker("Width", selection: $model.sizePreset) {
                    Text("Compact").tag(0); Text("Regular").tag(1); Text("Wide").tag(2)
                }
                .pickerStyle(.segmented)
                Toggle("Liquid Glass", isOn: $model.glass)
                Toggle("Colour wave", isOn: $model.border)
            }
        }
        .formStyle(.grouped)
        .controlSize(.small)
    }

    /// A live miniature of the prompter, drawn by the same view that draws the real one.
    private var preview: some View {
        let m = StageMetrics(notchW: 150, notchH: 20, bodyW: model.bodyWidth, bodyH: model.bodyHeight)
        let scale = min(240 / m.panelSize.width, 1)
        return ZStack(alignment: .top) {
            Rectangle().fill(.quaternary)
            NotchStage(p: 1, metrics: m, model: model)
                .scaleEffect(scale, anchor: .top)
                .frame(width: m.panelSize.width * scale, height: m.panelSize.height * scale, alignment: .top)
        }
        .frame(height: m.panelSize.height * scale + 8)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the prompter")
    }
}

/// App-level settings (⌘,): things that apply to every script rather than to the one being edited.
struct SettingsView: View {
    @ObservedObject var model: Prompter

    var body: some View {
        TabView {
            Form {
                Section("Look") {
                    Toggle("Liquid Glass prompter", isOn: $model.glass)
                    Toggle("Progress widget while presenting", isOn: $model.widget)
                }
                Section {
                    Toggle("Hide the prompter from screen sharing", isOn: $model.ghost)
                } footer: {
                    Text("Others in a call or recording won’t see it, where macOS allows this.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Section("Anywhere on your Mac") {
                    shortcut("Show or hide the prompter", "⌃⌥Space")
                    shortcut("Pause or resume", "⌃⌥P")
                    shortcut("Back to the start", "⌃⌥R")
                    shortcut("Faster / slower", "⌃⌥↑  ⌃⌥↓")
                }
                Section("In NotchScript") {
                    shortcut("New script", "⌘N")
                    shortcut("Settings", "⌘,")
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Shortcuts", systemImage: "keyboard") }
        }
        .frame(width: 460, height: 400)
    }

    private func shortcut(_ title: String, _ keys: String) -> some View {
        LabeledContent(title) { Text(keys).monospaced().foregroundStyle(.secondary) }
    }
}

final class EditorController: NSObject {
    private var window: NSWindow?
    private var settingsWindow: NSWindow?
    private let ui = WindowState()
    private let model: Prompter
    let library: ScriptLibrary
    var toggle: () -> Void = {}

    init(model: Prompter, library: ScriptLibrary) { self.model = model; self.library = library }

    func snapshot(to path: String) {
        guard let v = window?.contentView?.superview ?? window?.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 640),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "NotchScript"
            w.toolbarStyle = .unified
            w.isReleasedWhenClosed = false
            let host = NSHostingController(rootView: MainView(model: model, library: library, ui: ui, toggle: { [weak self] in self?.toggle() }))
            host.sceneBridgingOptions = [.toolbars, .title]
            w.contentViewController = host
            w.setContentSize(NSSize(width: 1040, height: 640))
            w.center()
            w.setFrameAutosaveName("NotchScriptMain4")
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        guard let w = window else { return }
        if w.isVisible || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || SelfTest.dir != nil {
            w.makeKeyAndOrderFront(nil); return
        }
        // opening: the window rises out of a slightly smaller, transparent version of itself
        let end = w.frame
        let start = end.insetBy(dx: end.width * 0.03, dy: end.height * 0.03).offsetBy(dx: 0, dy: -8)
        w.alphaValue = 0
        w.setFrame(start, display: false)
        w.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.32
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            w.animator().alphaValue = 1
            w.animator().setFrame(end, display: true)
        }
    }

    func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 400),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "NotchScript Settings"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: SettingsView(model: model))
            w.center()
            w.setFrameAutosaveName("NotchScriptSettings")
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let model: Prompter = {
        let testing = SelfTest.dir != nil || SelfTest.speechArgs != nil || CommandLine.arguments.contains("--windowshot")
        guard testing else { return Prompter() }
        // test runs use the default settings and never touch the user's own
        let suite = "com.alexwang.notchscript.selftest"
        UserDefaults().removePersistentDomain(forName: suite)
        return Prompter(loadFromDisk: false, defaults: UserDefaults(suiteName: suite) ?? .standard)
    }()
    var frameIntervals: [Double] = []
    var panelForTest: NSPanel? { panel }
    var metricsForTest: StageMetrics { metrics }
    private var panel: NotchPanel?
    private lazy var widgetPanel = WidgetPanel(model: model)
    private var metrics = StageMetrics(notchW: 180, notchH: 0, bodyW: 460, bodyH: 110)
    private var statusItem: NSStatusItem!
    private lazy var library: ScriptLibrary = {
        if CommandLine.arguments.contains("--windowshot") {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("notchscript-shot-\(UUID().uuidString)")
            let lib = ScriptLibrary(model: model, directory: tmp)
            lib.create(text: "Quarterly update\nFirst, the schedule.")
            lib.create(text: "Interview answers\nTell me about a project you led.")
            lib.reload()
            return lib
        }
        return ScriptLibrary(model: model)
    }()
    private lazy var editor = EditorController(model: model, library: library)
    private let voice = VoiceFollower()
    private var link: CADisplayLink?
    private var lastTick = CACurrentMediaTime()
    private var readingKeys: [UInt32] = []
    private var scrollMonitor: Any?
    private var bodyRectOnScreen = NSRect.zero
    private var hostedMetrics: StageMetrics?
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: "NotchScript")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        buildMainMenu()
        if CommandLine.arguments.contains("--windowshot") { model.script = SelfTest.script }
        editor.toggle = { [weak self] in self?.toggle() }
        model.onHome = { [weak self] in self?.editor.show() }
        model.onClose = { [weak self] in self?.hide() }
        model.onSettings = { [weak self] in self?.editor.showSettings() }

        // settings changed from the window or a menu take effect straight away
        model.$ghost.dropFirst().receive(on: RunLoop.main).sink { [weak self] on in
            self?.panel?.sharingType = on ? .none : .readOnly
            self?.widgetPanel.setGhost(on)
        }.store(in: &bag)
        model.$widget.dropFirst().receive(on: RunLoop.main).sink { [weak self] on in
            guard let self, self.model.shown else { return }
            if on, let screen = self.targetScreen() { self.widgetPanel.place(on: screen, ghost: self.model.ghost) } else { self.widgetPanel.retire() }
        }.store(in: &bag)
        model.$voiceFollow.dropFirst().receive(on: RunLoop.main).sink { [weak self] on in
            guard let self, self.model.shown else { return }
            if on { self.startVoice() } else { self.voice.stop() }
        }.store(in: &bag)
        Publishers.Merge3(model.$sizePreset.dropFirst().map { _ in () }, model.$fontSize.dropFirst().map { _ in () },
                          model.$fontStyle.dropFirst().map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in if self?.model.shown == true { self?.relayout() } }
            .store(in: &bag)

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
        editor.show()
        if let i = CommandLine.arguments.firstIndex(of: "--windowshot"), i + 1 < CommandLine.arguments.count {
            let out = CommandLine.arguments[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.editor.snapshot(to: out)
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        if SelfTest.dir == nil && SelfTest.speechArgs == nil { library.flush() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { editor.show() }
        return true
    }

    private var prompterMenu: NSMenu?

    private func buildMainMenu() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            item.submenu = m
            main.addItem(item)
            return m
        }
        let app = submenu("NotchScript")
        app.addItem(withTitle: "About NotchScript", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        let settings = app.addItem(withTitle: "Settings…", action: #selector(settingsAction), keyEquivalent: ",")
        settings.target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide NotchScript", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit NotchScript", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = submenu("File")
        let newItem = file.addItem(withTitle: "New Script", action: #selector(newScriptAction), keyEquivalent: "n")
        newItem.target = self

        let edit = submenu("Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let prompter = submenu("Prompter")
        prompter.delegate = self
        prompterMenu = prompter

        let window = submenu("Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        let script = window.addItem(withTitle: "Script", action: #selector(editAction), keyEquivalent: "0")
        script.target = self
        NSApp.windowsMenu = window
        NSApp.mainMenu = main
    }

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
        if menu !== prompterMenu { add("Open NotchScript", #selector(editAction)) }
        add(model.paused ? "Resume" : "Pause", #selector(pauseAction), key: "p", mods: ctrlOpt)
        add("Back to Start", #selector(restartAction), key: "r", mods: ctrlOpt)
        menu.addItem(.separator())
        add("Follow My Voice", #selector(voiceAction), on: model.voiceFollow)
        add("Hide from Screen Sharing", #selector(ghostAction), on: model.ghost)
        add("Colour Wave", #selector(borderAction), on: model.border)
        menu.addItem(.separator())
        add("Faster", #selector(fasterAction), key: up, mods: ctrlOpt)
        add("Slower", #selector(slowerAction), key: down, mods: ctrlOpt)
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
        if menu !== prompterMenu {
            menu.addItem(.separator())
            add("Quit NotchScript", #selector(quitAction), key: "q")
        }
    }

    @objc private func toggleAction() { toggle() }
    @objc private func editAction() { editor.show() }
    @objc private func settingsAction() { editor.showSettings() }
    @objc private func restartAction() { model.restartWithReplay() }
    @objc private func pauseAction() { model.paused.toggle() }
    @objc private func voiceAction() { model.voiceFollow.toggle() }
    @objc private func ghostAction() { model.ghost.toggle() }
    @objc private func borderAction() { model.border.toggle() }
    @objc private func fasterAction() { model.speed = min(model.speed + 3, 90) }
    @objc private func slowerAction() { model.speed = max(model.speed - 3, 3) }
    @objc private func largerAction() { model.fontSize = min(model.fontSize + 2, 44) }
    @objc private func smallerAction() { model.fontSize = max(model.fontSize - 2, 12) }
    @objc private func sizeAction(_ sender: NSMenuItem) { model.sizePreset = sender.tag }
    @objc private func newScriptAction() { library.newScript(); editor.show() }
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
        panel.sharingType = model.ghost && SelfTest.dir == nil ? .none : .readOnly   // a self-test run may be screen-recorded
        let root = PrompterRoot(model: model, metrics: metrics, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        // keep the same hosting view unless the geometry really changed, so the open animation always has a rendered start state
        if hostedMetrics != metrics || panel.contentView == nil {
            panel.contentView = FirstClickHostingView(rootView: root)
            hostedMetrics = metrics
        }
        panel.ignoresMouseEvents = true
        bodyRectOnScreen = NSRect(x: screen.frame.midX - metrics.bodyW / 2, y: screen.frame.maxY - metrics.totalH,
                                  width: metrics.bodyW, height: metrics.totalH)
        panel.setFrame(frame, display: true)
    }

    func toggle() { model.shown ? hide() : show() }

    private func show() {
        model.elapsed = 0
        model.elapsedSeconds = 0
        relayout()
        if model.widget, let screen = targetScreen() { widgetPanel.place(on: screen, ghost: model.ghost && SelfTest.dir == nil) }
        guard let panel else { return }
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        // start the pour only after the closed state has been drawn once
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { self.model.shown = true }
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
                HotKeys.shared.register(key: kVK_ANSI_R) { [weak self] in self?.model.restartWithReplay() },
            ]
        }
    }

    func hide() {
        model.shown = false
        widgetPanel.retire()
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
    /// One black-on-white mask per frame of the opening and the closing, at the reference geometry
    /// (520 × 240 pt canvas, notch 185 × 34, prompter 444 wide with its floor at 170), for frame-by-frame checks.
    @MainActor static func renderFrames(to dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let m = StageMetrics(notchW: 185, notchH: 34, bodyW: 444, bodyH: 136)
        func shot(_ name: String, _ shape: PrompterLiquid) {
            let view = LiquidInk(shape: shape, size: CGSize(width: 520, height: 240), color: .black).frame(width: 520, height: 240).background(Color.white)
            let r = ImageRenderer(content: view)
            r.scale = 1
            guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { return }
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        for f in 0...60 { shot(String(format: "open-%02d", f), PrompterLiquid(f: CGFloat(f), closing: false, m: m)) }
        for f in 0...30 { shot(String(format: "close-%02d", f), PrompterLiquid(f: CGFloat(f), closing: true, m: m)) }
    }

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
        m.speed = 20
        var report: [String: Any] = [:]
        var shots = 0
        let noSnap = ProcessInfo.processInfo.environment["NS_NOSNAP"] != nil   // pure timing run
        func snap(_ name: String) {
            if noSnap { return }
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
        // restart while showing: gone in one frame, then the full opening again
        at(11.5) {
            m.restartWithReplay()
            report["restartCutShown"] = m.shown
            at(0.12) { report["restartReopened"] = m.shown; report["restartScrollY"] = Double(m.scrollY) }
        }
        at(12.6) {
            report["restartReplay"] = stats(app.frameIntervals); app.frameIntervals = []
            report["restartPanelVisible"] = app.panelForTest?.isVisible ?? false
        }
        at(12.8) {
            let t0 = CACurrentMediaTime()
            app.toggle()
            report["hideCallMs"] = ((CACurrentMediaTime() - t0) * 1e5).rounded() / 100
            for i in 0..<8 { at(0.02 + Double(i) * 0.06) { snap(String(format: "close-%02d", i)) } }
        }
        at(13.9) {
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
