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

/// The opening and closing are driven frame by frame (60 fps) by measurements of the reference motion.
/// Every frame of a 60 fps recording was traced to its outline and fitted with a handful of numbers;
/// those numbers are below, in reference units: x from the centre (half width 222 when open), y from the
/// top of the screen, with the notch's lower edge at 34 and the prompter's floor at 170. They are scaled to
/// the actual notch and prompter size when drawn.
enum Motion {
    static let fps: Double = 60
    /// opening: frame where the words start / are fully in; controls start / are fully in
    static let wordsIn = (32.0, 43.0), controlsIn = (49.0, 55.0)
    static let openFrames: Double = 56
    static let closeFrames: Double = 30
    static var openDuration: Double { openFrames / fps }
    static var closeDuration: Double { closeFrames / fps }

    /// Opening, from frame 10.5 (the drop has landed): half width, height of the surface at the centre, the
    /// horizontal and vertical size of the rounding where the surface meets the sides, the height of the two
    /// swells either side of the centre, and the floor.
    static let open: [(f: Double, hw: Double, top: Double, a: Double, b: Double, swell: Double, floor: Double)] = [
        (10.5, 14, 157, 14, 3, 0, 163), (11, 49, 153, 49, 7, 0, 163),
        (12, 92, 147.6, 36.5, 7.4, 1.7, 163), (13, 128, 143.4, 95, 13.6, 4.5, 164),
        (14, 150, 139, 110, 19, 4, 165.5), (15, 172, 134, 125, 25, 3.7, 167), (16, 192, 129, 140, 32, 3.4, 168.5),
        (17, 206, 125, 152, 37, 3.2, 169.5), (18, 214, 122.2, 159, 41, 3.0, 170), (19, 217, 116.9, 157, 44, 2.1, 170),
        (20, 219, 110.4, 157, 50, 1.5, 170), (21, 221, 106.9, 140, 43, 0.9, 170), (22, 221, 104.1, 102, 35, 1.8, 170),
        (23, 222, 101.0, 76, 26, 3.8, 170), (24, 222, 96.4, 56, 19, 4.1, 170), (25, 222, 91.2, 42, 13.5, 3.9, 170),
        (26, 222, 85.2, 38.5, 10.9, 2.9, 170), (27, 222, 79.6, 31.4, 10.9, 2.3, 170), (28, 222, 74.8, 23, 7.3, 2.0, 170),
        (29, 222, 69.5, 25, 7, 1.6, 170), (30, 222, 63.5, 40, 7.5, 1.2, 170), (31, 222, 57.6, 55, 7.7, 1.0, 170),
        (32, 222, 50.5, 129, 7.1, 0.4, 170), (33, 222, 43.7, 222, 7.9, 0, 170), (34, 222, 35.7, 222, 13.7, 0, 170),
        (35, 222, 32, 222, 6, 0, 170), (36, 222, 28, 222, 5, 0, 170), (37, 222, 22, 222, 4, 0, 170),
        (38, 222, 15, 222, 3, 0, 170), (39, 222, 7, 222, 2, 0, 170), (40, 222, -1, 222, 1, 0, 170),
        (41, 222, -10, 0, 0, 0, 170),
    ]
    /// Closing, from the moment it starts: half width, floor at the centre, and the rounding of the lower corners.
    static let close: [(f: Double, hw: Double, bottom: Double, a: Double, b: Double)] = [
        (0, 222, 170, 30, 30), (1, 222, 170, 30, 30), (2, 220, 169, 32, 34), (3, 215, 168, 34, 37), (4, 210, 167.4, 36, 40),
        (5, 202, 165, 36, 40), (6, 193, 161.3, 38, 41), (7, 183, 157.2, 42, 48), (8, 172, 152.3, 56, 49),
        (9, 160, 146.8, 67, 60), (10, 147, 140.1, 76, 70), (11, 133, 133.2, 82, 80), (12, 120, 126.1, 89, 85),
        (13, 106, 118.2, 88, 85), (14, 93, 111.7, 92, 79), (15, 81, 103.3, 80, 76), (16, 69, 95.6, 69, 66),
        (17, 59, 88.3, 59, 59), (18, 49, 81.0, 49, 46), (19, 40, 75.3, 40, 41), (20, 32, 68.9, 32, 30),
        (21, 26, 65.1, 26, 28), (22, 20, 59.4, 20, 20), (23, 17, 57.7, 17, 17), (24, 14, 53.2, 14, 14),
        (25, 12, 51.8, 12, 11), (26, 11, 46.9, 11, 10), (27, 9, 42, 9, 8), (28, 7, 38, 7, 4), (29, 0, 34, 0, 0),
    ]
    /// Words fading out at the start of the closing (frames 0…5).
    static let wordsOut: [Double] = [1, 0.61, 0.37, 0.16, 0.03, 0]

    static func sample<T>(_ table: [T], at f: Double, key: (T) -> Double, values: (T) -> [Double]) -> [Double] {
        guard let first = table.first, let last = table.last else { return [] }
        if f <= key(first) { return values(first) }
        if f >= key(last) { return values(last) }
        var i = 0
        while i + 1 < table.count && key(table[i + 1]) < f { i += 1 }
        let a = table[i], b = table[i + 1]
        let u = (f - key(a)) / (key(b) - key(a))
        return zip(values(a), values(b)).map { $0 + ($1 - $0) * u }
    }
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

private func notchPath(_ m: StageMetrics, cx: CGFloat) -> Path {
    guard m.notchW > 0, m.notchH > 0 else { return Path() }
    return Path(roundedRect: CGRect(x: cx - m.notchW / 2, y: -12, width: m.notchW, height: m.notchH + 12),
                cornerRadii: RectangleCornerRadii(topLeading: 0, bottomLeading: 10, bottomTrailing: 10, topTrailing: 0))
}

/// Elliptical rounding: how far a curve drops at distance e in from an edge, for a rounding a wide and b tall.
private func rounding(_ e: Double, _ a: Double, _ b: Double) -> Double {
    guard a > 0.001, b > 0, e < a else { return 0 }
    let q = (a - max(e, 0)) / a
    return b * (1 - (1 - q * q).squareRoot())
}

/// The black ink, for both directions. `f` is the frame (at 60 fps) into the opening or the closing.
struct PrompterLiquid: Shape {
    var f: CGFloat
    var closing: Bool
    var m: StageMetrics

    // reference units → points
    private func X(_ dx: Double, _ cx: CGFloat) -> CGFloat { cx + CGFloat(dx) * (m.bodyW / 2) / 222 }
    private func Y(_ y: Double) -> CGFloat {
        y <= 34 ? CGFloat(y) * m.notchH / 34 : m.notchH + CGFloat(y - 34) * (m.totalH - m.notchH) / 136
    }

    func path(in rect: CGRect) -> Path {
        closing ? closingPath(cx: rect.midX) : openingPath(cx: rect.midX)
    }

    /// Samples crowd towards the sides, where the curves are.
    private static let unit: [Double] = (0...120).map { sin(Double.pi * (Double($0) / 120 - 0.5)) }

    private func openingPath(cx: CGFloat) -> Path {
        let F = Double(f)
        if F >= 42 { return prompterOutline(cx: cx, width: m.bodyW, bottom: m.totalH) }
        var path = notchPath(m, cx: cx)
        let k = Motion.sample(Motion.open, at: F, key: { $0.f }, values: { [$0.hw, $0.top, $0.a, $0.b, $0.swell, $0.floor] })
        let (hw, top, a, b, swell, floor) = (k[0], k[1], k[2], k[3], k[4], k[5])
        // the drop: falls about 13.5 per frame and lands on the floor at frame 10, a thin tapering neck behind it
        if F < 10.5 {
            let tip = min(34 + 13.5 * F, 160)
            let r = 7 - 3 * min(F / 9, 1)                            // the drop thins out as the neck stretches
            path = path.union(stream(cx: cx, from: 33, to: tip - r, topWidth: 14, bottomWidth: 2 * r))
            path = path.union(Path(ellipseIn: CGRect(x: X(-r, cx), y: Y(tip - 2 * r), width: X(r, cx) - X(-r, cx), height: Y(tip) - Y(tip - 2 * r))))
            return path
        }
        // the stream keeps pouring until the surface reaches the notch
        if top > 36 {
            path = path.union(stream(cx: cx, from: 33, to: top + 3, topWidth: 14, bottomWidth: 11))
        }
        // the body: surface across the top, rounded into the sides, round lower corners on the floor
        let rb = min(30, max(floor - top, 0) / 2, hw)
        var body = Path()
        for (i, u) in Self.unit.enumerated() {
            let x = u * hw, e = hw - abs(x)
            let rel = abs(x) / max(hw, 1)
            var y = top + rounding(e, a, b) - swell * exp(-pow((rel - 0.45) / 0.22, 2))
            y = min(y, floor - rounding(e, rb, rb) - 0.5)
            let p = CGPoint(x: X(x, cx), y: Y(y))
            if i == 0 { body.move(to: p) } else { body.addLine(to: p) }
        }
        for u in Self.unit.reversed() {
            let x = u * hw, e = hw - abs(x)
            body.addLine(to: CGPoint(x: X(x, cx), y: Y(floor - rounding(e, rb, rb))))
        }
        body.closeSubpath()
        return path.union(body)
    }

    private func stream(cx: CGFloat, from y0: Double, to y1: Double, topWidth: Double, bottomWidth: Double) -> Path {
        guard y1 > y0 else { return Path() }
        var p = Path()
        p.move(to: CGPoint(x: X(-topWidth / 2, cx), y: Y(y0)))
        p.addLine(to: CGPoint(x: X(topWidth / 2, cx), y: Y(y0)))
        p.addLine(to: CGPoint(x: X(bottomWidth / 2, cx), y: Y(y1)))
        p.addLine(to: CGPoint(x: X(-bottomWidth / 2, cx), y: Y(y1)))
        p.closeSubpath()
        return p
    }

    private func closingPath(cx: CGFloat) -> Path {
        var path = notchPath(m, cx: cx)
        let k = Motion.sample(Motion.close, at: Double(f), key: { $0.f }, values: { [$0.hw, $0.bottom, $0.a, $0.b] })
        let (hw, bottom, a, b) = (k[0], k[1], k[2], k[3])
        guard hw > 0.5, bottom > 34.5 else { return path }
        var body = Path()
        body.move(to: CGPoint(x: X(-hw, cx), y: -12))
        for u in Self.unit {
            let x = u * hw
            body.addLine(to: CGPoint(x: X(x, cx), y: Y(bottom - rounding(hw - abs(x), min(a, hw), b))))
        }
        body.addLine(to: CGPoint(x: X(hw, cx), y: -12))
        body.closeSubpath()
        return path.union(body)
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
        // the frame (60 fps) into the opening or the closing
        let F = closing ? (1 - p) * CGFloat(Motion.closeFrames) : p * CGFloat(Motion.openFrames)
        let words: CGFloat = closing
            ? CGFloat(Motion.sample(Motion.wordsOut.enumerated().map { (Double($0.offset), $0.element) }, at: Double(F),
                                    key: { $0.0 }, values: { [$0.1] })[0])
            : clamp01((F - CGFloat(Motion.wordsIn.0)) / CGFloat(Motion.wordsIn.1 - Motion.wordsIn.0))
        let chrome: CGFloat = closing ? 1 - clamp01(F / 3) : smooth((F - CGFloat(Motion.controlsIn.0)) / CGFloat(Motion.controlsIn.1 - Motion.controlsIn.0))
        let colour: CGFloat = closing ? 1 - clamp01(F / 8) : smooth((F - 11) / 5)
        let finish: CGFloat = closing ? 1 - clamp01(F / 3) : smooth((F - 36) / 6)
        let areaH = m.bodyH - 4 - 26
        let liquid = PrompterLiquid(f: F, closing: closing, m: m)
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
