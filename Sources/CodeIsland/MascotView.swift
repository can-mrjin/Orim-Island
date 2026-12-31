import SwiftUI
import CodeIslandCore

// MARK: - Mascot Animation Speed Environment

private struct MascotSpeedKey: EnvironmentKey {
    static let defaultValue: Double = 1.0
}

extension EnvironmentValues {
    var mascotSpeed: Double {
        get { self[MascotSpeedKey.self] }
        set { self[MascotSpeedKey.self] = newValue }
    }
}

/// Routes a CLI source identifier to the correct pixel mascot view.
struct MascotView: View {
    let source: String
    let status: MascotAgentStatus
    var size: CGFloat = 27
    /// Set to `false` on idle/historical cards in the expanded list so completed
    /// sessions don't spawn concurrent sleeping Canvas clocks.
    var animate: Bool = true
    /// Optional active tool name (used by Clawd to pick coding laptop vs typing scene).
    var toolName: String? = nil
    /// Set to `true` for completed/unread idle cards so Clawd celebrates instead of sleeping.
    var isCompleted: Bool = false
    @AppStorage(SettingsKey.mascotSpeed) private var speedPct = SettingsDefaults.mascotSpeed
    @AppStorage(SettingsKey.antigravitySkin) private var antigravitySkinRaw = SettingsDefaults.antigravitySkin
    @AppStorage(SettingsKey.claudeSkin) private var claudeSkinRaw = SettingsDefaults.claudeSkin
    @AppStorage(SettingsKey.codexSkin) private var codexSkinRaw = SettingsDefaults.codexSkin
    @ObservedObject private var animationGate = MascotAnimationGate.shared

    var body: some View {
        let resolved = SessionSnapshot.normalizedSupportedSource(source) ?? source
        Group {
            switch resolved {
            case "codex":
                let skin = CodexSkin(storedValue: codexSkinRaw)
                if skin.isSpriteSkin {
                    CodexSpriteView(skin: skin, status: status, size: size, isCompleted: isCompleted)
                } else {
                    DexView(status: status, size: size)
                }
            case "grok":
                GrokView(status: status, size: size)
            case "gemini", "google-antigravity":
                // Google Antigravity / Gemini — supports selectable Atom sprite skins (MIT).
                let atomSkin = AtomSkin(storedValue: antigravitySkinRaw)
                if atomSkin.isSpriteSkin {
                    AtomSpriteView(skin: atomSkin, status: status, size: size, isCompleted: isCompleted)
                } else {
                    GeminiView(status: status, size: size)
                }
            case "cursor", "cursor-cli":
                CursorView(status: status, size: size)
            case "trae", "traecn", "traecli":
                TraeView(status: status, size: size)
            case "copilot":
                CopilotView(status: status, size: size)
            case "qoder", "qoder-cli", "qoderwork":
                QoderView(status: status, size: size)
            case "droid":
                DroidView(status: status, size: size)
            case "codebuddy":
                BuddyView(status: status, size: size)
            case "codybuddycn":
                BuddyView(status: status, size: size)
            case "stepfun":
                StepFunView(status: status, size: size)
            case "opencode":
                OpenCodeView(status: status, size: size)
            case "mimo":
                MiMoView(status: status, size: size)
            case "qwen":
                QwenView(status: status, size: size)
            case "antigravity":
                let atomSkin = AtomSkin(storedValue: antigravitySkinRaw)
                if atomSkin.isSpriteSkin {
                    AtomSpriteView(skin: atomSkin, status: status, size: size, isCompleted: isCompleted)
                } else {
                    AntiGravityView(status: status, size: size)
                }
            case "workbuddy":
                WorkBuddyView(status: status, size: size)
            case "hermes":
                HermesView(status: status, size: size)
            case "openclaw":
                OpenClawView(status: status, size: size)
            case "kiro":
                KiroView(status: status, size: size)
            case "kimi":
                KimiView(status: status, size: size)
            case "pi", "omp":
                PiView(status: status, size: size)
            case "cline":
                ClineView(status: status, size: size)
            case "aiwork", "aiwork-cli":
                AiWorkView(status: status, size: size)
            case "minimax":
                MinimaxView(status: status, size: size)
            case "dsh":
                DeepSeekView(status: status, size: size)
            default:
                ClawdView(
                    status: status,
                    size: size,
                    isCodingTool: Self.isCodingToolName(toolName),
                    isCompleted: isCompleted,
                    style: ClawdStyle(storedValue: claudeSkinRaw)
                )
            }
        }
        .environment(\.mascotSpeed, Double(speedPct) / 100.0)
        .environment(\.mascotAnimationsActive, animationGate.animationsActive && animate)
        .environment(\.mascotAnimationEpoch, animationGate.epoch)
    }

    private static func isCodingToolName(_ raw: String?) -> Bool {
        guard let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty else {
            return false
        }
        return name.contains("edit")
            || name.contains("write")
            || name.contains("bash")
            || name.contains("command")
            || name.contains("patch")
            || name.contains("terminal")
            || name.contains("exec")
    }
}
