import SwiftUI

/// Clawd — Claude mascot, adapted from clawd-on-desk SVG pixel art.
/// Renders SVG rects proportionally via Canvas + TimelineView animations.
struct ClawdView: View {
    let status: MascotAgentStatus
    var size: CGFloat = 27

    // Colors from clawd-on-desk & abderrahimghazali/clawd-pet (MIT)
    private static let bodyC      = Color(red: 0.871, green: 0.533, blue: 0.427) // #DE886D
    private static let eyeC       = Color.black
    private static let alertC     = Color(red: 1.0, green: 0.24, blue: 0.0)     // #FF3D00
    private static let kbBase     = Color(red: 0.271, green: 0.353, blue: 0.392) // #455A64
    private static let kbKey      = Color(red: 0.565, green: 0.643, blue: 0.682) // #90A4AE
    private static let kbHi       = Color.white                                  // #FFFFFF
    private static let codeCyan   = Color(red: 0.149, green: 0.776, blue: 0.855) // #26C6DA
    private static let codeGreen  = Color(red: 0.400, green: 0.733, blue: 0.416) // #66BB6A
    private static let codeAmber  = Color(red: 1.000, green: 0.792, blue: 0.157) // #FFCA28

    var body: some View {
        ZStack {
            switch status {
            case .idle:                 sleepScene
            case .processing, .running: workScene
            case .waitingApproval, .waitingQuestion: alertScene
            }
        }
        .frame(width: size, height: size)
        .clipped()
    }

    /// Legacy shim from before MascotTimeline existed — same behavior (#225),
    /// now shared with every other mascot.
    private func gatedTimeline<Content: View>(
        every interval: TimeInterval,
        staticTime: Double = 0,
        @ViewBuilder content: @escaping (Double) -> Content
    ) -> some View {
        MascotTimeline(interval: interval, staticTime: staticTime, content: content)
    }

    // ── Coordinate helper: maps SVG units to view points ──
    private struct V {
        let ox: CGFloat, oy: CGFloat, s: CGFloat
        let x0: CGFloat, y0: CGFloat

        init(_ sz: CGSize, svgW: CGFloat = 15, svgH: CGFloat = 10, svgX0: CGFloat = 0, svgY0: CGFloat = 6) {
            s = min(sz.width / svgW, sz.height / svgH)
            ox = (sz.width - svgW * s) / 2
            oy = (sz.height - svgH * s) / 2
            x0 = svgX0
            y0 = svgY0
        }
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, dy: CGFloat = 0) -> CGRect {
            CGRect(x: ox + (x - x0) * s, y: oy + (y - y0 + dy) * s, width: w * s, height: h * s)
        }
    }

    // ── Rotated arm: returns polygon path for a rect rotated around pivot ──
    private func armPath(_ v: V, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat,
                         pivotX: CGFloat, pivotY: CGFloat, angle: CGFloat, dy: CGFloat) -> Path {
        let a = angle * .pi / 180
        let ca = cos(a), sa = sin(a)
        let corners: [(CGFloat, CGFloat)] = [
            (x - pivotX, y - pivotY),
            (x + w - pivotX, y - pivotY),
            (x + w - pivotX, y + h - pivotY),
            (x - pivotX, y + h - pivotY),
        ]
        var path = Path()
        for (i, (cx, cy)) in corners.enumerated() {
            let rx = cx * ca - cy * sa + pivotX
            let ry = cx * sa + cy * ca + pivotY
            let pt = CGPoint(x: v.ox + rx * v.s, y: v.oy + (ry - v.y0 + dy) * v.s)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()
        return path
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // Draw sleeping character (sploot pose from clawd-sleeping.svg)
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private func drawSleeping(_ ctx: GraphicsContext, v: V, breathe: CGFloat, t: Double) {
        // Shadow (wider for sploot, pulses with breath)
        let shadowScale: CGFloat = 1.0 + breathe * 0.03
        ctx.fill(Path(v.r(-1, 15, 17 * shadowScale, 1)),
                 with: .color(.black.opacity(0.35 + breathe * 0.08)))

        // Legs pointing up from behind. One leg occasionally twitches in its
        // sleep — the classic dreaming-pet kick (#15). Deterministic quirk:
        // at most one twitch per ~6s cycle, sometimes skipped entirely.
        let twitch = MascotMotion.quirk(t, cycle: 6.0, duration: 0.55, seed: 0xC1A)
        let twitchLeg = MascotMotion.quirkVariant(t, cycle: 6.0, count: 4, seed: 0xC1A)
        for (i, x) in ([3, 5, 9, 11] as [CGFloat]).enumerated() {
            let kick: CGFloat = i == twitchLeg ? twitch * 0.9 : 0
            ctx.fill(Path(v.r(x, 8.5 - kick, 1, 1.5 + kick)), with: .color(Self.bodyC))
        }

        // Flattened torso — big puff on inhale (25% from SVG)
        let puff = max(0, breathe) * 0.25
        let torsoH: CGFloat = 5 * (1.0 + puff)
        let torsoY: CGFloat = 15 - torsoH
        let torsoW: CGFloat = 13 * (1.0 + breathe * 0.015) // slight width pulse
        let torsoX: CGFloat = 1 - (torsoW - 13) / 2
        ctx.fill(Path(v.r(torsoX, torsoY, torsoW, torsoH)), with: .color(Self.bodyC))

        // Arms spread flat on the ground
        ctx.fill(Path(v.r(-1, 13, 2, 2)), with: .color(Self.bodyC))
        ctx.fill(Path(v.r(14, 13, 2, 2)), with: .color(Self.bodyC))

        // Shut eyes (thicker for visibility, move with puff). A rare REM
        // flutter narrows them for a beat — dreaming, not just parked.
        let rem = MascotMotion.quirk(t, cycle: 9.0, duration: 0.7, seed: 0x5EE)
        let eyeH: CGFloat = 1.0 - rem * 0.5
        let eyeY: CGFloat = 12.2 - puff * 2.5 + (1.0 - eyeH) / 2
        ctx.fill(Path(v.r(3, eyeY, 2.5, eyeH)), with: .color(Self.eyeC))
        ctx.fill(Path(v.r(9.5, eyeY, 2.5, eyeH)), with: .color(Self.eyeC))
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // SLEEP — sploot pose, breathing, floating z's
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private var sleepScene: some View {
        ZStack {
            // Character body (behind) — 8fps: breathing/blinking needs no more,
            // and the idle panel is the always-visible steady state (#14 heat).
            gatedTimeline(every: 0.12) { t in
                sleepCanvas(t: t)
            }

            // Z's — continuous float-up loop, staggered timing
            gatedTimeline(every: 0.12) { t in
                floatingZs(t: t)
            }
        }
    }

    private func floatingZs(t: Double) -> some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                floatingZ(t: t, index: i)
            }
        }
    }

    private func floatingZ(t: Double, index: Int) -> some View {
        let ci = Double(index)
        let cycle = 2.8 + ci * 0.3
        let delay = ci * 0.9
        let phase = ((t - delay).truncatingRemainder(dividingBy: cycle)) / cycle
        let p = max(0, phase)
        let fontSize = max(6, size * CGFloat(0.18 + p * 0.10))
        let baseOpacity = 0.7 - ci * 0.1
        let opacity = p < 0.8 ? baseOpacity : (1.0 - p) * 3.5 * baseOpacity
        let xOff = size * CGFloat(0.08 + ci * 0.06 + sin(p * .pi * 2) * 0.03)
        let yOff = -size * CGFloat(0.15 + p * 0.38)
        return MascotSleepZ(fontSize: fontSize, fullSize: max(6, size * CGFloat(0.18 + 0.10)), color: .white, opacity: opacity)
            .offset(x: xOff, y: yOff)
    }

    private func sleepCanvas(t: Double) -> some View {
        // Asymmetric breath (quick inhale, slow exhale, rest) reads far more
        // alive than the old symmetric sin pulse.
        let breathe = MascotMotion.breathe(t, period: 4.5)

        return Canvas { c, sz in
            let v = V(sz, svgW: 17, svgH: 7, svgY0: 9)
            drawSleeping(c, v: v, breathe: breathe, t: t)
        }
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // WORK — adapted from abderrahimghazali/clawd-pet `clawd-working-typing.svg` (MIT)
    // Exact integer pixel grid: keyboard + alternating taps + flashing keys +
    // reading eyes with blink + floating colored code glyphs (`<` `/` `>`).
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private var workScene: some View {
        gatedTimeline(every: 0.04) { t in
            workCanvas(t: t)
        }
    }

    private func codeGlyphState(t: Double, delay: Double) -> (opacity: Double, dy: CGFloat) {
        let period = 2.4
        var p = ((t - delay).truncatingRemainder(dividingBy: period)) / period
        if p < 0 { p += 1 }
        if p < 0.25 {
            let k = p / 0.25
            let eased = 1 - pow(1 - k, 2)
            return (k, CGFloat(3.0 - 8.0 * eased * 0.25))
        } else {
            let k = (p - 0.25) / 0.75
            let eased = 1 - pow(1 - k, 2)
            return (1.0 - k, CGFloat(1.0 - 6.0 * eased))
        }
    }

    private func workCanvas(t: Double) -> some View {
        // wty-read: 1.6s linear eye scan (-1 → +1 → -1)
        let readPhase = t.truncatingRemainder(dividingBy: 1.6) / 1.6
        let eyeDX: CGFloat = readPhase <= 0.9
            ? CGFloat(-1.0 + 2.0 * (readPhase / 0.9))
            : CGFloat(1.0 - 2.0 * ((readPhase - 0.9) / 0.1))

        // wty-bl: 4s blink (scaleY 1 → 0.1 at 96%)
        let blinkPhase = t.truncatingRemainder(dividingBy: 4.0) / 4.0
        let eyeScaleY: CGFloat = {
            if blinkPhase >= 0.92 && blinkPhase <= 0.96 {
                return CGFloat(1.0 - 0.9 * ((blinkPhase - 0.92) / 0.04))
            } else if blinkPhase > 0.96 {
                return CGFloat(0.1 + 0.9 * ((blinkPhase - 0.96) / 0.04))
            }
            return 1.0
        }()

        // wty-tap: 0.2s alternate (left & right arms strictly out of phase)
        let tapPhase = (t.truncatingRemainder(dividingBy: 0.4)) / 0.2
        let tapVal = tapPhase <= 1.0 ? tapPhase : (2.0 - tapPhase)
        let armL_DY = CGFloat(tapVal >= 0.5 ? 1.0 : 0.0)
        let armR_DY = CGFloat(tapVal < 0.5 ? 1.0 : 0.0)

        // wty-k1, wty-k2, wty-k3: 0.6s binary blink with -0.2s / -0.4s delays
        func keyLit(delay: Double) -> Bool {
            var p = ((t - delay).truncatingRemainder(dividingBy: 0.6)) / 0.6
            if p < 0 { p += 1 }
            return p >= 0.5
        }
        let k1 = keyLit(delay: 0.0)
        let k2 = keyLit(delay: -0.2)
        let k3 = keyLit(delay: -0.4)

        // wty-c1, wty-c2, wty-c3: floating pixel code glyphs
        let c1 = codeGlyphState(t: t, delay: 0.0)
        let c2 = codeGlyphState(t: t, delay: -0.8)
        let c3 = codeGlyphState(t: t, delay: -1.6)

        return Canvas { c, sz in
            // Frame tuned so Clawd + keyboard + floating glyphs sit centered & crisp
            let v = V(sz, svgW: 28, svgH: 18, svgX0: -6.5, svgY0: -0.5)

            // 1. Ground shadow
            c.fill(Path(v.r(-1, 16, 17, 1)), with: .color(.black.opacity(0.45)))

            // 2. Floating pixel code symbols (`<`, `/`, `>`)
            if c1.opacity > 0.02 {
                let col = Self.codeCyan.opacity(c1.opacity)
                c.fill(Path(v.r(-5, 3 + c1.dy, 1, 1)), with: .color(col))
                c.fill(Path(v.r(-6, 4 + c1.dy, 1, 1)), with: .color(col))
                c.fill(Path(v.r(-5, 5 + c1.dy, 1, 1)), with: .color(col))
            }
            if c2.opacity > 0.02 {
                let col = Self.codeGreen.opacity(c2.opacity)
                c.fill(Path(v.r(19, 1 + c2.dy, 1, 1)), with: .color(col))
                c.fill(Path(v.r(18, 2 + c2.dy, 1, 1)), with: .color(col))
                c.fill(Path(v.r(17, 3 + c2.dy, 1, 1)), with: .color(col))
            }
            if c3.opacity > 0.02 {
                let col = Self.codeAmber.opacity(c3.opacity)
                c.fill(Path(v.r(-4, 0 + c3.dy, 1, 1)), with: .color(col))
                c.fill(Path(v.r(-3, 1 + c3.dy, 1, 1)), with: .color(col))
                c.fill(Path(v.r(-4, 2 + c3.dy, 1, 1)), with: .color(col))
            }

            // 3. Clawd body (exact integer grid)
            for x: CGFloat in [3, 5, 9, 11] {
                c.fill(Path(v.r(x, 13, 1, 2)), with: .color(Self.bodyC))
            }
            c.fill(Path(v.r(2, 6, 11, 7)), with: .color(Self.bodyC))
            // Alternating typing arms
            c.fill(Path(v.r(0, 10 + armL_DY, 2, 2)), with: .color(Self.bodyC))
            c.fill(Path(v.r(13, 10 + armR_DY, 2, 2)), with: .color(Self.bodyC))

            // 4. Eyes (scanning + blinking)
            let eyeH = 2.0 * eyeScaleY
            let eyeY = 8.0 + (2.0 - eyeH) / 2.0
            c.fill(Path(v.r(4 + eyeDX, eyeY, 1, eyeH)), with: .color(Self.eyeC))
            c.fill(Path(v.r(10 + eyeDX, eyeY, 1, eyeH)), with: .color(Self.eyeC))

            // 5. Keyboard (#455A64 base, #90A4AE key caps, #FFF active flashes)
            c.fill(Path(v.r(-1, 13, 17, 3)), with: .color(Self.kbBase))
            for kx: CGFloat in [0, 2, 4, 6, 8, 10, 12, 14] {
                c.fill(Path(v.r(kx, 14, 1, 1)), with: .color(Self.kbKey))
            }
            if k1 { c.fill(Path(v.r(4, 14, 1, 1)), with: .color(Self.kbHi)) }
            if k2 { c.fill(Path(v.r(10, 14, 1, 1)), with: .color(Self.kbHi)) }
            if k3 { c.fill(Path(v.r(6, 14, 1, 1)), with: .color(Self.kbHi)) }
        }
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // ALERT — 3.5s cycle: startle → decaying jumps → rest
    // Matches clawd-notification.svg keyframes
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private var alertScene: some View {
        ZStack {
            MascotAlertGlow(color: Self.alertC, peak: 0.12, size: size)

            gatedTimeline(every: 0.03, staticTime: 0.22) { t in
                alertCanvas(t: t)
            }
        }
    }

    // Interpolate between keyframes: [(pct, value)]
    private func lerp(_ keyframes: [(CGFloat, CGFloat)], at pct: CGFloat) -> CGFloat {
        guard let first = keyframes.first else { return 0 }
        if pct <= first.0 { return first.1 }
        for i in 1..<keyframes.count {
            if pct <= keyframes[i].0 {
                let t = (pct - keyframes[i-1].0) / (keyframes[i].0 - keyframes[i-1].0)
                return keyframes[i-1].1 + (keyframes[i].1 - keyframes[i-1].1) * t
            }
        }
        return keyframes.last?.1 ?? 0
    }

    private func alertCanvas(t: Double) -> some View {
        let cycle = t.truncatingRemainder(dividingBy: 3.5)
        let pct = cycle / 3.5

        // Body jump — smooth interpolation from SVG keyframes
        let jumpY = lerp([
            (0, 0), (0.03, 0), (0.10, -1), (0.15, 1.5),
            (0.175, -10), (0.20, -10), (0.25, 1.5),
            (0.275, -8), (0.30, -8), (0.35, 1.2),
            (0.375, -5), (0.40, -5), (0.45, 1.0),
            (0.475, -3), (0.50, -3), (0.55, 0.5),
            (0.62, 0), (1.0, 0),
        ], at: pct)

        // Squash/stretch on landing (exaggerated for visibility)
        let scaleX: CGFloat = jumpY > 0.5 ? 1.0 + jumpY * 0.05 : 1.0  // squash wider
        let scaleY: CGFloat = jumpY > 0.5 ? 1.0 - jumpY * 0.04 : 1.0  // squash shorter

        // Arm waving — smooth interpolation
        let armL = lerp([
            (0, 0), (0.03, 0), (0.10, 25),
            (0.15, 30), (0.20, 155), (0.25, 115),
            (0.30, 140), (0.35, 100), (0.40, 115),
            (0.45, 80), (0.50, 80), (0.55, 40),
            (0.62, 0), (1.0, 0),
        ], at: pct)
        let armR = -lerp([
            (0, 0), (0.03, 0), (0.10, 30),
            (0.15, 30), (0.20, 155), (0.25, 115),
            (0.30, 140), (0.35, 100), (0.40, 115),
            (0.45, 80), (0.50, 80), (0.55, 40),
            (0.62, 0), (1.0, 0),
        ], at: pct)

        // Eye startle: widen + shift gaze on initial startle
        let eyeScale: CGFloat = (pct > 0.03 && pct < 0.15) ? 1.3 : 1.0
        let eyeDY: CGFloat = (pct > 0.03 && pct < 0.15) ? -0.5 : 0

        // ! mark
        let bangOpacity = lerp([
            (0, 0), (0.03, 1), (0.10, 1), (0.55, 1), (0.62, 0), (1.0, 0),
        ], at: pct)
        let bangScale = lerp([
            (0, 0.3), (0.03, 1.3), (0.10, 1.0), (0.55, 1.0), (0.62, 0.6), (1.0, 0.6),
        ], at: pct)

        return Canvas { c, sz in
            // Taller viewport to fit ! mark above head
            let v = V(sz, svgW: 15, svgH: 12, svgY0: 4)

            // Shadow — reacts to jump height
            let shadowW: CGFloat = 9 * (1.0 - abs(min(0, jumpY)) * 0.04)
            let shadowOp = max(0.08, 0.5 - abs(min(0, jumpY)) * 0.04)
            c.fill(Path(v.r(3 + (9 - shadowW) / 2, 15, shadowW, 1)),
                   with: .color(.black.opacity(shadowOp)))

            // Legs
            for x: CGFloat in [3, 5, 9, 11] {
                c.fill(Path(v.r(x, 11, 1, 4)), with: .color(Self.bodyC))
            }

            // Torso with squash/stretch
            let torsoW = 11 * scaleX
            let torsoH = 7 * scaleY
            let torsoX = 2 - (torsoW - 11) / 2
            let torsoY = 6 + (7 - torsoH)  // stretch from bottom
            c.fill(Path(v.r(torsoX, torsoY, torsoW, torsoH, dy: jumpY)),
                   with: .color(Self.bodyC))

            // Eyes (startled = wider)
            let eyeH = 2 * eyeScale
            let eyeYPos = 8 + (2 - eyeH) / 2 + eyeDY
            c.fill(Path(v.r(4, eyeYPos, 1, eyeH, dy: jumpY)), with: .color(Self.eyeC))
            c.fill(Path(v.r(10, eyeYPos, 1, eyeH, dy: jumpY)), with: .color(Self.eyeC))

            // Arms — correct pivot at body connection
            c.fill(armPath(v, x: 0, y: 9, w: 2, h: 2, pivotX: 2, pivotY: 10,
                           angle: armL, dy: jumpY), with: .color(Self.bodyC))
            c.fill(armPath(v, x: 13, y: 9, w: 2, h: 2, pivotX: 13, pivotY: 10,
                           angle: armR, dy: jumpY), with: .color(Self.bodyC))

            // ! mark — positioned above head, dampened movement (doesn't fly off screen)
            if bangOpacity > 0.01 {
                let bw: CGFloat = 2 * bangScale
                let bx: CGFloat = 13
                let by: CGFloat = 4.5 + jumpY * 0.15 // dampened: only 15% of jump
                c.fill(Path(v.r(bx, by, bw, 3.5 * bangScale, dy: 0)),
                       with: .color(Self.alertC.opacity(bangOpacity)))
                c.fill(Path(v.r(bx, by + 4.0 * bangScale, bw, 1.5 * bangScale, dy: 0)),
                       with: .color(Self.alertC.opacity(bangOpacity)))
            }
        }
    }
}
