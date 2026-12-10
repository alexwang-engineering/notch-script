import SwiftUI

struct StageMetrics: Equatable {
    var notchW: CGFloat
    var notchH: CGFloat
    var bodyW: CGFloat
    var bodyH: CGFloat
    static let margin: CGFloat = 30
    static let ear: CGFloat = 10
    var totalH: CGFloat { notchH + bodyH }
    var panelSize: CGSize { CGSize(width: bodyW + 2 * (Self.margin + Self.ear), height: totalH + Self.margin) }
}

private func clamp01(_ x: CGFloat) -> CGFloat { min(max(x, 0), 1) }
private func smooth(_ x: CGFloat) -> CGFloat { let t = clamp01(x); return t * t * (3 - 2 * t) }
private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

/// The black shape. p = 0 is exactly the hardware notch; p = 1 is the open prompter.
/// On the way a drop leaves the notch first, a thin stream follows it, and the body then pours down over both.
struct NotchLiquid: Shape {
    var p: CGFloat
    var m: StageMetrics
    var closed = true

    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let t = (p - 0.22) / 0.78
        let e: CGFloat = t <= 0 ? 0 : 1 - pow(1 - t, 3)            // ease-out; a spring may carry it a little past 1
        let w = lerp(m.notchW, m.bodyW, e)
        let h = lerp(m.notchH, m.totalH, e)
        let r = min(lerp(9, 24, clamp01(e)), max(h, 1) / 2, w / 2)
        let ear = lerp(0, StageMetrics.ear, clamp01(e * 1.6))
        let l = cx - w / 2, rt = cx + w / 2

        var path = Path()
        path.move(to: CGPoint(x: l - ear, y: 0))
        path.addQuadCurve(to: CGPoint(x: l, y: ear), control: CGPoint(x: l, y: 0))
        path.addLine(to: CGPoint(x: l, y: h - r))
        path.addQuadCurve(to: CGPoint(x: l + r, y: h), control: CGPoint(x: l, y: h))
        path.addLine(to: CGPoint(x: rt - r, y: h))
        path.addQuadCurve(to: CGPoint(x: rt, y: h - r), control: CGPoint(x: rt, y: h))
        path.addLine(to: CGPoint(x: rt, y: ear))
        path.addQuadCurve(to: CGPoint(x: rt + ear, y: 0), control: CGPoint(x: rt, y: 0))
        if closed { path.closeSubpath() }
        return path
    }
}

/// The drop that leaves the notch first, and the thin stream behind it, until the body swallows them.
struct NotchDrop: Shape {
    var p: CGFloat
    var m: StageMetrics

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let cx = rect.midX
        let t = (p - 0.22) / 0.78
        let e: CGFloat = t <= 0 ? 0 : 1 - pow(1 - t, 3)
        let h = lerp(m.notchH, m.totalH, e)
        let d = clamp01(p / 0.5)
        guard d > 0 else { return path }
        let fall = d * d                                             // accelerating, like something falling
        let dropY = m.notchH - 4 + fall * min(m.bodyH * 0.62, 70)
        let radius = 3 + 5 * sin(.pi * min(d * 1.15, 1))
        guard dropY + radius > h + 0.5, radius > 0.2 else { return path }
        let neck = lerp(9, 2.5, d)
        path.addRoundedRect(in: CGRect(x: cx - neck / 2, y: h - 3, width: neck, height: max(dropY - h + 3, 0.1)),
                            cornerSize: CGSize(width: neck / 2, height: neck / 2))
        var drop = Path()
        drop.addEllipse(in: CGRect(x: cx - radius, y: dropY - radius * 1.15, width: radius * 2, height: radius * 2.3))
        return path.union(drop)
    }
}

/// Everything that is drawn in the panel, as a function of the reveal progress p.
struct NotchStage: View, Animatable {
    var p: CGFloat
    var metrics: StageMetrics
    @ObservedObject var model: Prompter

    var animatableData: CGFloat {
        get { p }
        set { p = newValue }
    }

    static let accent = Color(red: 0.49, green: 0.96, blue: 0.82)
    static let glowColors: [Color] = [
        Color(red: 0.49, green: 0.96, blue: 0.82), Color(red: 0.42, green: 0.66, blue: 1.0),
        Color(red: 0.75, green: 0.52, blue: 0.99), Color(red: 0.49, green: 0.96, blue: 0.82),
    ]

    var body: some View {
        let m = metrics
        let content = smooth((p - 0.62) / 0.38)
        let areaH = m.bodyH - 34
        ZStack(alignment: .top) {
            if model.border { glow(open: smooth((p - 0.8) / 0.2)) }
            NotchLiquid(p: p, m: m).fill(Color.black)
            NotchDrop(p: p, m: m).fill(Color.black)
            VStack(spacing: 0) {
                Color.clear.frame(height: m.notchH + 6)
                ZStack {
                    if model.lines.isEmpty {
                        Text("No script yet. Choose Edit Script… from the menu bar icon.")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.5))
                            .multilineTextAlignment(.center)
                            .frame(width: model.textWidth)
                    } else {
                        textArea(height: areaH)
                            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.22),
                                                         .init(color: .black, location: 0.78), .init(color: .clear, location: 1)],
                                                 startPoint: .top, endPoint: .bottom))
                    }
                }
                .frame(width: m.bodyW, height: areaH)
                footer.frame(width: m.bodyW - 30, height: 20, alignment: .center)
            }
            .frame(width: m.bodyW)
            .opacity(Double(content))
            .blur(radius: (1 - content) * 5)
            .offset(y: (1 - content) * 10)
        }
        .frame(width: m.panelSize.width, height: m.panelSize.height, alignment: .top)
    }

    private func glow(open: CGFloat) -> some View {
        let lvl = model.level
        let drift = CGFloat((sin(model.phase * 0.35) + 1) / 2)
        let gradient = LinearGradient(colors: Self.glowColors,
                                      startPoint: UnitPoint(x: -0.4 + drift * 0.8, y: 0),
                                      endPoint: UnitPoint(x: 0.6 + drift * 0.8, y: 1))
        let line = NotchLiquid(p: p, m: metrics, closed: false)
        return ZStack {
            line.stroke(gradient, style: StrokeStyle(lineWidth: 3 + 7 * lvl, lineCap: .round))
                .blur(radius: 7 + 6 * lvl)
                .opacity(Double(0.30 + 0.70 * lvl))
            line.stroke(gradient, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                .opacity(Double(0.45 + 0.55 * lvl))
        }
        .opacity(Double(open))
    }

    private func textArea(height H: CGFloat) -> some View {
        let lh = model.lineHeight
        let centre = model.scrollY / lh
        let half = Int(H / lh / 2) + 2
        let first = max(0, Int(centre) - half)
        let last = min(model.lines.count - 1, Int(centre) + half)
        let indices = first <= last ? Array(first...last) : []
        return ZStack(alignment: .top) {
            ForEach(indices, id: \.self) { i in
                lineText(i)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: model.textWidth, height: lh)
                    .opacity(lineOpacity(i))
                    .offset(y: H / 2 - lh / 2 + CGFloat(i) * lh - model.scrollY)
            }
        }
        .frame(width: model.textWidth, height: H, alignment: .top)
        .clipped()
    }

    /// Brightness of a line from its distance to the reading line: continuous, so nothing pops as it scrolls.
    private func lineOpacity(_ i: Int) -> Double {
        if model.wordTracking { return 1 }
        let dist = CGFloat(i) - model.scrollY / model.lineHeight
        return Double(dist < 0 ? lerp(1, 0.28, min(-dist, 1)) : lerp(1, 0.72, min(dist, 1)))
    }

    private func lineText(_ i: Int) -> Text {
        let line = model.lines[i]
        let font = Font.system(size: model.fontSize, weight: .medium)
        let dim = Color.white.opacity(0.30), plain = Color.white.opacity(0.92)
        var out = Text("")
        for t in line.tokens {
            let tok = model.tokens[t]
            var color = Color.white
            if model.wordTracking {
                color = t < model.currentToken ? dim : (t == model.currentToken ? Self.accent : plain)
            }
            out = out + Text(tok.text + (tok.spaceAfter && t + 1 < line.tokens.upperBound ? " " : "")).foregroundColor(color)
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
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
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
        .help(model.voiceState == .pace ? "Scrolling while you speak (word tracking is not available on-device for this language)" : "Listening")
    }
}

/// Feeds the model into the animatable stage and chooses the open/close motion.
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
            NotchStage(p: model.shown ? 1 : 0, metrics: metrics, model: model)
                .animation(model.shown ? .spring(duration: 0.62, bounce: 0.24) : .spring(duration: 0.4, bounce: 0), value: model.shown)
        }
    }
}
