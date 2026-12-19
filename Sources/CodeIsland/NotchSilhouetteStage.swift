import AppKit
import QuartzCore
import SwiftUI

/// Pure-MIT Core Animation silhouette target for Orim Island's notch panel.
///
/// Driving the outer silhouette, backdrop, vibrancy mask, and content clip via
/// GPU `CAKeyframeAnimation(keyPath: "path")` completely decouples 120 Hz
/// ProMotion expand/collapse motion from SwiftUI layout and the main run loop.
struct NotchSilhouetteTarget: Equatable {
    /// Total rendered width including both top concave shoulders (`bodyWidth + shoulder * 2`).
    var totalWidth: CGFloat
    /// Total rendered height anchored at the top edge of the display.
    var height: CGFloat
    /// Concave top shoulder flare radius on each side.
    var shoulder: CGFloat
    /// Continuous bottom corner radius.
    var bottomRadius: CGFloat
    /// Horizontal offset from display center (0 when centered on the hardware notch).
    var offsetX: CGFloat
    /// Whether the panel is in an expanded state.
    var expanded: Bool
    /// Whether macOS vibrancy glass surface should show when expanded.
    var usesVibrancy: Bool
    /// Subtle edge stroke opacity (0 when collapsed, ~0.08–0.24 when expanded).
    var strokeOpacity: Float
    /// Active panel surface style (`.pureBlack`, `.vibrancy`, or `.liquidGlass`).
    var materialMode: PanelMaterialMode = .pureBlack
    /// User-configured panel opacity (`0.25...1.00`) applied when expanded.
    var panelOpacity: Double = SettingsDefaults.panelOpacity

    func hasSameGeometry(as other: NotchSilhouetteTarget) -> Bool {
        totalWidth == other.totalWidth
            && height == other.height
            && shoulder == other.shoulder
            && bottomRadius == other.bottomRadius
            && offsetX == other.offsetX
            && expanded == other.expanded
    }
}

enum NotchSilhouetteMotionKind: Equatable {
    case micro
    case growing
    case shrinking
}

struct NotchSilhouetteTimingProfile: Equatable {
    let widthDuration: TimeInterval
    let widthBounce: Double
    let heightDuration: TimeInterval
    let heightBounce: Double
    let sampleDuration: TimeInterval
}

/// Scales Core Animation GPU silhouette spring and collapse-unmount durations
/// by `NotchAnimationSpeed` (`0.5×–2.0×`) so Settings → Animation Speed drives
/// the live 120 Hz stage as well as SwiftUI fallbacks.
enum NotchSilhouetteTiming {
    static let baseCollapseSampleDuration: TimeInterval = 0.30
    static let collapseUnmountMargin: TimeInterval = 0.06

    static func profile(for kind: NotchSilhouetteMotionKind, speed rawSpeed: Double) -> NotchSilhouetteTimingProfile {
        let speed = NotchAnimationSpeed.clamped(rawSpeed)
        switch kind {
        case .micro:
            return NotchSilhouetteTimingProfile(
                widthDuration: 0.16 / speed,
                widthBounce: 0.0,
                heightDuration: 0.14 / speed,
                heightBounce: 0.0,
                sampleDuration: 0.22 / speed
            )
        case .growing:
            // Critically damped expand profile (zero overshoot) so the liquid shell
            // opens cleanly without wobbling or clipping against screen edges.
            return NotchSilhouetteTimingProfile(
                widthDuration: 0.24 / speed,
                widthBounce: 0.0,
                heightDuration: 0.26 / speed,
                heightBounce: 0.0,
                sampleDuration: 0.32 / speed
            )
        case .shrinking:
            return NotchSilhouetteTimingProfile(
                widthDuration: 0.25 / speed,
                widthBounce: 0.0,
                heightDuration: 0.20 / speed,
                heightBounce: 0.0,
                sampleDuration: baseCollapseSampleDuration / speed
            )
        }
    }

    static func collapseUnmountDelay(speed rawSpeed: Double) -> TimeInterval {
        let speed = NotchAnimationSpeed.clamped(rawSpeed)
        return baseCollapseSampleDuration / speed + collapseUnmountMargin
    }
}

/// Analytical damped harmonic oscillator used to sample 120 Hz spring keyframes
/// directly for `CAKeyframeAnimation(keyPath: "path")` without touching SwiftUI.
private struct AnalyticSpring {
    let duration: TimeInterval
    let bounce: Double

    /// Normalized progress from 0 toward 1 at `time` seconds.
    func value(at time: TimeInterval) -> CGFloat {
        guard time > 0 else { return 0 }
        let omega = (2.0 * Double.pi) / max(0.05, duration)
        let zeta = max(0.05, 1.0 - bounce)
        if zeta >= 1.0 {
            let decay = exp(-omega * time)
            return CGFloat(1.0 - decay * (1.0 + omega * time))
        }
        let dampedOmega = omega * sqrt(max(0.0001, 1.0 - zeta * zeta))
        let decay = exp(-zeta * omega * time)
        let cosTerm = cos(dampedOmega * time)
        let sinTerm = (zeta * omega / dampedOmega) * sin(dampedOmega * time)
        return CGFloat(1.0 - decay * (cosTerm + sinTerm))
    }

    /// Approximate overshoot fraction past target for clamping within panel bounds.
    var overshootFraction: Double {
        guard bounce > 0 else { return 0 }
        let zeta = max(0.05, 1.0 - bounce)
        guard zeta < 1.0 else { return 0 }
        return exp(-Double.pi * zeta / sqrt(1.0 - zeta * zeta))
    }

    func clamped(travel: CGFloat, maxOvershoot: CGFloat) -> AnalyticSpring {
        guard bounce > 0, travel > 0 else { return self }
        guard Double(travel) * overshootFraction > Double(maxOvershoot) else { return self }
        let ratio = max(0.001, Double(maxOvershoot / travel))
        let lnR = log(ratio)
        let zeta = -lnR / sqrt(Double.pi * Double.pi + lnR * lnR)
        return AnalyticSpring(duration: duration, bounce: max(0, 1.0 - zeta))
    }
}

/// Captures an in-flight GPU path transition so reversing or retargeting mid-flight
/// starts from the exact currently visible geometry with zero visual jump.
private struct ActiveSilhouetteFlight {
    let start: NotchSilhouetteTarget
    let end: NotchSilhouetteTarget
    let beginTime: CFTimeInterval
    let totalDuration: TimeInterval
    let widthSpring: AnalyticSpring
    let heightSpring: AnalyticSpring

    func interpolated(at now: CFTimeInterval) -> NotchSilhouetteTarget {
        let elapsed = max(0, now - beginTime)
        if elapsed >= totalDuration { return end }
        let pw = widthSpring.value(at: elapsed)
        let ph = heightSpring.value(at: elapsed)
        let p = max(0, min(1, (pw + ph) * 0.5))
        return NotchSilhouetteTarget(
            totalWidth: start.totalWidth + (end.totalWidth - start.totalWidth) * pw,
            height: max(20, start.height + (end.height - start.height) * ph),
            shoulder: max(0, start.shoulder + (end.shoulder - start.shoulder) * p),
            bottomRadius: max(0, start.bottomRadius + (end.bottomRadius - start.bottomRadius) * p),
            offsetX: start.offsetX + (end.offsetX - start.offsetX) * pw,
            expanded: end.expanded,
            usesVibrancy: end.usesVibrancy,
            strokeOpacity: end.strokeOpacity,
            materialMode: end.materialMode,
            panelOpacity: end.panelOpacity
        )
    }
}

/// Non-interactive scrim host placed inside `NSGlassEffectView.contentView`.
private final class PassthroughScrimView: NSView {
    let gradientLayer = CAGradientLayer()
    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        gradientLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        layer?.addSublayer(gradientLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Non-interactive overlay view that renders the subtle edge stroke above the
/// hosted SwiftUI content without intercepting clicks or hover events.
private final class PassthroughStrokeView: NSView {
    let shapeLayer = CAShapeLayer()
    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        shapeLayer.fillColor = nil
        shapeLayer.lineWidth = 0.75
        shapeLayer.strokeColor = NSColor.white.withAlphaComponent(0.14).cgColor
        shapeLayer.opacity = 0
        layer?.addSublayer(shapeLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shapeLayer.frame = bounds
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Non-interactive backdrop view holding the solid black `CAShapeLayer` fill.
private final class PassthroughBackdropView: NSView {
    let shapeLayer = CAShapeLayer()
    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        shapeLayer.fillColor = NSColor.black.cgColor
        layer?.addSublayer(shapeLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shapeLayer.frame = bounds
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Top-level `NSView` stage for `PanelWindowController` that composites:
/// 1. Pure black GPU `CAShapeLayer` backdrop
/// 2. Optional macOS `NSVisualEffectView` vibrancy backdrop (masked by the same GPU silhouette)
/// 3. Fixed-frame `NotchHostingView` SwiftUI content (masked by the same GPU silhouette)
/// 4. Subtle top edge stroke overlay (`CAShapeLayer`)
///
/// Uses standard non-flipped AppKit coordinates (`y = bounds.height` at the top
/// screen bezel, growing downward toward `y = 0`) across ALL four subviews and
/// `CAShapeLayer`s so backdrop, vibrancy mask, content mask, and stroke share
/// one identical `CGPath` with zero flip mismatch.
/// Plain non-flipped container view wrapping `NSHostingView` so `contentMaskLayer`
/// always operates in standard AppKit non-flipped layer coordinates — immune to
/// `NSHostingView`'s internal `layer.isGeometryFlipped` quirk on macOS 26/27.
private final class ContentMaskContainerView: NSView {
    override var isOpaque: Bool { false }
}

@objc private final class StageDisplayLinkProxy: NSObject {
    var onTick: ((CFTimeInterval) -> Void)?

    @objc func handleTick(_ link: CADisplayLink) {
        onTick?(link.timestamp > 0 ? link.timestamp : CACurrentMediaTime())
    }
}

final class NotchSilhouetteStageView: NSView {
    private let backdropView = PassthroughBackdropView(frame: .zero)
    private let vibrancyView = NSVisualEffectView(frame: .zero)
    private let vibrancyTintLayer = CAGradientLayer()
    private let vibrancyMaskLayer = CAShapeLayer()
    private let liquidGlassView: NSView?
    private let liquidGlassScrimView = PassthroughScrimView(frame: .zero)
    private let liquidGlassMaskLayer = CAShapeLayer()
    private let contentContainer = ContentMaskContainerView(frame: .zero)
    private let contentMaskLayer = CAShapeLayer()
    private let strokeView = PassthroughStrokeView(frame: .zero)
    let hostingView: NSView

    private var pointerTrackingArea: NSTrackingArea?
    private var currentTarget: NotchSilhouetteTarget?
    private var activeFlight: ActiveSilhouetteFlight?
    private var lastRenderedBounds: CGRect = .zero
    private var vibrancyHideWork: DispatchWorkItem?
    private var liquidGlassHideWork: DispatchWorkItem?
    private var flightDisplayLink: CADisplayLink?
    private var flightDisplayLinkProxy: StageDisplayLinkProxy?
    private var flightSurfaceFrame: CGRect = .zero
    private var flightStartStrokeOpacity: Float = 0

    deinit {
        flightDisplayLink?.invalidate()
    }

    /// Speed multiplier provider (defaults to `SettingsManager.shared.notchAnimationSpeed`).
    var animationSpeedProvider: @MainActor () -> Double = { SettingsManager.shared.notchAnimationSpeed }

    /// Reduce-motion provider (defaults to the system Accessibility setting; injectable for tests).
    var reduceMotionProvider: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Fired on `.mouseEntered`, `.mouseMoved`, `.mouseExited` even when the
    /// panel is not the key window (`.activeAlways`).
    var onPointerActivity: (() -> Void)?

    /// Exposed for unit testing bounds-resize re-projection, surface framing, and flight expiry.
    var currentBackdropPathBounds: CGRect? { backdropView.shapeLayer.path?.boundingBoxOfPath }
    var currentContentMaskPathBounds: CGRect? { contentMaskLayer.path?.boundingBoxOfPath }
    var currentGlassSurfaceFrame: CGRect? { liquidGlassView?.frame ?? vibrancyView.frame }
    var isFlightActive: Bool { activeFlight != nil }
    var currentFlightBeginTime: CFTimeInterval? { activeFlight?.beginTime }

    static func expandedStrokeOpacity(for mode: PanelMaterialMode) -> Float {
        switch mode {
        case .pureBlack: return 0.08
        case .vibrancy: return 0.16
        case .liquidGlass: return 0.24
        }
    }

    static func surfaceFrame(for target: NotchSilhouetteTarget, in bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        let w = max(24, target.totalWidth)
        let h = max(20, target.height)
        let raw = CGRect(
            x: floor(bounds.midX + target.offsetX - w / 2),
            y: floor(bounds.height - h),
            width: ceil(w),
            height: ceil(h)
        )
        return raw.intersection(bounds)
    }

    private static func translatedPath(_ path: CGPath, offsetBy origin: CGPoint) -> CGPath {
        guard origin != .zero else { return path }
        var transform = CGAffineTransform(translationX: -origin.x, y: -origin.y)
        return path.copy(using: &transform) ?? path
    }

    private func adaptiveProMotionRange() -> CAFrameRateRange {
        let fps = Float(FrameTicker.clampedRefreshRate(
            window?.screen?.maximumFramesPerSecond ?? FrameTicker.shared.targetRefreshRate
        ))
        let minFPS = max(48, (fps * 0.67).rounded())
        return CAFrameRateRange(minimum: minFPS, maximum: fps, preferred: fps)
    }

    override var isOpaque: Bool { false }

    init(hostingView: NSView) {
        self.hostingView = hostingView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: .zero)
            glass.appearance = NSAppearance(named: .darkAqua)
            glass.style = .clear
            glass.wantsLayer = true
            glass.isHidden = true
            self.liquidGlassView = glass
        } else {
            self.liquidGlassView = nil
        }
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        autoresizesSubviews = false

        // 1. Solid black backdrop
        addSubview(backdropView)

        // 2a. macOS dark vibrancy glass backdrop (shown when vibrancy mode + expanded,
        //     or as fallback for liquidGlass on macOS 14–15)
        vibrancyView.material = .hudWindow
        vibrancyView.blendingMode = .behindWindow
        vibrancyView.state = .active
        vibrancyView.appearance = NSAppearance(named: .darkAqua)
        vibrancyView.wantsLayer = true
        vibrancyView.isHidden = true
        vibrancyTintLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        vibrancyTintLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        vibrancyView.layer?.addSublayer(vibrancyTintLayer)
        vibrancyMaskLayer.fillColor = NSColor.black.cgColor
        vibrancyView.layer?.mask = vibrancyMaskLayer
        addSubview(vibrancyView)

        // 2b. Native macOS 26+ Liquid Glass (`NSGlassEffectView`), using `.clear` +
        //     calibrated smoked-glass scrim in `contentView` and masked by the same
        //     120 Hz GPU silhouette path so concave top shoulders blend cleanly.
        if #available(macOS 26.0, *), let glass = liquidGlassView as? NSGlassEffectView {
            glass.contentView = liquidGlassScrimView
            liquidGlassMaskLayer.fillColor = NSColor.black.cgColor
            glass.layer?.mask = liquidGlassMaskLayer
            addSubview(glass)
        }

        // 3. Hosted SwiftUI content wrapped in a plain non-flipped container
        //    masked by the exact same GPU silhouette as backdrop & vibrancy.
        contentContainer.wantsLayer = true
        contentContainer.autoresizesSubviews = false
        hostingView.wantsLayer = true
        contentContainer.addSubview(hostingView)
        contentMaskLayer.fillColor = NSColor.black.cgColor
        contentContainer.layer?.mask = contentMaskLayer
        addSubview(contentContainer)

        // 4. Crisp border highlight on top
        addSubview(strokeView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropView.frame = bounds
        contentContainer.frame = bounds
        hostingView.frame = contentContainer.bounds
        contentMaskLayer.frame = contentContainer.bounds
        strokeView.frame = bounds
        if let flight = activeFlight, CACurrentMediaTime() >= flight.beginTime + flight.totalDuration {
            activeFlight = nil
        }
        if let target = currentTarget, activeFlight == nil || bounds != lastRenderedBounds {
            activeFlight = nil
            removePathAnimations()
            applyStaticTarget(target)
        }
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = pointerTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        pointerTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onPointerActivity?()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onPointerActivity?()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onPointerActivity?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let target = currentTarget else { return super.hitTest(point) }
        let local = convert(point, from: superview)
        let visual = activeFlight?.interpolated(at: CACurrentMediaTime()) ?? target
        // When expanding (e.g. a completion card popping out and the user clicks it
        // immediately), accept hits anywhere inside the destination rect as well as
        // the current visual rect so fast clicks never miss mid-animation.
        let effectiveW = target.expanded ? max(visual.totalWidth, target.totalWidth) : visual.totalWidth
        let effectiveH = target.expanded ? max(visual.height, target.height) : visual.height
        let effectiveOffsetX = target.expanded ? target.offsetX : visual.offsetX
        let hitRect = CGRect(
            x: bounds.midX + effectiveOffsetX - effectiveW / 2 - 4,
            y: bounds.height - effectiveH - 6,
            width: effectiveW + 8,
            height: effectiveH + 6
        )
        guard hitRect.contains(local) else { return nil }
        return super.hitTest(point)
    }

    private var isGlassSurfaceVisible: Bool {
        !vibrancyView.isHidden || (liquidGlassView.map { !$0.isHidden } ?? false)
    }

    var isGlassSurfaceShowing: Bool { isGlassSurfaceVisible }

    var backdropLayerOpacity: Float {
        backdropView.shapeLayer.opacity
    }

    private func stopFlightDisplayLink() {
        flightDisplayLink?.invalidate()
        flightDisplayLink = nil
        flightDisplayLinkProxy = nil
    }

    private func startFlightDisplayLink() {
        guard flightDisplayLink == nil else { return }
        let proxy = StageDisplayLinkProxy()
        proxy.onTick = { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stepFlight(at: CACurrentMediaTime())
            }
        }
        let link = self.displayLink(target: proxy, selector: #selector(StageDisplayLinkProxy.handleTick(_:)))
        link.preferredFrameRateRange = adaptiveProMotionRange()
        link.add(to: .main, forMode: .common)
        flightDisplayLinkProxy = proxy
        flightDisplayLink = link
    }

    private func stepFlight(at now: CFTimeInterval) {
        guard let flight = activeFlight, let target = currentTarget else {
            stopFlightDisplayLink()
            return
        }
        let progress = min(1.0, max(0.0, (now - flight.beginTime) / max(0.001, flight.totalDuration)))
        if progress >= 1.0 {
            stopFlightDisplayLink()
            activeFlight = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            removePathAnimations()
            applyStaticTarget(target)
            CATransaction.commit()
            return
        }

        let state = flight.interpolated(at: now)
        let globalPath = Self.silhouettePath(for: state, in: bounds, flipped: false)
        let localPath = Self.translatedPath(globalPath, offsetBy: flightSurfaceFrame.origin)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropView.shapeLayer.path = globalPath
        vibrancyMaskLayer.path = localPath
        liquidGlassMaskLayer.path = localPath
        contentMaskLayer.path = globalPath
        strokeView.shapeLayer.path = globalPath
        strokeView.shapeLayer.opacity = flightStartStrokeOpacity + (target.strokeOpacity - flightStartStrokeOpacity) * Float(progress)
        CATransaction.commit()
    }

    /// Updates glass material/opacity immediately on GPU layers without
    /// rebuilding SwiftUI views or triggering silhouette path keyframes.
    func updateAppearance(materialMode: PanelMaterialMode, panelOpacity: Double) {
        guard var target = currentTarget else { return }
        let clamped = PanelOpacity.clamped(panelOpacity)
        let nextStroke: Float = target.expanded ? Self.expandedStrokeOpacity(for: materialMode) : 0
        guard target.materialMode != materialMode
            || abs(target.panelOpacity - clamped) > 0.0001
            || target.usesVibrancy != materialMode.isGlassSurface
            || abs(target.strokeOpacity - nextStroke) > 0.0001 else { return }
        target.materialMode = materialMode
        target.usesVibrancy = materialMode.isGlassSurface
        target.panelOpacity = clamped
        target.strokeOpacity = nextStroke
        currentTarget = target

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applySurfaceAppearance(for: target, animated: false)
        strokeView.shapeLayer.opacity = target.strokeOpacity
        CATransaction.commit()
    }

    /// Updates the GPU silhouette to `target`, animating at screen-adaptive
    /// 60–120 Hz ProMotion via `CAKeyframeAnimation(keyPath: "path")` when geometry changes.
    func updateSilhouette(to target: NotchSilhouetteTarget, animated: Bool) {
        if let existing = currentTarget, existing == target { return }

        let now = CACurrentMediaTime()
        let previous = activeFlight?.interpolated(at: now) ?? currentTarget
        currentTarget = target

        // Appearance-only changes (e.g. opacity slider drags or material switch)
        // never re-sample 90 geometry keyframes or cancel an in-flight morph.
        if let previous, previous.hasSameGeometry(as: target) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applySurfaceAppearance(for: target, animated: false)
            strokeView.shapeLayer.opacity = target.strokeOpacity
            CATransaction.commit()
            return
        }

        let shouldAnimate = animated
            && previous != nil
            && bounds.width > 1
            && bounds.height > 1
            && !reduceMotionProvider()

        guard shouldAnimate, let start = previous else {
            activeFlight = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            removePathAnimations()
            applyStaticTarget(target)
            CATransaction.commit()
            return
        }

        let speed = NotchAnimationSpeed.clamped(animationSpeedProvider())
        let isGrowing: Bool
        let flight: ActiveSilhouetteFlight
        let sampleDuration: TimeInterval

        if let existingFlight = activeFlight,
           existingFlight.end.expanded == target.expanded,
           now < existingFlight.beginTime + existingFlight.totalDuration - 0.02 {
            // Preserve velocity when geometry metrics settle mid-flight (e.g. measured
            // expanded content height arriving right after estimate, or badge removal
            // settling mid-collapse) so the spring never restarts from zero velocity.
            isGrowing = target.expanded
            flight = ActiveSilhouetteFlight(
                start: existingFlight.start,
                end: target,
                beginTime: existingFlight.beginTime,
                totalDuration: existingFlight.totalDuration,
                widthSpring: existingFlight.widthSpring,
                heightSpring: existingFlight.heightSpring
            )
            sampleDuration = max(0.04, existingFlight.beginTime + existingFlight.totalDuration - now)
        } else {
            let heightDelta = target.height - start.height
            let widthDelta = target.totalWidth - start.totalWidth
            isGrowing = heightDelta > 4 || widthDelta > 30
            let isShrinking = heightDelta < -4 || widthDelta < -30
            let isMicro = !isGrowing && !isShrinking

            let motionKind: NotchSilhouetteMotionKind = isMicro ? .micro : (isGrowing ? .growing : .shrinking)
            let timing = NotchSilhouetteTiming.profile(for: motionKind, speed: speed)
            let rawWidthSpring = AnalyticSpring(duration: timing.widthDuration, bounce: timing.widthBounce)
            let rawHeightSpring = AnalyticSpring(duration: timing.heightDuration, bounce: timing.heightBounce)
            sampleDuration = timing.sampleDuration

            let maxWidthOvershoot = max(0, min(12, (bounds.width - target.totalWidth) * 0.45))
            let maxHeightOvershoot = max(0, min(12, bounds.height - target.height))
            let widthSpring = rawWidthSpring.clamped(
                travel: abs(widthDelta),
                maxOvershoot: maxWidthOvershoot
            )
            let heightSpring = rawHeightSpring.clamped(
                travel: abs(heightDelta),
                maxOvershoot: maxHeightOvershoot
            )

            flight = ActiveSilhouetteFlight(
                start: start,
                end: target,
                beginTime: now,
                totalDuration: sampleDuration,
                widthSpring: widthSpring,
                heightSpring: heightSpring
            )
        }
        activeFlight = flight
        lastRenderedBounds = bounds

        // Bounding rect covering both start and end silhouettes so NSVisualEffectView
        // stays fixed-frame while its model-layer mask morphs per-VSync via CADisplayLink.
        let animSurfaceFrame = Self.surfaceFrame(for: flight.start, in: bounds)
            .union(Self.surfaceFrame(for: target, in: bounds))
            .intersection(bounds)
        flightSurfaceFrame = animSurfaceFrame
        flightStartStrokeOpacity = strokeView.shapeLayer.opacity

        vibrancyHideWork?.cancel()
        vibrancyHideWork = nil
        liquidGlassHideWork?.cancel()
        liquidGlassHideWork = nil

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        backdropView.shapeLayer.removeAllAnimations()
        vibrancyView.layer?.removeAllAnimations()
        liquidGlassView?.layer?.removeAllAnimations()
        contentMaskLayer.removeAllAnimations()
        strokeView.shapeLayer.removeAllAnimations()

        layoutSurfaceLayers(in: animSurfaceFrame)

        let effectiveMaterial = resolveEffectiveMaterial(for: target)
        let clampedOpacity = PanelOpacity.clamped(target.panelOpacity)
        let glassEnabled = effectiveMaterial.isGlassSurface

        vibrancyTintLayer.colors = PanelSurfaceTuning.vibrancyScrimCGColors(opacity: clampedOpacity)
        if #available(macOS 26.0, *), let glass = liquidGlassView as? NSGlassEffectView {
            glass.style = .clear
            glass.cornerRadius = target.bottomRadius
            glass.tintColor = PanelSurfaceTuning.liquidGlassTintColor(opacity: clampedOpacity)
            liquidGlassScrimView.gradientLayer.colors = PanelSurfaceTuning.liquidGlassScrimCGColors(opacity: clampedOpacity)
        }
        strokeView.shapeLayer.lineWidth = (effectiveMaterial == .liquidGlass) ? 0.9 : 0.75

        if glassEnabled {
            let showLiquidGlass = effectiveMaterial == .liquidGlass && liquidGlassView != nil
            vibrancyView.isHidden = showLiquidGlass
            vibrancyView.layer?.opacity = showLiquidGlass ? 0.0 : 1.0
            if let glass = liquidGlassView {
                glass.isHidden = !showLiquidGlass
                glass.layer?.opacity = showLiquidGlass ? 1.0 : 0.0
            }
            backdropView.shapeLayer.fillColor = NSColor.black.cgColor
            backdropView.shapeLayer.opacity = 0.0
        } else {
            vibrancyView.isHidden = true
            vibrancyView.layer?.opacity = 0.0
            if let glass = liquidGlassView {
                glass.isHidden = true
                glass.layer?.opacity = 0.0
            }
            backdropView.shapeLayer.fillColor = NSColor.black.cgColor
            backdropView.shapeLayer.opacity = 1.0
        }
        CATransaction.commit()

        stepFlight(at: now)
        if activeFlight != nil {
            startFlightDisplayLink()
        }
    }

    private func layoutSurfaceLayers(in frame: CGRect) {
        vibrancyView.frame = frame
        vibrancyTintLayer.frame = vibrancyView.bounds
        vibrancyMaskLayer.frame = vibrancyView.bounds
        liquidGlassView?.frame = frame
        liquidGlassMaskLayer.frame = liquidGlassView?.bounds ?? frame
    }

    private func resolveEffectiveMaterial(for target: NotchSilhouetteTarget) -> PanelMaterialMode {
        if target.materialMode != .pureBlack {
            return target.materialMode
        }
        return target.usesVibrancy ? .vibrancy : .pureBlack
    }

    private func applySurfaceAppearance(
        for target: NotchSilhouetteTarget,
        animated: Bool,
        speed: Double = 1.0,
        sampleDuration: TimeInterval = 0,
        frameRate: CAFrameRateRange? = nil
    ) {
        let mode = resolveEffectiveMaterial(for: target)
        let clampedOpacity = PanelOpacity.clamped(target.panelOpacity)
        let showLiquidGlass = target.expanded && mode == .liquidGlass && liquidGlassView != nil
        let showVibrancy = target.expanded && (mode == .vibrancy || (mode == .liquidGlass && liquidGlassView == nil))

        // Update vibrancy tint gradient dynamically with user opacity so the glass
        // ranges from airy frosted translucency to deep high-contrast charcoal.
        vibrancyTintLayer.colors = PanelSurfaceTuning.vibrancyScrimCGColors(opacity: clampedOpacity)

        // Configure native macOS 26+ Liquid Glass (`NSGlassEffectView`) with `.clear`
        // + calibrated dark smoked-glass scrim so Light Mode windows stay crisp & rich.
        if #available(macOS 26.0, *), let glass = liquidGlassView as? NSGlassEffectView {
            glass.style = .clear
            glass.cornerRadius = target.bottomRadius
            glass.tintColor = PanelSurfaceTuning.liquidGlassTintColor(opacity: clampedOpacity)
            liquidGlassScrimView.gradientLayer.colors = PanelSurfaceTuning.liquidGlassScrimCGColors(opacity: clampedOpacity)
        }
        strokeView.shapeLayer.lineWidth = (mode == .liquidGlass) ? 0.9 : 0.75

        // Solid black backdrop: opaque #000000 when collapsed (blends into hardware notch)
        // or in Pure Black mode; hidden when expanded in a glass mode so real desktop
        // blur/refraction shows through.
        let targetBackdropOpacity: Float = {
            if !target.expanded { return 1.0 }
            if showLiquidGlass || showVibrancy { return 0.0 }
            return 1.0
        }()

        if animated, let frameRate {
            let backdropAnim = CABasicAnimation(keyPath: "opacity")
            backdropAnim.fromValue = backdropView.shapeLayer.presentation()?.opacity ?? backdropView.shapeLayer.opacity
            backdropAnim.toValue = targetBackdropOpacity
            backdropAnim.duration = 0.16 / speed
            backdropAnim.preferredFrameRateRange = frameRate
            backdropView.shapeLayer.opacity = targetBackdropOpacity
            backdropView.shapeLayer.add(backdropAnim, forKey: "backdropOpacity")

            transitionGlassLayer(vibrancyView, show: showVibrancy, speed: speed, sampleDuration: sampleDuration, frameRate: frameRate, key: "vibrancyOpacity")
            if let glass = liquidGlassView {
                transitionGlassLayer(glass, show: showLiquidGlass, speed: speed, sampleDuration: sampleDuration, frameRate: frameRate, key: "liquidGlassOpacity")
            }
        } else {
            backdropView.shapeLayer.opacity = targetBackdropOpacity
            vibrancyView.isHidden = !showVibrancy
            vibrancyView.layer?.opacity = showVibrancy ? 1.0 : 0.0
            if let glass = liquidGlassView {
                glass.isHidden = !showLiquidGlass
                glass.layer?.opacity = showLiquidGlass ? 1.0 : 0.0
            }
        }
    }

    private func transitionGlassLayer(
        _ view: NSView,
        show: Bool,
        speed: Double,
        sampleDuration: TimeInterval,
        frameRate: CAFrameRateRange,
        key: String
    ) {
        if show {
            view.isHidden = false
            let fadeIn = CABasicAnimation(keyPath: "opacity")
            fadeIn.fromValue = view.layer?.presentation()?.opacity ?? view.layer?.opacity ?? 0
            fadeIn.toValue = Float(1.0)
            fadeIn.duration = 0.16 / speed
            fadeIn.preferredFrameRateRange = frameRate
            view.layer?.opacity = 1.0
            view.layer?.add(fadeIn, forKey: key)
        } else if !view.isHidden {
            let fadeOut = CABasicAnimation(keyPath: "opacity")
            fadeOut.fromValue = view.layer?.presentation()?.opacity ?? view.layer?.opacity ?? 1
            fadeOut.toValue = Float(0.0)
            fadeOut.duration = 0.14 / speed
            fadeOut.preferredFrameRateRange = frameRate
            view.layer?.opacity = 0.0
            view.layer?.add(fadeOut, forKey: key)
            let hideWork = DispatchWorkItem { [weak self, weak view] in
                guard let self, let view else { return }
                let stillNeeds: Bool
                if let t = self.currentTarget, t.expanded {
                    let mode = self.resolveEffectiveMaterial(for: t)
                    if view === self.liquidGlassView {
                        stillNeeds = mode == .liquidGlass
                    } else {
                        stillNeeds = mode == .vibrancy || (mode == .liquidGlass && self.liquidGlassView == nil)
                    }
                } else {
                    stillNeeds = false
                }
                if !stillNeeds { view.isHidden = true }
            }
            if view === self.liquidGlassView {
                liquidGlassHideWork = hideWork
            } else {
                vibrancyHideWork = hideWork
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + sampleDuration + 0.04, execute: hideWork)
        }
    }

    private func removePathAnimations() {
        stopFlightDisplayLink()
        vibrancyHideWork?.cancel()
        vibrancyHideWork = nil
        liquidGlassHideWork?.cancel()
        liquidGlassHideWork = nil
        backdropView.shapeLayer.removeAnimation(forKey: "notchSilhouettePath")
        backdropView.shapeLayer.removeAnimation(forKey: "backdropOpacity")
        vibrancyMaskLayer.removeAnimation(forKey: "notchSilhouettePath")
        vibrancyView.layer?.removeAnimation(forKey: "vibrancyOpacity")
        liquidGlassMaskLayer.removeAnimation(forKey: "notchSilhouettePath")
        liquidGlassView?.layer?.removeAnimation(forKey: "liquidGlassOpacity")
        contentMaskLayer.removeAnimation(forKey: "notchSilhouettePath")
        strokeView.shapeLayer.removeAnimation(forKey: "notchSilhouettePath")
        strokeView.shapeLayer.removeAnimation(forKey: "notchStrokeOpacity")
    }

    private func applyStaticTarget(_ target: NotchSilhouetteTarget) {
        let path = Self.silhouettePath(for: target, in: bounds, flipped: false)
        let sf = Self.surfaceFrame(for: target, in: bounds)
        let localSurfacePath = Self.translatedPath(path, offsetBy: sf.origin)
        lastRenderedBounds = bounds
        layoutSurfaceLayers(in: sf)
        applySurfaceAppearance(for: target, animated: false)
        backdropView.shapeLayer.fillColor = NSColor.black.cgColor
        backdropView.shapeLayer.path = path
        vibrancyMaskLayer.path = localSurfacePath
        liquidGlassMaskLayer.path = localSurfacePath
        contentMaskLayer.path = path
        strokeView.shapeLayer.path = path
        strokeView.shapeLayer.opacity = target.strokeOpacity
    }

    /// Continuous-curvature concave-shoulder notch silhouette path anchored at
    /// the top bezel in either flipped (`y = 0` at top, e.g. `NSHostingView`) or
    /// non-flipped (`y = bounds.height` at top, e.g. standard `NSView`) coords.
    static func silhouettePath(for target: NotchSilhouetteTarget, in bounds: CGRect, flipped: Bool = false) -> CGPath {
        let width = max(24, target.totalWidth)
        let height = max(20, target.height)
        let ext = min(max(0, target.shoulder), width / 6, height / 2)
        let topY: CGFloat = flipped ? 0 : bounds.height
        let dir: CGFloat = flipped ? 1 : -1
        let bottomY = topY + dir * height
        let minX = bounds.midX + target.offsetX - width / 2
        let maxX = minX + width
        let leftWall = minX + ext
        let rightWall = maxX - ext
        let bodyWidth = max(0, rightWall - leftWall)
        let br = min(max(0, target.bottomRadius), bodyWidth / 4, height / 2)
        let k: CGFloat = 0.62

        let p = CGMutablePath()
        // Top bezel edge (left -> right)
        p.move(to: CGPoint(x: minX, y: topY))
        p.addLine(to: CGPoint(x: maxX, y: topY))
        // Right concave top shoulder curving away from top bezel into right wall
        p.addCurve(
            to: CGPoint(x: rightWall, y: topY + dir * ext),
            control1: CGPoint(x: rightWall + ext * 0.42, y: topY),
            control2: CGPoint(x: rightWall, y: topY + dir * ext * 0.42)
        )
        // Right straight wall toward bottom edge
        p.addLine(to: CGPoint(x: rightWall, y: bottomY - dir * br))
        // Bottom-right superellipse corner
        p.addCurve(
            to: CGPoint(x: rightWall - br, y: bottomY),
            control1: CGPoint(x: rightWall, y: bottomY - dir * br * (1 - k)),
            control2: CGPoint(x: rightWall - br * (1 - k), y: bottomY)
        )
        // Bottom edge (right -> left)
        p.addLine(to: CGPoint(x: leftWall + br, y: bottomY))
        // Bottom-left superellipse corner
        p.addCurve(
            to: CGPoint(x: leftWall, y: bottomY - dir * br),
            control1: CGPoint(x: leftWall + br * (1 - k), y: bottomY),
            control2: CGPoint(x: leftWall, y: bottomY - dir * br * (1 - k))
        )
        // Left straight wall back toward top bezel
        p.addLine(to: CGPoint(x: leftWall, y: topY + dir * ext))
        // Left concave top shoulder curving back to top bezel
        p.addCurve(
            to: CGPoint(x: minX, y: topY),
            control1: CGPoint(x: leftWall, y: topY + dir * ext * 0.42),
            control2: CGPoint(x: leftWall - ext * 0.42, y: topY)
        )
        p.closeSubpath()
        return p
    }
}
