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

/// Timings, in seconds, measured frame by frame from a 60 fps screen recording of the reference motion:
/// a drop falls from the notch, lands and spreads along the floor of the prompter, the liquid rises to fill it,
/// then the words come up. Closing: words go, the body narrows into a rounded blob and is drawn back up.
enum Motion {
    static let openDuration: Double = 0.72
    static let closeDuration: Double = 0.42
}

/// The finished prompter outline: flush with the top of the screen, straight sides, eased lower corners.
private func bodyOutline(cx: CGFloat, width w: CGFloat, height h: CGFloat, radius: CGFloat, open: Bool = false) -> Path {
    let l = cx - w / 2, r = cx + w / 2
    let rad = min(radius, w / 2, h)
    let d = min(rad * 1.28, w / 2, h), k: CGFloat = 0.72
    var p = Path()
    p.move(to: CGPoint(x: l, y: 0))
    p.addLine(to: CGPoint(x: l, y: h - d))
    p.addCurve(to: CGPoint(x: l + d, y: h), control1: CGPoint(x: l, y: h - d + d * k), control2: CGPoint(x: l + d - d * k, y: h))
    p.addLine(to: CGPoint(x: r - d, y: h))
    p.addCurve(to: CGPoint(x: r, y: h - d), control1: CGPoint(x: r - d + d * k, y: h), control2: CGPoint(x: r, y: h - d + d * k))
    p.addLine(to: CGPoint(x: r, y: 0))
    if !open { p.closeSubpath() }
    return p
}

/// The black liquid while the prompter opens. `t` is seconds since the start.
struct OpeningLiquid: Shape {
    var t: CGFloat
    var m: StageMetrics

    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let floor = m.totalH
        var path = Path()
        if m.notchW > 0 && m.notchH > 0 {
            path.addRoundedRect(in: CGRect(x: cx - m.notchW / 2, y: -10, width: m.notchW, height: m.notchH + 10),
                                cornerSize: CGSize(width: 9, height: 9))
        }
        let spread = easeOut((t - 0.04) / 0.20)                      // puddle running out along the floor
        let rise = smooth((t - 0.23) / 0.18)                         // level coming up to the top
        // the drop, falling
        let fall = easeIn(t / 0.05)
        if t < 0.07 {
            let y = lerp(m.notchH, floor - 7, fall)
            let rr: CGFloat = 5
            path.addEllipse(in: CGRect(x: cx - rr, y: y - rr * 1.2, width: rr * 2, height: rr * 2.4))
        }
        // the stream behind it, thinning out as the level reaches the notch
        if t > 0.01 && rise < 0.98 {
            let top = m.notchH - 2
            let bottom = lerp(m.notchH, floor - 4, easeIn(t / 0.05))
            let wdt = lerp(3.2, 1.4, clamp01(t / 0.45))
            if bottom > top { path.addRect(CGRect(x: cx - wdt / 2, y: top, width: wdt, height: bottom - top)) }
        }
        // the liquid itself
        if spread > 0 {
            let hw = max(spread * m.bodyW / 2, 1)
            let puddle = 9 + 13 * spread
            let level = lerp(puddle, floor + 8, rise)
            let flat = pow(rise, 0.55)                               // the lens flattens into a level surface as it rises
            let amp = 4.5 * (1 - rise) * spread
            var surface = Path()
            let steps = 48
            surface.move(to: CGPoint(x: cx - hw, y: floor + 2))
            for i in 0...steps {
                let u = CGFloat(i) / CGFloat(steps) * 2 - 1          // -1 … 1 across the puddle
                let lens = (1 - u * u).squareRoot()
                let profile = lerp(lens, 1, flat)
                let wave = amp * sin(u * 5.2 + t * 16) * (1 - u * u)
                surface.addLine(to: CGPoint(x: cx + u * hw, y: floor - level * profile + wave))
            }
            surface.addLine(to: CGPoint(x: cx + hw, y: floor + 2))
            surface.closeSubpath()
            let outline = bodyOutline(cx: cx, width: m.bodyW, height: floor, radius: 26)
            path = path.union(surface.intersection(outline))
        }
        return path
    }
}

/// The black liquid while the prompter closes. `u` is seconds since the close began.
struct ClosingLiquid: Shape {
    var u: CGFloat
    var m: StageMetrics

    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        var path = Path()
        if m.notchW > 0 && m.notchH > 0 {
            path.addRoundedRect(in: CGRect(x: cx - m.notchW / 2, y: -10, width: m.notchW, height: m.notchH + 10),
                                cornerSize: CGSize(width: 9, height: 9))
        }
        let narrow = smooth((u - 0.06) / 0.20)                       // sides come in, bottom rounds into a blob
        let retract = easeIn((u - 0.24) / 0.13)                      // the blob is drawn back up into the notch
        let blobW = max(m.notchW * 0.52, 60)
        var w = lerp(m.bodyW, blobW, narrow)
        var h = lerp(m.totalH, m.notchH + 46, pow(narrow, 1.6))
        w = lerp(w, 12, retract)
        h = lerp(h, m.notchH, retract)
        guard u < 0.38, h > m.notchH + 0.5 else { return path }
        let radius = lerp(26, w / 2, narrow)
        return path.union(bodyOutline(cx: cx, width: w, height: h, radius: radius))
    }
}

/// One shape for both directions, so switching between opening and closing never cross-fades.
struct PrompterLiquid: Shape {
    var t: CGFloat
    var u: CGFloat
    var closing: Bool
    var m: StageMetrics

    func path(in rect: CGRect) -> Path {
        closing ? ClosingLiquid(u: u, m: m).path(in: rect) : OpeningLiquid(t: t, m: m).path(in: rect)
    }
}

/// A soft band of colour resting on the floor of the prompter. It breathes slowly and lifts with the voice.
struct ColourWave: View {
    var m: StageMetrics
    var level: CGFloat
    var phase: Double

    static let colors: [Color] = [
        Color(red: 0.18, green: 0.78, blue: 0.72), Color(red: 0.30, green: 0.55, blue: 1.0),
        Color(red: 0.62, green: 0.42, blue: 0.98), Color(red: 0.95, green: 0.42, blue: 0.72),
        Color(red: 0.98, green: 0.62, blue: 0.30),
    ]

    private func curve(in size: CGSize, closed: Bool) -> Path {
        let cx = size.width / 2
        let l = cx - m.bodyW / 2 + 6, w = m.bodyW - 12
        let base = m.totalH - 5
        let amp = 24 + 26 * level
        var p = Path()
        let steps = 64
        for i in 0...steps {
            let u = CGFloat(i) / CGFloat(steps)
            let envelope = sin(.pi * u)
            let lift = 0.62 + 0.38 * sin(u * 5.6 + CGFloat(phase) * 0.9) * sin(u * 2.3 - CGFloat(phase) * 0.55)
            let pt = CGPoint(x: l + u * w, y: base - amp * envelope * envelope * lift)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        if closed {
            p.addLine(to: CGPoint(x: l + w, y: m.totalH + 4))
            p.addLine(to: CGPoint(x: l, y: m.totalH + 4))
            p.closeSubpath()
        }
        return p
    }

    var body: some View {
        GeometryReader { geo in
            let gradient = LinearGradient(colors: Self.colors, startPoint: .leading, endPoint: .trailing)
            ZStack {
                curve(in: geo.size, closed: true).fill(gradient).blur(radius: 16).opacity(0.5 + 0.3 * Double(level))
                curve(in: geo.size, closed: false).stroke(gradient, style: StrokeStyle(lineWidth: 5, lineCap: .round)).blur(radius: 5)
                    .opacity(0.8)
                curve(in: geo.size, closed: false).stroke(gradient, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            .mask(bodyOutline(cx: geo.size.width / 2, width: m.bodyW, height: m.totalH, radius: 26).fill(Color.black))
        }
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
        let words: CGFloat = closing ? 1 - smooth(u / 0.08) : smooth((t - 0.40) / 0.17)
        let chrome: CGFloat = closing ? 1 - smooth(u / 0.06) : smooth((t - 0.56) / 0.14)
        let colour: CGFloat = closing ? 1 - smooth((u - 0.03) / 0.12) : smooth((t - 0.05) / 0.10)
        let areaH = m.bodyH - 4 - 24
        ZStack(alignment: .top) {
            PrompterLiquid(t: t, u: u, closing: closing, m: m).fill(Color.black)
            if model.border {
                ColourWave(m: m, level: model.level, phase: model.phase)
                    .mask(PrompterLiquid(t: t, u: u, closing: closing, m: m).fill(Color.black))
                    .opacity(Double(colour))
            }
            VStack(spacing: 0) {
                Color.clear.frame(height: m.notchH + 4)
                ZStack {
                    if model.lines.isEmpty {
                        Text("No script yet. Add one in the NotchScript window.")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.5))
                            .multilineTextAlignment(.center)
                            .frame(width: model.textWidth)
                    } else {
                        textArea(height: areaH)
                            .mask(LinearGradient(stops: [.init(color: .clear, location: 0.0), .init(color: .black, location: 0.06),
                                                         .init(color: .black, location: 0.9), .init(color: .clear, location: 1.0)],
                                                 startPoint: .top, endPoint: .bottom))
                    }
                }
                .frame(width: m.bodyW, height: areaH)
                .opacity(Double(words))
                footer.frame(width: m.bodyW - 48, height: 18, alignment: .center)
                    .opacity(Double(chrome))
            }
            .frame(width: m.bodyW)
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
                    .opacity(lineOpacity(i))
                    .offset(y: H / 2 - lh / 2 + CGFloat(i) * lh - shownY)
            }
        }
        .frame(width: model.textWidth, height: H, alignment: .topLeading)
        .clipped()
    }

    /// Brightness of a line from its distance to the reading line: continuous, so nothing pops as it scrolls.
    private func lineOpacity(_ i: Int) -> Double {
        if model.wordTracking { return 1 }
        let dist = CGFloat(i) - model.scrollY / model.lineHeight
        return Double(dist < 0 ? lerp(1, 0.34, min(-dist, 1)) : lerp(1, 0.86, min(dist, 1)))
    }

    private func lineText(_ i: Int) -> Text {
        let line = model.lines[i]
        let font: Font
        switch model.fontStyle {
        case 2: font = .system(size: model.fontSize, weight: .medium, design: .monospaced)
        case 1: font = .system(size: model.fontSize, weight: .semibold)
        default: font = .system(size: model.fontSize, weight: .bold, design: .serif)
        }
        let dim = Color.white.opacity(0.34), plain = Color.white.opacity(0.95)
        var out = Text("")
        for tk in line.tokens {
            let tok = model.tokens[tk]
            var color = Color.white
            if model.wordTracking {
                color = tk < model.currentToken ? dim : (tk == model.currentToken ? Self.accent : plain)
            }
            out = out + Text(tok.text + (tok.spaceAfter && tk + 1 < line.tokens.upperBound ? " " : "")).foregroundColor(color)
        }
        return out.font(font)
    }

    private var showPaused: Bool { (model.paused || model.hovering) && !model.wordTracking && !model.lines.isEmpty }

    @ViewBuilder private var footer: some View {
        HStack(alignment: .center) {
            voiceBars
            Spacer()
            if case .denied(let why) = model.voiceState {
                Text(why).font(.system(size: 10, weight: .medium)).foregroundColor(.orange)
                    .multilineTextAlignment(.center).lineLimit(2)
                Spacer()
            } else {
                Text("Paused")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18)))
                    .opacity(showPaused ? 1 : 0)
                    .scaleEffect(showPaused ? 1 : 0.86)
                    .animation(.spring(duration: 0.3, bounce: 0.2), value: showPaused)
                Spacer()
            }
            Color.clear.frame(width: 22, height: 1)
        }
    }

    @ViewBuilder private var voiceBars: some View {
        let on = model.voiceState == .following || model.voiceState == .pace || model.voiceState == .starting
        let tint = model.voiceState == .pace ? Color.orange : Self.accent
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                let wobble = CGFloat((sin(model.phase * 9 + Double(i) * 1.7) + 1) / 2)
                Capsule().fill(tint.opacity(on ? 0.9 : 0))
                    .frame(width: 2.5, height: 3 + model.level * (5 + 7 * wobble))
            }
        }
        .frame(width: 22, height: 16)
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
