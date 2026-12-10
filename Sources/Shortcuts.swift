import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A key with its modifiers, in Carbon terms (what RegisterEventHotKey takes).
struct KeyCombo: Equatable, Codable {
    var key: Int
    var mods: Int

    static let ctrlOpt = controlKey | optionKey

    var display: String {
        var s = ""
        if mods & controlKey != 0 { s += "⌃" }
        if mods & optionKey != 0 { s += "⌥" }
        if mods & shiftKey != 0 { s += "⇧" }
        if mods & cmdKey != 0 { s += "⌘" }
        return s + KeyCombo.name(of: key)
    }

    static func name(of key: Int) -> String {
        switch key {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Escape: return "⎋"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        default: break
        }
        let fKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]
        if let i = fKeys.firstIndex(of: key) { return "F\(i + 1)" }
        return letters[key] ?? "#\(key)"
    }

    private static let letters: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F",
        kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
        kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z", kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/",
        kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`",
    ]

    static func carbonMods(_ f: NSEvent.ModifierFlags) -> Int {
        var m = 0
        if f.contains(.control) { m |= controlKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.shift) { m |= shiftKey }
        if f.contains(.command) { m |= cmdKey }
        return m
    }
}

/// Everything that can have a global shortcut.
enum ShortcutAction: String, CaseIterable, Identifiable {
    case toggle, pause, restart, faster, slower, previousSection, nextSection, memorize, captions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .toggle: return "Show or hide the prompter"
        case .pause: return "Pause or resume"
        case .restart: return "Back to the start"
        case .faster: return "Faster"
        case .slower: return "Slower"
        case .previousSection: return "Previous section"
        case .nextSection: return "Next section"
        case .memorize: return "Memorise: hide more words"
        case .captions: return "Live captions on or off"
        }
    }

    /// Only the show/hide shortcut works all the time; the rest work while the prompter is showing,
    /// so they don't take keys away from other apps the rest of the day.
    var alwaysOn: Bool { self == .toggle }

    var defaultCombo: KeyCombo {
        let k: Int
        switch self {
        case .toggle: k = kVK_Space
        case .pause: k = kVK_ANSI_P
        case .restart: k = kVK_ANSI_R
        case .faster: k = kVK_UpArrow
        case .slower: k = kVK_DownArrow
        case .previousSection: k = kVK_LeftArrow
        case .nextSection: k = kVK_RightArrow
        case .memorize: k = kVK_ANSI_M
        case .captions: k = kVK_ANSI_C
        }
        return KeyCombo(key: k, mods: KeyCombo.ctrlOpt)
    }
}

/// The shortcuts the person has chosen, kept in UserDefaults.
final class ShortcutStore: ObservableObject {
    static let shared = ShortcutStore()
    @Published private(set) var combos: [ShortcutAction: KeyCombo] = [:]
    var onChange: (() -> Void)?

    private init() {
        for a in ShortcutAction.allCases {
            if let data = UserDefaults.standard.data(forKey: "shortcut." + a.rawValue),
               let c = try? JSONDecoder().decode(KeyCombo.self, from: data) {
                combos[a] = c
            } else {
                combos[a] = a.defaultCombo
            }
        }
    }

    func combo(_ a: ShortcutAction) -> KeyCombo { combos[a] ?? a.defaultCombo }

    /// Returns the action that already uses this combination, if another one does.
    func clash(_ c: KeyCombo, except a: ShortcutAction) -> ShortcutAction? {
        ShortcutAction.allCases.first { $0 != a && combo($0) == c }
    }

    func set(_ a: ShortcutAction, _ c: KeyCombo) {
        combos[a] = c
        if let data = try? JSONEncoder().encode(c) { UserDefaults.standard.set(data, forKey: "shortcut." + a.rawValue) }
        onChange?()
    }

    func resetAll() {
        for a in ShortcutAction.allCases {
            combos[a] = a.defaultCombo
            UserDefaults.standard.removeObject(forKey: "shortcut." + a.rawValue)
        }
        onChange?()
    }
}

/// A button that shows a shortcut and, when clicked, records the next key combination pressed.
/// Escape cancels; a combination needs ⌃, ⌥ or ⌘ (or an F key) so plain typing is never captured.
struct ShortcutRecorder: View {
    var action: ShortcutAction
    @ObservedObject var store = ShortcutStore.shared
    @StateObject private var state = RecorderState()

    var body: some View {
        HStack(spacing: 6) {
            if let msg = state.message {
                Text(msg).font(.caption).foregroundStyle(.orange).lineLimit(1)
            }
            Button {
                state.recording ? state.stop() : state.start(for: action, store: store)
            } label: {
                Text(state.recording ? "Type shortcut…" : store.combo(action).display)
                    .monospaced()
                    .frame(minWidth: 86)
            }
            .buttonStyle(.bordered)
            .tint(state.recording ? .accentColor : nil)
        }
    }
}

final class RecorderState: ObservableObject {
    @Published var recording = false
    @Published var message: String?
    private var monitor: Any?

    func start(for action: ShortcutAction, store: ShortcutStore) {
        stop()
        recording = true
        message = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if Int(e.keyCode) == kVK_Escape && e.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                self.stop(); return nil
            }
            let mods = KeyCombo.carbonMods(e.modifierFlags)
            let isF = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12].contains(Int(e.keyCode))
            guard mods & (controlKey | optionKey | cmdKey) != 0 || isF else {
                self.message = "Add ⌃, ⌥ or ⌘"
                return nil
            }
            let c = KeyCombo(key: Int(e.keyCode), mods: mods)
            if let other = store.clash(c, except: action) {
                self.message = "Used by “\(other.title)”"
                return nil
            }
            store.set(action, c)
            self.stop()
            return nil
        }
    }

    func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        recording = false
    }

    deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
}
