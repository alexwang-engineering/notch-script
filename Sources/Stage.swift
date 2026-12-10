import SwiftUI

struct StageMetrics: Equatable {
    var notchW: CGFloat
    var notchH: CGFloat
    var bodyW: CGFloat
    var bodyH: CGFloat
    static let margin: CGFloat = 30
    var totalH: CGFloat { notchH + bodyH }
    var panelSize: CGSize { CGSize(width: bodyW + 2 * Self.margin, height: totalH + Self.margin) }
}

private func clamp01(_ x: CGFloat) -> CGFloat { min(max(x, 0), 1) }
private func smooth(_ x: CGFloat) -> CGFloat { let t = clamp01(x); return t * t * (3 - 2 * t) }
private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
private func easeOut(_ x: CGFloat) -> CGFloat { let t = clamp01(x); return 1 - (1 - t) * (1 - t) * (1 - t) }
private func easeIn(_ x: CGFloat) -> CGFloat { let t = clamp01(x); return t * t }

/// Timings in seconds, read frame by frame from a 60 fps recording of the reference motion.
///
/// Opening: a thin stream runs from the notch straight down to where the floor will be (2 frames); a flat lens
/// of ink spreads sideways along that floor (to ~0.13 s); it jumps to full width as two lobes with a dip where
/// the stream enters (to ~0.25 s); the liquid rises until it meets the top of the screen (to ~0.45 s) and settles
/// with a slight overshoot. The words fade in while it rises (0.30–0.50 s); the top controls come last (0.62–0.80 s).
///
/// Closing: words and controls go in ~4 frames; the sides draw in and the floor lifts (to ~0.20 s); it becomes a
/// rounded bulb hanging under the notch (to ~0.36 s), shrinks to a small drip and is pulled back up (to ~0.48 s).
enum Motion {
    static let openDuration: Double = 1.0
    static let closeDuration: Double = 0.44
}

/// The finished outline: flush with the top of the screen, straight sides, round lower corners.
func prompterOutline(cx: CGFloat, width w: CGFloat, bottom h: CGFloat, top: CGFloat = 0, radius: CGFloat = 30, closed: Bool = true) -> Path {
    let l = cx - w / 2, r = cx + w / 2
    let rad = max(0, min(radius, w / 2, h - top))
    var p = Path()
    p.move(to: CGPoint(x: l, y: top))
    p.addLine(to: CGPoint(x: l, y: h - rad))
    p.addArc(tangent1End: CGPoint(x: l, y: h), tangent2End: CGPoint(x: l + rad, y: h), radius: rad)
    p.addLine(to: CGPoint(x: r - rad, y: h))
    p.addArc(tangent1End: CGPoint(x: r, y: h), tangent2End: CGPoint(x: r, y: h - rad), radius: rad)
    p.addLine(to: CGPoint(x: r, y: top))
    if closed { p.closeSubpath() }
    return p
}

private func roundedBox(_ rect: CGRect, top: CGFloat, bottom: CGFloat) -> Path {
    Path(roundedRect: rect, cornerRadii: RectangleCornerRadii(topLeading: top, bottomLeading: bottom,
                                                               bottomTrailing: bottom, topTrailing: top))
}

private func notchPath(_ m: StageMetrics, cx: CGFloat) -> Path {
    guard m.notchW > 0, m.notchH > 0 else { return Path() }
    return Path(roundedRect: CGRect(x: cx - m.notchW / 2, y: -12, width: m.notchW, height: m.notchH + 12),
                cornerRadii: RectangleCornerRadii(topLeading: 0, bottomLeading: 10, bottomTrailing: 10, topTrailing: 0))
}

/// Concave curves where something narrower than the notch hangs from it.
private func fillets(_ m: StageMetrics, cx: CGFloat, width w: CGFloat, radius f: CGFloat) -> Path {
    guard f > 0.5 else { return Path() }
    var out = Path()
    for side: CGFloat in [-1, 1] {
        let edge = cx + side * w / 2
        let x0 = side < 0 ? edge - f : edge
        var sq = Path(CGRect(x: x0, y: m.notchH - 1, width: f, height: f + 1))
        let c = CGPoint(x: edge + side * f, y: m.notchH + f)
        sq = sq.subtracting(Path(ellipseIn: CGRect(x: c.x - f, y: c.y - f, width: 2 * f, height: 2 * f)))
        out = out.union(sq)
    }
    return out
}

/// The black ink, for both directions. `t` is seconds into the opening, `u` seconds into the closing.
struct PrompterLiquid: Shape {
    var t: CGFloat
    var u: CGFloat
    var closing: Bool
    var m: StageMetrics

    func path(in rect: CGRect) -> Path {
        closing ? closingPath(cx: rect.midX) : openingPath(cx: rect.midX)
    }

    private func openingPath(cx: CGFloat) -> Path {
        let W = m.bodyW, floor = m.totalH
        if t >= CGFloat(Motion.openDuration) - 0.2 {
            return prompterOutline(cx: cx, width: W, bottom: floor)
        }
        var path = notchPath(m, cx: cx)
        // a drop falls from the notch (4 frames); a thin stream follows it down and stays until the level reaches the top
        if t < 0.05 {
            let y = lerp(m.notchH + 10, floor - 6, easeIn(t / 0.04))
            path = path.union(Path(ellipseIn: CGRect(x: cx - 4, y: y - 4.6, width: 8, height: 9.2)))
        }
        if t > 0.02 && t < 0.58 {
            let end = lerp(m.notchH, floor - 6, easeIn((t - 0.015) / 0.028))
            let w = lerp(3.0, 1.6, clamp01(t / 0.45))
            path = path.union(Path(roundedRect: CGRect(x: cx - w / 2, y: m.notchH - 2, width: w, height: max(end - m.notchH + 2, 0.1)),
                                   cornerRadius: w / 2))
        }
        let sag = 2 * (1 - smooth((t - 0.52) / 0.15))                // the floor sits a touch low until it settles
        let bottom = floor + sag
        // the lens spreading along the floor
        if t > 0.03 && t < 0.36 {
            let k = easeOut((t - 0.03) / 0.19)
            let w = lerp(18, 0.86 * W, k), h = lerp(10, 46, easeOut((t - 0.025) / 0.12))
            path = path.union(Path(ellipseIn: CGRect(x: cx - w / 2, y: bottom - h + 1, width: w, height: h)))
        }
        // the body: full width, rising
        if t > 0.26 {
            let grow = easeOut((t - 0.26) / 0.08)
            let settle = smooth((t - 0.52) / 0.15)
            let w = lerp(lerp(0.86 * W, 1.02 * W, grow), W, settle)
            let rise1 = smooth((t - 0.27) / 0.12)                    // lens → low tub
            let rise2 = smooth((t - 0.37) / 0.19)                    // tub → full height (and past the top of the screen)
            let top = lerp(lerp(bottom - 40, bottom - 96, rise1), -44, rise2)
            let box = CGRect(x: cx - w / 2, y: top, width: w, height: bottom - top)
            path = path.union(roundedBox(box, top: min(lerp(60, 34, rise2), (bottom - top) / 2), bottom: min(30, (bottom - top) / 2)))
            // two lobes swelling above the surface, with a dip in the middle where the stream comes in
            let hump = 18 * sin(.pi * clamp01((t - 0.27) / 0.32))
            if hump > 0.4 {
                for side: CGFloat in [-1, 1] {
                    let lw = 0.50 * w, lh = 2 * (hump + 18)
                    let lx = cx + side * 0.24 * w - lw / 2
                    path = path.union(Path(ellipseIn: CGRect(x: lx, y: top - hump, width: lw, height: lh)))
                }
            }
        }
        return path
    }

    private func closingPath(cx: CGFloat) -> Path {
        let W = m.bodyW, floor = m.totalH
        var path = notchPath(m, cx: cx)
        let a = smooth((u - 0.02) / 0.13)                            // sides draw in, floor lifts
        let c = smooth((u - 0.13) / 0.15)                            // becomes a bulb under the notch
        let d = easeIn((u - 0.33) / 0.10)                            // a small drip, pulled back up
        var w = lerp(lerp(W, 0.62 * W, a), 0.31 * W, c)
        var bottom = lerp(lerp(floor, floor - 36, a), m.notchH + 54, c)
        w = lerp(w, 0.10 * W, smooth((u - 0.27) / 0.08))
        bottom = lerp(bottom, m.notchH + 22, smooth((u - 0.27) / 0.08))
        w = lerp(w, 8, d)
        bottom = lerp(bottom, m.notchH - 2, d)
        guard u < CGFloat(Motion.closeDuration) - 0.005, bottom > m.notchH else { return path }
        let r = lerp(30, w / 2, max(a * 0.6, c))
        path = path.union(prompterOutline(cx: cx, width: w, bottom: bottom, top: -12, radius: r))
        if m.notchW > w {
            path = path.union(fillets(m, cx: cx, width: w, radius: min(12, (m.notchW - w) / 2, bottom - m.notchH)))
        }
        return path
    }
}

/// The ribbon of colour lying along the floor of the prompter. Quiet, it is a faint line with a gentle hump;
/// with the voice, the hump lifts and the light spreads into the black above it.
struct ColourWave: View {
    var m: StageMetrics
    var level: CGFloat
    var phase: Double

    static let colors: [Color] = [
        Color(red: 0.24, green: 0.44, blue: 1.00), Color(red: 0.18, green: 0.80, blue: 0.76),
        Color(red: 0.58, green: 0.40, blue: 1.00), Color(red: 0.96, green: 0.34, blue: 0.72),
        Color(red: 1.00, green: 0.62, blue: 0.26),
    ]

    private func curve(_ size: CGSize, amp: CGFloat, shift: CGFloat, closed: Bool) -> Path {
        let cx = size.width / 2
        let l = cx - m.bodyW / 2, w = m.bodyW
        let base = m.totalH - 9
        let centre = cx + w * (0.10 * CGFloat(sin(phase * 0.23)) + shift)
        let spread = w * (0.24 + 0.03 * CGFloat(sin(phase * 0.31 + 1)))
        var p = Path()
        let steps = 90
        for i in 0...steps {
            let x = l + CGFloat(i) / CGFloat(steps) * w
            let g = exp(-pow((x - centre) / spread, 2))
            let ripple = 0.18 * sin((x - l) / w * 9 + CGFloat(phase) * 1.3) * g
            let pt = CGPoint(x: x, y: base - amp * (g + ripple))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        if closed {
            p.addLine(to: CGPoint(x: l + w, y: m.totalH + 6))
            p.addLine(to: CGPoint(x: l, y: m.totalH + 6))
            p.closeSubpath()
        }
        return p
    }

    var body: some View {
        GeometryReader { geo in
            let s = geo.size
            let gradient = LinearGradient(gradient: Gradient(stops: [
                .init(color: Self.colors[0], location: 0.0), .init(color: Self.colors[1], location: 0.28),
                .init(color: Self.colors[2], location: 0.50), .init(color: Self.colors[3], location: 0.72),
                .init(color: Self.colors[4], location: 1.0)]),
                startPoint: UnitPoint(x: (s.width / 2 - m.bodyW / 2) / max(s.width, 1), y: 0.5),
                endPoint: UnitPoint(x: (s.width / 2 + m.bodyW / 2) / max(s.width, 1), y: 0.5))
            let amp = 7 + 18 * level                          // stays under the last line even when loud
            let bright = Double(0.62 + 0.38 * level)
            ZStack {
                curve(s, amp: amp * 1.6 + 8, shift: 0, closed: true).fill(gradient)
                    .blur(radius: 20).opacity(0.16 + 0.45 * Double(level))
                curve(s, amp: amp, shift: 0, closed: false)
                    .stroke(gradient, style: StrokeStyle(lineWidth: 9, lineCap: .round)).blur(radius: 6).opacity(0.6 * bright)
                curve(s, amp: amp * 0.82, shift: 0.035, closed: false)
                    .stroke(gradient, style: StrokeStyle(lineWidth: 1.2, lineCap: .round)).opacity(0.55 * bright)
                curve(s, amp: amp, shift: 0, closed: false)
                    .stroke(gradient, style: StrokeStyle(lineWidth: 2.2, lineCap: .round)).opacity(bright)
            }
            // brightest under the hump, fading out towards the corners
            .mask(LinearGradient(stops: [
                .init(color: .black.opacity(0.0), location: (s.width / 2 - m.bodyW * 0.50) / max(s.width, 1)),
                .init(color: .black.opacity(0.55), location: (s.width / 2 - m.bodyW * 0.36) / max(s.width, 1)),
                .init(color: .black, location: (s.width / 2 - m.bodyW * 0.16) / max(s.width, 1)),
                .init(color: .black, location: (s.width / 2 + m.bodyW * 0.16) / max(s.width, 1)),
                .init(color: .black.opacity(0.55), location: (s.width / 2 + m.bodyW * 0.36) / max(s.width, 1)),
                .init(color: .black.opacity(0.0), location: (s.width / 2 + m.bodyW * 0.50) / max(s.width, 1))],
                startPoint: .leading, endPoint: .trailing))
        }
    }
}

/// The row along the top: home and a timer to the left of the notch; pause, settings and close to the right.
struct TopBar: View {
    var m: StageMetrics
    @ObservedObject var model: Prompter

    private static let grey = Color.white.opacity(0.46)

    private func clock(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }

    private var pillDot: Color {
        if model.paused { return Color.white.opacity(0.35) }
        switch model.voiceState {
        case .following: return Color(red: 0.30, green: 0.85, blue: 0.45)
        case .denied: return Color.red
        default: return Color(red: 1.0, green: 0.62, blue: 0.22)
        }
    }

    private var pillText: String {
        if case .denied = model.voiceState { return "Mic off" }
        if model.paused { return "Paused" }
        let total = model.estimatedSeconds
        return total > 0 ? "\(clock(model.elapsedSeconds)) / \(clock(total))" : clock(model.elapsedSeconds)
    }

    private func icon(_ name: String, size: CGFloat = 10.5, dim: Double = 1, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Self.grey.opacity(dim))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        let y = max(m.notchH, 30) / 2
        let left = m.panelSize.width / 2 - m.bodyW / 2
        let right = m.panelSize.width / 2 + m.bodyW / 2
        ZStack(alignment: .topLeading) {
            icon("house.fill", size: 10, dim: 0.62) { model.onHome?() }
                .position(x: left + 14, y: y)
            HStack(spacing: 4) {
                Circle().fill(pillDot).frame(width: 4.5, height: 4.5)
                Text(pillText)
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.46))
                    .lineLimit(1)
            }
            .padding(.horizontal, 7).padding(.vertical, 2.5)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .fixedSize()
            .position(x: left + 37 + pillWidth / 2, y: y)
            icon(model.paused ? "play.fill" : "pause.fill", size: 8.5) { model.paused.toggle() }
                .position(x: right - 107, y: y)
            icon("gearshape.fill", size: 11) { model.onHome?() }
                .position(x: right - 61, y: y)
            icon("xmark", size: 10) { model.onClose?() }
                .position(x: right - 15, y: y)
        }
        .frame(width: m.panelSize.width, height: m.panelSize.height, alignment: .topLeading)
    }

    private var pillWidth: CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
        return (pillText as NSString).size(withAttributes: [.font: font]).width + 22.5
    }
}

/// Everything that is drawn in the panel, as a function of the progress p (0 closed … 1 open).
struct NotchStage: View, Animatable {
    var p: CGFloat
    var closing = false
    var metrics: StageMetrics
    @ObservedObject var model: Prompter

    var animatableData: CGFloat {
        get { p }
        set { p = newValue }
    }

    static let accent = Color(red: 0.49, green: 0.96, blue: 0.82)

    var body: some View {
        let m = metrics
        let t = p * CGFloat(Motion.openDuration)                      // seconds into the opening
        let u = (1 - p) * CGFloat(Motion.closeDuration)               // seconds into the closing
        let words: CGFloat = closing ? 1 - smooth(u / 0.05) : smooth((t - 0.38) / 0.17)
        let chrome: CGFloat = closing ? 1 - smooth(u / 0.05) : smooth((t - 0.74) / 0.16)
        let colour: CGFloat = closing ? 1 - smooth(u / 0.10) : smooth((t - 0.08) / 0.10)
        let finish: CGFloat = closing ? 1 - smooth(u / 0.05) : smooth((t - 0.58) / 0.12)
        let areaH = m.bodyH - 4 - 26
        let sheen: CGFloat = closing ? 0 : smooth((t - 0.03) / 0.06) * (1 - smooth((t - 0.40) / 0.22))
        let liquid = PrompterLiquid(t: t, u: u, closing: closing, m: m)
        let cx = m.panelSize.width / 2
        ZStack(alignment: .top) {
            liquid.fill(Color(red: 0.016, green: 0.018, blue: 0.028))
                .shadow(color: .black.opacity(0.45 * Double(finish)), radius: 14, y: 5)
            // a faint cool light in the upper left and a warm one low on the right
            ZStack {
                RadialGradient(colors: [Color(red: 0.10, green: 0.42, blue: 0.48).opacity(0.22), .clear],
                               center: UnitPoint(x: (cx - m.bodyW * 0.42) / m.panelSize.width, y: 0.05),
                               startRadius: 0, endRadius: m.bodyW * 0.55)
                RadialGradient(colors: [Color(red: 0.60, green: 0.32, blue: 0.10).opacity(0.14), .clear],
                               center: UnitPoint(x: (cx + m.bodyW * 0.45) / m.panelSize.width, y: m.totalH / m.panelSize.height),
                               startRadius: 0, endRadius: m.bodyW * 0.40)
            }
            .mask(liquid.fill(Color.black))
            .opacity(Double(finish))
            if model.border {
                ColourWave(m: m, level: model.level, phase: model.phase)
                    .mask(liquid.fill(Color.black))
                    .opacity(Double(colour))
            }
            // while it pours, the ink catches a little light: a cool sheen from the top and a faint glassy edge
            if !closing && sheen > 0.01 {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.36, green: 0.40, blue: 0.62).opacity(0.20), Color(red: 0.20, green: 0.22, blue: 0.36).opacity(0.05)],
                                   startPoint: .top, endPoint: .bottom)
                        .mask(liquid.fill(Color.black))
                    liquid.stroke(Color.white.opacity(0.13), lineWidth: 1)
                }
                // only on the ink below the hardware notch
                .mask(VStack(spacing: 0) { Color.clear.frame(height: m.notchH + 1); Color.black })
                .opacity(Double(sheen))
            }
            // a hairline rim along the sides and the floor
            prompterOutline(cx: cx, width: m.bodyW - 1, bottom: m.totalH - 0.5, top: m.notchH * 0.5, radius: 29.5, closed: false)
                .stroke(LinearGradient(colors: [Color(red: 0.55, green: 0.66, blue: 0.85).opacity(0.0),
                                                Color(red: 0.55, green: 0.66, blue: 0.85).opacity(0.22)],
                                       startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .opacity(Double(finish))
            VStack(spacing: 0) {
                Color.clear.frame(height: m.notchH + 4)
                ZStack {
                    if model.lines.isEmpty {
                        Text("No script yet. Add one in the NotchScript window.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white.opacity(0.5))
                            .frame(width: model.textWidth)
                    } else {
                        textArea(height: areaH)
                            .mask(LinearGradient(stops: [.init(color: .clear, location: 0.0), .init(color: .black, location: 0.05),
                                                         .init(color: .black, location: 0.93), .init(color: .clear, location: 1.0)],
                                                 startPoint: .top, endPoint: .bottom))
                    }
                }
                .frame(width: m.bodyW, height: areaH)
                .opacity(Double(words))
            }
            .frame(width: m.bodyW)
            TopBar(m: m, model: model)
                .opacity(Double(chrome))
        }
        .frame(width: m.panelSize.width, height: m.panelSize.height, alignment: .top)
    }

    private func textArea(height H: CGFloat) -> some View {
        let lh = model.lineHeight
        // The first three lines fill the prompter at the start and the last three at the end:
        // the text only starts to move once the reading line has reached the middle row.
        let upper = max(lh, model.maxScroll - lh)
        let shownY = model.lines.count >= 3 ? min(max(model.scrollY, lh), upper) : model.maxScroll / 2
        let centre = shownY / lh
        let half = Int(H / lh / 2) + 2
        let first = max(0, Int(centre) - half)
        let last = min(model.lines.count - 1, Int(centre) + half)
        let indices = first <= last ? Array(first...last) : []
        return ZStack(alignment: .topLeading) {
            ForEach(indices, id: \.self) { i in
                lineText(i)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: model.textWidth, height: lh, alignment: .leading)
                    .offset(y: H / 2 - lh / 2 + CGFloat(i) * lh - shownY)
            }
        }
        .frame(width: model.textWidth, height: H, alignment: .topLeading)
        .clipped()
    }

    private func lineText(_ i: Int) -> Text {
        let line = model.lines[i]
        let font: Font
        switch model.fontStyle {
        case 2: font = .system(size: model.fontSize, weight: .medium, design: .monospaced)
        case 1: font = .system(size: model.fontSize, weight: .semibold)
        default: font = .system(size: model.fontSize, weight: .bold, design: .serif)
        }
        let plain = Color(white: 0.93)
        let dim = Color.white.opacity(0.34)
        var out = Text("")
        for tk in line.tokens {
            let tok = model.tokens[tk]
            var color = plain
            if model.wordTracking {
                color = tk < model.currentToken ? dim : (tk == model.currentToken ? Self.accent : plain)
            }
            out = out + Text(tok.text + (tok.spaceAfter && tk + 1 < line.tokens.upperBound ? " " : "")).foregroundColor(color)
        }
        return out.font(font)
    }
}

/// Feeds the model into the animatable stage and runs the open/close clock.
struct PrompterRoot: View {
    @ObservedObject var model: Prompter
    var metrics: StageMetrics
    var reduceMotion: Bool

    var body: some View {
        if reduceMotion {
            NotchStage(p: 1, metrics: metrics, model: model)
                .opacity(model.shown ? 1 : 0)
                .animation(.easeInOut(duration: 0.2), value: model.shown)
        } else {
            // linear in time: the easing of each stage lives in the shapes themselves
            NotchStage(p: model.shown ? 1 : 0, closing: !model.shown, metrics: metrics, model: model)
                .animation(.linear(duration: model.shown ? Motion.openDuration : Motion.closeDuration), value: model.shown)
        }
    }
}
