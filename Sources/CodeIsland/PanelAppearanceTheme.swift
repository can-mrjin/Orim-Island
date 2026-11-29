import AppKit
import SwiftUI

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
    static let step: Double = 0.05

    static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return SettingsDefaults.panelOpacity }
        return min(maximum, max(minimum, value))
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

/// Native macOS 26+ Liquid Glass surface (`NSGlassEffectView`) with graceful
/// fallback to frosted `NSVisualEffectView` on macOS 14–15.
struct NotchLiquidGlassView: NSViewRepresentable {
    var opacity: Double = SettingsDefaults.panelOpacity
    var cornerRadius: CGFloat = 14

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.appearance = NSAppearance(named: .darkAqua)
            applyGlassStyle(to: glass)
            return glass
        } else {
            let v = NSVisualEffectView()
            v.material = .hudWindow
            v.blendingMode = .behindWindow
            v.state = .active
            v.appearance = NSAppearance(named: .darkAqua)
            v.isEmphasized = true
            return v
        }
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if #available(macOS 26.0, *), let glass = nsView as? NSGlassEffectView {
            applyGlassStyle(to: glass)
        }
    }

    @available(macOS 26.0, *)
    private func applyGlassStyle(to glass: NSGlassEffectView) {
        let clamped = PanelOpacity.clamped(opacity)
        glass.style = clamped < 0.45 ? .clear : .regular
        glass.cornerRadius = cornerRadius
        // Map user opacity (0.25...1.0) to a dark glass tint alpha (0.12...0.82)
        // so lower values stay crystal-clear while higher values increase contrast.
        let tintAlpha = max(0.08, min(0.84, (clamped - 0.15) * 0.92))
        glass.tintColor = NSColor.black.withAlphaComponent(tintAlpha)
    }
}
