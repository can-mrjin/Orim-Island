import SwiftUI

/// Selectable Clawd personality/accessory style adapted from
/// https://github.com/abderrahimghazali/clawd-pet (MIT License).
enum ClawdStyle: String, CaseIterable, Identifiable {
    case auto
    case typing
    case coding
    case cool
    case coffee
    case king
    case gaming

    var id: String { rawValue }

    init(storedValue: String?) {
        self = storedValue.flatMap(ClawdStyle.init(rawValue:)) ?? .auto
    }

    var displayName: String {
        switch self {
        case .auto: return "智能"
        case .typing: return "键盘打字"
        case .coding: return "笔记本"
        case .cool: return "墨镜酷哥"
        case .coffee: return "端咖啡"
        case .king: return "王冠大佬"
        case .gaming: return "游戏手柄"
        }
    }
}

/// Clawd — Claude mascot, adapted from clawd-on-desk SVG pixel art &
/// abderrahimghazali/clawd-pet (MIT).
/// Renders SVG rects proportionally via Canvas + TimelineView animations.
struct ClawdView: View {
    let status: MascotAgentStatus
    var size: CGFloat = 27
    var isCodingTool: Bool = false
    var isCompleted: Bool = false
    var style: ClawdStyle = .auto

    // Colors from clawd-on-desk & abderrahimghazali/clawd-pet (MIT)
    private static let bodyC        = Color(red: 0.871, green: 0.533, blue: 0.427) // #DE886D
    private static let eyeC         = Color.black
    private static let alertC       = Color(red: 1.0, green: 0.24, blue: 0.0)     // #FF3D00
    private static let kbBase       = Color(red: 0.271, green: 0.353, blue: 0.392) // #455A64
    private static let kbKey        = Color(red: 0.565, green: 0.643, blue: 0.682) // #90A4AE
    private static let kbHi         = Color.white                                  // #FFFFFF
    private static let codeCyan     = Color(red: 0.149, green: 0.776, blue: 0.855) // #26C6DA
    private static let codeGreen    = Color(red: 0.400, green: 0.733, blue: 0.416) // #66BB6A
    private static let codeAmber    = Color(red: 1.000, green: 0.792, blue: 0.157) // #FFCA28
    private static let laptopShell  = Color(red: 0.200, green: 0.200, blue: 0.200) // #333333
    private static let laptopScreen = Color(red: 0.102, green: 0.102, blue: 0.180) // #1A1A2E
    private static let laptopBase   = Color(red: 0.267, green: 0.267, blue: 0.267) // #444444
    private static let bracketBlue  = Color(red: 0.000, green: 0.510, blue: 0.988) // #0082FC
    private static let screenGreen  = Color(red: 0.267, green: 1.000, blue: 0.267) // #44FF44
    private static let cloudLight   = Color(red: 0.812, green: 0.847, blue: 0.863) // #CFD8DC
    private static let bubbleBg     = Color(red: 0.925, green: 0.937, blue: 0.945) // #ECEFF1
    private static let approveGreen = Color(red: 0.298, green: 0.686, blue: 0.314) // #4CAF50
    private static let denyRed      = Color(red: 0.937, green: 0.325, blue: 0.314) // #EF5350
    private static let sleepBlue    = Color(red: 0.475, green: 0.525, blue: 0.796) // #7986CB
    private static let clapGold     = Color(red: 1.000, green: 0.843, blue: 0.000) // #FFD700

    var body: some View {
        ZStack {
            switch style {
            case .cool:
                coolScene
            case .coffee:
                coffeeScene
            case .king:
                kingScene
            case .gaming:
                gamingScene
            case .typing:
                if status == .idle && !isCompleted {
                    sleepScene
                } else {
                    workScene
                }
            case .coding:
                if status == .idle && !isCompleted {
                    sleepScene
                } else {
                    codingScene
                }
            case .auto:
                switch status {
                case .idle:
                    if isCompleted {
                        clappingScene
                    } else {
                        sleepScene
                    }
                case .processing:
                    thinkingScene
                case .running:
                    if isCodingTool {
                        codingScene
                    } else {
                        workScene
                    }
                case .waitingApproval, .waitingQuestion:
                    approvalScene
                }
            }
        }
        .frame(width: size, height: size)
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
            let pt = CGPoint(x: v.ox + (rx - v.x0) * v.s, y: v.oy + (ry - v.y0 + dy) * v.s)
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
    // SLEEP — adapted from abderrahimghazali/clawd-pet `clawd-sleeping.svg` (MIT)
    // Upright resting Clawd, gentle breathe, closed eyes, floating lavender pixel Z's.
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private var sleepScene: some View {
        gatedTimeline(every: 0.10, staticTime: 0.6) { t in
            sleepCanvas(t: t)
        }
    }

    private func sleepCanvas(t: Double) -> some View {
        let breatheP = 0.5 - 0.5 * cos(t * 2 * .pi / 3.0)
        let scaleX = CGFloat(1.0 + 0.03 * breatheP)
        let scaleY = CGFloat(1.0 - 0.07 * breatheP)

        func zState(delay: Double) -> (opacity: Double, dx: CGFloat, dy: CGFloat) {
            var p = ((t - delay).truncatingRemainder(dividingBy: 3.0)) / 3.0
            if p < 0 { p += 1 }
            let op = p < 0.25 ? (p / 0.25) : max(0, 1.0 - (p - 0.25) / 0.75)
            let eased = 1.0 - pow(1.0 - p, 2)
            return (op, CGFloat(3.0 * eased), CGFloat(2.0 - 8.0 * eased))
        }
        let z1 = zState(delay: 0.0)
        let z2 = zState(delay: -1.0)
        let z3 = zState(delay: -2.0)

        return Canvas { c, sz in
            let v = V(sz, svgW: 20, svgH: 16, svgX0: 0.0, svgY0: 0.0)

            // Shadow
            let shW = 9.0 * (1.0 + 0.08 * CGFloat(breatheP))
            c.fill(Path(v.r(7.5 - shW / 2, 15, shW, 1)), with: .color(.black.opacity(0.45)))

            // Upright sleeping Clawd with subtle breathing squash/stretch
            let torsoW = 11.0 * scaleX
            let torsoH = 7.0 * scaleY
            let torsoX = 7.5 - torsoW / 2
            let torsoY = 13.0 - torsoH
            for x: CGFloat in [3, 5, 9, 11] {
                c.fill(Path(v.r(x, 13, 1, 2)), with: .color(Self.bodyC))
            }
            c.fill(Path(v.r(torsoX, torsoY, torsoW, torsoH)), with: .color(Self.bodyC))
            c.fill(Path(v.r(torsoX - 2, torsoY + torsoH * 0.43, 2, 2 * scaleY)), with: .color(Self.bodyC))
            c.fill(Path(v.r(torsoX + torsoW, torsoY + torsoH * 0.43, 2, 2 * scaleY)), with: .color(Self.bodyC))

            // Closed eyes
            let eyeY = torsoY + torsoH * 0.43
            c.fill(Path(v.r(4, eyeY, 2, 1)), with: .color(Self.eyeC))
            c.fill(Path(v.r(9, eyeY, 2, 1)), with: .color(Self.eyeC))

            // Floating lavender pixel Z's
            let zs: [(CGFloat, CGFloat, (opacity: Double, dx: CGFloat, dy: CGFloat))] = [
                (14, 2, z1),
                (17, -2, z2),
                (20, -6, z3),
            ]
            for (bx, by, st) in zs where st.opacity > 0.02 {
                let col = Self.sleepBlue.opacity(st.opacity)
                c.fill(Path(v.r(bx + st.dx, by + st.dy, 3, 1)), with: .color(col))
                c.fill(Path(v.r(bx + 1 + st.dx, by + 1 + st.dy, 1, 1)), with: .color(col))
                c.fill(Path(v.r(bx + st.dx, by + 2 + st.dy, 3, 1)), with: .color(col))
            }
        }
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // CLAPPING — adapted from abderrahimghazali/clawd-pet `clawd-clapping.svg` (MIT)
    // Shown on completed/unread cards: happy bounce, clapping arms, gold sparks.
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private var clappingScene: some View {
        gatedTimeline(every: 0.05, staticTime: 0.2) { t in
            clappingCanvas(t: t)
        }
    }

    private func clappingCanvas(t: Double) -> some View {
        let phase = t.truncatingRemainder(dividingBy: 0.45) / 0.45
        let wave = sin(phase * .pi)
        let bob = CGFloat(-1.6 * wave)
        let armL = CGFloat(55.0 - 95.0 * wave)
        let armR = CGFloat(-55.0 + 95.0 * wave)
        let sparkOp = 0.35 + 0.65 * wave

        let blP = t.truncatingRemainder(dividingBy: 3.0) / 3.0
        let eyeScaleY: CGFloat = {
            if blP >= 0.46 && blP <= 0.50 { return CGFloat(1.0 - 0.9 * ((blP - 0.46) / 0.04)) }
            if blP > 0.50 && blP <= 0.54 { return CGFloat(0.1 + 0.9 * ((blP - 0.50) / 0.04)) }
            return 1.0
        }()

        return Canvas { c, sz in
            let v = V(sz, svgW: 19, svgH: 17, svgX0: -2.0, svgY0: 0.0)

            // Shadow
            c.fill(Path(v.r(3, 15, 9, 1)), with: .color(.black.opacity(0.45)))

            // Bright gold celebration sparks floating clearly above head
            let sparkCol = Self.clapGold.opacity(sparkOp)
            let sOff = CGFloat(-0.6 * wave)
            c.fill(Path(v.r(7, 1.5 + sOff, 1.4, 2.6)), with: .color(sparkCol))
            c.fill(Path(v.r(4.0, 2.6 + sOff, 1.5, 1.5)), with: .color(sparkCol))
            c.fill(Path(v.r(9.8, 2.6 + sOff, 1.5, 1.5)), with: .color(sparkCol))

            // Body
            for x: CGFloat in [3, 5, 9, 11] {
                c.fill(Path(v.r(x, 13, 1, 2, dy: bob)), with: .color(Self.bodyC))
            }
            c.fill(Path(v.r(2, 6, 11, 7, dy: bob)), with: .color(Self.bodyC))
            c.fill(armPath(v, x: 0, y: 9, w: 2, h: 2, pivotX: 2, pivotY: 10, angle: armL, dy: bob),
                   with: .color(Self.bodyC))
            c.fill(armPath(v, x: 13, y: 9, w: 2, h: 2, pivotX: 13, pivotY: 10, angle: armR, dy: bob),
                   with: .color(Self.bodyC))

            // Eyes
            let eyeH = 2.0 * eyeScaleY
            let eyeY = 8.0 + (2.0 - eyeH) / 2.0
            c.fill(Path(v.r(4, eyeY, 1, eyeH, dy: bob)), with: .color(Self.eyeC))
            c.fill(Path(v.r(10, eyeY, 1, eyeH, dy: bob)), with: .color(Self.eyeC))
        }
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // Extra selectable Clawd styles (abderrahimghazali/clawd-pet, MIT)
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private var coolScene: some View {
        gatedTimeline(every: 0.08, staticTime: 0.4) { t in
            let bob = CGFloat(sin(t * 2 * .pi / 2.2) * 0.35)
            let shineX = CGFloat(4.0 + 3.0 * ((t.truncatingRemainder(dividingBy: 2.8)) / 2.8))
            Canvas { c, sz in
                let v = V(sz, svgW: 16, svgH: 12, svgX0: -0.5, svgY0: 4.5)
                c.fill(Path(v.r(3, 15, 9, 1)), with: .color(.black.opacity(0.45)))
                for x: CGFloat in [3, 5, 9, 11] {
                    c.fill(Path(v.r(x, 13, 1, 2)), with: .color(Self.bodyC))
                }
                c.fill(Path(v.r(2, 6, 11, 7, dy: bob)), with: .color(Self.bodyC))
                c.fill(Path(v.r(0, 9, 2, 2, dy: bob)), with: .color(Self.bodyC))
                c.fill(Path(v.r(13, 9, 2, 2, dy: bob)), with: .color(Self.bodyC))
                // Pixel sunglasses
                c.fill(Path(v.r(1, 7, 13, 1, dy: bob)), with: .color(Color(white: 0.07)))
                c.fill(Path(v.r(3, 7, 4, 2, dy: bob)), with: .color(Color(white: 0.07)))
                c.fill(Path(v.r(9, 7, 4, 2, dy: bob)), with: .color(Color(white: 0.07)))
                if shineX < 6.5 {
                    c.fill(Path(v.r(shineX, 7, 1, 1, dy: bob)), with: .color(.white.opacity(0.85)))
                }
                if shineX + 6 < 12.5 {
                    c.fill(Path(v.r(shineX + 6, 7, 1, 1, dy: bob)), with: .color(.white.opacity(0.85)))
                }
            }
        }
    }

    private func coffeeSteam(t: Double, delay: Double) -> (Double, CGFloat) {
        var p = ((t - delay).truncatingRemainder(dividingBy: 2.0)) / 2.0
        if p < 0 { p += 1 }
        return (0.75 * (1.0 - p), CGFloat(-3.0 * p))
    }

    private var coffeeScene: some View {
        gatedTimeline(every: 0.08, staticTime: 0.5) { t in
            let bob = CGFloat(sin(t * 2 * .pi / 2.6) * 0.3)
            let s1 = coffeeSteam(t: t, delay: 0.0)
            let s2 = coffeeSteam(t: t, delay: 0.7)
            let s3 = coffeeSteam(t: t, delay: 1.3)
            Canvas { c, sz in
                let v = V(sz, svgW: 18, svgH: 14, svgX0: -0.5, svgY0: 2.5)
                c.fill(Path(v.r(3, 15, 9, 1)), with: .color(.black.opacity(0.45)))
                // Steam wisps
                c.fill(Path(v.r(14, 5 + s1.1, 1, 2)), with: .color(.white.opacity(s1.0)))
                c.fill(Path(v.r(15, 4 + s2.1, 1, 2)), with: .color(.white.opacity(s2.0)))
                c.fill(Path(v.r(16, 5 + s3.1, 1, 2)), with: .color(.white.opacity(s3.0)))
                for x: CGFloat in [3, 5, 9, 11] {
                    c.fill(Path(v.r(x, 13, 1, 2)), with: .color(Self.bodyC))
                }
                c.fill(Path(v.r(2, 6, 11, 7, dy: bob)), with: .color(Self.bodyC))
                c.fill(Path(v.r(0, 9, 2, 2, dy: bob)), with: .color(Self.bodyC))
                c.fill(Path(v.r(13, 9, 2, 2, dy: bob)), with: .color(Self.bodyC))
                c.fill(Path(v.r(4, 8, 1, 2, dy: bob)), with: .color(Self.eyeC))
                c.fill(Path(v.r(10, 8, 1, 2, dy: bob)), with: .color(Self.eyeC))
                // Coffee mug
                c.fill(Path(v.r(14, 8, 3, 4, dy: bob)), with: .color(Color(red: 0.90, green: 0.88, blue: 0.84)))
                c.fill(Path(v.r(17, 9, 1, 2, dy: bob)), with: .color(Color(red: 0.78, green: 0.74, blue: 0.70)))
            }
        }
    }

    private var kingScene: some View {
        gatedTimeline(every: 0.08, staticTime: 0.3) { t in
            let bob = CGFloat(sin(t * 2 * .pi / 2.2) * 0.35)
            let gold = Color(red: 1.0, green: 0.84, blue: 0.0)
            Canvas { c, sz in
                let v = V(sz, svgW: 16, svgH: 15.5, svgX0: -0.5, svgY0: 0.5)
                c.fill(Path(v.r(3, 15, 9, 1)), with: .color(.black.opacity(0.45)))
                for x: CGFloat in [3, 5, 9, 11] {
                    c.fill(Path(v.r(x, 13, 1, 2)), with: .color(Self.bodyC))
                }
                c.fill(Path(v.r(2, 6, 11, 7, dy: bob)), with: .color(Self.bodyC))
                c.fill(Path(v.r(0, 9, 2, 2, dy: bob)), with: .color(Self.bodyC))
                c.fill(Path(v.r(13, 9, 2, 2, dy: bob)), with: .color(Self.bodyC))
                c.fill(Path(v.r(4, 8, 1, 2, dy: bob)), with: .color(Self.eyeC))
                c.fill(Path(v.r(10, 8, 1, 2, dy: bob)), with: .color(Self.eyeC))
                // Golden crown with jewels
                c.fill(Path(v.r(3, 4, 9, 2, dy: bob)), with: .color(gold))
                c.fill(Path(v.r(3, 2, 2, 2, dy: bob)), with: .color(gold))
                c.fill(Path(v.r(6, 1, 3, 3, dy: bob)), with: .color(gold))
                c.fill(Path(v.r(10, 2, 2, 2, dy: bob)), with: .color(gold))
                c.fill(Path(v.r(7, 2, 1, 1, dy: bob)), with: .color(Color(red: 1.0, green: 0.27, blue: 0.27)))
                c.fill(Path(v.r(4, 3, 1, 1, dy: bob)), with: .color(Color(red: 0.27, green: 0.53, blue: 1.0)))
                c.fill(Path(v.r(10, 3, 1, 1, dy: bob)), with: .color(Color(red: 0.27, green: 0.80, blue: 0.27)))
            }
        }
    }

    private var gamingScene: some View {
        gatedTimeline(every: 0.06, staticTime: 0.25) { t in
            let bob = CGFloat(sin(t * 2 * .pi / 0.5) * 0.4)
            let glow = 0.14 + 0.18 * (0.5 + 0.5 * sin(t * 7.0))
            let btnHit = sin(t * 14.0) > 0
            Canvas { c, sz in
                let v = V(sz, svgW: 16, svgH: 12, svgX0: -0.5, svgY0: 4.5)
                c.fill(Path(v.r(3, 15, 9, 1)), with: .color(.black.opacity(0.45)))
                for x: CGFloat in [3, 5, 9, 11] {
                    c.fill(Path(v.r(x, 13, 1, 2)), with: .color(Self.bodyC))
                }
                c.fill(Path(v.r(2, 6, 11, 7, dy: bob)), with: .color(Self.bodyC))
                c.fill(Path(v.r(0, 10, 2, 2, dy: bob)), with: .color(Self.bodyC))
                c.fill(Path(v.r(13, 10, 2, 2, dy: bob)), with: .color(Self.bodyC))
                // Green screen glow on face
                c.fill(Path(v.r(4, 8, 7, 3, dy: bob)), with: .color(Color.green.opacity(glow)))
                c.fill(Path(v.r(4, 8, 1, 2, dy: bob)), with: .color(Self.eyeC))
                c.fill(Path(v.r(10, 8, 1, 2, dy: bob)), with: .color(Self.eyeC))
                // Gamepad
                c.fill(Path(v.r(4, 12, 7, 3, dy: bob * 0.5)), with: .color(Color(white: 0.27)))
                c.fill(Path(v.r(3, 13, 2, 1.2, dy: bob * 0.5)), with: .color(Color(white: 0.27)))
                c.fill(Path(v.r(10, 13, 2, 1.2, dy: bob * 0.5)), with: .color(Color(white: 0.27)))
                c.fill(Path(v.r(4.5, 13, 0.6, 1.0, dy: bob * 0.5)), with: .color(Color(white: 0.12)))
                c.fill(Path(v.r(4.0, 13.25, 1.6, 0.5, dy: bob * 0.5)), with: .color(Color(white: 0.12)))
                c.fill(Path(v.r(9.0, 12.5, 0.7, 0.7, dy: bob * 0.5)), with: .color(btnHit ? .white : Color(red: 1.0, green: 0.27, blue: 0.27)))
                c.fill(Path(v.r(10.0, 13.1, 0.7, 0.7, dy: bob * 0.5)), with: .color(btnHit ? Color(red: 0.27, green: 0.53, blue: 1.0) : .white))
            }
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
            // Tight viewport so Clawd sits bold and crisp even at 20–26pt
            let v = V(sz, svgW: 20, svgH: 15, svgX0: -2.5, svgY0: 2.0)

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
    // CODING — adapted from abderrahimghazali/clawd-pet `clawd-coding.svg` (MIT)
    // Side dark laptop with glowing blue/green code lines, subtle lean, right arm typing.
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private var codingScene: some View {
        gatedTimeline(every: 0.05) { t in
            codingCanvas(t: t)
        }
    }

    private func codingCanvas(t: Double) -> some View {
        // code-scan: 2s ease-in-out (0 → 2 → 0)
        let scanP = t.truncatingRemainder(dividingBy: 2.0) / 2.0
        let eyeDX = CGFloat((1.0 - cos(scanP * .pi * 2)) * 1.0)

        // code-blink-anim: 3s blink around 50%
        let blP = t.truncatingRemainder(dividingBy: 3.0) / 3.0
        let eyeScaleY: CGFloat = {
            if blP >= 0.46 && blP <= 0.50 { return CGFloat(1.0 - 0.9 * ((blP - 0.46) / 0.04)) }
            if blP > 0.50 && blP <= 0.54 { return CGFloat(0.1 + 0.9 * ((blP - 0.50) / 0.04)) }
            return 1.0
        }()

        // code-type: 0.3s alternate right arm rotate (0° ↔ -10°)
        let typeP = (t.truncatingRemainder(dividingBy: 0.6)) / 0.3
        let typeVal = typeP <= 1.0 ? typeP : (2.0 - typeP)
        let armRAngle = CGFloat(-10.0 * typeVal)

        // bracket-float: 3s ease-out rising blue pixel brackets
        func bracketState(delay: Double) -> (opacity: Double, dy: CGFloat) {
            var p = ((t - delay).truncatingRemainder(dividingBy: 3.0)) / 3.0
            if p < 0 { p += 1 }
            let eased = 1.0 - pow(1.0 - p, 2)
            return (0.8 * (1.0 - p), CGFloat(-6.0 * eased))
        }
        let b1 = bracketState(delay: 0.0)
        let b2 = bracketState(delay: 1.0)
        let b3 = bracketState(delay: 2.0)

        return Canvas { c, sz in
            let v = V(sz, svgW: 21, svgH: 15, svgX0: -1.0, svgY0: 2.0)

            // Shadow
            c.fill(Path(v.r(3, 15, 9, 1)), with: .color(.black.opacity(0.45)))

            // Floating blue code brackets
            if b1.opacity > 0.02 {
                let col = Self.bracketBlue.opacity(b1.opacity)
                c.fill(Path(v.r(-2, 0 + b1.dy, 1, 1)), with: .color(col))
                c.fill(Path(v.r(-2, 1 + b1.dy, 1, 1)), with: .color(col))
                c.fill(Path(v.r(-1, 2 + b1.dy, 1, 1)), with: .color(col))
            }
            if b2.opacity > 0.02 {
                let col = Self.bracketBlue.opacity(b2.opacity)
                c.fill(Path(v.r(16, -1 + b2.dy, 1, 1)), with: .color(col))
                c.fill(Path(v.r(17, 0 + b2.dy, 1, 1)), with: .color(col))
                c.fill(Path(v.r(16, 1 + b2.dy, 1, 1)), with: .color(col))
            }
            if b3.opacity > 0.02 {
                let col = Self.bracketBlue.opacity(b3.opacity)
                c.fill(Path(v.r(7, -3 + b3.dy, 1, 1)), with: .color(col))
                c.fill(Path(v.r(8, -2 + b3.dy, 1, 1)), with: .color(col))
            }

            // Tiny dark laptop beside Clawd with glowing code lines
            c.fill(Path(v.r(13, 11, 6, 4)), with: .color(Self.laptopShell))
            c.fill(Path(v.r(13.5, 11.5, 5, 3)), with: .color(Self.laptopScreen))
            let linePulse = 0.65 + 0.35 * sin(t * 6.0)
            c.fill(Path(v.r(14, 12, 1.2 + CGFloat(linePulse * 0.6), 0.5)), with: .color(Self.bracketBlue))
            c.fill(Path(v.r(14, 13, 2.0 + CGFloat((1.0 - linePulse) * 1.1), 0.5)), with: .color(Self.screenGreen))
            c.fill(Path(v.r(12, 15, 8, 1)), with: .color(Self.laptopBase))

            // Clawd body
            for x: CGFloat in [3, 5, 9, 11] {
                c.fill(Path(v.r(x, 13, 1, 2)), with: .color(Self.bodyC))
            }
            c.fill(Path(v.r(2, 6, 11, 7)), with: .color(Self.bodyC))
            c.fill(Path(v.r(0, 9, 2, 2)), with: .color(Self.bodyC))
            c.fill(armPath(v, x: 13, y: 9, w: 2, h: 2, pivotX: 13, pivotY: 10, angle: armRAngle, dy: 0),
                   with: .color(Self.bodyC))

            // Eyes scanning toward laptop + blinking
            let eyeH = 2.0 * eyeScaleY
            let eyeY = 8.0 + (2.0 - eyeH) / 2.0
            c.fill(Path(v.r(4 + eyeDX, eyeY, 1, eyeH)), with: .color(Self.eyeC))
            c.fill(Path(v.r(10 + eyeDX, eyeY, 1, eyeH)), with: .color(Self.eyeC))
        }
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // THINKING — adapted from abderrahimghazali/clawd-pet `clawd-working-thinking.svg` (MIT)
    // Foot tap, chin-scratch arm, upward glance, floating pixel thought cloud with `...`.
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private var thinkingScene: some View {
        gatedTimeline(every: 0.05) { t in
            thinkingCanvas(t: t)
        }
    }

    private func thinkingCanvas(t: Double) -> some View {
        // wth-chin: 0.8s alternate (-35° ↔ -45°)
        let chinP = (t.truncatingRemainder(dividingBy: 1.6)) / 0.8
        let chinVal = chinP <= 1.0 ? chinP : (2.0 - chinP)
        let armRAngle = CGFloat(-35.0 - 10.0 * chinVal)

        // wth-tap: 1.2s inner leg tap
        let tapP = t.truncatingRemainder(dividingBy: 1.2) / 1.2
        let legDY: CGFloat = (tapP > 0.1 && tapP < 0.4) ? -1.0 : 0.0

        // wth-look: 5s upward-right glance
        let lookP = t.truncatingRemainder(dividingBy: 5.0) / 5.0
        let lookUp = lookP > 0.2 && lookP < 0.8
        let eyeDX: CGFloat = lookUp ? 1.0 : 0.0
        let eyeDY: CGFloat = lookUp ? -1.0 : 0.0

        // wth-bl: 4s blink
        let blP = t.truncatingRemainder(dividingBy: 4.0) / 4.0
        let eyeScaleY: CGFloat = {
            if blP >= 0.92 && blP <= 0.96 { return CGFloat(1.0 - 0.9 * ((blP - 0.92) / 0.04)) }
            if blP > 0.96 { return CGFloat(0.1 + 0.9 * ((blP - 0.96) / 0.04)) }
            return 1.0
        }()

        // wth-float: 3s cloud float
        let cloudDY = CGFloat(-0.5 + 0.5 * cos(t * 2 * .pi / 3.0))

        // wth-d1/d2/d3: 1.8s sequential dots
        let dotP = t.truncatingRemainder(dividingBy: 1.8) / 1.8
        let d1 = dotP >= 0.15 && dotP <= 0.90
        let d2 = dotP >= 0.40 && dotP <= 0.90
        let d3 = dotP >= 0.65 && dotP <= 0.90

        return Canvas { c, sz in
            let v = V(sz, svgW: 22, svgH: 20, svgX0: 0.0, svgY0: -4.0)

            // Shadow
            c.fill(Path(v.r(3, 15, 9, 1)), with: .color(.black.opacity(0.45)))

            // Legs (outer planted, inner tapping)
            c.fill(Path(v.r(3, 13, 1, 2)), with: .color(Self.bodyC))
            c.fill(Path(v.r(9, 13, 1, 2)), with: .color(Self.bodyC))
            c.fill(Path(v.r(5, 13 + legDY, 1, 2)), with: .color(Self.bodyC))
            c.fill(Path(v.r(11, 13 + legDY, 1, 2)), with: .color(Self.bodyC))

            // Torso + left arm + chin-scratching right arm
            c.fill(Path(v.r(2, 6, 11, 7)), with: .color(Self.bodyC))
            c.fill(Path(v.r(0, 9, 2, 2)), with: .color(Self.bodyC))
            c.fill(armPath(v, x: 13, y: 9, w: 2, h: 2, pivotX: 13, pivotY: 10, angle: armRAngle, dy: 0),
                   with: .color(Self.bodyC))

            // Eyes looking up at cloud
            let eyeH = 2.0 * eyeScaleY
            let eyeY = 8.0 + (2.0 - eyeH) / 2.0 + eyeDY
            c.fill(Path(v.r(4 + eyeDX, eyeY, 1, eyeH)), with: .color(Self.eyeC))
            c.fill(Path(v.r(10 + eyeDX, eyeY, 1, eyeH)), with: .color(Self.eyeC))

            // Floating pixel thought cloud
            c.fill(Path(v.r(15, 2 + cloudDY, 1, 1)), with: .color(Self.cloudLight))
            c.fill(Path(v.r(16, -2 + cloudDY, 2, 2)), with: .color(Self.cloudLight))
            c.fill(Path(v.r(17, -11 + cloudDY, 7, 1)), with: .color(Self.cloudLight))
            c.fill(Path(v.r(16, -10 + cloudDY, 9, 3)), with: .color(Self.cloudLight))
            c.fill(Path(v.r(17, -7 + cloudDY, 7, 1)), with: .color(Self.cloudLight))

            // Animated typing dots inside cloud
            if d1 { c.fill(Path(v.r(18, -9 + cloudDY, 1, 1)), with: .color(Self.kbBase)) }
            if d2 { c.fill(Path(v.r(20, -9 + cloudDY, 1, 1)), with: .color(Self.kbBase)) }
            if d3 { c.fill(Path(v.r(22, -9 + cloudDY, 1, 1)), with: .color(Self.kbBase)) }
        }
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // APPROVAL — adapted from abderrahimghazali/clawd-pet `clawd-working-awaiting-approval.svg` (MIT)
    // Raised waving arm, foot tap, floating permission bubble with `?` & pulsing Yes/No bars.
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private var approvalScene: some View {
        ZStack {
            MascotAlertGlow(color: Self.alertC, peak: 0.10, size: size)
            gatedTimeline(every: 0.05, staticTime: 0.35) { t in
                approvalCanvas(t: t)
            }
        }
    }

    private func approvalCanvas(t: Double) -> some View {
        // wap-raise: 0.5s alternate (60° ↔ 80°)
        let armP = (t.truncatingRemainder(dividingBy: 1.0)) / 0.5
        let armVal = armP <= 1.0 ? armP : (2.0 - armP)
        let armLAngle = CGFloat(60.0 + 20.0 * armVal)

        // wap-tap: 1.2s foot tap
        let tapP = t.truncatingRemainder(dividingBy: 1.2) / 1.2
        let legDY: CGFloat = (tapP > 0.1 && tapP < 0.4) ? -1.0 : 0.0

        // wap-look: 4s glance up-right at permission bubble
        let lookP = t.truncatingRemainder(dividingBy: 4.0) / 4.0
        let eyeDX: CGFloat = lookP < 0.75 ? 1.0 : 0.0
        let eyeDY: CGFloat = lookP < 0.75 ? -1.0 : 0.0

        // wap-bl: 4s blink
        let blP = t.truncatingRemainder(dividingBy: 4.0) / 4.0
        let eyeScaleY: CGFloat = {
            if blP >= 0.92 && blP <= 0.96 { return CGFloat(1.0 - 0.9 * ((blP - 0.92) / 0.04)) }
            if blP > 0.96 { return CGFloat(0.1 + 0.9 * ((blP - 0.96) / 0.04)) }
            return 1.0
        }()

        // wap-float: 3s bubble float
        let boxDY = CGFloat(-0.5 + 0.5 * cos(t * 2 * .pi / 3.0))

        // wap-y / wap-n: alternating pulse
        let optP = 0.5 + 0.5 * sin(t * .pi)
        let yesOp = 0.35 + 0.65 * optP
        let noOp = 0.35 + 0.65 * (1.0 - optP)

        return Canvas { c, sz in
            let v = V(sz, svgW: 24, svgH: 19, svgX0: 0.0, svgY0: -3.0)

            // Shadow
            c.fill(Path(v.r(3, 15, 9, 1)), with: .color(.black.opacity(0.45)))

            // Floating permission bubble
            c.fill(Path(v.r(14, -8 + boxDY, 14, 11)), with: .color(Self.kbKey))
            c.fill(Path(v.r(15, -7 + boxDY, 12, 9)), with: .color(Self.bubbleBg))
            // Question mark glyph
            c.fill(Path(v.r(20, -6 + boxDY, 3, 1)), with: .color(Self.kbBase))
            c.fill(Path(v.r(22, -5 + boxDY, 1, 1)), with: .color(Self.kbBase))
            c.fill(Path(v.r(21, -4 + boxDY, 1, 1)), with: .color(Self.kbBase))
            c.fill(Path(v.r(21, -2 + boxDY, 1, 1)), with: .color(Self.kbBase))
            // Alternating green/red approve/deny bars
            c.fill(Path(v.r(16, 0 + boxDY, 4, 1)), with: .color(Self.approveGreen.opacity(yesOp)))
            c.fill(Path(v.r(22, 0 + boxDY, 4, 1)), with: .color(Self.denyRed.opacity(noOp)))
            // Tail
            c.fill(Path(v.r(17, 3 + boxDY, 2, 1)), with: .color(Self.kbKey))
            c.fill(Path(v.r(16, 4 + boxDY, 1, 1)), with: .color(Self.kbKey))

            // Legs
            c.fill(Path(v.r(3, 13, 1, 2)), with: .color(Self.bodyC))
            c.fill(Path(v.r(9, 13, 1, 2)), with: .color(Self.bodyC))
            c.fill(Path(v.r(5, 13 + legDY, 1, 2)), with: .color(Self.bodyC))
            c.fill(Path(v.r(11, 13 + legDY, 1, 2)), with: .color(Self.bodyC))

            // Torso + raised waving left arm + right arm
            c.fill(Path(v.r(2, 6, 11, 7)), with: .color(Self.bodyC))
            c.fill(armPath(v, x: 0, y: 9, w: 2, h: 2, pivotX: 2, pivotY: 10, angle: armLAngle, dy: 0),
                   with: .color(Self.bodyC))
            c.fill(Path(v.r(13, 9, 2, 2)), with: .color(Self.bodyC))

            // Eyes looking up at permission bubble
            let eyeH = 2.0 * eyeScaleY
            let eyeY = 8.0 + (2.0 - eyeH) / 2.0 + eyeDY
            c.fill(Path(v.r(4 + eyeDX, eyeY, 1, eyeH)), with: .color(Self.eyeC))
            c.fill(Path(v.r(10 + eyeDX, eyeY, 1, eyeH)), with: .color(Self.eyeC))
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
