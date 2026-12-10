import SwiftUI

struct StageMetrics: Equatable {
    var notchW: CGFloat
    var notchH: CGFloat
    var bodyW: CGFloat
    var bodyH: CGFloat
    static let margin: CGFloat = 30
    static let ear: CGFloat = 0
    var totalH: CGFloat { notchH + bodyH }
    var panelSize: CGSize { CGSize(width: bodyW + 2 * (Self.margin + Self.ear), height: totalH + Self.margin) }
}

private func clamp01(_ x: CGFloat) -> CGFloat { min(max(x, 0), 1) }
private func smooth(_ x: CGFloat) -> CGFloat { let t = clamp01(x); return t * t * (3 - 2 * t) }
private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

/// Shared geometry for a given reveal progress.
private struct Reveal {
    var w: CGFloat, h: CGFloat          // body width and height (the body hangs below the menu bar)
    var e: CGFloat
    init(p: CGFloat, m: StageMetrics) {
        let t = (p - 0.2) / 0.8
        e = t <= 0 ? 0 : 1 - pow(1 - t, 3)                           // ease-out; the spring may carry it slightly past 1
        w = lerp(m.notchW, m.bodyW, e)
        h = max(m.bodyH * e, 0)
    }
}

/// The black shape. p = 0 is exactly the hardware notch; p = 1 is the open prompter.
/// The notch keeps its own width through the menu bar (so the menu bar stays usable) and the body
/// pours out underneath it, joined to the notch by two small concave fillets like a hanging drop.
struct NotchLiquid: Shape {
    var p: CGFloat
    var m: StageMetrics
    var outlineOnly = false             // just the body's edge, for the glow

    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let g = Reveal(p: p, m: m)
        let nh = m.notchH, nl = cx - m.notchW / 2, nr = cx + m.notchW / 2
        let l = cx - g.w / 2, r = cx + g.w / 2, bottom = nh + g.h
        let side = max((g.w - m.notchW) / 2, 0)
        let fillet = min(11, side * 0.45, max(nh, 0.001))            // concave join between notch and body
        let top = min(20, max(side - fillet, 0), g.h / 2)            // convex upper corners of the body
        let br = min(26, g.h / 2, g.w / 2)                           // lower corners

        var path = Path()
        if m.notchW > 0 && !outlineOnly {
            path.move(to: CGPoint(x: nl, y: 0))
            path.addLine(to: CGPoint(x: nl, y: nh - fillet))
        } else {
            path.move(to: CGPoint(x: nl, y: nh - fillet))
        }
        path.addQuadCurve(to: CGPoint(x: nl - fillet, y: nh), control: CGPoint(x: nl, y: nh))
        path.addLine(to: CGPoint(x: l + top, y: nh))
        path.addQuadCurve(to: CGPoint(x: l, y: nh + top), control: CGPoint(x: l, y: nh))
        path.addLine(to: CGPoint(x: l, y: bottom - br))
        path.addQuadCurve(to: CGPoint(x: l + br, y: bottom), control: CGPoint(x: l, y: bottom))
        path.addLine(to: CGPoint(x: r - br, y: bottom))
        path.addQuadCurve(to: CGPoint(x: r, y: bottom - br), control: CGPoint(x: r, y: bottom))
        path.addLine(to: CGPoint(x: r, y: nh + top))
        path.addQuadCurve(to: CGPoint(x: r - top, y: nh), control: CGPoint(x: r, y: nh))
        path.addLine(to: CGPoint(x: nr + fillet, y: nh))
        path.addQuadCurve(to: CGPoint(x: nr, y: nh - fillet), control: CGPoint(x: nr, y: nh))
        if m.notchW > 0 && !outlineOnly {
            path.addLine(to: CGPoint(x: nr, y: 0))
            path.closeSubpath()
        }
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
        let g = Reveal(p: p, m: m)
        let bottom = m.notchH + g.h
        let d = clamp01(p / 0.48)
        guard d > 0 else { return path }
        let fall = d * d                                             // accelerating, like something falling
        let dropY = m.notchH - 4 + fall * min(m.bodyH * 0.6, 64)
        let radius = 3 + 5 * sin(.pi * min(d * 1.15, 1))
        guard dropY + radius > bottom + 0.5, radius > 0.2 else { return path }
        let neck = lerp(9, 2.5, d)
        path.addRoundedRect(in: CGRect(x: cx - neck / 2, y: bottom - 3, width: neck, height: max(dropY - bottom + 3, 0.1)),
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
        let areaH = m.bodyH - 8 - 22
        ZStack(alignment: .top) {
            if model.border { glow(open: smooth((p - 0.8) / 0.2)) }
            NotchLiquid(p: p, m: m).fill(Color.black)
            NotchDrop(p: p, m: m).fill(Color.black)
            VStack(spacing: 0) {
                Color.clear.frame(height: m.notchH + 8)
                ZStack {
                    if model.lines.isEmpty {
                        Text("No script yet. Choose Edit Script… from the menu bar icon.")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.5))
                            .multilineTextAlignment(.center)
                            .frame(width: model.textWidth)
                    } else {
                        textArea(height: areaH)
                            .mask(LinearGradient(stops: [.init(color: .clear, location: 0.02), .init(color: .black, location: 0.24),
                                                         .init(color: .black, location: 0.66), .init(color: .clear, location: 0.9)],
                                                 startPoint: .top, endPoint: .bottom))
                    }
                }
                .frame(width: m.bodyW, height: areaH)
                footer.frame(width: m.bodyW - 34, height: 18, alignment: .center)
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
        let line = NotchLiquid(p: p, m: metrics, outlineOnly: true)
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
        let font = Font.system(size: model.fontSize, weight: .medium, design: model.mono ? .monospaced : .default)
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
