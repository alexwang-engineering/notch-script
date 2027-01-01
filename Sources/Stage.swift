import SwiftUI
import AppKit

struct StageMetrics: Equatable {
    var notchW: CGFloat
    var notchH: CGFloat
    var bodyW: CGFloat
    var bodyH: CGFloat
    static let margin: CGFloat = 30
    /// The band at the top for the timer and buttons: the notch's height, and on a screen without a
    /// notch (an external display, a closed lid, a Mac without one) still room for the top bar.
    var topH: CGFloat { max(notchH, 30) }
    var totalH: CGFloat { topH + bodyH }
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
    /// An interface animation, or none when the person has asked macOS to reduce motion.
    static func ui(_ a: Animation) -> Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : a
    }

    static let fps: Double = 60
    /// opening: frame where the words start / are fully in; controls start / are fully in
    static let wordsIn = (32.0, 43.0), controlsIn = (49.0, 55.0)
    static let openFrames: Double = 56
    static let closeFrames: Double = 30
    static var openDuration: Double { openFrames / fps }
    static var closeDuration: Double { closeFrames / fps }

    /// Opening, from frame 10.5 (the drop has landed): half width, height of the surface at a quarter, half,
    /// three quarters, 90 % and 97 % of the way out to the side, and the floor. Measured on every frame of
    /// the recording, then lightly smoothed over time (the recording itself repeats two stale frames at
    /// 14–17, which are bridged), so the surface moves without frame-to-frame jitter.
    static let open: [[Double]] = [
        [10.5, 14.0, 157.0, 157.5, 158.0, 158.5, 159.0, 162.0],
        [11.0, 49.0, 156.0, 154.0, 154.0, 153.5, 153.5, 162.2],
        [12.0, 92.0, 149.0, 146.5, 147.0, 150.5, 151.5, 161.8],
        [13.0, 119.6, 142.7, 142.9, 145.8, 149.9, 151.8, 163.4],
        [14.0, 139.8, 138.0, 139.3, 143.5, 148.9, 151.4, 164.5],
        [15.0, 159.5, 133.2, 135.2, 140.6, 147.2, 150.4, 165.8],
        [16.0, 181.5, 127.8, 130.4, 137.1, 145.2, 149.1, 167.2],
        [17.0, 199.8, 123.1, 126.4, 134.0, 143.4, 147.9, 168.4],
        [18.0, 210.5, 119.3, 123.0, 131.0, 141.2, 146.2, 168.9],
        [19.0, 215.1, 115.0, 118.7, 126.8, 137.6, 143.1, 168.9],
        [20.0, 217.2, 110.1, 113.7, 121.7, 132.4, 137.8, 169.0],
        [21.0, 218.7, 105.9, 108.8, 115.5, 125.2, 130.3, 168.9],
        [22.0, 219.6, 102.2, 103.8, 108.8, 116.9, 121.5, 169.0],
        [23.0, 220.0, 98.4, 98.9, 102.2, 108.3, 111.9, 169.0],
        [24.0, 220.0, 94.0, 93.7, 95.7, 100.3, 103.0, 169.0],
        [25.0, 220.0, 89.1, 88.4, 89.6, 93.0, 95.1, 168.9],
        [26.0, 220.2, 84.1, 83.2, 83.8, 86.4, 88.2, 169.0],
        [27.0, 220.5, 79.3, 78.3, 78.6, 80.4, 81.8, 169.1],
        [28.0, 220.5, 74.7, 74.1, 74.0, 74.7, 75.4, 169.0],
        [29.0, 220.5, 70.7, 70.5, 70.2, 69.8, 69.7, 168.9],
        [30.0, 220.5, 65.4, 65.5, 65.6, 64.9, 64.5, 168.9],
        [31.0, 220.8, 57.8, 57.8, 58.6, 59.4, 59.7, 168.9],
        [32.0, 221.0, 50.8, 51.0, 52.1, 53.7, 54.5, 168.9],
        [33.0, 221.0, 44.4, 45.1, 46.6, 48.3, 49.1, 169.1],
        [34.0, 221.0, 38.7, 40.0, 41.6, 43.3, 44.0, 169.1],
        [35.0, 221.0, 36.4, 37.1, 38.1, 39.5, 40.1, 169.1],
        [36.0, 221.0, 30.0, 30.2, 31.0, 32.0, 32.5, 169.0],
        [37.0, 221.0, 24.0, 24.2, 24.8, 25.6, 26.0, 169.0],
        [38.0, 221.0, 17.0, 17.1, 17.6, 18.2, 18.6, 169.0],
        [39.0, 221.0, 10.0, 10.1, 10.4, 10.8, 11.0, 169.0],
        [40.0, 221.0, 3.0, 3.0, 3.2, 3.4, 3.5, 169.0],
        [41.0, 221.0, -6.0, -6.0, -6.0, -6.0, -6.0, 169.0],
    ]
    /// Closing, from the moment it starts: half width, floor at the centre, half, three quarters, 90 % and 97 %.
    static let close: [[Double]] = [
        [0.0, 222.0, 170.0, 170.0, 170.0, 169.5, 160.0],
        [1.0, 221.1, 169.6, 169.7, 169.9, 169.3, 159.5],
        [2.0, 218.8, 168.7, 169.0, 169.7, 168.6, 158.1],
        [3.0, 214.9, 167.0, 167.8, 169.3, 167.5, 155.8],
        [4.0, 209.3, 166.5, 167.3, 167.7, 164.7, 153.0],
        [5.0, 201.7, 164.5, 164.7, 164.8, 160.7, 149.3],
        [6.0, 192.8, 161.0, 161.0, 161.0, 155.1, 143.1],
        [7.0, 182.8, 157.0, 156.8, 156.5, 147.1, 133.7],
        [8.0, 171.8, 152.5, 151.8, 150.3, 137.9, 122.1],
        [9.0, 159.8, 146.8, 146.0, 141.5, 125.7, 107.6],
        [10.0, 146.8, 140.0, 139.5, 130.5, 111.6, 92.1],
        [11.0, 133.2, 133.0, 131.3, 118.2, 97.1, 79.1],
        [12.0, 119.8, 125.8, 121.2, 106.3, 85.3, 67.5],
        [13.0, 106.2, 118.6, 111.4, 95.5, 75.5, 58.4],
        [14.0, 93.0, 112.1, 102.8, 86.5, 67.9, 53.1],
        [15.0, 80.2, 104.2, 94.4, 79.7, 63.3, 50.3],
        [16.0, 68.3, 96.2, 87.0, 75.0, 60.4, 50.6],
        [17.0, 57.5, 88.8, 80.7, 70.8, 58.8, 50.1],
        [18.0, 48.0, 81.4, 75.6, 66.4, 57.0, 48.1],
        [19.0, 39.4, 75.0, 70.4, 62.8, 54.8, 47.4],
        [20.0, 32.0, 69.4, 66.0, 59.4, 52.9, 47.1],
        [21.0, 25.5, 65.0, 62.2, 57.0, 52.4, 48.4],
        [22.0, 20.3, 61.2, 59.0, 55.0, 51.4, 48.5],
        [23.0, 16.3, 58.0, 56.0, 53.0, 50.3, 47.4],
        [24.0, 13.4, 55.0, 53.2, 50.8, 48.0, 46.4],
        [25.0, 11.8, 51.8, 50.6, 48.2, 45.5, 44.4],
        [26.0, 10.4, 48.9, 47.9, 46.5, 44.2, 43.2],
        [27.0, 8.5, 43.0, 42.0, 41.0, 40.0, 39.5],
        [28.0, 6.0, 39.0, 38.5, 38.0, 37.5, 37.0],
        [29.0, 3.0, 36.0, 35.8, 35.6, 35.4, 35.2],
        [30.0, 0.0, 34.0, 34.0, 34.0, 34.0, 34.0],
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

    /// Smooth sampling of a measured table (first column = frame): a cubic through the neighbouring frames,
    /// so speed changes continuously from one frame to the next instead of jumping at every row.
    static func smooth(_ t: [[Double]], at f: Double) -> [Double] {
        guard let first = t.first, let last = t.last else { return [] }
        if f <= first[0] { return Array(first.dropFirst()) }
        if f >= last[0] { return Array(last.dropFirst()) }
        var i = 0
        while i + 1 < t.count && t[i + 1][0] < f { i += 1 }
        let p0 = t[max(i - 1, 0)], p1 = t[i], p2 = t[i + 1], p3 = t[min(i + 2, t.count - 1)]
        let h = p2[0] - p1[0], s = (f - p1[0]) / h
        let s2 = s * s, s3 = s2 * s
        let h00 = 2 * s3 - 3 * s2 + 1, h10 = s3 - 2 * s2 + s, h01 = -2 * s3 + 3 * s2, h11 = s3 - s2
        return (1..<p1.count).map { k in
            let m1 = (p2[k] - p0[k]) / max(p2[0] - p0[0], 1e-6) * h
            let m2 = (p3[k] - p1[k]) / max(p3[0] - p1[0], 1e-6) * h
            return h00 * p1[k] + h10 * m1 + h01 * p2[k] + h11 * m2
        }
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

    /// A smooth curve through measured heights at fixed fractions of the half width (Fritsch–Carlson
    /// monotone cubic: no overshoot between the points, continuous slope across them).
    static func profile(_ us: [Double], _ ys: [Double], at u: Double) -> Double {
        let n = us.count
        guard n > 1 else { return ys.first ?? 0 }
        if u <= us[0] { return ys[0] }
        if u >= us[n - 1] { return ys[n - 1] }
        var d = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { d[i] = (ys[i + 1] - ys[i]) / (us[i + 1] - us[i]) }
        var t = [Double](repeating: 0, count: n)
        t[0] = d[0]; t[n - 1] = d[n - 2]
        for i in 1..<(n - 1) { t[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2 }
        for i in 0..<(n - 1) where d[i] == 0 { t[i] = 0; t[i + 1] = 0 }
        for i in 0..<(n - 1) where d[i] != 0 {
            let al = t[i] / d[i], be = t[i + 1] / d[i], s = al * al + be * be
            if s > 9 { let k = 3 / s.squareRoot(); t[i] = k * al * d[i]; t[i + 1] = k * be * d[i] }
        }
        var i = 0
        while i + 2 < n && us[i + 1] < u { i += 1 }
        let h = us[i + 1] - us[i], s = (u - us[i]) / h
        let s2 = s * s, s3 = s2 * s
        return (2 * s3 - 3 * s2 + 1) * ys[i] + (s3 - 2 * s2 + s) * h * t[i]
            + (-2 * s3 + 3 * s2) * ys[i + 1] + (s3 - s2) * h * t[i + 1]
    }

    private static let openU: [Double] = [0, 0.25, 0.5, 0.75, 0.9, 0.97, 1]
    private static let closeU: [Double] = [0, 0.5, 0.75, 0.9, 0.97, 1]

    private func openingPath(cx: CGFloat) -> Path {
        let F = Double(f)
        if F >= 42 { return prompterOutline(cx: cx, width: m.bodyW, bottom: m.totalH) }
        var path = notchPath(m, cx: cx)
        // the drop: falls about 13.5 per frame and lands on the floor at frame 10, a thin tapering neck behind it
        if F < 10.5 {
            let tip = min(34 + 13.5 * F, 160)
            let r = 7 - 3 * min(F / 9, 1)                            // the drop thins out as the neck stretches
            path = path.union(stream(cx: cx, from: 20, to: tip - r, topWidth: 14, bottomWidth: 2 * r))
            path = path.union(Path(ellipseIn: CGRect(x: X(-r, cx), y: Y(tip - 2 * r), width: X(r, cx) - X(-r, cx), height: Y(tip) - Y(tip - 2 * r))))
            return path
        }
        let k = Motion.smooth(Motion.open, at: F)
        let hw = k[0], floor = k[6]
        let t25 = k[1], t50 = k[2], t75 = k[3], t90 = k[4], t97 = k[5]
        let top = min(t25, t50)
        let rb = min(30, max(floor - top, 0) / 2, hw)
        let t1 = min(t97 + max(0, t97 - t90), floor - rb - 0.5)
        let ys = [t25, t25, t50, t75, t90, t97, max(t1, t97)]
        // the stream keeps pouring until the surface reaches the notch; the goo joins it to both
        if top > 30 {
            path = path.union(stream(cx: cx, from: 20, to: top + 8, topWidth: 14, bottomWidth: 11))
        }
        var body = Path()
        for (i, u) in Self.unit.enumerated() {
            let x = u * hw, e = hw - abs(x)
            var y = Self.profile(Self.openU, ys, at: abs(u))
            y = min(y, floor - rounding(e, rb, rb) - 0.5)
            let p = CGPoint(x: X(x, cx), y: Y(y))
            if i == 0 { body.move(to: p) } else { body.addLine(to: p) }
        }
        for u in Self.unit.reversed() {
            let x = u * hw, e = hw - abs(x)
            body.addLine(to: CGPoint(x: X(x, cx), y: Y(floor - rounding(e, rb, rb))))
        }
        body.closeSubpath()
        path = path.union(body)
        return path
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
        if f <= 0.001 { return prompterOutline(cx: cx, width: m.bodyW, bottom: m.totalH) }
        let k = Motion.smooth(Motion.close, at: Double(f))
        let hw = k[0]
        guard hw > 0.5, k[1] > 34.5 else { return path }
        let b97 = k[5]
        let b1 = max(34, min(b97, b97 - 2.2 * max(0, k[4] - b97)))
        let ys = [k[1], k[2], k[3], k[4], b97, b1]
        var body = Path()
        body.move(to: CGPoint(x: X(-hw, cx), y: -12))
        for u in Self.unit {
            body.addLine(to: CGPoint(x: X(u * hw, cx), y: Y(Self.profile(Self.closeU, ys, at: abs(u)))))
        }
        body.addLine(to: CGPoint(x: X(hw, cx), y: -12))
        body.closeSubpath()
        path = path.union(body)
        return path
    }
}

/// The ink as one liquid: every piece (notch, drop, stream, body) is blurred together and cut back at
/// half strength, so where two pieces meet they flow into each other with a soft neck instead of a corner.
/// Drawn 40 pt taller than the panel so the edge at the top of the screen stays crisp.
struct LiquidInk: View {
    var shape: PrompterLiquid
    var size: CGSize
    var color: Color

    static let pad: CGFloat = 40

    var body: some View {
        let F = Double(shape.f)
        let settled = shape.closing ? F <= 0.001 : F >= 42
        Color.clear.frame(width: size.width, height: size.height).overlay(alignment: .top) {
            if settled {
                shape.fill(color).frame(width: size.width, height: size.height)
            } else {
                Canvas { ctx, s in
                    ctx.addFilter(.alphaThreshold(min: 0.5, color: color))
                    ctx.addFilter(.blur(radius: 4.5))
                    ctx.drawLayer { l in
                        l.translateBy(x: 0, y: Self.pad)
                        l.fill(shape.path(in: CGRect(origin: .zero, size: size)), with: .color(.black))
                    }
                }
                .frame(width: size.width, height: size.height + Self.pad)
                .offset(y: -Self.pad)
            }
        }
    }
}

/// The finished outline as a Shape, for the glass plate.
struct OutlineShape: Shape {
    var m: StageMetrics
    func path(in r: CGRect) -> Path { prompterOutline(cx: r.midX, width: m.bodyW, bottom: m.totalH) }
}

/// What shows the desktop behind a window, blurred: used before macOS 26, where Liquid Glass isn't available.
struct BehindWindowBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material; v.blendingMode = .behindWindow; v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

extension View {
    /// Liquid Glass in the given shape (macOS 26+), tinted dark so white text stays easy to read;
    /// a blurred view of the desktop before that.
    @ViewBuilder func darkGlass<S: Shape>(in shape: S, tint: Double = 0.42) -> some View {
        // glassEffect exists only in the macOS 26 SDK (Swift 6.2); older SDKs build the fallback.
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular.tint(Color.black.opacity(tint)), in: shape)
        } else {
            self.background(BehindWindowBlur().clipShape(shape))
        }
        #else
        self.background(BehindWindowBlur().clipShape(shape))
        #endif
    }
}

/// The colour wave, redrawn every frame on its own so nothing else has to be.
struct WaveLayer: View {
    var m: StageMetrics
    @ObservedObject var live: LiveState
    // Reduce Motion: the wave holds its shape and only rises and falls with your voice
    var body: some View { ColourWave(m: m, level: live.level, phase: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : live.phase) }
}

/// The script text. Only this view follows the scroll position each frame; the lines themselves are a
/// separate block that is rebuilt only when a different set of lines comes into view or a setting changes,
/// so moving the text is a cheap offset rather than a fresh layout.
struct ScrollingText: View {
    @ObservedObject var model: Prompter
    @ObservedObject var live: LiveState
    var H: CGFloat

    var body: some View {
        let lh = model.lineHeight
        // The first lines fill the prompter at the start and the last ones at the end:
        // the text only starts to move once the reading line has reached the middle row.
        let k = CGFloat(Int((model.visibleLines - 1) / 2))          // lines shown above the reading line
        // with an even number of lines the reading line sits half a line low, so every line shown is whole
        let evenShift: CGFloat = Int(model.visibleLines) % 2 == 0 ? lh / 2 : 0
        let upper = max(k * lh, model.maxScroll - k * lh)
        let shownY = model.lines.count >= Int(model.visibleLines) ? min(max(live.scrollY, k * lh), upper) : model.maxScroll / 2
        let centre = shownY / lh
        let half = Int(H / lh / 2) + 2
        // the set of lines kept ready moves in steps of four, so new lines are prepared rarely and a few at a time
        let first = max(0, ((Int(centre) - half) / 4) * 4 - (Int(centre) - half < 0 ? 0 : 0))
        let last = min(model.lines.count - 1, first + 2 * half + 4)
        let dy = H / 2 - lh / 2 + evenShift + CGFloat(first) * lh - shownY
        LinesBlock(model: model, first: first, last: last, token: model.currentToken, style: model.styleKey, lh: lh)
            .equatable()
            // moved by fractions of a pixel at render time: a whole-pixel offset made the text step
            // 2-2-2-3 pixels per frame, which reads as a faint judder
            .visualEffect { content, _ in content.offset(y: dy) }
            .environment(\.layoutDirection, model.readsRightToLeft ? .rightToLeft : .leftToRight)
            // (no animation on the word being read: re-animating the block several times a second kept it
            // re-rendering on whole pixels, which brought the stepping back while following a voice)
            .animation(Motion.ui(.smooth(duration: 0.35)), value: model.textColor)
            .animation(Motion.ui(.smooth(duration: 0.4)), value: model.memorize)
            .animation(Motion.ui(.smooth(duration: 0.3)), value: model.fontStyle)
            .frame(width: model.textWidth, height: H, alignment: .topLeading)
            // clip top and bottom only: while the prompter springs to a new width the text is never cut at the sides
            .mask(Rectangle().frame(width: model.textWidth + 240, height: H))
    }
}

/// Lines first…last, stacked; the scrolling view moves the whole block.
struct LinesBlock: View, Equatable {
    let model: Prompter
    let first: Int
    let last: Int
    let token: Int
    let style: Int
    let lh: CGFloat

    static func == (a: LinesBlock, b: LinesBlock) -> Bool {
        a.first == b.first && a.last == b.last && a.token == b.token && a.style == b.style && a.lh == b.lh && a.model === b.model
    }

    var body: some View {
        // a real stack (not offsets), so the block has its full height when it is drawn into a layer
        VStack(alignment: .leading, spacing: 0) {
            if first <= last {
                ForEach(first...last, id: \.self) { i in
                    NotchStage.lineText(model, i)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(width: model.textWidth, height: lh, alignment: .leading)   // the reading side: the layout direction already turns it round
                        // each line is drawn into its own layer once and reused while it stays in view
                        .drawingGroup()
                }
            }
        }
        .contentTransition(.interpolate)
        .frame(width: model.textWidth, alignment: .topLeading)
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

    /// Where things stand in the room beside the notch, which a narrow prompter has little of: the
    /// buttons' distances from the right edge (no settings button when there is only room for two), and the pill's start.
    struct Arrangement: Equatable {
        var room: CGFloat, pause: CGFloat, settings: CGFloat?, close: CGFloat = 15, home: Bool, pill: CGFloat
        init(_ m: StageMetrics) {
            room = m.notchH > 0 ? (m.bodyW - m.notchW) / 2 : m.bodyW / 2
            pause = room >= 122 ? 107 : room >= 76 ? 63 : 39
            settings = room >= 122 ? 61 : room >= 76 ? 39 : nil
            home = room >= 84
            pill = room >= 122 ? 37 : home ? 27 : 6
        }
        /// The first of the texts that fits beside the notch; none leaves the dot alone.
        func text(_ texts: [String]) -> String { texts.first { pill + TopBar.pillWidth($0) <= room } ?? "" }
    }

    private func clock(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }

    private var pillDot: Color {
        if model.paused || model.heldByPointer { return Color.white.opacity(0.35) }
        if model.targetMinutes > 0 {
            let left = model.targetSeconds - model.elapsedSeconds
            if left < 0 { return Color(red: 1.0, green: 0.30, blue: 0.30) }
            if left <= 30 { return Color(red: 1.0, green: 0.62, blue: 0.22) }
        }
        switch model.voiceState {
        case .following: return Color(red: 0.30, green: 0.85, blue: 0.45)
        case .denied: return Color.red
        default: return Color(red: 1.0, green: 0.62, blue: 0.22)
        }
    }

    /// What the pill says, with a shorter way to say it for a narrow prompter.
    private var pillTexts: [String] {
        let full = fullText
        let short = full.hasPrefix("Speed ") ? String(full.dropFirst(6)) : full.hasPrefix("Follow My Voice") ? "Voice on"
            : full.hasSuffix(" words/min") ? full.replacingOccurrences(of: "words/min", with: "wpm")
            : full.hasPrefix("Section ") ? full.dropFirst(8).replacingOccurrences(of: " of ", with: "/")
            : full.hasPrefix("Starts in ") ? String(full.dropFirst(10)) : full.contains(":") ? String(full.prefix { $0 != " " }) : full
        return [full, short]
    }

    private var fullText: String {
        if let flash = model.flash { return flash }
        if case .denied = model.voiceState { return "Mic off" }
        if model.paused || model.heldByPointer { return "Paused" }
        if model.countingIn { return "Starts in \(max(Int(model.startDelay) - model.elapsedSeconds, 1))" }
        if model.captions { return "Captions" }
        if model.targetMinutes > 0 {
            // counting down to the target, then counting up past it
            let left = model.targetSeconds - model.elapsedSeconds
            return left >= 0 ? "\(clock(left)) left" : "+\(clock(-left)) over"
        }
        let total = model.expectedSeconds
        return total > 0 ? "\(clock(model.elapsedSeconds)) / \(clock(total))" : clock(model.elapsedSeconds)
    }

    private func icon(_ name: String, _ label: String, size: CGFloat = 10.5, dim: Double = 1, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Self.grey.opacity(dim))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }

    var body: some View {
        let y = m.topH / 2
        let left = m.panelSize.width / 2 - m.bodyW / 2
        let right = m.panelSize.width / 2 + m.bodyW / 2
        let place = Arrangement(m)
        let pillText = place.text(pillTexts)
        ZStack(alignment: .topLeading) {
            if place.home {
                icon("house.fill", "NotchScript window", size: 10, dim: 0.62) { model.onHome?() }
                    .position(x: left + 14, y: y)
            }
            HStack(spacing: pillText.isEmpty ? 0 : 4) {
                Circle().fill(pillDot).frame(width: 4.5, height: 4.5)
                Text(pillText)
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.46))
                    .lineLimit(1)
                    .contentTransition(.numericText(countsDown: model.targetMinutes > 0))
            }
            .padding(.horizontal, 7).padding(.vertical, 2.5)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .fixedSize()
            .position(x: left + place.pill + Self.pillWidth(pillText) / 2, y: y)
            .animation(Motion.ui(.smooth(duration: 0.35)), value: pillText)
            .animation(Motion.ui(.easeInOut(duration: 0.3)), value: model.paused)
            Button { model.paused.toggle() } label: {
                Image(systemName: model.paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Self.grey)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.paused ? "Resume" : "Pause")
            .animation(Motion.ui(.smooth(duration: 0.25)), value: model.paused)
            .position(x: right - place.pause, y: y)
            if let settings = place.settings {
                icon("gearshape.fill", "Settings", size: 11) { model.onSettings?() }
                    .position(x: right - settings, y: y)
            }
            icon("xmark", "Hide the prompter", size: 10) { model.onClose?() }
                .position(x: right - place.close, y: y)
        }
        .frame(width: m.panelSize.width, height: m.panelSize.height, alignment: .topLeading)
    }

    static func pillWidth(_ text: String) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
        return (text as NSString).size(withAttributes: [.font: font]).width + 22.5
    }
}

/// Everything that is drawn in the panel, as a function of the progress p (0 closed … 1 open).
struct NotchStage: View, Animatable {
    var p: CGFloat
    var closing = false
    var metrics: StageMetrics
    @ObservedObject var model: Prompter

    /// the opening progress and the prompter's size all animate, so a change of width, lines or text size
    /// while it is open reshapes the liquid smoothly instead of jumping
    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(p, AnimatablePair(metrics.bodyW, metrics.bodyH)) }
        set { p = newValue.first; metrics.bodyW = newValue.second.first; metrics.bodyH = newValue.second.second }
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
        // with glass on, the black liquid hands over to Liquid Glass once it has settled, and takes back over
        // before it drains away again, so the pour and the drain keep their shape
        // The glass sits underneath at full strength while the black liquid on top fades out (opening) or back in
        // (closing). Nothing fades the glass itself, so the hand-over never turns see-through.
        let glassAmt: CGFloat = !model.glass ? 0 : (closing ? 1 - smooth(F / 6) : smooth((F - 40) / 10))
        let glassUnder = model.glass && (closing ? F < 6.5 : F >= 39.5)
        ZStack(alignment: .top) {
            if glassUnder {
                Color.clear
                    .frame(width: m.panelSize.width, height: m.panelSize.height)
                    .darkGlass(in: liquid, tint: 0.34)          // follows the liquid while it moves
            }
            LiquidInk(shape: liquid, size: m.panelSize, color: Color(red: 0.016, green: 0.018, blue: 0.028))
                .opacity(Double(1 - glassAmt))
                .shadow(color: .black.opacity(0.45 * Double(finish) * Double(1 - glassAmt)), radius: 14, y: 5)
            // a faint cool light in the upper left and a warm one low on the right
            ZStack {
                RadialGradient(colors: [Color(red: 0.10, green: 0.42, blue: 0.48).opacity(0.22), .clear],
                               center: UnitPoint(x: (cx - m.bodyW * 0.42) / m.panelSize.width, y: 0.05),
                               startRadius: 0, endRadius: m.bodyW * 0.55)
                RadialGradient(colors: [Color(red: 0.60, green: 0.32, blue: 0.10).opacity(0.14), .clear],
                               center: UnitPoint(x: (cx + m.bodyW * 0.45) / m.panelSize.width, y: m.totalH / m.panelSize.height),
                               startRadius: 0, endRadius: m.bodyW * 0.40)
            }
            .mask(LiquidInk(shape: liquid, size: m.panelSize, color: .black))
            .opacity(Double(finish))
            if model.border {
                WaveLayer(m: m, live: model.live)
                    .mask(LiquidInk(shape: liquid, size: m.panelSize, color: .black))
                    .opacity(Double(colour))
            }
            // a hairline rim along the sides and the floor
            prompterOutline(cx: cx, width: m.bodyW - 1, bottom: m.totalH - 0.5, top: m.notchH * 0.5, radius: 29.5, closed: false)
                .stroke(LinearGradient(colors: [Color(red: 0.55, green: 0.66, blue: 0.85).opacity(0.0),
                                                Color(red: 0.55, green: 0.66, blue: 0.85).opacity(0.22)],
                                       startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .opacity(Double(finish))
            VStack(spacing: 0) {
                Color.clear.frame(height: m.topH + 4)
                ZStack {
                    if model.captions {
                        captionArea(height: areaH)
                            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
                    } else if model.lines.isEmpty {
                        Text("No script yet. Add one in the NotchScript window.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white.opacity(0.5))
                            .frame(width: model.textWidth)
                    } else {
                        textArea(height: areaH)
                            .mask(LinearGradient(stops: [.init(color: .clear, location: 0.0), .init(color: .black, location: 0.05),
                                                         .init(color: .black, location: 0.93), .init(color: .clear, location: 1.0)],
                                                 startPoint: .top, endPoint: .bottom))
                            .transition(.opacity)
                    }
                }
                .animation(Motion.ui(.smooth(duration: 0.35)), value: model.captions)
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
        ScrollingText(model: model, live: model.live, H: H)
    }

    /// Live captions of what the Mac is playing, newest words at the bottom.
    private func captionArea(height H: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Spacer(minLength: 0)
            if let note = model.captionNote {
                Text(note).font(.system(size: 13, weight: .medium)).foregroundColor(.white.opacity(0.6))
                if let settings = CaptionEngine.settings(for: note) {
                    Button("Open Privacy Settings") { NSWorkspace.shared.open(settings) }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundColor(.white.opacity(0.85)).underline()
                }
            } else if model.captionText.isEmpty {
                Label("Listening to your Mac…", systemImage: "captions.bubble")
                    .font(.system(size: 13, weight: .medium)).foregroundColor(.white.opacity(0.55))
            } else {
                Text(model.captionText)
                    .font(.system(size: max(model.fontSize * 0.72, 14), weight: .semibold))
                    .foregroundColor(Color(nsColor: Prompter.textColors[min(max(model.textColor, 0), 5)].1))
                    .lineLimit(Int(model.visibleLines))
                    .truncationMode(.head)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: model.textWidth, height: H, alignment: .bottomLeading)
        .padding(.bottom, 6)
    }

    static func lineText(_ model: Prompter, _ i: Int) -> Text {
        let line = model.lines[i]
        let size = model.fontSize * (line.tokens.first.flatMap { model.shrink[$0] } ?? 1)   // such a word has its line to itself
        let font: Font
        switch model.fontStyle {
        case 2: font = .system(size: size, weight: .medium, design: .monospaced)
        case 1: font = .system(size: size, weight: .semibold)
        case 3: font = .system(size: size, weight: .bold, design: .serif).italic()
        case 4: font = .system(size: size, weight: .bold, design: .rounded)
        default: font = .system(size: size, weight: .bold, design: .serif)
        }
        let plain = Color(nsColor: Prompter.textColors[min(max(model.textColor, 0), 5)].1)
        let dim = plain.opacity(0.36)
        var out = Text("")
        for tk in line.tokens {
            let tok = model.tokens[tk]
            var color = plain
            if model.wordTracking {
                color = tk < model.currentToken ? dim : (tk == model.currentToken ? Self.accent : plain)
            }
            if model.noteTokens.contains(tk) { color = plain.opacity(0.45) }
            var word = tok.text
            if model.masked(tk) {
                // keep the first letter and the punctuation; the rest becomes quiet dots of the same length
                var masked = ""
                var shownFirst = false
                for ch in word {
                    if ch.isLetter || ch.isNumber {
                        if !shownFirst { masked.append(ch); shownFirst = true } else { masked.append("·") }
                    } else { masked.append(ch) }
                }
                word = masked
                color = color.opacity(0.75)
            }
            out = out + Text(word + (tok.spaceAfter && tk + 1 < line.tokens.upperBound ? " " : "")).foregroundColor(color)
        }
        return out.font(font)
    }
}

/// Feeds the model into the animatable stage and runs the open/close clock.
struct PrompterRoot: View {
    @ObservedObject var model: Prompter
    var notchW: CGFloat
    var notchH: CGFloat
    var reduceMotion: Bool

    /// The size follows the settings live; the panel window is kept at least this big by the app.
    var metrics: StageMetrics {
        StageMetrics(notchW: notchW, notchH: notchH, bodyW: max(model.bodyWidth, notchW + 80), bodyH: model.bodyHeight)
    }

    var body: some View {
        let m = metrics
        Group {
            if reduceMotion {
                NotchStage(p: 1, metrics: m, model: model)
                    .opacity(model.shown ? 1 : 0)
                    .animation(.easeInOut(duration: 0.2), value: model.shown)
            } else {
                // linear in time: the easing of each stage lives in the shapes themselves
                NotchStage(p: model.shown ? 1 : 0, closing: !model.shown, metrics: m, model: model)
                    .animation(model.instantCut ? nil : .linear(duration: model.shown ? Motion.openDuration : Motion.closeDuration), value: model.shown)
                    .animation(.spring(response: 0.5, dampingFraction: 0.86), value: m)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
