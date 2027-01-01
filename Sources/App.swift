import AppKit
import Carbon.HIToolbox
import SwiftUI
import AVFoundation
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
        // The glass styles exist only in the macOS 26 SDK (Swift 6.2); older SDKs build the fallback.
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if prominent { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
        }
        #else
        if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
        #endif
    }
}

/// What the main window remembers while it is open (this build has no SwiftUI @State macro).
final class WindowState: ObservableObject {
    @Published var showInspector = true
    @Published var query = ""
    // Polish sheet
    @Published var showPolish = false
    @Published var tone = 1
    @Published var polishing = false
    @Published var polishProgress = 0.0
    @Published var polished: String?
    @Published var polishError: String?
    var polishRun = 0   // the latest press of Polish; an older run that finishes late changes nothing
}

/// The main window, laid out the way Mac apps are: a source-list sidebar of scripts and folders on the
/// leading side, the script itself in the middle, and an inspector for the prompter on the trailing side.
/// The window title and subtitle name the script; actions live in the toolbar.
struct MainView: View {
    @ObservedObject var model: Prompter
    @ObservedObject var library: ScriptLibrary
    @ObservedObject var ui: WindowState
    var toggle: () -> Void
    var dictate: () -> Void

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 330)
        } detail: {
            editor
                .inspector(isPresented: $ui.showInspector) {
                    inspector
                        .inspectorColumnWidth(min: 280, ideal: 310, max: 380)
                }
        }
        .navigationTitle(ScriptLibrary.title(of: model.script))
        .navigationSubtitle(summary)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: dictate) { Label("Dictate", systemImage: "mic") }
                    .help("Dictate into the script (⇧⌘D)")
                Button { ui.polished = nil; ui.polishError = nil; ui.showPolish = true } label: {
                    Label("Polish", systemImage: "wand.and.sparkles")
                }
                .help("Rewrite the script with Apple Intelligence (⇧⌘P)")
                .disabled(model.tokens.isEmpty)
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: toggle) {
                    Label(model.shown ? "Hide Prompter" : "Show Prompter",
                          systemImage: model.shown ? "stop.fill" : "play.fill")
                        .contentTransition(.symbolEffect(.replace))
                }
                .animation(Motion.ui(.smooth(duration: 0.25)), value: model.shown)
                .help(model.shown ? "Hide the prompter" : "Show the prompter at the notch")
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
        .frame(minWidth: 860, minHeight: 540)
        .sheet(isPresented: $ui.showPolish) { PolishSheet(model: model, library: library, ui: ui) }
        .alert("Delete “\(library.pendingDelete?.title ?? "")”?", isPresented: Binding(get: { library.pendingDelete != nil }, set: { if !$0 { library.pendingDelete = nil } })) {
            Button("Move to Trash", role: .destructive) { if let d = library.pendingDelete { library.delete(d.id) }; library.pendingDelete = nil }
            Button("Cancel", role: .cancel) { library.pendingDelete = nil }
        } message: {
            Text("You can get it back from the Trash.")
        }
        .alert("Rename Folder", isPresented: Binding(get: { library.renaming != nil }, set: { if !$0 { library.renaming = nil } })) {
            TextField("Name", text: $library.renameText)
            Button("Rename") { library.commitRename() }
            Button("Cancel", role: .cancel) { library.renaming = nil }
        }
        .alert("Your script could not be saved", isPresented: Binding(get: { !(library.saveProblem ?? "").isEmpty }, set: { if !$0 { library.saveProblem = "" } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(library.saveProblem ?? "") Your words are still here; copy them somewhere safe. NotchScript tries again with your next change.")
        }
    }

    // MARK: sidebar

    private func docs(in folder: String) -> [ScriptDoc] {
        library.docs.filter { $0.folder == folder && $0.matches(ui.query) }
    }

    private var sidebar: some View {
        List(selection: Binding(get: { library.selected }, set: { if let id = $0 { library.select(id) } })) {
            Section("Scripts") {
                ForEach(docs(in: "")) { row($0) }
            }
            ForEach(library.folders, id: \.self) { folder in
                Section {
                    ForEach(docs(in: folder)) { row($0) }
                    if docs(in: folder).isEmpty && ui.query.isEmpty {
                        Text("Empty folder").font(.caption).foregroundStyle(.tertiary)
                    }
                } header: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder")
                        Text(folder)
                    }
                    .contextMenu {
                        Button("New Script Here") { library.newScript(in: folder) }
                        Button("Rename…") { library.renaming = folder; library.renameText = folder }
                        Divider()
                        Button("Remove Folder (keep scripts)") { library.removeFolder(folder) }
                    }
                }
            }
        }
        .onDeleteCommand { library.pendingDelete = library.docs.first { $0.id == library.selected } }   // asks first
        .overlay {
            if !ui.query.trimmingCharacters(in: .whitespaces).isEmpty, !library.docs.contains(where: { $0.matches(ui.query) }) {
                ContentUnavailableView.search(text: ui.query)
            }
        }
        .animation(Motion.ui(.smooth(duration: 0.3)), value: library.docs.map(\.id))
        .animation(Motion.ui(.smooth(duration: 0.3)), value: library.folders)
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(BehindWindowBlur(material: .sidebar).ignoresSafeArea())
        .searchable(text: $ui.query, placement: .sidebar, prompt: "Search")
        .dropDestination(for: URL.self) { urls, _ in
            DispatchQueue.main.async { library.importAndReport(urls) }   // after the drop, so a message can't hold up the Finder
            return !urls.isEmpty
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 8) {
                Button { library.newScript(in: library.selectedFolder) } label: { Label("New Script", systemImage: "plus") }
                    .glassButton()
                    .help("New script (⌘N)")
                Spacer()
                Menu {
                    Button("New Folder") { library.newFolder() }
                    Button("Import Files…") { library.importWithPanel() }
                    Divider()
                    Button("Show Scripts Folder in Finder") { library.showInFinder() }
                } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("New folder or import")
                .accessibilityLabel("Library Actions")   // VoiceOver would otherwise read "ellipsis"
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
    }

    private func row(_ doc: ScriptDoc) -> some View {
        HStack(spacing: 9) {
            SidebarTile(symbol: "text.alignleft", color: SidebarTile.color(for: doc.id))
            VStack(alignment: .leading, spacing: 1) {
                Text(doc.title).lineLimit(1)
                Text("\(doc.words) word\(doc.words == 1 ? "" : "s")\(ScriptDoc.speakingTime(words: doc.words)) · \(doc.modified.formatted(.relative(presentation: .named)))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 3)
        .tag(doc.id)
        .contextMenu {
            Button("Duplicate") { library.duplicate(doc.id) }
            Button("Show in Finder") { library.showInFinder(doc.id) }
            Menu("Move To") {
                Button("Scripts") { library.move(doc.id, to: "") }.disabled(doc.folder.isEmpty)
                ForEach(library.folders, id: \.self) { f in
                    Button(f) { library.move(doc.id, to: f) }.disabled(doc.folder == f)
                }
            }
            Divider()
            Button("Move to Trash", role: .destructive) { library.pendingDelete = doc }
        }
    }

    // MARK: script

    private var editor: some View {
        Group {
            if library.docs.isEmpty {
                ContentUnavailableView {
                    Label("No Scripts", systemImage: "text.alignleft")
                } description: {
                    Text("Write what you want to say, or drop a text or Word file here.")
                } actions: {
                    Button("New Script") { library.newScript() }
                    Button("Import Files…") { library.importWithPanel() }
                }
            } else {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $model.script)
                        .id(library.selected)
                        .transition(.opacity.combined(with: .offset(y: 6)))
                        .font(.body)
                        .lineSpacing(4)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 16).padding(.top, 8)
                        .environment(\.layoutDirection, model.readsRightToLeft ? .rightToLeft : .leftToRight)
                    if model.script.isEmpty {
                        Text("Type, paste or dictate your script. Leave a blank line between sections.\n\nPress \(ShortcutStore.shared.combo(.toggle).display) to show it under the notch, wherever you are.")
                            .font(.body).foregroundStyle(.tertiary)
                            .padding(.horizontal, 21).padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                }
                .background(Color(nsColor: .textBackgroundColor))
                .animation(Motion.ui(.smooth(duration: 0.28)), value: library.selected)
            }
        }
        .animation(Motion.ui(.smooth(duration: 0.3)), value: library.docs.isEmpty)
    }

    private var summary: String {
        let n = model.spokenWords
        guard !model.tokens.isEmpty else { return "Empty" }
        let minutes = Double(n) / 150                       // a common presentation pace
        let time = minutes < 1 ? "under a minute" : "about \(Int(minutes.rounded())) min"
        let sections = model.sectionStarts.count
        return "\(n) word\(n == 1 ? "" : "s") · \(time) aloud" + (sections > 1 ? " · \(sections) sections" : "")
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
                if model.voiceFollow, let problem = model.voiceProblem {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(problem, systemImage: "mic.slash").font(.caption).foregroundStyle(.secondary)
                        if let settings = Prompter.privacySettings(for: problem) {
                            Button("Open Privacy Settings") { NSWorkspace.shared.open(settings) }.controlSize(.small)
                        }
                    }
                }
                LabeledContent("Speed") {
                    Slider(value: $model.speed, in: 3...90) {
                        Text("Speed")
                    } minimumValueLabel: { Image(systemName: "tortoise") } maximumValueLabel: { Image(systemName: "hare") }
                    .labelsHidden()
                }
                .disabled(!model.voiceState.usesSpeed)
                if model.scrollsAtSpeed && model.scrollSeconds > 0 {
                    Text(String(format: "At this speed the script takes %d:%02d", model.scrollSeconds / 60, model.scrollSeconds % 60))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Text") {
                Picker("Font", selection: $model.fontStyle) {
                    Text("Serif").tag(0); Text("Serif Italic").tag(3); Text("Sans Serif").tag(1)
                    Text("Rounded").tag(4); Text("Monospaced").tag(2)
                }
                LabeledContent("Size") {
                    Slider(value: Binding(get: { Double(model.fontSize) }, set: { model.fontSize = CGFloat($0.rounded()) }), in: 12...44) {
                        Text("Size")
                    } minimumValueLabel: { Image(systemName: "textformat.size.smaller") } maximumValueLabel: { Image(systemName: "textformat.size.larger") }
                    .labelsHidden()
                }
                LabeledContent("Colour") {
                    HStack(spacing: 7) {
                        ForEach(0..<Prompter.textColors.count, id: \.self) { i in
                            Button { model.textColor = i } label: {
                                Circle().fill(Color(nsColor: Prompter.textColors[i].1))
                                    .frame(width: 16, height: 16)
                                    .overlay(Circle().strokeBorder(Color.primary.opacity(model.textColor == i ? 0.9 : 0.15), lineWidth: model.textColor == i ? 2 : 1))
                                    .scaleEffect(model.textColor == i ? 1.12 : 1)
                                    .animation(Motion.ui(.spring(response: 0.3, dampingFraction: 0.6)), value: model.textColor)
                            }
                            .buttonStyle(.plain)
                            .help(Prompter.textColors[i].0)
                            .accessibilityLabel(Prompter.textColors[i].0 + " text")
                            .accessibilityAddTraits(model.textColor == i ? .isSelected : [])
                        }
                    }
                }
                Toggle("Right-to-left text", isOn: Binding(get: { model.readsRightToLeft }, set: { model.rtl = $0 }))
                    .disabled(model.scriptIsRTL)   // an Arabic or Hebrew script always does
            }
            Section("Prompter") {
                LabeledContent("Width") {
                    HStack {
                        Slider(value: Binding(get: { model.widthPt }, set: { model.widthPt = $0.rounded() }), in: 300...680).labelsHidden()
                        Text("\(Int(model.widthPt))").monospacedDigit().foregroundStyle(.secondary).frame(width: 32, alignment: .trailing)
                    }
                }
                Stepper("Lines shown: \(model.lineCount)", value: $model.lineCount, in: 2...6)
                Toggle("Liquid Glass", isOn: $model.glass)
                Toggle("Colour wave", isOn: $model.border)
            }
            Section("Timing") {
                LabeledContent("Target") {
                    HStack(spacing: 6) {
                        Text(model.targetMinutes > 0 ? "\(Int(model.targetMinutes)) min" : "Auto")
                            .monospacedDigit().foregroundStyle(.secondary)
                        Stepper("Target", value: $model.targetMinutes, in: 0...120, step: 1).labelsHidden()
                    }
                }
                Text(model.targetMinutes > 0 ? "The timer counts down to your target and then counts how far over you are."
                                             : "Auto uses the word count at about 150 words a minute.")
                    .font(.caption).foregroundStyle(.secondary)
                if model.scrollsAtSpeed, let speed = model.speedForTarget {
                    Button("Scroll to Finish in \(Int(model.targetMinutes)) min") { model.speed = speed }
                        .help("Sets the speed so that the whole script takes the target time")
                }
            }
            Section("Practice") {
                Picker("Memorise", selection: $model.memorize) {
                    ForEach(0..<Prompter.memorizeNames.count, id: \.self) { Text(Prompter.memorizeNames[$0]).tag($0) }
                }
                Toggle("Live captions", isOn: $model.captions)
                if model.captions {
                    Text("Shows what your Mac is playing — the people on a call — in the prompter instead of the script.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .controlSize(.small)
        .animation(Motion.ui(.smooth(duration: 0.3)), value: model.captions)
        .animation(Motion.ui(.smooth(duration: 0.3)), value: model.targetMinutes > 0)
    }

    /// A live miniature of the prompter, drawn by the same view that draws the real one.
    private var preview: some View {
        let m = StageMetrics(notchW: 150, notchH: 20, bodyW: model.bodyWidth, bodyH: model.bodyHeight)
        let scale = min(250 / m.panelSize.width, 1)
        return ZStack(alignment: .top) {
            Rectangle().fill(.quaternary)
            NotchStage(p: 1, metrics: m, model: model)
                .scaleEffect(scale, anchor: .top)
                .frame(width: m.panelSize.width * scale, height: m.panelSize.height * scale, alignment: .top)
        }
        .frame(height: m.panelSize.height * scale + 8)
        .frame(maxWidth: .infinity)
        .animation(Motion.ui(.spring(response: 0.5, dampingFraction: 0.86)), value: m)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the prompter")
    }
}

/// Rewrites the script in a chosen tone with Apple Intelligence, shows the result, and only replaces the
/// script when asked. The original is kept as its own script.
struct PolishSheet: View {
    @ObservedObject var model: Prompter
    @ObservedObject var library: ScriptLibrary
    @ObservedObject var ui: WindowState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Polish with Apple Intelligence").font(.title3.weight(.semibold))
            if let reason = Polisher.unavailableReason() {
                Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            } else {
                Picker("Tone", selection: $ui.tone) {
                    ForEach(0..<Polisher.tones.count, id: \.self) { Text(Polisher.tones[$0]).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(ui.polishing)
                ScrollView {
                    Text(ui.polished ?? model.script)
                        .font(.body)
                        .foregroundStyle(ui.polished == nil ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .frame(height: 260)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                if ui.polishing { ProgressView(value: ui.polishProgress).transition(.opacity) }
                if let err = ui.polishError { Text(err).font(.callout).foregroundStyle(.red) }
                Text(ui.polished == nil ? "Runs on this Mac. Names, facts and numbers are kept."
                                        : "Replacing keeps your original as a separate script.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { ui.showPolish = false }
                    .keyboardShortcut(.cancelAction)
                if ui.polished == nil {
                    Button("Polish") { run() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(ui.polishing || Polisher.unavailableReason() != nil)
                } else {
                    Button("Try Again") { run() }.disabled(ui.polishing)
                    Button("Replace Script") {
                        if let new = ui.polished {
                            library.saveCopy(text: Polisher.original(model.script), folder: library.selectedFolder)
                            model.script = new
                        }
                        ui.showPolish = false
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 520)
        .animation(Motion.ui(.smooth(duration: 0.3)), value: ui.polishing)
        .animation(Motion.ui(.smooth(duration: 0.35)), value: ui.polished)
    }

    private func run() {
        let text = model.script
        let tone = ui.tone
        ui.polishRun += 1
        let thisRun = ui.polishRun
        ui.polishing = true
        ui.polishError = nil
        ui.polishProgress = 0
        Task {
            do {
                let out = try await Polisher.polish(text, tone: tone) { p in
                    DispatchQueue.main.async { if thisRun == ui.polishRun { ui.polishProgress = p } }
                }
                await MainActor.run {
                    guard thisRun == ui.polishRun else { return }
                    ui.polishing = false
                    if Polisher.resultStillFits(source: text, current: model.script, sheetOpen: ui.showPolish), tone == ui.tone { ui.polished = out }
                }
            } catch {
                await MainActor.run {
                    guard thisRun == ui.polishRun else { return }
                    ui.polishing = false
                    if Polisher.resultStillFits(source: text, current: model.script, sheetOpen: ui.showPolish) { ui.polishError = error.localizedDescription }
                }
            }
        }
    }
}

/// App-level settings (⌘,): things that apply to every script rather than to the one being edited.
struct SettingsView: View {
    @ObservedObject var model: Prompter
    @ObservedObject var shortcuts = ShortcutStore.shared

    var body: some View {
        TabView {
            Form {
                Section("Look") {
                    Toggle("Liquid Glass prompter", isOn: $model.glass)
                    Toggle("Progress widget while presenting", isOn: $model.widget)
                    Picker("Show the prompter on", selection: $model.externalDisplay) {
                        Text("The screen with the notch").tag(false)
                        Text("An external display").tag(true)
                    }
                }
                Section("Behaviour") {
                    Picker("Count-in before scrolling", selection: $model.startDelay) {
                        Text("None").tag(0.0); Text("3 seconds").tag(3.0); Text("5 seconds").tag(5.0)
                    }
                    LabeledContent("Hide when idle") {
                        HStack {
                            Slider(value: Binding(get: { model.autoHideSeconds }, set: { model.autoHideSeconds = ($0 / 5).rounded() * 5 }), in: 0...120).labelsHidden()
                            Text(model.autoHideSeconds == 0 ? "Never" : "\(Int(model.autoHideSeconds)) s")
                                .monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                        }
                    }
                    Toggle("Show the prompter when a camera turns on", isOn: $model.cameraAutoShow)
                    Toggle("Presenter clicker: Page Down / Page Up move a page", isOn: $model.clicker)
                        .help("While the prompter is showing, Page Down and Page Up (what most presentation clickers send) move the script a page, even when another app is in front.")
                }
                Section {
                    Toggle("Hide the prompter from screen sharing", isOn: $model.ghost)
                } footer: {
                    Text("Others in a call or recording won’t see it, where macOS allows this.")
                        .foregroundStyle(.secondary)
                }
                OpenAtLoginSection()
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Section {
                    ForEach(ShortcutAction.allCases) { a in
                        LabeledContent {
                            ShortcutRecorder(action: a)
                        } label: {
                            Text(a.title)
                            Text(a.alwaysOn ? "Anywhere" : "While the prompter shows").font(.caption)
                        }
                    }
                } header: {
                    Text("Click a shortcut, then press the new keys. Esc cancels.")
                }
                Section("With NotchScript in front") {
                    shortcut("Pause or resume", "Space")
                    shortcut("Scroll a line", "↑  ↓")
                    shortcut("Scroll a page", "⇞  ⇟")
                    shortcut("Previous / next section", "←  →")
                    shortcut("Start / end of the script", "↖  ↘")
                    shortcut("Close the prompter", "Esc")
                }
                Section {
                    Button("Restore Default Shortcuts") { shortcuts.resetAll() }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Shortcuts", systemImage: "keyboard") }
        }
        .frame(width: 520, height: 520)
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
            let host = NSHostingController(rootView: MainView(model: model, library: library, ui: ui, toggle: { [weak self] in self?.toggle() }, dictate: { [weak self] in self?.dictate() }))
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

    func showPolish() {
        show()
        ui.polished = nil; ui.polishError = nil
        ui.showPolish = true
    }

    /// Puts the cursor at the end of the script and starts macOS dictation there.
    func dictate() {
        show()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let w = self?.window, let tv = Self.textView(in: w.contentView) else { NSSound.beep(); return }
            w.makeFirstResponder(tv)
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
            NSApp.sendAction(Selector(("startDictation:")), to: nil, from: self)
        }
    }

    /// Script › Remove Markdown Marks: what an import does, for a text that was pasted in. Undo brings them back.
    func removeMarkdown() {
        let wasShowing = window?.isVisible == true
        show()
        DispatchQueue.main.asyncAfter(deadline: .now() + (wasShowing ? 0 : 0.05)) { [weak self] in
            guard let tv = Self.textView(in: self?.window?.contentView) else { NSSound.beep(); return }
            Self.removeMarkdown(in: tv)
        }
    }

    static func removeMarkdown(in tv: NSTextView) {
        tv.insertText(ScriptLibrary.plainMarkdown(tv.string), replacementRange: NSRange(location: 0, length: (tv.string as NSString).length))
    }

    /// Edit › Find: the find bar over the script, for Find…, Find Next, Find Previous and Use Selection.
    func find(_ sender: NSMenuItem) {
        let wasShowing = window?.isVisible == true
        show()
        // a window just opened needs a moment before its text view exists, as in dictate()
        DispatchQueue.main.asyncAfter(deadline: .now() + (wasShowing ? 0 : 0.05)) { [weak self] in
            guard let w = self?.window, let tv = Self.textView(in: w.contentView) else { NSSound.beep(); return }
            tv.usesFindBar = true
            tv.isIncrementalSearchingEnabled = true
            if w.firstResponder !== tv { w.makeFirstResponder(tv) }
            tv.performFindPanelAction(sender)
        }
    }

    private static func textView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let tv = view as? NSTextView, tv.isEditable { return tv }
        for sub in view.subviews { if let tv = textView(in: sub) { return tv } }
        return nil
    }

    func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 520),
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
        let testing = SelfTest.dir != nil || SelfTest.speechArgs != nil || SelfTest.liveArgs != nil || CommandLine.arguments.contains("--windowshot")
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
        if SelfTest.dir != nil || SelfTest.speechArgs != nil || SelfTest.liveArgs != nil {
            // test runs edit the script; they get a folder of their own, never the user's scripts
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("notchscript-test-\(UUID().uuidString)")
            testFolder = tmp
            let chosen = UserDefaults.standard.string(forKey: "selectedScript")
            let lib = ScriptLibrary(model: model, directory: tmp)
            UserDefaults.standard.set(chosen, forKey: "selectedScript")   // opening it picked a test script; keep the user's choice
            return lib
        }
        return ScriptLibrary(model: model)
    }()
    private var testFolder: URL?
    private lazy var editor = EditorController(model: model, library: library)
    private let voice = VoiceFollower()
    private var link: CADisplayLink?
    private var lastTick = CACurrentMediaTime()
    private var readingKeys: [UInt32] = []
    private var toggleKey: UInt32?
    private var scrollMonitor: Any?
    private var keyMonitor: Any?
    private let camera = CameraWatcher()
    private var shownByCamera = false
    /// Counts shows and hides, so a delayed step of one that was overtaken does nothing.
    private var showHideCount = 0
    private let captionEngine = CaptionEngine()
    private var bodyRectOnScreen = NSRect.zero
    private var hostedMetrics: StageMetrics?
    private var hostedReduceMotion: Bool?
    private var shrinkWork: DispatchWorkItem?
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
        Publishers.Merge4(model.$widthPt.dropFirst().map { _ in () }, model.$fontSize.dropFirst().map { _ in () },
                          model.$fontStyle.dropFirst().map { _ in () }, model.$lineCount.dropFirst().map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in if self?.model.shown == true { self?.relayout() } }
            .store(in: &bag)
        model.$cameraAutoShow.receive(on: RunLoop.main).sink { [weak self] on in
            guard let self, SelfTest.dir == nil else { return }
            if on { self.camera.start() } else { self.camera.stop() }
        }.store(in: &bag)
        camera.onChange = { [weak self] on in self?.cameraChanged(on) }
        model.$clicker.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            if self?.model.shown == true { self?.registerReadingKeys() }
        }.store(in: &bag)
        library.$selected.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            // another script, perhaps in another language, while the prompter is showing
            guard let self, self.model.shown else { return }
            let wanted = ScriptParser.speechLocale(for: self.model.script)
            guard self.voice.locale?.identifier != wanted.identifier, self.model.voiceFollow, !self.model.tokens.isEmpty else { return }
            self.voice.stop()
            self.startVoice()
        }.store(in: &bag)
        model.$captions.dropFirst().receive(on: RunLoop.main).sink { [weak self] on in
            guard let self else { return }
            if on && self.model.shown { self.captionEngine.start(locale: ScriptParser.speechLocale(for: self.model.script)) }
            if !on { self.captionEngine.stop(); self.model.captionText = ""; self.model.captionNote = nil }
        }.store(in: &bag)
        captionEngine.onText = { [weak self] t in self?.model.captionText = t }
        captionEngine.onNote = { [weak self] n in self?.model.captionNote = n }
        model.$externalDisplay.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            if self?.model.shown == true { self?.relayout() }
        }.store(in: &bag)
        model.onAutoHide = { [weak self] in self?.hide() }

        ShortcutStore.shared.onChange = { [weak self] in self?.registerShortcuts() }
        registerShortcuts()
        // plain keys while NotchScript is the active app and the prompter is showing (not while typing a script)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.model.shown else { return e }
            if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isEditable { return e }
            if NSApp.keyWindow?.firstResponder is NSTextField { return e }
            // a focused list, slider, checkbox or button, or an open sheet, keeps its own keys
            if let w = NSApp.keyWindow, w.attachedSheet != nil || w.isSheet { return e }
            if let r = NSApp.keyWindow?.firstResponder, r is NSControl || r is NSTableView || r is NSCollectionView { return e }
            guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return e }
            switch Int(e.keyCode) {
            case kVK_Space: self.model.paused.toggle(); self.model.markActivity(); return nil
            case kVK_UpArrow: self.model.glide(by: -self.model.lineHeight); return nil
            case kVK_DownArrow: self.model.glide(by: self.model.lineHeight); return nil
            case kVK_LeftArrow: self.model.jumpSection(-1); return nil
            case kVK_RightArrow: self.model.jumpSection(1); return nil
            case kVK_PageUp: self.model.page(-1); return nil
            case kVK_PageDown: self.model.page(1); return nil
            case kVK_Home: self.model.glide(by: -self.model.maxScroll); return nil
            case kVK_End: self.model.glide(by: self.model.maxScroll); return nil
            case kVK_Escape: self.hide(); return nil
            default: return e
            }
        }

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
        if SelfTest.liveArgs != nil { SelfTest.runLive(self); return }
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
        if SelfTest.dir == nil && SelfTest.speechArgs == nil && SelfTest.liveArgs == nil { library.flush() }
        if let testFolder { try? FileManager.default.removeItem(at: testFolder) }   // a test run's own scripts
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { editor.show() }
        return true
    }

    /// Files dropped on the Dock icon, or opened with NotchScript from the Finder, are added as scripts.
    /// At launch this comes before applicationDidFinishLaunching, so the import waits for that to finish.
    func application(_ application: NSApplication, open urls: [URL]) {
        DispatchQueue.main.async { [self] in
            editor.show()
            library.importAndReport(urls)
        }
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
        let folderItem = file.addItem(withTitle: "New Folder", action: #selector(newFolderAction), keyEquivalent: "n")
        folderItem.keyEquivalentModifierMask = [.command, .shift]
        folderItem.target = self
        file.addItem(.separator())
        let importItem = file.addItem(withTitle: "Import…", action: #selector(importAction), keyEquivalent: "o")
        importItem.target = self
        let exportItem = file.addItem(withTitle: "Export as Text…", action: #selector(exportAction), keyEquivalent: "e")
        exportItem.keyEquivalentModifierMask = [.command, .shift]
        exportItem.target = self
        file.addItem(.separator())
        // the sidebar's right-click actions, reachable from the keyboard and VoiceOver too
        file.addItem(withTitle: "Duplicate Script", action: #selector(duplicateAction), keyEquivalent: "").target = self
        file.addItem(withTitle: "Move Script to Trash…", action: #selector(trashAction), keyEquivalent: "").target = self
        file.addItem(withTitle: "Rename Folder…", action: #selector(renameFolderAction), keyEquivalent: "").target = self
        file.addItem(withTitle: "Remove Folder (keep scripts)", action: #selector(removeFolderAction), keyEquivalent: "").target = self

        let edit = submenu("Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        let dict = edit.addItem(withTitle: "Dictate", action: #selector(dictateAction), keyEquivalent: "d")
        dict.keyEquivalentModifierMask = [.command, .shift]
        dict.target = self
        let find = NSMenu(title: "Find")
        for (title, key, mods, action) in [("Find…", "f", NSEvent.ModifierFlags.command, NSFindPanelAction.showFindPanel),
                                           ("Find Next", "g", .command, .next),
                                           ("Find Previous", "g", [.command, .shift], .previous),
                                           ("Use Selection for Find", "e", .command, .setFindString)] {
            let item = find.addItem(withTitle: title, action: #selector(findAction(_:)), keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            item.tag = Int(action.rawValue)
            item.target = self
        }
        edit.addItem(.separator())
        edit.addItem(withTitle: "Find", action: nil, keyEquivalent: "").submenu = find

        let scriptMenu = submenu("Script")
        let polish = scriptMenu.addItem(withTitle: "Polish with Apple Intelligence…", action: #selector(polishAction), keyEquivalent: "p")
        polish.keyEquivalentModifierMask = [.command, .shift]
        polish.target = self

        scriptMenu.addItem(withTitle: "Remove Markdown Marks", action: #selector(markdownAction), keyEquivalent: "").target = self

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
        func add(_ title: String, _ sel: Selector, key: String = "", mods: NSEvent.ModifierFlags = [.command], on: Bool? = nil) {
            let item = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            item.target = self
            if let on { item.state = on ? .on : .off }
            menu.addItem(item)
        }
        func addAction(_ title: String, _ sel: Selector, _ a: ShortcutAction, on: Bool? = nil) {
            let (k, m) = Self.menuKey(ShortcutStore.shared.combo(a))
            add(title, sel, key: k, mods: m, on: on)
        }
        addAction(model.shown ? "Hide Prompter" : "Show Prompter", #selector(toggleAction), .toggle)
        if menu !== prompterMenu { add("Open NotchScript", #selector(editAction)) }
        addAction(model.paused ? "Resume" : "Pause", #selector(pauseAction), .pause)
        addAction("Back to Start", #selector(restartAction), .restart)
        addAction("Previous Section", #selector(prevSectionAction), .previousSection)
        addAction("Next Section", #selector(nextSectionAction), .nextSection)
        menu.addItem(.separator())
        add("Follow My Voice", #selector(voiceAction), on: model.voiceFollow)
        addAction("Live Captions", #selector(captionsAction), .captions, on: model.captions)
        let mem = NSMenuItem(title: "Memorise", action: nil, keyEquivalent: "")
        let memSub = NSMenu()
        for (i, name) in Prompter.memorizeNames.enumerated() {
            let it = NSMenuItem(title: name, action: #selector(memorizeAction(_:)), keyEquivalent: "")
            it.target = self; it.tag = i; it.state = model.memorize == i ? .on : .off
            memSub.addItem(it)
        }
        mem.submenu = memSub
        menu.addItem(mem)
        add("Hide from Screen Sharing", #selector(ghostAction), on: model.ghost)
        add("Colour Wave", #selector(borderAction), on: model.border)
        menu.addItem(.separator())
        addAction("Faster", #selector(fasterAction), .faster)
        addAction("Slower", #selector(slowerAction), .slower)
        add("Larger Text", #selector(largerAction))
        add("Smaller Text", #selector(smallerAction))
        let size = NSMenuItem(title: "Prompter Size", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (i, name) in ["Compact", "Regular", "Wide"].enumerated() {
            let it = NSMenuItem(title: name, action: #selector(sizeAction(_:)), keyEquivalent: "")
            it.target = self; it.tag = i; it.state = Int(model.widthPt) == [380, 446, 560][i] ? .on : .off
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
    @objc private func prevSectionAction() { model.jumpSection(-1) }
    @objc private func nextSectionAction() { model.jumpSection(1) }
    @objc private func captionsAction() { model.captions.toggle() }
    @objc private func memorizeAction(_ sender: NSMenuItem) { model.memorize = sender.tag }
    @objc private func newFolderAction() { library.newFolder(); editor.show() }
    @objc private func importAction() { editor.show(); library.importWithPanel() }
    @objc private func exportAction() { editor.show(); library.exportWithPanel() }
    @objc private func duplicateAction() { if let id = library.selected { library.duplicate(id); editor.show() } }
    @objc private func trashAction() {   // asks first, as the sidebar's Move to Trash does
        guard let doc = library.docs.first(where: { $0.id == library.selected }) else { return }
        editor.show(); library.pendingDelete = doc
    }
    /// The folder of the open script; outside any folder there is nothing to rename or remove.
    @objc private func renameFolderAction() {
        let folder = library.selectedFolder
        guard !folder.isEmpty else { NSSound.beep(); return }
        editor.show(); library.renaming = folder; library.renameText = folder
    }
    /// The script and folder items are greyed out when there is nothing for them to act on.
    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(duplicateAction), #selector(trashAction): return library.selected != nil
        case #selector(exportAction): return !model.script.isEmpty
        case #selector(markdownAction): return ScriptLibrary.plainMarkdown(model.script) != model.script
        case #selector(renameFolderAction), #selector(removeFolderAction): return !library.selectedFolder.isEmpty
        default: return true
        }
    }
    @objc private func removeFolderAction() {
        let folder = library.selectedFolder
        guard !folder.isEmpty else { NSSound.beep(); return }
        library.removeFolder(folder)
    }
    @objc private func dictateAction() { editor.dictate() }
    @objc private func polishAction() { editor.showPolish() }
    @objc private func markdownAction() { editor.removeMarkdown() }
    @objc private func findAction(_ sender: NSMenuItem) { editor.find(sender) }

    /// The menu's key equivalent for a shortcut, so menus show what the person chose.
    static func menuKey(_ c: KeyCombo) -> (String, NSEvent.ModifierFlags) {
        var m: NSEvent.ModifierFlags = []
        if c.mods & controlKey != 0 { m.insert(.control) }
        if c.mods & optionKey != 0 { m.insert(.option) }
        if c.mods & shiftKey != 0 { m.insert(.shift) }
        if c.mods & cmdKey != 0 { m.insert(.command) }
        let k: String
        switch c.key {
        case kVK_Space: k = " "
        case kVK_UpArrow: k = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case kVK_DownArrow: k = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        case kVK_LeftArrow: k = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        case kVK_RightArrow: k = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        default:
            let n = KeyCombo.name(of: c.key)
            k = n.count == 1 ? n.lowercased() : ""
        }
        return (k, k.isEmpty ? [] : m)
    }
    @objc private func editAction() { editor.show() }
    @objc private func settingsAction() { editor.showSettings() }
    @objc private func restartAction() { model.restartWithReplay() }
    @objc private func pauseAction() { model.paused.toggle() }
    @objc private func voiceAction() { model.voiceFollow.toggle() }
    @objc private func ghostAction() { model.ghost.toggle() }
    @objc private func borderAction() { model.border.toggle() }
    @objc private func fasterAction() { changeSpeed(faster: true) }
    @objc private func slowerAction() { changeSpeed(faster: false) }

    /// From a shortcut or the menu, while reading: the pill says what the speed now is.
    private func changeSpeed(faster: Bool) {
        model.changeSpeed(faster: faster)
        model.showFlash(model.voiceFollow ? "Follow My Voice is on" : model.paceLabel)
    }
    @objc private func largerAction() { model.fontSize = min(model.fontSize + 2, 44) }
    @objc private func smallerAction() { model.fontSize = max(model.fontSize - 2, 12) }
    @objc private func sizeAction(_ sender: NSMenuItem) { model.sizePreset = sender.tag }
    @objc private func newScriptAction() { library.newScript(); editor.show() }
    @objc private func quitAction() { NSApp.terminate(nil) }
    @objc private func screensChanged() { if model.shown { relayout() } }

    // MARK: show / hide

    private func targetScreen() -> NSScreen? {
        let screens = NSScreen.screens
        let builtIn: [Bool] = screens.map { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(id.uint32Value) != 0
        }
        guard let i = Self.screenIndex(notched: screens.map { $0.safeAreaInsets.top > 0 }, builtIn: builtIn, external: model.externalDisplay) else {
            return NSScreen.main
        }
        return screens[i]
    }

    /// The screen the prompter opens on: under the notch, or, when asked, the first external display
    /// (one with its own camera; a laptop without a notch is built in but has none). Either way it
    /// falls back to the other kind, then the first.
    static func screenIndex(notched: [Bool], builtIn: [Bool], external: Bool) -> Int? {
        if external, let i = builtIn.firstIndex(of: false) { return i }
        return notched.firstIndex(of: !external) ?? (notched.isEmpty ? nil : 0)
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
        // the progress widget goes with the prompter, also when a display comes or goes
        if model.widget { widgetPanel.place(on: screen, ghost: model.ghost && SelfTest.dir == nil && SelfTest.liveArgs == nil) }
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
        panel.sharingType = model.ghost && SelfTest.dir == nil && SelfTest.liveArgs == nil ? .none : .readOnly   // a self-test run may be screen-recorded
        // one hosting view for as long as the notch is the same: size changes then animate inside it,
        // and the open animation always has a rendered start state
        // ... and the same Reduce Motion setting, which can be switched while the app runs
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if hostedMetrics?.notchW != metrics.notchW || hostedMetrics?.notchH != metrics.notchH || hostedReduceMotion != reduceMotion || panel.contentView == nil {
            hostedReduceMotion = reduceMotion
            let root = PrompterRoot(model: model, notchW: metrics.notchW, notchH: metrics.notchH,
                                    reduceMotion: reduceMotion)
            let host = FirstClickHostingView(rootView: root)
            host.sizingOptions = []
            panel.contentView = host
        }
        hostedMetrics = metrics
        panel.ignoresMouseEvents = true
        bodyRectOnScreen = NSRect(x: screen.frame.midX - metrics.bodyW / 2, y: screen.frame.maxY - metrics.totalH,
                                  width: metrics.bodyW, height: metrics.totalH)
        // Growing: make the window big enough first, then the liquid springs out to fill it.
        // Shrinking: let the liquid spring in first, then trim the window.
        shrinkWork?.cancel()
        let current = panel.frame
        if !panel.isVisible || (frame.width >= current.width && frame.height >= current.height) {
            panel.setFrame(frame, display: true)
        } else {
            let grown = NSRect(x: screen.frame.midX - max(frame.width, current.width) / 2,
                               y: screen.frame.maxY - max(frame.height, current.height),
                               width: max(frame.width, current.width), height: max(frame.height, current.height))
            panel.setFrame(grown, display: true)
            let work = DispatchWorkItem { [weak panel] in panel?.setFrame(frame, display: true) }
            shrinkWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
        }
    }

    func toggle() { model.shown ? hide() : show() }

    private func run(_ a: ShortcutAction) {
        model.markActivity()
        switch a {
        case .toggle: toggle()
        case .pause: model.paused.toggle()
        case .restart: model.restartWithReplay()
        case .faster: fasterAction()
        case .slower: slowerAction()
        case .previousSection: model.jumpSection(-1)
        case .nextSection: model.jumpSection(1)
        case .memorize: model.memorize = (model.memorize + 1) % Prompter.memorizeNames.count
        case .captions: model.captions.toggle()
        }
    }

    /// (Re)registers the global shortcuts: show/hide always, the rest only while the prompter is showing.
    private func registerShortcuts() {
        if let t = toggleKey { HotKeys.shared.unregister(t) }
        let c = ShortcutStore.shared.combo(.toggle)
        toggleKey = HotKeys.shared.register(key: c.key, modifiers: c.mods) { [weak self] in self?.run(.toggle) }
        if model.shown { registerReadingKeys() }
    }

    private func registerReadingKeys() {
        readingKeys.forEach(HotKeys.shared.unregister)
        readingKeys = ShortcutAction.allCases.filter { !$0.alwaysOn }.map { a in
            let c = ShortcutStore.shared.combo(a)
            return HotKeys.shared.register(key: c.key, modifiers: c.mods) { [weak self] in self?.run(a) }
        }
        // presenter clickers send plain Page Down / Page Up; taken only while the prompter shows
        if model.clicker {
            readingKeys += [(kVK_PageDown, 1), (kVK_PageUp, -1)].map { key, direction in
                HotKeys.shared.register(key: key, modifiers: 0) { [weak self] in self?.model.page(direction) }
            }
        }
    }

    private func cameraChanged(_ on: Bool) {
        guard model.cameraAutoShow else { return }
        if on && !model.shown && !model.tokens.isEmpty { shownByCamera = true; show() }
        if !on && model.shown && shownByCamera { hide() }
    }

    private func show() {
        model.beginShowing()
        relayout()
        guard let panel else { return }
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        // start the pour only after the closed state has been drawn once
        showHideCount += 1
        let thisShow = showHideCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            guard thisShow == self.showHideCount else { return }   // hidden again in the meantime
            self.model.shown = true
        }
        lastTick = CACurrentMediaTime()
        if link == nil {
            // driven by the display's own refresh (60 or 120 Hz), so every frame lands on a screen refresh
            let l = panel.displayLink(target: self, selector: #selector(frame(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }
        if model.voiceFollow { startVoice() }
        registerReadingKeys()
        model.markActivity()
        if model.captions { captionEngine.start(locale: ScriptParser.speechLocale(for: model.script)) }
    }

    func hide() {
        model.shown = false
        keepScreenOn(false)
        shownByCamera = false
        captionEngine.stop()
        widgetPanel.retire()
        model.hovering = false
        panel?.ignoresMouseEvents = true
        voice.stop()
        readingKeys.forEach(HotKeys.shared.unregister); readingKeys = []
        showHideCount += 1
        let thisHide = showHideCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, thisHide == self.showHideCount, !self.model.shown else { return }   // not if shown again since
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
        keepScreenOn(model.keepsScreenOn(now: now))
    }

    private var screenOn: NSObjectProtocol?
    private func keepScreenOn(_ on: Bool) {
        guard on != (screenOn != nil) else { return }
        if let held = screenOn { ProcessInfo.processInfo.endActivity(held); screenOn = nil } else {
            screenOn = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "The prompter is showing")
        }
    }

    private func startVoice() {
        if let live = SelfTest.liveArgs {
            voice.startFile(url: URL(fileURLWithPath: live.audio), locale: ScriptParser.speechLocale(for: model.script))
        } else {
            voice.start(locale: ScriptParser.speechLocale(for: model.script))
        }
    }
    var voiceForTest: VoiceFollower { voice }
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

    /// Which half of the prompter a short line stands in, from a drawing of it.
    @MainActor static func textSide(of text: String) -> String {
        let model = Prompter(loadFromDisk: false, defaults: UserDefaults(suiteName: "com.alexwang.notchscript.check") ?? .standard)
        model.script = text
        let r = ImageRenderer(content: ScrollingText(model: model, live: model.live, H: model.bodyHeight).background(Color.black))
        guard let tiff = r.nsImage?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return "nothing" }
        var left = 0, right = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) where (rep.colorAt(x: x, y: y)?.brightnessComponent ?? 0) > 0.7 {
                if x < rep.pixelsWide / 2 { left += 1 } else { right += 1 }
            }
        }
        return left == right ? "nothing" : left > right ? "left" : "right"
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
    /// --livetest audio out.json: the real prompter following a spoken audio file in real time
    static var liveArgs: (audio: String, out: String)? = {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--livetest"), i + 2 < a.count { return (a[i + 1], a[i + 2]) }
        return nil
    }()
    static var speechArgs: (audio: String, out: String)? = {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--speechtest"), i + 2 < a.count { return (a[i + 1], a[i + 2]) }
        return nil
    }()

    /// The whole app in real time: prompter open, voice-follow on, audio from a file instead of the microphone.
    /// Records when each word became current against when it ended in the audio, and every frame time.
    static func runLive(_ app: AppDelegate) {
        guard let args = liveArgs else { return }
        let m = app.model
        m.script = script
        m.rebuild(resetPosition: true)
        m.voiceFollow = true
        var advances: [[Double]] = []          // [wall seconds, audio end seconds, token before, token after]
        let t0 = CACurrentMediaTime()
        var audioStart = -1.0
        app.voiceForTest.onAudioStart = { audioStart = CACurrentMediaTime() - t0 }
        app.voiceForTest.onHeardAt = { _, audioEnd in
            // runs right after the matcher has moved (onHeard is called first)
            let tok = Double(m.currentToken)
            if let last = advances.last, last[3] == tok { return }
            advances.append([CACurrentMediaTime() - t0, audioEnd, advances.last?[3] ?? 0, tok])
        }
        recording = true
        app.toggle()
        func finish() {
            recording = false
            var report: [String: Any] = [:]
            report["frames"] = app.frameIntervals.count
            let d = zip(app.frameIntervals.dropFirst(), app.frameIntervals).map { $0 - $1 }.sorted()
            if d.count > 10 {
                report["frameMedianMs"] = (d[d.count / 2] * 1e5).rounded() / 100
                report["frameMaxMs"] = ((d.last ?? 0) * 1e5).rounded() / 100
                report["lateFrames"] = d.filter { $0 > d[d.count / 2] * 1.5 }.count
            }
            report["advances"] = advances
            report["audioStart"] = audioStart
            report["tokenReached"] = m.currentToken
            report["tokens"] = m.tokens.count
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: args.out))
            }
            NSApp.terminate(nil)
        }
        // the audio file sets the length; stop a little after it
        let seconds = (try? AVAudioFile(forReading: URL(fileURLWithPath: args.audio))).map { Double($0.length) / $0.processingFormat.sampleRate } ?? 30
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 4) { finish() }
    }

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
                            if let r = result {
                                report["segments"] = r.bestTranscription.segments.map { [$0.substring, $0.timestamp, $0.duration] as [Any] }
                            }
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

    /// Quick checks of the newer features, on a throw-away model state; results go into the report.
    static func featureChecks(_ m: Prompter) -> [String: Any] {
        var r: [String: Any] = [:]
        // a failed save is reported, not lost in silence
        let nowhere = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/script.txt")
        let ok = FileManager.default.temporaryDirectory.appendingPathComponent("ns-save-\(UUID().uuidString).txt")
        r["saveProblem"] = ScriptLibrary.save("words", to: nowhere) != nil && ScriptLibrary.save("words", to: ok) == nil
        r["saveKeepsWords"] = ScriptLibrary.checkSaveKeepsWords()
        try? FileManager.default.removeItem(at: ok)
        // and through the library: a folder that cannot be written to is said once, and cleared when saving works again
        let chosenBefore = UserDefaults.standard.string(forKey: "selectedScript")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ns-lib-\(UUID().uuidString)", isDirectory: true)
        let scratch = Prompter(loadFromDisk: false)
        let lib = ScriptLibrary(model: scratch, directory: folder)
        let fm = FileManager.default
        try? fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        scratch.script = "Edited while the folder is read-only"
        lib.flush()
        let failed = !(lib.saveProblem ?? "").isEmpty
        lib.saveProblem = ""                                  // as the alert's OK does
        scratch.script = "Edited again, still read-only"
        lib.flush()
        let quietSecondTime = lib.saveProblem == ""
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        scratch.script = "Edited after it is writable"
        lib.flush()
        let cleared = lib.saveProblem == nil
        try? fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        lib.create(text: "Imported into a read-only folder")
        let createReported = !(lib.saveProblem ?? "").isEmpty
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        r["saveProblemLibrary"] = "\(failed),\(quietSecondTime),\(cleared),\(createReported)"
        try? fm.removeItem(at: folder)
        UserDefaults.standard.set(chosenBefore, forKey: "selectedScript")
        // sections: three paragraphs separated by blank lines
        r["safeMoves"] = ScriptLibrary.checkSafeMoves()
        m.script = "One two three four.\n\nFive six seven eight.\n\nNine ten eleven twelve."
        r["pauseHoldsVoice"] = Prompter.checkPauseHoldsVoice()
        m.rebuild(resetPosition: true)
        r["cjkWidth"] = checkCJKWidth()
        r["sections"] = m.sectionStarts.count
        // library search looks inside the scripts, not just at their first lines
        let found = ScriptDoc(id: "x", folder: "", title: "Quarterly update", words: 9, modified: .now,
                              text: "Quarterly update\n\nThe café budget is fine.")
        r["searchText"] = [found.matches("CAFE"), found.matches("budget"), found.matches("quarterly"), !found.matches("pizza"), found.matches(" ")]
            .allSatisfy { $0 }
        func line() -> Int { Int((m.scrollDestination / m.lineHeight).rounded()) }
        r["importGuard"] = ScriptLibrary.checkLooksImportable()
        m.jumpSection(1); let l1 = line()
        r["importOther"] = checkImportOther()
        r["textEncodings"] = checkTextEncodings()
        m.jumpSection(1); let l2 = line()
        r["mixedLocale"] = checkMixedLocale()
        m.jumpSection(-1); let l3 = line()
        r["ideographicSpace"] = checkIdeographicSpace()
        r["sectionJumps"] = "\(l1),\(l2),\(l3)"
        // a presenter clicker page: all but one of the lines shown, and back
        m.script = String(repeating: "Words to read out loud on a line. ", count: 80)
        m.rebuild(resetPosition: true)
        m.restart()   // no glide left over from the checks above
        m.restart()   // no glide left over from the checks above
        m.page(1); let down = line()
        m.page(-1); let up = line()
        r["clickerPage"] = "\(down),\(up) of \(Int(m.visibleLines))"
        // memorise: roughly a quarter / half / three quarters of 400 words hidden
        r["captionSettings"] = checkCaptionSettings()   // (not part of memorise: a caption note links to its Privacy pane)
        var shares: [Int] = []
        r["polishChunksChinese"] = checkPolishChunksChinese()
        for level in 1...3 {
            m.memorize = level
            shares.append((0..<400).filter { m.hidden($0) }.count * 100 / 400)
        }
        r["polishResultFits"] = checkPolishResultFits()
        m.memorize = 4; shares.append((0..<400).filter { m.hidden($0) }.count * 100 / 400)
        r["pdfImport"] = checkPDFImport()
        m.memorize = 0
        r["polishLineEndings"] = checkPolishLineEndings()
        r["memorisePercent"] = shares.map(String.init).joined(separator: ",")
        // which screen: the notch by default, an external display when asked, falling back either way
        r["screenChoice"] = [
            AppDelegate.screenIndex(notched: [false, true], builtIn: [false, true], external: false) == 1,
            AppDelegate.screenIndex(notched: [true, false], builtIn: [true, false], external: true) == 1,
            AppDelegate.screenIndex(notched: [true], builtIn: [true], external: true) == 0,
            AppDelegate.screenIndex(notched: [false], builtIn: [true], external: false) == 0,
            AppDelegate.screenIndex(notched: [], builtIn: [], external: false) == nil,
            // a laptop without a notch, listed first, and an external display
            AppDelegate.screenIndex(notched: [false, false], builtIn: [true, false], external: true) == 1,
        ].allSatisfy { $0 }
        r["screens"] = NSScreen.screens.count
        // timer target
        r["subtitleImport"] = checkSubtitleImport()
        m.targetMinutes = 3; r["targetSeconds"] = m.targetSeconds; m.targetMinutes = 0
        // showing again mid-script keeps the talk timer; from the top it starts again
        do {
            m.script = String(repeating: "Words to read out loud. ", count: 60)
            m.rebuild(resetPosition: true)
            m.elapsed = 30; m.elapsedSeconds = 30
            m.nudge(by: m.lineHeight * 3)
            m.beginShowing(); let kept = m.elapsedSeconds
            m.restart(); m.elapsed = 30; m.elapsedSeconds = 30
            m.beginShowing(); let fromTop = m.elapsedSeconds
            m.nudge(by: m.maxScroll); m.elapsed = 30; m.elapsedSeconds = 30
            m.beginShowing(); let afterEnd = m.elapsedSeconds
            r["reshowKeepsTimer"] = kept == 30 && fromTop == 0 && afterEnd == 0
            m.elapsed = 0; m.elapsedSeconds = 0
        }
        // settings that change the layout
        r["importAlias"] = checkImportAlias()
        m.widthPt = 520; m.lineCount = 4
        r["pptxNotes"] = checkPPTXNotes()
        r["layout"] = "\(Int(m.bodyWidth))x\(Int(m.bodyHeight)) lines \(Int(m.visibleLines))"
        r["countInNotIdle"] = m.checkCountInNotIdle()
        // count-in: nothing moves for the first 3 seconds from the top, then the scroll starts
        do {
            let was = (m.shown, m.paused, m.startDelay, m.voiceState, m.elapsed)
            m.script = String(repeating: "Words to read out loud on a line. ", count: 80)
            m.rebuild(resetPosition: true)
            m.restart()   // no glide left over from the checks above
            m.voiceState = .off; m.paused = false; m.shown = true; m.startDelay = 3; m.elapsed = 0
            var t = CACurrentMediaTime()
            for _ in 0..<120 { t += 1.0 / 60; m.tick(dt: 1.0 / 60, now: t) }   // 2 s
            let still = m.scrollY == 0
            for _ in 0..<120 { t += 1.0 / 60; m.tick(dt: 1.0 / 60, now: t) }   // 4 s
            r["countIn"] = still && m.scrollY > 0
            (m.shown, m.paused, m.startDelay, m.voiceState, m.elapsed) = was
            m.restart()
        }
        m.widthPt = 446; m.lineCount = 3
        r["radicalKeys"] = checkRadicalKeys()
        r["numberKeys"] = ScriptParser.checkNumberKeys(m)
        // fonts all resolve
        r["fonts"] = (0...4).map { i -> String in m.fontStyle = i; return m.nsFont.fontName }.joined(separator: " | ")
        // a microphone problem is kept for the window after the prompter closes, and cleared once listening works
        let voiceBefore = m.voiceState
        let why = "Microphone access is off. Turn it on in System Settings › Privacy & Security › Microphone."
        m.voiceState = .denied(why); m.voiceState = .off
        let kept = m.voiceProblem == why
        m.voiceState = .denied(why)
        let followBefore = m.voiceFollow
        m.voiceFollow.toggle(); m.voiceFollow = followBefore
        let clearedByToggle = m.voiceProblem == nil
        m.voiceState = .denied(why)
        m.voiceState = .following
        r["voiceProblem"] = kept && clearedByToggle && m.voiceProblem == nil && Prompter.privacySettings(for: why) != nil
            && Prompter.privacySettings(for: "No microphone was found.") == nil
            && Prompter.privacySettings(for: Prompter.speechOff)?.absoluteString.hasSuffix("Privacy_SpeechRecognition") == true
            && Prompter.speechTurnedOff(.denied) && Prompter.speechTurnedOff(.restricted) && !Prompter.speechTurnedOff(.authorized) && !Prompter.speechTurnedOff(.notDetermined)
        m.voiceState = voiceBefore
        m.fontStyle = 0
        // at a fixed speed the time follows the scroll: half the speed, twice the time
        m.script = String(repeating: "Words to read out loud on a line. ", count: 80)
        m.rebuild(resetPosition: true)
        let speedWas = m.speed
        m.speed = 20; let at20 = m.scrollSeconds
        m.speed = 10; let at10 = m.scrollSeconds
        m.speed = speedWas
        r["scrollSeconds"] = "\(at20),\(at10) words \(m.estimatedSeconds)"
        // the progress widget's "of m:ss" is the same total as the timer pill's
        let voiceWas = m.voiceState
        m.voiceState = .off
        r["widgetTotal"] = m.targetSeconds == m.elapsedSeconds + m.scrollSecondsLeft && m.targetSeconds != m.estimatedSeconds
        m.voiceState = voiceWas
        // import: write a Word file with AppKit, read it back through the importer
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ns-import-\(UUID().uuidString).docx")
        r["outsideChanges"] = ScriptLibrary.checkOutsideChanges()
        let doc = NSAttributedString(string: "Imported heading\n\nThe body of an imported Word file.")
        r["importDocOdt"] = [("doc", NSAttributedString.DocumentType.docFormat), ("odt", .openDocument)].map { ext, type -> Bool in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("ns-import-\(UUID().uuidString).\(ext)")
            defer { try? FileManager.default.removeItem(at: file) }
            guard let data = try? doc.data(from: NSRange(location: 0, length: doc.length), documentAttributes: [.documentType: type]),
                  (try? data.write(to: file)) != nil else { return false }
            return ScriptLibrary.readText(file)?.contains("imported Word file") == true
                && ScriptLibrary.importTypes.contains { file.pathExtension == $0.preferredFilenameExtension }
        }.map(String.init).joined(separator: ",")
        if let data = try? doc.data(from: NSRange(location: 0, length: doc.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]) {
            try? data.write(to: tmp)
            r["importDocx"] = ScriptLibrary.readText(tmp)?.contains("imported Word file") == true
            try? FileManager.default.removeItem(at: tmp)
            r["autosaveOnce"] = ScriptLibrary.checkAutosaveOnce()
        }
        // Word paragraphs (one line break apart) become sections
        r["wordParagraphSections"] = ScriptLibrary.paragraphsAsSections("Intro\nFirst para.\nSecond para.\n\nAfter empty.") == "Intro\n\nFirst para.\n\nSecond para.\n\nAfter empty."
        // a Chinese text file saved as GBK, and one saved as UTF-16 by Notepad
        let gbk = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        r["importEncodings"] = [gbk, String.Encoding.utf16].map { enc -> Bool in
            let f = FileManager.default.temporaryDirectory.appendingPathComponent("ns-enc-\(UUID().uuidString).txt")
            defer { try? FileManager.default.removeItem(at: f) }
            guard let data = "你好世界, hello".data(using: enc), (try? data.write(to: f)) != nil else { return false }
            return ScriptLibrary.readText(f) == "你好世界, hello"
        }.allSatisfy { $0 }
        // a script file put in the library folder in GBK opens with its words, not empty
        let chosen = UserDefaults.standard.string(forKey: "selectedScript")
        let libDir = FileManager.default.temporaryDirectory.appendingPathComponent("ns-gbk-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: libDir, withIntermediateDirectories: true)
        try? "你好世界\n\n第二段".data(using: gbk)?.write(to: libDir.appendingPathComponent("gbk.txt"))
        let gbkModel = Prompter(loadFromDisk: false)
        let gbkLib = ScriptLibrary(model: gbkModel, directory: libDir)
        r["libraryEncodings"] = gbkLib.docs.first?.title == "你好世界" && gbkModel.script == "你好世界\n\n第二段"
        try? FileManager.default.removeItem(at: libDir)
        UserDefaults.standard.set(chosen, forKey: "selectedScript")
        // a bigger font keeps the reader on the same words
        let savedSize = m.fontSize
        m.script = (1...60).map { "Paragraph \($0) has a few words in it." }.joined(separator: "\n\n")
        m.fontSize = 24
        m.scrollY = CGFloat(30) * m.lineHeight
        let wordBefore = m.lines[30].tokens.lowerBound
        m.fontSize = 40
        r["fontChangeKeepsPlace"] = m.lineOfToken[wordBefore] == Int((m.scrollY / m.lineHeight).rounded())
        r["folderRenameClash"] = ScriptLibrary.checkFolderRenameClash()
        m.fontSize = savedSize
        // Markdown: marks are dropped, a rule still splits sections, "a - b" and 2*3*4 survive
        r["importMarkdown"] = ScriptLibrary.plainMarkdown("# Title ##\n\nSome **bold** and *soft* words, see [the notes](http://x.y).\n\n---\n\n- one\n2. two\n> said\n\nSo a - b, 2*3*4 and `code`.\n1999. That year.")
            == "Title\n\nSome bold and soft words, see the notes.\n\n\n\none\ntwo\nsaid\n\nSo a - b, 2*3*4 and code.\n1999. That year." 
        // shortcut names
        r["shortcutDisplay"] = ShortcutAction.allCases.map { ShortcutStore.shared.combo($0).display }.joined(separator: " ")
        // a speed shortcut says the new speed in the pill
        r["speedLabel"] = [20, 23, 3, 90].map { Prompter.speedLabel($0) }.joined(separator: ",")
        // camera and Apple Intelligence: just that they answer
        r["cameraInUse"] = CameraWatcher.cameraInUse()
        // Show in Finder picks the file, or the nearest folder that is still there
        let here = FileManager.default.temporaryDirectory
        r["finderTarget"] = ScriptLibrary.finderTarget(here.appendingPathComponent("gone-\(UUID().uuidString)/x.txt")).standardizedFileURL == here.standardizedFileURL
        r["polishAvailable"] = Polisher.unavailableReason() ?? "yes"
        // hide when idle: never while the text is still scrolling, but once it has stopped
        do {
            let was = (m.shown, m.paused, m.autoHideSeconds, m.onAutoHide, m.voiceState)
            var hides = 0
            m.script = String(repeating: "A line of words to read out loud. ", count: 120)
            m.rebuild(resetPosition: true)
            m.voiceState = .off; m.paused = false; m.shown = true; m.autoHideSeconds = 5
            m.onAutoHide = { hides += 1 }
            var t = CACurrentMediaTime()
            m.markActivity()
            for _ in 0..<600 { t += 1.0 / 60; m.tick(dt: 1.0 / 60, now: t) }   // 10 s of scrolling
            let whileScrolling = hides
            m.paused = true
            for _ in 0..<480 { t += 1.0 / 60; m.tick(dt: 1.0 / 60, now: t) }   // 8 s paused
            r["idleHideWhileScrolling"] = whileScrolling
            r["idleHideAfterPause"] = hides
            (m.shown, m.paused, m.autoHideSeconds, m.onAutoHide, m.voiceState) = was
        }
        r["polishChunks"] = Polisher.chunks(String(repeating: "word ", count: 250) + "\n\n" + String(repeating: "more ", count: 250)).count
        r["sidebarSpeakingTime"] = [10, 75, 450, 1234].map { ScriptDoc.speakingTime(words: $0) } == ["", " · 1 min", " · 3 min", " · 8 min"]
        return r
    }

    static func run(_ app: AppDelegate) {
        guard let dir else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let m = app.model
        m.script = script
        m.rebuild(resetPosition: true)
        m.speed = 20
        var report: [String: Any] = [:]
        report["speedSlider"] = VoiceState.checkUsesSpeed()
        report["checks"] = featureChecks(m)
        report["bracketNotes"] = ScriptParser.checkBracketNotes()
        m.script = "Good evening [pause] everyone\n\n大家好【看观众】今天"
        report["noteTokens"] = m.noteTokens.sorted().map { m.tokens[$0].text }.joined(separator: " ")
        report["notesStayVisible"] = m.checkNotesStayVisible()
        m.script = script
        m.rebuild(resetPosition: true)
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
        // resize while open: the liquid should spring to the new size without a dropped frame
        at(12.65) {
            m.voiceFollow = false; m.paused = true
            m.widthPt = 560; m.lineCount = 4
            snap("resize-start")
            at(0.25) { snap("resize-mid") }
        }
        at(13.45) {
            report["resizeAnimation"] = stats(app.frameIntervals); app.frameIntervals = []
            report["resizePanel"] = app.panelForTest.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "-"
            snap("resize-end")
            // glide to the next section: the text should travel there over several frames, not jump
            let y0 = m.scrollY
            m.jumpSection(1)
            at(0.05) { report["glideEarly"] = Double(m.scrollY - y0) }
            at(0.6) { report["glideDone"] = Double(m.scrollY - y0); report["glideTarget"] = Double(m.lineHeight) * Double(m.sectionStarts.dropFirst().first ?? 0) - Double(y0) }
        }
        at(14.2) {
            report["glideAnimation"] = stats(app.frameIntervals); app.frameIntervals = []
            m.widthPt = 446; m.lineCount = 3
        }
        at(15.0) {
            report["shrinkAnimation"] = stats(app.frameIntervals); app.frameIntervals = []
            report["shrinkPanel"] = app.panelForTest.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "-"
        }
        at(15.2) {
            let t0 = CACurrentMediaTime()
            app.toggle()
            report["hideCallMs"] = ((CACurrentMediaTime() - t0) * 1e5).rounded() / 100
            for i in 0..<8 { at(0.02 + Double(i) * 0.06) { snap(String(format: "close-%02d", i)) } }
        }
        // the panel is ordered out 0.5 s after hiding; on a busy machine (GitHub's runners) wait up to 3 s more
        func whenHidden(_ tries: Int = 30, _ f: @escaping () -> Void) {
            if tries > 0, app.panelForTest?.isVisible == true { at(0.1) { whenHidden(tries - 1, f) } } else { f() }
        }
        at(16.3) { whenHidden {
            report["closeAnimation"] = stats(app.frameIntervals)
            report["panelVisibleAfterHide"] = app.panelForTest?.isVisible ?? false
            report["shots"] = shots
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("report.json"))
            }
            NSApp.terminate(nil)
        } }
    }
}
