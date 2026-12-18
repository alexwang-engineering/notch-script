import SwiftUI
import AppKit

/// A small Liquid Glass panel in the top-right corner of the screen while the prompter is open:
/// how much of the script has been read, the time against the estimate, and the voice level.
/// It never takes clicks, so whatever is underneath stays usable.
struct ProgressWidget: View {
    @ObservedObject var model: Prompter
    static let size = CGSize(width: 300, height: 128)

    var body: some View { Content(model: model, live: model.live) }
}

private struct Content: View {
    @ObservedObject var model: Prompter
    @ObservedObject var live: LiveState

    var body: some View {
        let shown = model.shown && model.widget
        HStack(spacing: 0) {
            ring(value: progress, color: .green, symbol: "text.alignleft",
                 label: "\(Int((progress * 100).rounded()))%", caption: "Read")
            ring(value: timeFraction, color: model.elapsedSeconds > model.targetSeconds && model.targetSeconds > 0 ? .orange : .blue,
                 symbol: model.targetMinutes > 0 ? "timer" : "clock",
                 label: model.targetMinutes > 0 ? countdown : clock(model.elapsedSeconds),
                 caption: model.targetMinutes > 0 ? "left of \(clock(model.targetSeconds))" : "of \(clock(model.targetSeconds))")
            ring(value: model.voiceFollow ? Double(min(live.level, 1)) : 0, color: .purple,
                 symbol: model.voiceFollow ? "waveform" : "mic.slash",
                 label: model.voiceFollow ? voiceWord : "Off", caption: "Voice")
        }
        .padding(.horizontal, 14).padding(.vertical, 16)
        .frame(width: ProgressWidget.size.width, height: ProgressWidget.size.height)
        .darkGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), tint: 0.28)
        .environment(\.colorScheme, .dark)
        // rises into place as the prompter opens, sinks away as it closes
        .scaleEffect(shown ? 1 : 0.92, anchor: .top)
        .offset(y: shown ? 0 : -10)
        .opacity(shown ? 1 : 0)
        .animation(Motion.ui(.spring(response: 0.42, dampingFraction: 0.82)), value: shown)
        .frame(width: ProgressWidget.size.width + 24, height: ProgressWidget.size.height + 24)
        .accessibilityElement(children: .combine)
    }

    private var progress: Double { model.maxScroll > 0 ? Double(min(max(live.scrollY / model.maxScroll, 0), 1)) : 0 }

    private var timeFraction: Double {
        let total = model.targetSeconds
        return total > 0 ? min(Double(model.elapsedSeconds) / Double(total), 1) : 0
    }

    private var countdown: String {
        let left = model.targetSeconds - model.elapsedSeconds
        return left >= 0 ? clock(left) : "+" + clock(-left)
    }

    private var voiceWord: String {
        switch model.voiceState {
        case .following: return "On"
        case .denied: return "No mic"
        default: return "…"
        }
    }

    private func clock(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }

    private func ring(value: Double, color: Color, symbol: String, label: String, caption: String) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.13), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: max(value, 0.001))
                    .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(Motion.ui(.easeOut(duration: 0.25)), value: value)
                Image(systemName: symbol)
                    .contentTransition(.symbolEffect(.replace))
                    .animation(Motion.ui(.smooth(duration: 0.3)), value: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
            }
            .frame(width: 52, height: 52)
            VStack(spacing: 0) {
                Text(label).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.92))
                    .contentTransition(.numericText())
                    .animation(Motion.ui(.smooth(duration: 0.35)), value: label)
                Text(caption).font(.system(size: 10)).monospacedDigit().foregroundStyle(.white.opacity(0.55))
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

/// The borderless, click-through window that holds the widget.
final class WidgetPanel {
    private var panel: NSPanel?
    private let model: Prompter

    init(model: Prompter) { self.model = model }

    func place(on screen: NSScreen, ghost: Bool) {
        let w = ProgressWidget.size.width + 24, h = ProgressWidget.size.height + 24
        let vf = screen.visibleFrame
        let frame = NSRect(x: vf.maxX - w - 4, y: vf.maxY - h - 2, width: w, height: h)
        if panel == nil {
            let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.ignoresMouseEvents = true
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: ProgressWidget(model: model))
            host.sizingOptions = []          // the panel keeps the size given here
            host.frame = NSRect(origin: .zero, size: frame.size)
            p.contentView = host
            panel = p
        }
        panel?.sharingType = ghost ? .none : .readOnly
        panel?.setFrame(frame, display: true)
        panel?.orderFrontRegardless()
    }

    func setGhost(_ on: Bool) { panel?.sharingType = on ? .none : .readOnly }

    /// after the sink-away animation, take the window off screen
    func retire() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, !(self.model.shown && self.model.widget) else { return }
            self.panel?.orderOut(nil)
        }
    }
}
