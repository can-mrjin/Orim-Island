import AppKit
import SwiftUI

/// Global visual density & Dynamic Island style selectable in Settings -> Appearance.
enum InterfaceStyle: String, CaseIterable, Identifiable {
    /// Full layout preserving every per-card and Dynamic Island display toggle.
    case standard
    /// Clean single-row session cards and a slimmed-down Dynamic Island with
    /// only essential status indicators.
    case minimal

    var id: String { rawValue }

    init(storedValue: String?) {
        self = storedValue.flatMap(InterfaceStyle.init(rawValue:)) ?? .standard
    }

    var isMinimal: Bool { self == .minimal }

    var titleKey: String {
        switch self {
        case .standard: return "interface_style_standard"
        case .minimal: return "interface_style_minimal"
        }
    }
}

/// Panel background surface style selectable in Settings -> Appearance.
enum PanelMaterialMode: String, CaseIterable {
    /// Deep OLED pure black (#000000) for maximum contrast and seamless notch blending.
    case pureBlack
    /// Native macOS dark translucent vibrancy (`NSVisualEffectView`, `.hudWindow`).
    case vibrancy
    /// Native macOS Liquid Glass (`NSGlassEffectView` on macOS 26+, falling back to
    /// high-clarity frosted glass on macOS 14–15).
    case liquidGlass

    init(storedValue: String?) {
        self = storedValue.flatMap(PanelMaterialMode.init(rawValue:)) ?? .pureBlack
    }

    var isGlassSurface: Bool {
        self == .vibrancy || self == .liquidGlass
    }

    var titleKey: String {
        switch self {
        case .pureBlack: return "panel_material_pure_black"
        case .vibrancy: return "panel_material_vibrancy"
        case .liquidGlass: return "panel_material_liquid_glass"
        }
    }
}

enum PanelOpacity {
    static let minimum: Double = 0.25
    static let maximum: Double = 1.0
    static let step: Double = 0.01

    static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return SettingsDefaults.panelOpacity }
        return min(maximum, max(minimum, value))
    }
}

/// Shared calibration tokens for `NotchSilhouetteStageView`, `NotchPanelView`,
/// `NotchLiquidGlassView`, and Settings `AppearancePreview` so every glass
/// surface preserves dark high-contrast legibility even over bright Light Mode windows.
enum PanelSurfaceTuning {
    /// Scrim gradient alphas (top at hardware notch -> middle -> bottom) for macOS Vibrancy.
    static func vibrancyScrimAlphas(opacity rawOpacity: Double) -> (top: CGFloat, mid: CGFloat, bottom: CGFloat) {
        let clamped = PanelOpacity.clamped(rawOpacity)
        let top = CGFloat(min(0.95, max(0.45, clamped * 0.94)))
        let mid = CGFloat(min(0.86, max(0.16, (clamped - 0.14) * 0.74)))
        let bottom = CGFloat(min(0.90, max(0.22, (clamped - 0.10) * 0.80)))
        return (top, mid, bottom)
    }

    /// Tint alpha applied directly to `NSGlassEffectView.tintColor`.
    static func liquidGlassTintAlpha(opacity rawOpacity: Double) -> CGFloat {
        let clamped = PanelOpacity.clamped(rawOpacity)
        return CGFloat(min(0.86, max(0.20, clamped * 0.84)))
    }

    /// Dark smoked-glass scrim gradient alphas inside `NSGlassEffectView.contentView`.
    /// Top blends seamlessly into the pure-black hardware notch while the body keeps
    /// white text and translucent cards crisp over white Light Mode windows.
    static func liquidGlassScrimAlphas(opacity rawOpacity: Double) -> (top: CGFloat, mid: CGFloat, bottom: CGFloat) {
        let clamped = PanelOpacity.clamped(rawOpacity)
        let top = CGFloat(min(0.96, max(0.62, clamped * 0.96)))
        let mid = CGFloat(min(0.84, max(0.20, (clamped - 0.08) * 0.70)))
        let bottom = CGFloat(min(0.88, max(0.26, (clamped - 0.06) * 0.76)))
        return (top, mid, bottom)
    }

    static func liquidGlassTintColor(opacity rawOpacity: Double) -> NSColor {
        NSColor(white: 0.02, alpha: liquidGlassTintAlpha(opacity: rawOpacity))
    }

    static func liquidGlassScrimCGColors(opacity rawOpacity: Double) -> [CGColor] {
        let a = liquidGlassScrimAlphas(opacity: rawOpacity)
        return [
            NSColor.black.withAlphaComponent(a.top).cgColor,
            NSColor.black.withAlphaComponent(a.mid).cgColor,
            NSColor.black.withAlphaComponent(a.bottom).cgColor,
        ]
    }

    static func vibrancyScrimCGColors(opacity rawOpacity: Double) -> [CGColor] {
        let a = vibrancyScrimAlphas(opacity: rawOpacity)
        return [
            NSColor.black.withAlphaComponent(a.top).cgColor,
            NSColor.black.withAlphaComponent(a.mid).cgColor,
            NSColor.black.withAlphaComponent(a.bottom).cgColor,
        ]
    }
}

/// User-customizable accent theme used across unread indicators, active pills,
/// and live preview highlights inside the dark notch panel.
enum PanelAccentTheme: String, CaseIterable, Identifiable {
    case emerald
    case sky
    case violet
    case amber
    case rose
    case mono

    var id: String { rawValue }

    init(storedValue: String?) {
        self = storedValue.flatMap(PanelAccentTheme.init(rawValue:)) ?? .emerald
    }

    var titleKey: String {
        switch self {
        case .emerald: return "accent_theme_emerald"
        case .sky: return "accent_theme_sky"
        case .violet: return "accent_theme_violet"
        case .amber: return "accent_theme_amber"
        case .rose: return "accent_theme_rose"
        case .mono: return "accent_theme_mono"
        }
    }

    var color: Color {
        switch self {
        case .emerald: return Color(red: 0.30, green: 0.90, blue: 0.52)
        case .sky: return Color(red: 0.28, green: 0.80, blue: 1.0)
        case .violet: return Color(red: 0.68, green: 0.56, blue: 1.0)
        case .amber: return Color(red: 1.0, green: 0.72, blue: 0.28)
        case .rose: return Color(red: 1.0, green: 0.45, blue: 0.58)
        case .mono: return Color.white.opacity(0.90)
        }
    }
}

/// Pure AppKit wrapper around `NSVisualEffectView` for native dark macOS vibrancy.
struct NotchVisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != material { nsView.material = material }
        if nsView.blendingMode != blendingMode { nsView.blendingMode = blendingMode }
        if nsView.state != .active { nsView.state = .active }
    }
}

/// Native macOS 26+ Liquid Glass surface (`NSGlassEffectView` with `.clear` +
/// calibrated dark smoked-glass scrim inside `contentView`) and graceful fallback
/// to frosted `NSVisualEffectView` on macOS 14–15.
struct NotchLiquidGlassView: NSViewRepresentable {
    var opacity: Double = SettingsDefaults.panelOpacity
    var cornerRadius: CGFloat = 14

    func makeNSView(context: Context) -> LiquidGlassSurfaceView {
        LiquidGlassSurfaceView(opacity: opacity, cornerRadius: cornerRadius)
    }

    func updateNSView(_ nsView: LiquidGlassSurfaceView, context: Context) {
        nsView.configure(opacity: opacity, cornerRadius: cornerRadius)
    }
}

final class LiquidGlassSurfaceView: NSView {
    private let glassView: NSView
    private let scrimContainer = NSView(frame: .zero)
    private let scrimGradientLayer = CAGradientLayer()

    override var isOpaque: Bool { false }

    init(opacity: Double, cornerRadius: CGFloat) {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: .zero)
            glass.appearance = NSAppearance(named: .darkAqua)
            glass.style = .clear
            self.glassView = glass
        } else {
            let effect = NSVisualEffectView(frame: .zero)
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.appearance = NSAppearance(named: .darkAqua)
            effect.isEmphasized = true
            self.glassView = effect
        }
        super.init(frame: .zero)
        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)
        autoresizesSubviews = false

        scrimContainer.wantsLayer = true
        scrimGradientLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        scrimGradientLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        scrimContainer.layer?.addSublayer(scrimGradientLayer)

        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView {
            glass.contentView = scrimContainer
        } else {
            glassView.wantsLayer = true
            glassView.addSubview(scrimContainer)
        }
        addSubview(glassView)
        configure(opacity: opacity, cornerRadius: cornerRadius)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glassView.frame = bounds
        scrimContainer.frame = glassView.bounds
        scrimGradientLayer.frame = scrimContainer.bounds
        CATransaction.commit()
    }

    func configure(opacity: Double, cornerRadius: CGFloat) {
        let clamped = PanelOpacity.clamped(opacity)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView {
            // Use `.clear` so Light Mode windows behind the panel don't trigger `.regular`'s
            // bright milky frost washout; combine with a dark tint + smoked gradient scrim.
            glass.style = .clear
            glass.cornerRadius = cornerRadius
            glass.tintColor = PanelSurfaceTuning.liquidGlassTintColor(opacity: clamped)
            scrimGradientLayer.colors = PanelSurfaceTuning.liquidGlassScrimCGColors(opacity: clamped)
        } else {
            scrimGradientLayer.colors = PanelSurfaceTuning.vibrancyScrimCGColors(opacity: clamped)
        }
        CATransaction.commit()
    }
}
