import SwiftUI
import CodeIslandCore

/// Shared bounds for the collapsed-width scale setting — keeps the settings
/// slider and the width math in lockstep. Percent of the (simulated) notch width.
enum NotchWidthScale {
    static let min = 50
    static let notchedMin = 100
    static let max = 150
    static let step = 1

    /// Lower bound for the Settings slider: on notched MacBooks the physical
    /// camera cutout sets 100% as the real minimum, so 50%–99% would be dead
    /// slider travel; non-notched displays keep 50%–150%.
    static func sliderMin(hasNotch: Bool) -> Int {
        hasNotch ? notchedMin : min
    }
}

enum NotchWidthMetrics {
    /// On notched displays the island can grow beyond the physical notch but never
    /// shrink under it — narrower would expose the bare hardware cutout (#268).
    static func effectiveNotchWidth(notchW: CGFloat, collapsedWidthScale: Int, hasNotch: Bool) -> CGFloat {
        let clampedScale = Swift.max(NotchWidthScale.min, Swift.min(collapsedWidthScale, NotchWidthScale.max))
        let scaled = notchW * CGFloat(clampedScale) / 100.0
        if hasNotch { return Swift.max(notchW, scaled) }
        return scaled
    }

    /// Minimum wing width needed to display compact bar content:
    /// 6pt outer padding + mascot + 4pt notch clearance.
    static func compactWingWidth(mascotSize: CGFloat) -> CGFloat {
        mascotSize + 10
    }

    /// Extra horizontal reserve for status and center tool text in the collapsed bar.
    /// On notched displays the minimalist left wing holds only the mascot (with any
    /// quota chip reserved by `QuotaChipLayout`) and the right wing is measured
    /// dynamically by `CompactRightWingLayout`, so zero blind status padding is added.
    static func collapsedStatusExtra(
        hasNotch: Bool,
        isIdle: Bool,
        showToolStatus: Bool,
        screenWidth: CGFloat
    ) -> CGFloat {
        guard !hasNotch else { return 0 }
        let extra: CGFloat = isIdle ? 0 : 20
        let toolExtra: CGFloat = showToolStatus ? screenWidth * 0.04 : 0
        return extra + toolExtra
    }
}

// MARK: - Hover interaction state machine

/// Where the island is in its hover interaction. `prehover` is the immediate
/// lightweight acknowledgement (slight widen + scale) shown while the expand
/// delay is still running — a quick mouse pass-through only ever plays this
/// first stage and reverses, instead of popping the full panel open.
enum NotchHoverPhase {
    case collapsed
    case prehover
    case expanded
}

enum NotchHoverEvent {
    case mouseEntered
    case mouseExited
    case expandDelayElapsed
    case collapseDelayElapsed
}

enum NotchHoverInteraction {
    static let prehoverAnimationDuration: TimeInterval = 0.16
    static let expandDelay: TimeInterval = 0.15
    static let collapseDelay: TimeInterval = 0.06
    static let prehoverWidthDelta: CGFloat = 7
    static let prehoverScale: CGFloat = 1.004

    /// User-tunable range for `expandDelay` (Settings → General / Behavior).
    static let expandDelayRange: ClosedRange<TimeInterval> = 0.05...1.0
    static let expandDelayStep: TimeInterval = 0.05

    /// The stored preference, clamped into `expandDelayRange`. A value written
    /// by hand (`defaults write`) or a corrupt one must never yield a zero or
    /// negative timer interval, so non-finite input falls back to the default.
    static func expandDelay(forSetting raw: Double) -> TimeInterval {
        guard raw.isFinite else { return expandDelay }
        return min(max(raw, expandDelayRange.lowerBound), expandDelayRange.upperBound)
    }

    /// Whether an elapsed hover delay may still open the session list. A card
    /// the island opened during the delay (an approval, or a question the user
    /// just clicked open) is waiting on the user; swapping it for the list
    /// would hide the one thing that needs an answer.
    static func hoverExpansionMayReplace(_ surface: IslandSurface) -> Bool {
        switch surface {
        case .approvalCard, .questionCard: return false
        default: return true
        }
    }

    static func nextPhase(from phase: NotchHoverPhase, event: NotchHoverEvent) -> NotchHoverPhase {
        switch (phase, event) {
        case (.collapsed, .mouseEntered):
            return .prehover
        case (.prehover, .mouseExited):
            return .collapsed
        case (.prehover, .expandDelayElapsed):
            return .expanded
        case (.expanded, .collapseDelayElapsed):
            return .collapsed
        default:
            return phase
        }
    }
}

enum ToolNameDisplay {
    static let compactMaxCharacters = 24
    static let compactMaxWidth: CGFloat = 120

    static func compact(_ tool: String, maxCharacters: Int = compactMaxCharacters) -> String {
        let trimmed = tool.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maxCharacters > 3, trimmed.count > maxCharacters else { return trimmed }

        let components = trimmed.components(separatedBy: "__")
        let meaningfulSuffix: String?
        if components.count > 1, let last = components.last, !last.isEmpty {
            meaningfulSuffix = last
        } else {
            meaningfulSuffix = nil
        }
        let minimumPrefixCount = max(1, min(4, maxCharacters - 4))
        let suffixBudget = max(1, maxCharacters - minimumPrefixCount - 3)
        let suffixCount = meaningfulSuffix.map { min($0.count, suffixBudget) } ?? max(4, maxCharacters / 2)
        let prefixCount = max(1, maxCharacters - suffixCount - 3)
        return "\(trimmed.prefix(prefixCount))...\(trimmed.suffix(suffixCount))"
    }

    /// Maps raw tool/MCP identifiers (e.g. `run_command`, `read_file`, `edit_file`,
    /// `Bash`, `Grep`, `Agent`, Codex `Reading`/`Editing`/`Running`) into crisp
    /// localized human-readable verbs (`运行中`, `阅读中`, `编辑中`, `检索中`,
    /// `分析中`, `协作中`, `浏览中`, `输出中`, `思考中`, `处理中`).
    ///
    /// Only emits `输出中` (`activity_writing`) when real streaming assistant output
    /// (`hasLiveOutput == true`) is present; otherwise no-tool active phases honestly
    /// report `思考中` (`activity_thinking`).
    static func localizedActivityVerb(
        tool: String?,
        status: AgentStatus,
        hasLiveOutput: Bool = false,
        isCompacting: Bool = false,
        l10n: L10n = .shared
    ) -> String {
        if isCompacting {
            return l10n["activity_compacting"]
        }
        guard let raw = tool?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return hasLiveOutput ? l10n["activity_writing"] : l10n["activity_thinking"]
        }
        let lower = raw.lowercased()
        // Strip MCP server prefix (`mcp__server__tool_name`) or namespace (`default_api:read_file`)
        let withoutMcp = lower.components(separatedBy: "__").last ?? lower
        let leaf = withoutMcp.components(separatedBy: ":").last ?? withoutMcp

        if leaf.contains("compact") {
            return l10n["activity_compacting"]
        }
        if leaf == "bash" || leaf == "sh" || leaf == "zsh" || leaf == "shell"
            || leaf.hasPrefix("run") || leaf.contains("run_command") || leaf.contains("command")
            || leaf.contains("exec") || leaf.contains("terminal") {
            return l10n["activity_running"]
        }
        if leaf.hasPrefix("read") || leaf == "ls" || leaf == "glob"
            || leaf.contains("read_file") || leaf.contains("view_file")
            || leaf.contains("list_dir") || leaf.contains("find_by_name")
            || leaf.contains("get_doc") || leaf.contains("inspect") || leaf.contains("outline") {
            return l10n["activity_reading"]
        }
        if leaf == "write" || leaf == "write_file" || leaf.contains("write_to_")
            || leaf.contains("create_file") || leaf.hasPrefix("create_")
            || leaf.contains("make_directory") || leaf == "mkdir" || leaf.contains("new_file") {
            return l10n["activity_creating"]
        }
        if leaf.hasPrefix("edit") || leaf.hasPrefix("writ") || leaf == "multiedit"
            || leaf.contains("edit_file") || leaf.contains("replace_")
            || leaf.contains("patch") || leaf.contains("notebook") {
            return l10n["activity_editing"]
        }
        if leaf == "grep" || leaf.hasPrefix("search") || leaf.contains("search")
            || leaf.contains("grep") || leaf.contains("find_in")
            || leaf.contains("webfetch") || leaf.contains("fetch")
            || leaf.contains("query") || leaf.contains("lookup") {
            return l10n["activity_searching"]
        }
        if leaf == "agent" || leaf == "task" || leaf.contains("subagent")
            || leaf.contains("swarm") || leaf.contains("workflow") || leaf.contains("delegat") {
            return l10n["activity_delegating"]
        }
        if leaf.contains("browser") || leaf.contains("click")
            || leaf.contains("navigate") || leaf.contains("screenshot") {
            return l10n["activity_browsing"]
        }
        if leaf.contains("todo") || leaf.contains("plan") || leaf.contains("step")
            || leaf.contains("analyz") || leaf.contains("review") || leaf.contains("focus")
            || leaf.contains("think") {
            return l10n["activity_analyzing"]
        }
        if leaf.contains("output") || leaf.contains("reply") || leaf.contains("respond") {
            return l10n["activity_writing"]
        }
        return l10n["activity_working"]
    }
}

struct NotchPanelView: View {
    var appState: AppState
    let hasNotch: Bool
    let notchHeight: CGFloat
    let notchW: CGFloat
    let screenWidth: CGFloat
    /// Optional Core Animation GPU silhouette host callback (wired by
    /// `PanelWindowController` via `NotchSilhouetteStageView`). When present,
    /// the outer backdrop, vibrancy mask, stroke, and content clip are driven at
    /// locked 120 Hz ProMotion by Core Animation off the SwiftUI layout loop.
    var onSilhouetteChange: ((NotchSilhouetteTarget, Bool) -> Void)? = nil

    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize
    @AppStorage(SettingsKey.showAgentDetails) private var showAgentDetails = SettingsDefaults.showAgentDetails
    @AppStorage(SettingsKey.smartSuppress) private var smartSuppress = SettingsDefaults.smartSuppress
    @AppStorage(SettingsKey.hideWhenNoSession) private var hideWhenNoSession = SettingsDefaults.hideWhenNoSession
    @AppStorage(SettingsKey.keepVisibleWhenUnread) private var keepVisibleWhenUnread = SettingsDefaults.keepVisibleWhenUnread
    @AppStorage(SettingsKey.showToolStatus) private var showToolStatus = SettingsDefaults.showToolStatus
    @AppStorage(SettingsKey.collapsedWidthScale) private var collapsedWidthScale = SettingsDefaults.collapsedWidthScale
    @AppStorage(SettingsKey.expandedPanelWidth) private var expandedPanelWidthSetting = SettingsDefaults.expandedPanelWidth
    @AppStorage(SettingsKey.showClaudeQuota) private var showClaudeQuota = SettingsDefaults.showClaudeQuota
    @AppStorage(SettingsKey.claudeQuotaChip) private var claudeQuotaChip = SettingsDefaults.claudeQuotaChip
    @AppStorage(SettingsKey.interfaceStyle) private var interfaceStyleRaw = SettingsDefaults.interfaceStyle
    @AppStorage(SettingsKey.hapticOnHover) private var hapticOnHover = SettingsDefaults.hapticOnHover
    @AppStorage(SettingsKey.hapticIntensity) private var hapticIntensity = SettingsDefaults.hapticIntensity
    @AppStorage(SettingsKey.showSessionRecap) private var showSessionRecap = SettingsDefaults.showSessionRecap
    @AppStorage(SettingsKey.hoverToExpand) private var hoverToExpand = SettingsDefaults.hoverToExpand
    @AppStorage(SettingsKey.hoverExpandDelay) private var hoverExpandDelay = SettingsDefaults.hoverExpandDelay
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    @AppStorage(SettingsKey.panelMaterialMode) private var panelMaterialModeRaw = SettingsDefaults.panelMaterialMode
    @AppStorage(SettingsKey.panelAccentTheme) private var panelAccentThemeRaw = SettingsDefaults.panelAccentTheme
    @AppStorage(SettingsKey.notchAnimationSpeed) private var notchAnimationSpeed = SettingsDefaults.notchAnimationSpeed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var panelMaterialMode: PanelMaterialMode { PanelMaterialMode(storedValue: panelMaterialModeRaw) }
    private var panelAccentColor: Color { PanelAccentTheme(storedValue: panelAccentThemeRaw).color }

    /// Delayed hover: prevents accidental expansion when mouse passes through
    @State private var hoverTimer: Timer?
    @State private var isHovered = false
    @State private var idleHovered = false
    /// Measured natural height of the expanded content below the notch bar so
    /// the island silhouette animates height smoothly alongside width (inspired
    /// by Vorssaint's morphing silhouette rather than snapping height in 1 frame).
    @State private var expandedContentHeight: CGFloat = 0
    /// Keeps departing expanded content mounted briefly during collapse fade-out
    /// so it dissolves smoothly inside the shrinking liquid pill instead of popping.
    @State private var keepExpandedMounted = false
    /// Caches the last expanded surface so collapse fade-out renders the departing
    /// view instead of immediately switching to `.collapsed` (`EmptyView`).
    @State private var renderedExpandedSurface: IslandSurface = .sessionList
    @State private var collapseUnmountWork: DispatchWorkItem?
    /// The remove-idle banner's height while it is up, which the session list
    /// gives up (its estimate until the first layout measures it).
    @State private var removalBannerHeight: CGFloat = 50
    /// Three-stage hover: collapsed → prehover (immediate ack) → expanded (after delay)
    @State private var hoverPhase: NotchHoverPhase = .collapsed
    /// Curtain animation for tool status toggle
    @State private var curtainOffset: CGFloat = 0
    @State private var curtainOpacity: Double = 1
    @State private var displayedToolStatus: Bool = SettingsDefaults.showToolStatus
    /// Window height and card chrome for the completion card's reply area.
    @State private var cardSpace = CompletionCardSpace()
    /// Measured width of the plan-limit chip (0 until first laid out) — the
    /// bar reserves exactly this instead of guessing from the label length.
    @State private var quotaChipWidth: CGFloat = 0
    /// Measured width of the collapsed right wing (0 until first laid out).
    @State private var rightWingWidth: CGFloat = 0

    private var isActive: Bool { !appState.sessions.isEmpty }
    /// Auto-hidden resting mode (`hideWhenNoSession` active with 0 running sessions):
    /// when collapsed, the silhouette stays tucked flush inside the physical hardware
    /// notch (`notchW`, shoulder 0) instead of flashing a wide collapsed bar before
    /// expanding or leaving an empty black pill behind before ordering out.
    private var isAutoHiddenAtNotch: Bool {
        let keepForUnread = keepVisibleWhenUnread && appState.unreadSessionCount > 0
        return hideWhenNoSession && appState.activeSessionCount == 0 && !keepForUnread
    }
    /// First launch / no-session state should still render a visible marker so the app
    /// doesn't disappear completely behind the physical notch.
    private var showIdleIndicator: Bool {
        !isActive && !hideWhenNoSession
    }
    /// Whether the bar content should be visible (respects hideWhenNoSession,
    /// while still allowing seamless notch-to-expanded bloom on hover).
    private var showBar: Bool {
        if appState.surface.isExpanded { return true }
        if isAutoHiddenAtNotch { return false }
        if appState.pointerPrehovering { return true }
        return isActive
    }
    private var shouldShowExpanded: Bool {
        showBar && appState.surface.isExpanded
    }
    /// Prehover acknowledgement is driven by PanelWindowController's AppKit
    /// pointer dwell monitor while the expand delay counts down.
    private var shouldShowPrehover: Bool {
        showBar && !shouldShowExpanded && appState.pointerPrehovering
    }

    /// Concave top-shoulder flare radius integrated inside the island silhouette.
    private var silhouetteShoulder: CGFloat {
        if shouldShowExpanded { return 16 }
        return isAutoHiddenAtNotch ? 0 : 8
    }

    /// Bottom corner radius of the unified island silhouette.
    private var silhouetteBottomRadius: CGFloat {
        if shouldShowExpanded { return 24 }
        return isAutoHiddenAtNotch ? 8 : 13
    }

    /// Total rendered width including both top concave shoulders so the entire
    /// silhouette (fill, vibrancy glass, stroke, and content clip) shares one
    /// unclipped dead-center coordinate space.
    private var silhouetteTotalWidth: CGFloat {
        panelWidth + silhouetteShoulder * 2
    }

    private var collapsedRecapTooltip: String {
        guard showSessionRecap, !shouldShowExpanded else { return "" }
        let sid = appState.primaryDisplaySessionId
        return SessionMetadataStyle.collapsedRecapTooltip(
            for: sid.flatMap { appState.sessions[$0] },
            showProjectName: showProjectName
        )
    }

    /// Mascot size — fits within the menu bar height
    private var mascotSize: CGFloat { min(27, notchHeight - 6) }

    /// Minimum wing width needed to display compact bar content
    private var compactWingWidth: CGFloat { NotchWidthMetrics.compactWingWidth(mascotSize: mascotSize) }

    /// Effective island width — on notched screens the scale can only widen past the notch.
    private var effectiveNotchW: CGFloat {
        NotchWidthMetrics.effectiveNotchWidth(
            notchW: notchW,
            collapsedWidthScale: collapsedWidthScale,
            hasNotch: hasNotch
        )
    }

    /// Distinct agent sources currently tracked (up to 3) so multiple tools
    /// like Claude + Google Antigravity appear side-by-side in the collapsed bar.
    private var compactAgentEntries: [CompactAgentBadge] {
        CompactAgentBadges.entries(from: appState.sessions, maxCount: 3)
    }

    /// Extra left-wing width for multi-agent badges — kept at 0 in minimalist
    /// single-mascot collapsed bar mode so the notch stays sleek and centered.
    private var multiAgentLeftExtra: CGFloat { 0 }

    private static func sameExpandedSurfaceKind(_ lhs: IslandSurface, _ rhs: IslandSurface) -> Bool {
        switch (lhs, rhs) {
        case (.sessionList, .sessionList),
             (.approvalCard, .approvalCard),
             (.questionCard, .questionCard),
             (.completionCard, .completionCard),
             (.collapsed, .collapsed):
            return true
        default:
            return false
        }
    }

    /// Expanded panel width — user-adjustable (480–780pt, default 640pt), cleanly
    /// separated from collapsedWidthScale so the expanded Hub has generous breathing room.
    private var expandedPanelWidth: CGFloat {
        let userWidth = CGFloat(min(780, max(480, expandedPanelWidthSetting)))
        let maxUsable = max(420, maxPanelWidth - 44) // leave room on each side for curved top shoulders + spring overshoot
        let surface = shouldShowExpanded ? appState.surface : renderedExpandedSurface
        switch surface {
        case .approvalCard, .questionCard, .completionCard:
            return min(max(effectiveNotchW + 200, min(userWidth, 580)), maxUsable)
        case .sessionList, .collapsed:
            return min(max(effectiveNotchW + 200, userWidth), maxUsable)
        }
    }

    /// Estimated initial expanded height before the first geometry pass reports
    /// exact content height, avoiding a 1-frame jump when expanding from cold state.
    private var estimatedExpandedContentHeight: CGFloat {
        switch appState.surface {
        case .approvalCard, .questionCard:
            return 220
        case .completionCard:
            return 140
        case .sessionList:
            let visible = min(max(1, appState.sessions.count), 5)
            let style = InterfaceStyle(storedValue: UserDefaults.standard.string(forKey: SettingsKey.interfaceStyle) ?? SettingsDefaults.interfaceStyle)
            let density: SessionListDensity = style.isMinimal
                ? .minimal
                : SessionListDensity(storedValue: UserDefaults.standard.string(forKey: SettingsKey.sessionListDensity) ?? SettingsDefaults.sessionListDensity)
            let rowHeight: CGFloat = switch density {
            case .minimal: 52
            case .compact: 44
            case .comfortable: 80
            }
            return CGFloat(visible) * rowHeight + 16
        case .collapsed:
            return 0
        }
    }

    /// Collapsed pill width (without expanded panel width), synced to AppState so
    /// PanelWindowController's pointer dwell monitor always knows the exact
    /// collapsed hit area on screen.
    private var collapsedTotalWidth: CGFloat {
        if isAutoHiddenAtNotch { return hasNotch ? notchW : 160 }
        let nw = effectiveNotchW
        if showIdleIndicator { return (idleHovered ? nw + compactWingWidth * 2 + 80 : nw + compactWingWidth * 2) + 16 }
        if !isActive { return (hasNotch ? nw - 20 : nw) + 16 }
        return min(maxPanelWidth, collapsedBarWidth + quotaReserve.extraWidth + rightWingReserve * 2) + 16
    }

    private var currentSilhouetteTarget: NotchSilhouetteTarget {
        let h: CGFloat
        if shouldShowExpanded {
            h = panelHeight
        } else if isAutoHiddenAtNotch {
            h = hasNotch ? notchHeight : 0
        } else if shouldShowPrehover {
            h = notchHeight + 2
        } else {
            h = notchHeight
        }
        let clampedOpacity = SettingsManager.shared.panelOpacity
        let stroke: Float = shouldShowExpanded ? NotchSilhouetteStageView.expandedStrokeOpacity(for: panelMaterialMode) : 0
        return NotchSilhouetteTarget(
            totalWidth: silhouetteTotalWidth,
            height: h,
            shoulder: silhouetteShoulder,
            bottomRadius: silhouetteBottomRadius,
            offsetX: (isAutoHiddenAtNotch && !shouldShowExpanded) ? 0 : quotaReserve.shift,
            expanded: shouldShowExpanded,
            usesVibrancy: panelMaterialMode.isGlassSurface,
            strokeOpacity: stroke,
            materialMode: panelMaterialMode,
            panelOpacity: clampedOpacity
        )
    }

    private func syncIslandMetricsToAppState(animated: Bool = true) {
        let target = currentSilhouetteTarget
        appState.visibleIslandSize = CGSize(width: target.totalWidth, height: target.height)
        appState.collapsedIslandWidth = collapsedTotalWidth
        appState.visibleIslandOffsetX = target.offsetX
        onSilhouetteChange?(target, animated && !reduceMotion)
    }

    /// Unified island height that springs smoothly from `notchHeight` when
    /// collapsed to `notchHeight + contentHeight` when expanded.
    private var panelHeight: CGFloat {
        guard shouldShowExpanded else { return notchHeight }
        let contentH = expandedContentHeight > 1 ? expandedContentHeight : estimatedExpandedContentHeight
        let maxWindowH = cardSpace.windowHeight > notchHeight ? cardSpace.windowHeight : 640
        return min(maxWindowH, notchHeight + contentH)
    }

    /// Total panel width — stays 100% symmetrically centered on the hardware notch
    /// (both wings widen equally when the right wing needs extra clearance) so
    /// expanding from collapsed to expanded inflates evenly outward from center.
    private var panelWidth: CGFloat {
        if shouldShowExpanded { return expandedPanelWidth }
        if isAutoHiddenAtNotch { return hasNotch ? max(0, notchW - 8) : 0 }
        let nw = effectiveNotchW
        if showIdleIndicator { return idleHovered ? nw + compactWingWidth * 2 + 80 : nw + compactWingWidth * 2 }
        if !isActive { return hasNotch ? nw - 20 : nw }
        return min(maxPanelWidth, collapsedBarWidth + quotaReserve.extraWidth + rightWingReserve * 2)
    }

    /// Actual left-wing width expansion applied before maxPanelWidth clamping,
    /// so the physical notch stays centered even when total width hits the cap.
    private var appliedMultiAgentLeftExtra: CGFloat {
        guard showBar, !shouldShowExpanded, multiAgentLeftExtra > 0 else { return 0 }
        let spare = max(0, maxPanelWidth - collapsedBarWidth - quotaReserve.extraWidth - rightWingReserve)
        return min(multiAgentLeftExtra, spare)
    }

    /// Room the collapsed right wing lacks to clear the notch; 0 whenever it fits.
    /// On notched displays with menu bar icon avoidance enabled, capped so the
    /// island silhouette never paints over third-party status bar badges.
    private var rightWingReserve: CGFloat {
        guard showBar, !shouldShowExpanded else { return 0 }
        let raw = CompactRightWingLayout.missing(
            contentWidth: rightWingWidth,
            wing: compactWingWidth,
            statusExtra: collapsedStatusExtra,
            hasNotch: hasNotch
        )
        guard hasNotch, let maxW = appState.notchedRightWingMaxWidth else { return raw }
        let maxReserve = max(0, maxW - (compactWingWidth + collapsedStatusExtra / 2))
        return min(raw, maxReserve)
    }

    /// The panel window's width (matches PanelWindowController.panelSize).
    private var maxPanelWidth: CGFloat {
        let desired = max(620, CGFloat(min(780, max(480, expandedPanelWidthSetting))) + 40)
        return min(desired, screenWidth - 40)
    }

    /// The collapsed active bar, before any room for the plan-limit chip.
    private var collapsedBarWidth: CGFloat {
        // Immediate hover acknowledgement: a slight widen while the expand delay runs
        let prehoverExtra: CGFloat = shouldShowPrehover ? NotchHoverInteraction.prehoverWidthDelta : 0
        return effectiveNotchW + compactWingWidth * 2 + collapsedStatusExtra + prehoverExtra
    }

    /// Status and tool-status reserves, split evenly between the two wings.
    /// Zero on notched displays where the left wing only shows the mascot and
    /// the right wing width is measured dynamically via `CompactRightWingLayout`.
    private var collapsedStatusExtra: CGFloat {
        let primaryStatus = appState.primaryDisplaySessionId.flatMap { appState.sessions[$0]?.effectiveDisplayStatus } ?? .idle
        return NotchWidthMetrics.collapsedStatusExtra(
            hasNotch: hasNotch,
            isIdle: primaryStatus == .idle,
            showToolStatus: displayedToolStatus,
            screenWidth: screenWidth
        )
    }

    /// Room for the plan-limit chip in the collapsed bar; `.none` whenever the
    /// chip isn't shown, which leaves the bar exactly as it is without it.
    private var quotaReserve: QuotaChipLayout.Reserve {
        guard showBar, !shouldShowExpanded,
              let limit = QuotaChip.limit(appState: appState, enabled: showClaudeQuota, modeRaw: claudeQuotaChip)
        else { return .none }
        // Measured once laid out; the label-length estimate covers the first frame.
        let chipWidth = quotaChipWidth > 0 ? quotaChipWidth : QuotaChip.estimatedWidth(for: limit)
        return QuotaChipLayout.reserve(
            chipWidth: chipWidth,
            mascotSize: mascotSize,
            wing: compactWingWidth,
            statusExtra: collapsedStatusExtra,
            hasNotch: hasNotch,
            spareWidth: max(0, maxPanelWidth - collapsedBarWidth - multiAgentLeftExtra)
        )
    }

    var body: some View {
        let usesStageMask = onSilhouetteChange != nil
        let islandShape = NotchPanelShape(
            topExtension: silhouetteShoulder,
            bottomRadius: silhouetteBottomRadius,
            minHeight: notchHeight
        )
        VStack(spacing: 0) {
            // Single dead-center sizing anchor (`silhouetteTotalWidth × panelHeight`).
            // In live mode (`usesStageMask == true`), Core Animation's GPU
            // `NotchSilhouetteStageView` renders the backdrop, vibrancy glass,
            // stroke, and 120 Hz spring clip mask completely off SwiftUI's loop.
            Color.clear
                .frame(width: silhouetteTotalWidth, height: panelHeight)
                .background {
                    if !usesStageMask {
                        NonStageIslandBackdrop(
                            islandShape: islandShape,
                            shouldShowExpanded: shouldShowExpanded,
                            panelMaterialMode: panelMaterialMode,
                            bottomRadius: silhouetteBottomRadius
                        )
                    }
                }
                .overlay(alignment: .top) {
                    ZStack(alignment: .top) {
                        Group {
                            if showBar {
                                // Separate dead-center collapsed bar and fixed-width expanded
                                // header so expanding NEVER animates HStack width or slides
                                // horizontally — the 120 Hz GPU mask reveals the fixed
                                // dead-center expanded bar symmetrically outward from center.
                                ZStack(alignment: .top) {
                                    // Collapsed compact bar (centered symmetrically on notch)
                                    if !shouldShowExpanded {
                                        let collapsedBodyW = min(
                                            maxPanelWidth,
                                            collapsedBarWidth + quotaReserve.extraWidth + rightWingReserve * 2
                                        )
                                        HStack(spacing: 0) {
                                            CompactLeftWing(
                                                appState: appState,
                                                expanded: false,
                                                mascotSize: mascotSize,
                                                hasNotch: hasNotch,
                                                showToolStatus: showToolStatus,
                                                compactAgentEntries: compactAgentEntries
                                            )
                                            if hasNotch {
                                                Spacer(minLength: effectiveNotchW)
                                            } else if showToolStatus {
                                                CompactToolStatus(appState: appState)
                                                Spacer(minLength: 0)
                                            } else {
                                                Spacer(minLength: 0)
                                            }
                                            CompactRightWing(appState: appState, expanded: false, hasNotch: hasNotch)
                                        }
                                        .frame(width: collapsedBodyW, height: notchHeight)
                                        .onPreferenceChange(QuotaChipWidthKey.self) { if $0 > 0 { quotaChipWidth = $0 } }
                                        .onPreferenceChange(CompactRightWingWidthKey.self) { if $0 > 0 { rightWingWidth = $0 } }
                                    }

                                    // Expanded top header (fixed expandedPanelWidth, zero horizontal slide)
                                    if shouldShowExpanded || keepExpandedMounted {
                                        HStack(spacing: 0) {
                                            CompactLeftWing(
                                                appState: appState,
                                                expanded: true,
                                                mascotSize: mascotSize,
                                                hasNotch: hasNotch,
                                                showToolStatus: showToolStatus,
                                                compactAgentEntries: compactAgentEntries
                                            )
                                            Spacer(minLength: hasNotch ? notchW : 0)
                                            CompactRightWing(appState: appState, expanded: true, hasNotch: hasNotch)
                                        }
                                        .frame(width: expandedPanelWidth, height: notchHeight)
                                        .opacity(shouldShowExpanded ? 1 : 0)
                                        .animation(
                                            reduceMotion || shouldShowExpanded
                                                ? nil
                                                : .easeIn(duration: NotchAnimationSpeed.response(base: 0.06, speed: notchAnimationSpeed)),
                                            value: shouldShowExpanded
                                        )
                                        .allowsHitTesting(shouldShowExpanded)
                                    }
                                }
                                .frame(height: notchHeight)
                                .help(collapsedRecapTooltip)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    hoverTimer?.invalidate()
                                    hoverTimer = nil
                                    if !shouldShowExpanded {
                                        appState.suppressHoverUntilPointerLeaves = false
                                        appState.pointerPrehovering = false
                                        if appState.hiddenPendingQuestionSessionId != nil {
                                            appState.openPendingQuestionCard()
                                        } else {
                                            let openAction = {
                                                appState.surface = .sessionList
                                                appState.cancelCompletionQueue()
                                                if appState.activeSessionId == nil {
                                                    appState.activeSessionId = appState.sessions.keys.sorted().first
                                                }
                                            }
                                            if usesStageMask { openAction() } else { withAnimation(NotchAnimation.open, openAction) }
                                        }
                                    } else {
                                        switch appState.surface {
                                        case .sessionList, .completionCard:
                                            // Wait for pointer to leave top bar once before dwell re-opens
                                            appState.suppressHoverUntilPointerLeaves = true
                                            let closeAction = {
                                                appState.surface = .collapsed
                                                appState.cancelCompletionQueue()
                                            }
                                            if usesStageMask { closeAction() } else { withAnimation(NotchAnimation.close, closeAction) }
                                        case .collapsed, .approvalCard, .questionCard:
                                            break
                                        }
                                    }
                                }
                            } else if showIdleIndicator {
                                IdleIndicatorBar(
                                    mascotSize: mascotSize,
                                    compactWingWidth: compactWingWidth,
                                    notchW: effectiveNotchW,
                                    notchHeight: notchHeight,
                                    hasNotch: hasNotch,
                                    hovered: idleHovered
                                )
                                .padding(.horizontal, silhouetteShoulder)
                            } else {
                                Spacer()
                                    .frame(height: notchHeight)
                            }
                        }
                        .zIndex(2)

                        // Expanded content rides inside the same unified spring + clip mask
                        // as the liquid black silhouette (single cohesive morph, zero split animation).
                        if shouldShowExpanded || keepExpandedMounted {
                            let displayedSurface = shouldShowExpanded ? appState.surface : renderedExpandedSurface
                            VStack(spacing: 0) {
                    Rectangle()
                        .fill(.white.opacity(0.06))
                        .frame(height: 0.5)
                        .padding(.horizontal, 14)

                    switch displayedSurface {
                    case .approvalCard(let sid):
                        // Card is addressed by session — render that session's
                        // request, not whatever is at the head of the queue. (#308)
                        if let pending = appState.pendingPermission(forSession: sid) {
                            let session = appState.sessions[sid]
                            VStack(spacing: 6) {
                                BatchApprovalBannerView(
                                    pendingCount: appState.permissionQueue.count,
                                    currentSessionBypassMode: appState.bypassMode(forSession: sid),
                                    onAllowAll: { appState.approveAllPendingPermissions() },
                                    onDenyAll: { appState.denyAllPendingPermissions() },
                                    onToggleTurnBypass: { appState.toggleTurnBypass(sid) },
                                    l10n: L10n.shared
                                )
                                .padding(.horizontal, 10)
                                .padding(.top, 6)

                                ApprovalBar(
                                    tool: pending.event.toolName ?? "Unknown",
                                    toolInput: pending.event.toolInput,
                                    queuePosition: appState.permissionQueuePosition(forSession: sid),
                                    queueTotal: appState.permissionQueue.count,
                                    session: session,
                                    sessionId: sid,
                                    appState: appState,
                                    alwaysScope: pending.alwaysScope,
                                    onAllow: { appState.approvePermission(always: false, expectedSessionId: sid) },
                                    onAlwaysAllow: { appState.approvePermission(always: true, expectedSessionId: sid) },
                                    onDeny: { appState.denyPermission(expectedSessionId: sid) },
                                    onDismiss: { appState.dismissPermissionPrompt(expectedSessionId: sid) }
                                )
                            }
                            .transition(.blurFade)
                        }
                    case .questionCard(let sid):
                        let session = appState.sessions[sid]
                        if let q = appState.pendingQuestion(forSession: sid) {
                            QuestionBar(
                                question: q.question.question,
                                options: q.question.options,
                                descriptions: q.question.descriptions,
                                allQuestions: q.askUserQuestionState?.items ?? [],
                                requestId: q.id,
                                sessionSource: session?.source,
                                sessionContext: session?.cwd,
                                session: session,
                                sessionId: sid,
                                appState: appState,
                                queuePosition: appState.questionQueuePosition(forSession: sid),
                                queueTotal: appState.questionQueue.count,
                                onAnswer: { appState.answerQuestion($0, expectedSessionId: sid) },
                                onAnswerMulti: { appState.answerQuestionMulti($0, expectedSessionId: sid) },
                                onSkip: { appState.skipQuestion(expectedSessionId: sid) },
                                onDismiss: { appState.dismissQuestion(expectedSessionId: sid) }
                            )
                            // One view per request. Answering a card promotes the
                            // next session's request into this same slot, and
                            // without a new identity SwiftUI hands it the previous
                            // card's @State — answers, selection and typed text
                            // included. (#333)
                            .id(q.id)
                            .transition(.blurFade)
                        } else if let preview = appState.previewQuestionPayload {
                            QuestionBar(
                                question: preview.question,
                                options: preview.options,
                                descriptions: preview.descriptions,
                                allQuestions: [],
                                requestId: nil,
                                sessionSource: session?.source,
                                sessionContext: session?.cwd,
                                session: session,
                                sessionId: sid,
                                appState: appState,
                                queuePosition: 1,
                                queueTotal: 1,
                                onAnswer: { _ in },
                                onAnswerMulti: { _ in },
                                onSkip: { },
                                onDismiss: { }
                            )
                            .transition(.blurFade)
                        }
                    case .completionCard(let sid):
                        SessionListView(appState: appState, onlySessionId: sid)
                            .transition(.blurFade)
                    case .sessionList:
                        VStack(spacing: 0) {
                            // Only what is still removable as it was when the
                            // button was clicked: the count follows, and the
                            // banner goes once nothing is left to remove.
                            let pending = appState.pendingIdleSessionRemoval
                            if let pending {
                                IdleSessionRemovalBanner(
                                    count: pending.cardCount,
                                    onCancel: appState.cancelIdleSessionRemoval,
                                    onRemove: appState.confirmIdleSessionRemoval
                                )
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { removalBannerHeight = $0 }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                            SessionListView(
                                appState: appState,
                                onlySessionId: nil,
                                reservedHeight: pending == nil ? 0 : removalBannerHeight,
                                availableHeight: cardSpace.windowHeight > notchHeight
                                    ? cardSpace.windowHeight - notchHeight - CompletionReplyMetrics.bottomMargin - 1
                                    : nil
                            )
                        }
                        .animation(reduceMotion ? nil : NotchAnimation.micro, value: appState.pendingIdleSessionRemoval != nil)
                    case .collapsed:
                        EmptyView()
                    }
                    }
                    .frame(width: expandedPanelWidth, alignment: .top)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                        if shouldShowExpanded, h > 1, abs(h - expandedContentHeight) > 0.5 {
                            expandedContentHeight = h
                            syncIslandMetricsToAppState(animated: true)
                        }
                    }
                    .padding(.top, notchHeight)
                    // Measure chrome against the real laid-out expanded content + notch bar
                    // (not the outer silhouette anchor, which starts at an estimate and clamps
                    // to windowHeight — subtracting reply height from that estimate went negative).
                    .recordsCompletionCardChrome(in: cardSpace)
                    .opacity(shouldShowExpanded ? 1 : 0)
                    .animation(
                        reduceMotion || shouldShowExpanded
                            ? nil
                            : .easeIn(duration: NotchAnimationSpeed.response(base: 0.07, speed: notchAnimationSpeed)),
                        value: shouldShowExpanded
                    )
                    .allowsHitTesting(shouldShowExpanded)
                    .zIndex(1)
                }
            }
            .frame(width: silhouetteTotalWidth, height: panelHeight, alignment: .top)
            .transaction { transaction in
                // When GPU Core Animation stage drives the 120 Hz silhouette mask,
                // suppress redundant per-frame SwiftUI outer-box spring layout passes.
                if usesStageMask {
                    transaction.animation = nil
                }
            }
            .modifier(OptionalNotchClip(active: !usesStageMask, shape: islandShape))
            }
            .onAppear {
                displayedToolStatus = showToolStatus
                if shouldShowExpanded {
                    renderedExpandedSurface = appState.surface
                    keepExpandedMounted = true
                }
                syncIslandMetricsToAppState(animated: false)
            }
            .onDisappear {
                hoverTimer?.invalidate()
                hoverTimer = nil
                collapseUnmountWork?.cancel()
                collapseUnmountWork = nil
            }
            .onChange(of: appState.surface) { _, newSurface in
                guard newSurface.isExpanded else { return }
                let kindChanged = !Self.sameExpandedSurfaceKind(renderedExpandedSurface, newSurface)
                if kindChanged {
                    expandedContentHeight = 0
                }
                renderedExpandedSurface = newSurface
                if kindChanged && shouldShowExpanded {
                    syncIslandMetricsToAppState(animated: true)
                }
            }
            .onChange(of: currentSilhouetteTarget) { _, _ in
                syncIslandMetricsToAppState(animated: true)
            }
            .onChange(of: shouldShowExpanded) { _, expanded in
                collapseUnmountWork?.cancel()
                collapseUnmountWork = nil
                if expanded {
                    if !Self.sameExpandedSurfaceKind(renderedExpandedSurface, appState.surface) {
                        expandedContentHeight = 0
                    }
                    renderedExpandedSurface = appState.surface
                    keepExpandedMounted = true
                    syncIslandMetricsToAppState(animated: true)
                } else {
                    syncIslandMetricsToAppState(animated: true)
                    let work = DispatchWorkItem {
                        keepExpandedMounted = false
                    }
                    collapseUnmountWork = work
                    // Unmount strictly AFTER the scaled GPU collapse animation finishes
                    // so SwiftUI teardown never stalls mid-collapse frames.
                    let delay = NotchSilhouetteTiming.collapseUnmountDelay(speed: notchAnimationSpeed)
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
                }
            }
            .onChange(of: showIdleIndicator) { _, showing in
                if !showing {
                    hoverTimer?.invalidate()
                    hoverTimer = nil
                    if idleHovered {
                        idleHovered = false
                    }
                }
            }
            .onChange(of: expandedPanelWidthSetting) { _, _ in
                syncIslandMetricsToAppState()
            }
            .onChange(of: collapsedWidthScale) { _, _ in
                syncIslandMetricsToAppState()
            }
            .onChange(of: rightWingWidth) { _, _ in
                syncIslandMetricsToAppState()
            }
            .onChange(of: panelMaterialModeRaw) { _, _ in
                syncIslandMetricsToAppState(animated: false)
            }
            .offset(y: curtainOffset)
            .opacity(curtainOpacity)
            .onChange(of: showToolStatus) { _, newValue in
                // Phase 1: entire bar slides up and fades out
                withAnimation(.easeIn(duration: 0.2)) {
                    curtainOffset = -notchHeight
                    curtainOpacity = 0
                }
                // Phase 2: switch width while hidden
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    displayedToolStatus = newValue
                }
                // Phase 3: entire bar slides back down
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    withAnimation(.easeOut(duration: 0.25)) {
                        curtainOffset = 0
                        curtainOpacity = 1
                    }
                }
            }
            .scaleEffect((!usesStageMask && shouldShowPrehover) ? NotchHoverInteraction.prehoverScale : 1, anchor: .top)
            .contentShape(Rectangle())
            .onHover { hovering in
                // Active session hover expand/collapse is handled by PanelWindowController's
                // coordinate-based AppKit pointer dwell monitor (immune to focus shifts and
                // programmatic collapse). Keep SwiftUI .onHover only for the 0-session idle pill.
                guard showIdleIndicator else {
                    hoverTimer?.invalidate()
                    hoverTimer = nil
                    if idleHovered { idleHovered = false }
                    return
                }
                if hovering {
                    hoverTimer?.invalidate()
                    hoverTimer = nil
                    withAnimation(NotchAnimation.micro) { idleHovered = true }
                } else {
                    hoverTimer?.invalidate()
                    hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in
                        Task { @MainActor in
                            hoverTimer = nil
                            withAnimation(NotchAnimation.micro) { idleHovered = false }
                        }
                    }
                }
            }
            // Symmetrically centered on the hardware notch (only quota chip shifts if enabled).
            .offset(x: quotaReserve.shift)

            Spacer()
                .allowsHitTesting(false)
        }
        // minHeight 0: the frame is the window's height even when the content
        // runs taller (without it the frame grows with its content), so the
        // measurement below is the window, and any overflow runs off the
        // bottom instead of pushing the notch bar off the top.
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        // The hosting view fills the panel window, whose height is already
        // clamped to the screen.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardSpace.recordWindowHeight($0) }
        .environment(cardSpace)
        // The expanded header's grouping tabs: the physical notch, not the
        // widened island, is what they must stay clear of.
        .environment(\.sessionGroupingTabsRoom, SessionGroupingTabsLayout.room(
            panelWidth: panelWidth, notchWidth: notchW, hasNotch: hasNotch
        ))
        .environment(\.notchGlassSurface, panelMaterialMode.isGlassSurface)
        // When GPU Core Animation stage (`NotchSilhouetteStageView`) drives the
        // 120 Hz expand/collapse silhouette, never run a second fighting SwiftUI
        // spring on the root VStack (that double-animated inner frames and caused
        // horizontal left-slide jitter on pop-out).
        .animation(
            usesStageMask ? nil : (shouldShowExpanded ? NotchAnimation.open : NotchAnimation.close),
            value: shouldShowExpanded
        )
    }
}


/// Isolated fallback backdrop view for non-stage renders (`UIGalleryHarness` / tests)
/// so live `PanelWindowController` mode never invalidates `NotchPanelView` on opacity drags.
private struct NonStageIslandBackdrop: View {
    let islandShape: NotchPanelShape
    let shouldShowExpanded: Bool
    let panelMaterialMode: PanelMaterialMode
    let bottomRadius: CGFloat
    @AppStorage(SettingsKey.panelOpacity) private var panelOpacity = SettingsDefaults.panelOpacity

    var body: some View {
        ZStack {
            if shouldShowExpanded && panelMaterialMode == .liquidGlass {
                NotchLiquidGlassView(
                    opacity: PanelOpacity.clamped(panelOpacity),
                    cornerRadius: bottomRadius
                )
                .clipShape(islandShape)
            } else if shouldShowExpanded && panelMaterialMode == .vibrancy {
                let a = PanelSurfaceTuning.vibrancyScrimAlphas(opacity: panelOpacity)
                NotchVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                    .overlay(
                        LinearGradient(
                            colors: [
                                Color.black.opacity(Double(a.top)),
                                Color.black.opacity(Double(a.mid)),
                                Color.black.opacity(Double(a.bottom)),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .clipShape(islandShape)
            } else {
                islandShape.fill(.black)
            }
            islandShape.stroke(
                .white.opacity(
                    shouldShowExpanded
                        ? (panelMaterialMode == .liquidGlass ? 0.24 : (panelMaterialMode == .vibrancy ? 0.16 : 0.08))
                        : 0
                ),
                lineWidth: panelMaterialMode == .liquidGlass ? 0.9 : 0.75
            )
        }
    }
}

// MARK: - Multi-agent compact bar badges

struct CompactAgentBadge: Equatable, Identifiable {
    let source: String
    let status: AgentStatus
    let lastActivity: Date
    var id: String { source }
}

enum CompactAgentBadges {
    static func entries(from sessions: [String: SessionSnapshot], maxCount: Int = 3) -> [CompactAgentBadge] {
        guard maxCount > 0, !sessions.isEmpty else { return [] }
        var bestBySource: [String: CompactAgentBadge] = [:]
        for session in sessions.values {
            let raw = session.mascotSource.trimmingCharacters(in: .whitespacesAndNewlines)
            let source = raw.isEmpty ? "claude" : raw
            let candidate = CompactAgentBadge(
                source: source,
                status: session.status,
                lastActivity: session.lastActivity
            )
            if let existing = bestBySource[source] {
                let cp = CompactBarRotation.statusPriority(candidate.status)
                let ep = CompactBarRotation.statusPriority(existing.status)
                if cp > ep || (cp == ep && candidate.lastActivity > existing.lastActivity) {
                    bestBySource[source] = candidate
                }
            } else {
                bestBySource[source] = candidate
            }
        }
        return bestBySource.values
            .sorted { a, b in
                let pa = CompactBarRotation.statusPriority(a.status)
                let pb = CompactBarRotation.statusPriority(b.status)
                if pa != pb { return pa > pb }
                if a.lastActivity != b.lastActivity { return a.lastActivity > b.lastActivity }
                return a.source < b.source
            }
            .prefix(maxCount)
            .map { $0 }
    }
}

// MARK: - Compact Wings (notch-level, 32px height)

/// Left side: pixel character + status info
private struct CompactLeftWing: View {
    var appState: AppState
    let expanded: Bool
    let mascotSize: CGFloat
    let hasNotch: Bool
    let showToolStatus: Bool
    var compactAgentEntries: [CompactAgentBadge] = []
    @AppStorage(SettingsKey.sessionGroupingMode) private var groupingMode = SettingsDefaults.sessionGroupingMode
    // Bound via @AppStorage so flipping the default mascot in Settings rerenders this view
    // even when AppState.primarySource wasn't recomputed (no session mutations in flight).
    @AppStorage(SettingsKey.defaultSource) private var settingsDefaultSource = SettingsDefaults.defaultSource
    @AppStorage(SettingsKey.showClaudeQuota) private var showClaudeQuota = SettingsDefaults.showClaudeQuota
    @AppStorage(SettingsKey.claudeQuotaChip) private var claudeQuotaChip = SettingsDefaults.claudeQuotaChip
    @AppStorage(SettingsKey.interfaceStyle) private var interfaceStyleRaw = SettingsDefaults.interfaceStyle
    private var isMinimalStyle: Bool { InterfaceStyle(storedValue: interfaceStyleRaw).isMinimal }

    private var displaySession: SessionSnapshot? {
        guard let sid = appState.primaryDisplaySessionId else { return nil }
        return appState.sessions[sid]
    }
    private var displaySource: String {
        // Honor user's configured default mascot whenever nothing is actively
        // happening. Covers no-session and all-idle equally (#149) — without
        // this, an idle session's source overrides the user preference.
        if displayStatus == .idle { return settingsDefaultSource }
        // Prefer mascotSource so a Cursor/Codex session with empty hook source
        // still resolves via termBundleId instead of falling through to Clawd.
        if let s = displaySession {
            let resolved = s.mascotSource
            if !resolved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return resolved
            }
        }
        return appState.primarySource
    }
    private var displayStatus: AgentStatus { displaySession?.effectiveDisplayStatus ?? .idle }

    var body: some View {
        HStack(spacing: 6) {
            if expanded {
                if appState.surface == .sessionList {
                    if !isMinimalStyle {
                        ExpandedHeaderFilterStrip(appState: appState)
                            .padding(.leading, 4)
                    } else {
                        ExpandedMinimalHeaderSummary(appState: appState)
                            .padding(.leading, 8)
                    }
                } else if !isMinimalStyle {
                    AppLogoView(size: 22, showBackground: false)
                        .padding(.leading, 4)
                }
            } else {
                // Minimalist single mascot on the left — locked to the #1 top
                // main conversation (pinned or newest created).
                MascotView(source: displaySource, status: displayStatus, size: mascotSize, toolName: displaySession?.currentTool)
                    .id(displaySource)
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.2), value: displaySource)

                if !isMinimalStyle,
                   let limit = QuotaChip.limit(appState: appState, enabled: showClaudeQuota, modeRaw: claudeQuotaChip),
                   let snapshot = appState.claudeQuota.snapshot {
                    // Plan-limit chip beside the mascot when Claude quota chip is enabled.
                    QuotaChip(
                        limit: limit,
                        snapshot: snapshot,
                        stale: appState.claudeQuota.lastError != nil,
                        showsPace: QuotaChip.paceFits(mascotSize: mascotSize)
                    )
                        .fixedSize()
                        .background(GeometryReader { geo in
                            Color.clear.preference(key: QuotaChipWidthKey.self, value: geo.size.width)
                        })
                        .transition(.opacity)
                }
            }
        }
        .padding(.leading, 6)
        .clipped()
    }
    private func compactStatusDotColor(_ status: AgentStatus) -> Color {
        switch status {
        case .waitingApproval, .waitingQuestion:
            return Color(red: 1.0, green: 0.65, blue: 0.2)
        case .running, .processing:
            return Color(red: 0.3, green: 0.9, blue: 0.45)
        case .idle:
            return .white.opacity(0.35)
        }
    }
}

/// Concise left-side status summary for the expanded minimal header (`2 运行中 · 1 未读`).
private struct ExpandedMinimalHeaderSummary: View {
    var appState: AppState
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let isZh = l10n.effectiveLanguage.hasPrefix("zh")
        let active = appState.hubActiveSessionCount
        let unread = appState.unreadSessionCount
        var parts: [String] = []
        if active > 0 {
            parts.append(isZh ? "\(active) 运行中" : "\(active) active")
        }
        if unread > 0 {
            parts.append(isZh ? "\(unread) 未读" : "\(unread) unread")
        }
        let text = parts.isEmpty ? "Orim Island" : parts.joined(separator: " · ")
        return Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(parts.isEmpty ? 0.42 : 0.68))
            .lineLimit(1)
    }
}

/// Sleek top-notch filter pills (`全部 / 未读 / 运行中 / 置顶`) placed cleanly to
/// the left of the physical MacBook camera notch when the Session Hub is open,
/// saving a full row of vertical chrome.
private struct ExpandedHeaderFilterStrip: View {
    var appState: AppState
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.notchGlassSurface) private var isGlass
    @AppStorage(SettingsKey.interfaceStyle) private var interfaceStyleRaw = SettingsDefaults.interfaceStyle
    private var isMinimalStyle: Bool { InterfaceStyle(storedValue: interfaceStyleRaw).isMinimal }

    private func label(for item: SessionHubFilter) -> String {
        switch item {
        case .all: return l10n["hub_filter_all"]
        case .unread: return l10n["hub_filter_unread"]
        case .active: return l10n["hub_filter_active"]
        case .pinned: return l10n["hub_filter_pinned"]
        }
    }

    private func count(for item: SessionHubFilter) -> Int {
        switch item {
        case .all:
            return appState.hubShowArchived
                ? appState.sessions.count
                : max(0, appState.sessions.count - appState.archivedSessionCount)
        case .unread: return appState.unreadSessionCount
        case .active: return appState.hubActiveSessionCount
        case .pinned: return appState.pinnedSessionCount
        }
    }

    private func dotColor(for item: SessionHubFilter) -> Color? {
        switch item {
        case .unread: return appState.unreadSessionCount > 0 ? Color(red: 0.28, green: 0.80, blue: 1.0) : nil
        case .active: return appState.hubActiveSessionCount > 0 ? Color(red: 0.36, green: 0.94, blue: 0.56) : nil
        case .all, .pinned: return nil
        }
    }

    var body: some View {
        HStack(spacing: isMinimalStyle ? 1 : 3) {
            ForEach(SessionHubFilter.allCases) { item in
                let isSelected = appState.hubFilter == item
                let cnt = count(for: item)
                Button {
                    withAnimation(NotchAnimation.micro) {
                        appState.hubFilter = item
                    }
                } label: {
                    HStack(spacing: 3) {
                        if let dot = dotColor(for: item) {
                            Circle()
                                .fill(dot)
                                .frame(width: 4.5, height: 4.5)
                        }
                        Text(label(for: item))
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .white.opacity(0.96) : .white.opacity(isGlass ? 0.62 : 0.50))
                            .lineLimit(1)
                        if cnt > 0 && (!isMinimalStyle || isSelected || item == .unread || item == .active) {
                            Text("\(cnt)")
                                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? .white.opacity(0.76) : .white.opacity(isGlass ? 0.48 : 0.36))
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, isMinimalStyle ? 7 : 6.5)
                    .padding(.vertical, 3)
                    .background(
                        Group {
                            if isSelected {
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(isGlass ? 0.16 : 0.13))
                            } else if !isMinimalStyle {
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(isGlass ? 0.05 : 0.03))
                            }
                        }
                    )
                    .overlay {
                        if !isMinimalStyle && isSelected {
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                        }
                    }
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
        }
        .padding(isMinimalStyle ? 2 : 0)
        .background {
            if isMinimalStyle {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(isGlass ? 0.06 : 0.04))
            }
        }
    }
}

/// The expanded header's session grouping tabs.
struct SessionGroupingTab {
    /// SettingsKey.sessionGroupingMode value.
    let tag: String
    /// Drawn in the 5×7 pixel font, which has Latin capitals only — so the
    /// tabs read the same in every language; the tooltip names them.
    let pixelLabel: String
    /// For a header too narrow for the words (SessionGroupingTabsLayout).
    let shortPixelLabel: String
    /// L10n key of the spelled-out name (tooltip, VoiceOver).
    let nameKey: String

    static let all = [
        SessionGroupingTab(tag: "all", pixelLabel: "ALL", shortPixelLabel: "ALL", nameKey: "group_all"),
        SessionGroupingTab(tag: "status", pixelLabel: "STATUS", shortPixelLabel: "STA", nameKey: "group_status"),
        SessionGroupingTab(tag: "cli", pixelLabel: "AGENT", shortPixelLabel: "AGT", nameKey: "group_cli"),
    ]
}

/// Size of the grouping tabs, and when the header is too narrow for them.
///
/// The expanded header sits in the menu bar: on a notched screen its left
/// wing ends where the notch begins, and the spelled-out tabs (≈40pt wider
/// than the old ALL / STA / CLI) fit beside a notch of up to 200pt on the
/// narrowest (580pt) panel — MacBook notches are ≈185pt. Past that they fall
/// back to three-letter labels rather than run under the notch.
enum SessionGroupingTabsLayout {
    static let pixelSize: CGFloat = 1.3
    static let horizontalPadding: CGFloat = 5
    static let spacing: CGFloat = 1
    /// The drawn strip, and the taller hit target each tab gets around it.
    static let stripHeight: CGFloat = 17
    static let hitHeight: CGFloat = 24

    /// What the expanded header's left wing puts before the tabs: its leading
    /// padding, the 36pt logo and the spacing after it (CompactLeftWing).
    static let leadingChrome: CGFloat = 6 + 36 + 6
    /// Clearance kept between the tabs and the notch.
    static let notchGap: CGFloat = 4

    /// PixelText's width for `text`: 5 dots and a gap per glyph, no trailing gap.
    static func labelWidth(_ text: String, pixelSize: CGFloat = pixelSize) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return CGFloat(text.count) * 6 * pixelSize - pixelSize
    }

    /// Width of the whole tab strip.
    static func width(short: Bool) -> CGFloat {
        let tabs = SessionGroupingTab.all
        let labels = tabs.reduce(CGFloat(0)) { $0 + labelWidth(short ? $1.shortPixelLabel : $1.pixelLabel) }
        return labels + CGFloat(tabs.count) * horizontalPadding * 2 + CGFloat(tabs.count - 1) * spacing
    }

    /// Room the expanded header leaves the tabs. On a notched screen that is
    /// the wing beside the notch; elsewhere the left half of the panel (the
    /// right half holds the buttons).
    static func room(panelWidth: CGFloat, notchWidth: CGFloat, hasNotch: Bool) -> CGFloat {
        let wing = hasNotch ? (panelWidth - notchWidth) / 2 : panelWidth / 2
        return wing - leadingChrome - notchGap
    }

    static func usesShortLabels(room: CGFloat) -> Bool {
        width(short: false) > room
    }
}

private struct SessionGroupingTabsRoomKey: EnvironmentKey {
    static let defaultValue: CGFloat = .infinity
}

private struct NotchGlassSurfaceKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

extension EnvironmentValues {
    /// Width the expanded header leaves the grouping tabs
    /// (SessionGroupingTabsLayout.room), set by NotchPanelView.
    var sessionGroupingTabsRoom: CGFloat {
        get { self[SessionGroupingTabsRoomKey.self] }
        set { self[SessionGroupingTabsRoomKey.self] = newValue }
    }

    /// True when the expanded panel renders a translucent glass surface (`.vibrancy` or `.liquidGlass`).
    var notchGlassSurface: Bool {
        get { self[NotchGlassSurfaceKey.self] }
        set { self[NotchGlassSurfaceKey.self] = newValue }
    }
}

private enum NotchGlassStyleTokens {
    static let pillSelectedBorder = LinearGradient(
        colors: [.white.opacity(0.34), .white.opacity(0.12)],
        startPoint: .top,
        endPoint: .bottom
    )
    static let pillIdleBorder = LinearGradient(
        colors: [.white.opacity(0.16), .white.opacity(0.05)],
        startPoint: .top,
        endPoint: .bottom
    )
    static let plainSelectedBorder = LinearGradient(
        colors: [.white.opacity(0.16), .white.opacity(0.16)],
        startPoint: .top,
        endPoint: .bottom
    )
    static let plainIdleBorder = LinearGradient(
        colors: [.white.opacity(0.05), .white.opacity(0.05)],
        startPoint: .top,
        endPoint: .bottom
    )
    static let iconHoverBorder = LinearGradient(
        colors: [.white.opacity(0.32), .white.opacity(0.05)],
        startPoint: .top,
        endPoint: .bottom
    )
    static let iconIdleBorder = LinearGradient(
        colors: [.white.opacity(0.18), .white.opacity(0.05)],
        startPoint: .top,
        endPoint: .bottom
    )
    static let cardHoverBorder = LinearGradient(
        colors: [.white.opacity(0.26), .white.opacity(0.08)],
        startPoint: .top,
        endPoint: .bottom
    )
    static let cardIdleBorder = LinearGradient(
        colors: [.white.opacity(0.15), .white.opacity(0.04)],
        startPoint: .top,
        endPoint: .bottom
    )
}

/// Right side: project name + session count (detailed) or just count (simple)
private struct CompactRightWing: View {
    var appState: AppState
    let expanded: Bool
    let hasNotch: Bool
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.soundEnabled) private var soundEnabled = SettingsDefaults.soundEnabled
    @AppStorage(SettingsKey.showToolStatus) private var showToolStatus = SettingsDefaults.showToolStatus
    @AppStorage(SettingsKey.quietHoursEnabled) private var quietHoursEnabled = SettingsDefaults.quietHoursEnabled
    @AppStorage(SettingsKey.quietHoursStart) private var quietHoursStart = SettingsDefaults.quietHoursStart
    @AppStorage(SettingsKey.quietHoursEnd) private var quietHoursEnd = SettingsDefaults.quietHoursEnd
    @AppStorage(SettingsKey.showUnreadBadge) private var showUnreadBadge = SettingsDefaults.showUnreadBadge
    @AppStorage(SettingsKey.interfaceStyle) private var interfaceStyleRaw = SettingsDefaults.interfaceStyle
    private var isMinimalStyle: Bool { InterfaceStyle(storedValue: interfaceStyleRaw).isMinimal }
    /// Holds fast tool verbs (e.g. 20ms `read_file`/`edit_file`) for at least 0.6s
    /// so the user can actually see `阅读中` / `编辑中` glide on the right wing
    /// instead of flashing invisibly back to `思考中`.
    @State private var lingeredTool: String?
    @State private var toolLingerWork: DispatchWorkItem?

    /// Re-evaluated on every re-render; the compact bar redraws often enough
    /// that the moon appears/disappears close to the window edges.
    private var inQuietHours: Bool {
        guard soundEnabled, quietHoursEnabled else { return false }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return SoundManager.isInQuietHours(
            minutesSinceMidnight: (c.hour ?? 0) * 60 + (c.minute ?? 0),
            start: quietHoursStart,
            end: quietHoursEnd
        )
    }

    private var displaySessionId: String? {
        appState.primaryDisplaySessionId
    }
    private var projectName: String? {
        guard let sid = displaySessionId, let cwd = appState.sessions[sid]?.cwd, !cwd.isEmpty else { return nil }
        return (cwd as NSString).lastPathComponent
    }

    private var displaySession: SessionSnapshot? {
        guard let sid = displaySessionId else { return nil }
        return appState.sessions[sid]
    }
    private var displayStatus: AgentStatus {
        displaySession?.effectiveDisplayStatus ?? appState.status
    }
    private var isDelegatingToSubagents: Bool {
        displaySession?.status == .idle && (displaySession?.hasActiveSubagents == true)
    }
    private var liveToolName: String? {
        guard showToolStatus, displayStatus == .running || displayStatus == .processing else { return nil }
        let raw = displaySession?.currentTool?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (raw?.isEmpty == false) ? raw : nil
    }
    private var effectiveToolName: String? {
        liveToolName ?? lingeredTool
    }
    private var hasLiveStreamingOutput: Bool {
        !(displaySession?.liveCodexOutput?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }
    private var isDisplaySessionCompacting: Bool {
        guard displayStatus != .idle, let sid = displaySessionId else { return false }
        return appState.compactionElapsedText(forSession: sid) != nil
    }
    private var compactWorkingText: String? {
        let compacting = isDisplaySessionCompacting
        guard displayStatus != .idle, compacting || displayStatus == .running || displayStatus == .processing else { return nil }
        if !compacting && isDelegatingToSubagents {
            return ToolNameDisplay.localizedActivityVerb(
                tool: "Delegating",
                status: displayStatus,
                hasLiveOutput: false,
                isCompacting: false,
                l10n: l10n
            )
        }
        return ToolNameDisplay.localizedActivityVerb(
            tool: effectiveToolName,
            status: displayStatus,
            hasLiveOutput: hasLiveStreamingOutput,
            isCompacting: compacting,
            l10n: l10n
        )
    }
    private var compactWorkingColor: Color {
        if isDisplaySessionCompacting {
            return Color(red: 0.74, green: 0.54, blue: 1.0)
        }
        if isDelegatingToSubagents {
            return Color(red: 0.42, green: 0.94, blue: 0.56)
        }
        if let tool = effectiveToolName, !tool.isEmpty {
            return toolStatusColor(tool)
        }
        return Color(red: 0.42, green: 0.94, blue: 0.56)
    }
    private var hasUnreadDot: Bool {
        (showUnreadBadge && appState.unreadSessionCount > 0) || appState.glanceCompletionActive
    }
    /// Hides verbose activity verb text when Minimal style is enabled or when
    /// a notched display's right side is crowded by third-party menu bar icons.
    private var shouldShowCompactWorkingText: Bool {
        guard !isMinimalStyle, compactWorkingText != nil else { return false }
        guard hasNotch, let maxW = appState.notchedRightWingMaxWidth else { return true }
        let hasWaitingIcon = appState.hiddenPendingQuestionSessionId != nil
            || appState.followUps.hintActive
            || appState.status == .waitingApproval
            || appState.status == .waitingQuestion
        let needed: CGFloat = (hasUnreadDot ? 72 : 58)
            + (hasWaitingIcon ? 16 : 0)
            + (inQuietHours ? 14 : 0)
        return maxW >= needed
    }

    var body: some View {
        HStack(spacing: 6) {
            if expanded {
                ExpandedHeaderControls(appState: appState, soundEnabled: $soundEnabled)
            } else {
                // Quiet hours active — explains why event sounds are silent.
                if inQuietHours && !isMinimalStyle {
                    Image(systemName: "moon.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white.opacity(0.5))
                        .help(l10n["quiet_hours"])
                }

                // Minimalist right wing (priority order):
                // 1) Waiting question / approval badge
                // 2) Active working/thinking label for the latest priority conversation
                // 3) Simple glowing green dot when unread/finished
                if appState.hiddenPendingQuestionSessionId != nil {
                    Image(systemName: "questionmark.bubble.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color(red: 1.0, green: 0.7, blue: 0.28))
                        .modifier(WaitingBadgePulse())
                        .symbolEffect(.bounce, value: appState.followUps.hintPulse)
                        .help(l10n["question_waiting_hint"])
                } else if appState.followUps.hintActive {
                    Image(systemName: "bell.badge.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color(red: 1.0, green: 0.7, blue: 0.28))
                        .symbolEffect(.bounce, value: appState.followUps.hintPulse)
                        .help(l10n["follow_up_hint"])
                } else if appState.status == .waitingApproval || appState.status == .waitingQuestion {
                    Image(systemName: "bell.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color(red: 1.0, green: 0.7, blue: 0.28))
                        .modifier(WaitingBadgePulse())
                }

                if shouldShowCompactWorkingText, let workingLabel = compactWorkingText {
                    SlidingActivityStatusLabel(
                        text: workingLabel,
                        color: compactWorkingColor
                    )
                }

                // Clean status dot: glowing green for unread/newly completed replies,
                // or tinted activity dot when working text is hidden (Minimal style
                // or crowded notched menu bar) so live activity stays visible.
                if hasUnreadDot || (!shouldShowCompactWorkingText && compactWorkingText != nil) {
                    let dotColor = hasUnreadDot
                        ? Color(red: 0.34, green: 0.96, blue: 0.50)
                        : compactWorkingColor
                    ZStack {
                        Circle()
                            .fill(dotColor.opacity(0.26))
                            .frame(width: 11, height: 11)
                        Circle()
                            .fill(dotColor)
                            .frame(width: 6.5, height: 6.5)
                    }
                }
            }
        }
        .padding(.trailing, 6)
        // Its natural width, reported so the collapsed bar can make room for
        // it clear of the notch (CompactRightWingLayout).
        .fixedSize(horizontal: true, vertical: false)
        .background(GeometryReader { geo in
            Color.clear.preference(key: CompactRightWingWidthKey.self, value: expanded ? 0 : geo.size.width)
        })
        .onChange(of: liveToolName) { _, newTool in
            toolLingerWork?.cancel()
            toolLingerWork = nil
            if let newTool {
                lingeredTool = newTool
            } else if lingeredTool != nil {
                let work = DispatchWorkItem {
                    lingeredTool = nil
                }
                toolLingerWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
            }
        }
        .onChange(of: displayStatus) { _, newStatus in
            if newStatus != .running && newStatus != .processing {
                toolLingerWork?.cancel()
                toolLingerWork = nil
                lingeredTool = nil
            }
        }
        .onChange(of: displaySessionId) { _, _ in
            toolLingerWork?.cancel()
            toolLingerWork = nil
            lingeredTool = liveToolName
        }
        .onDisappear {
            toolLingerWork?.cancel()
            toolLingerWork = nil
        }
    }
}

/// Localized status label for the collapsed island's right wing with a pure
/// GPU Core Animation left-to-right light-band shimmer sweep (`CAGradientLayer`
/// `locations` animation — 120 Hz silky smooth on WindowServer GPU with 0% CPU
/// and zero SwiftUI layout ticks!).
private struct SlidingActivityStatusLabel: View {
    let text: String
    let color: Color
    @ObservedObject private var animationGate = MascotAnimationGate.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 2

        ZStack(alignment: .trailing) {
            GPUShimmerTextView(
                text: text,
                nsColor: NSColor(color),
                font: font,
                animate: animationGate.animationsActive && !reduceMotion
            )
            .frame(width: max(28, textWidth), height: 16)
            .id(text)
            .transition(
                reduceMotion
                    ? .opacity
                    : .asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)
                    )
            )
        }
        .frame(height: 16, alignment: .trailing)
        .clipped()
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.86), value: text)
    }
}

/// Zero-CPU GPU Core Animation horizontal shimmer sweep over a text glyph mask.
private struct GPUShimmerTextView: NSViewRepresentable {
    let text: String
    let nsColor: NSColor
    let font: NSFont
    let animate: Bool
    var alignment: CATextLayerAlignmentMode = .right
    var baseAlpha: CGFloat = 0.55
    var midAlpha: CGFloat = 0.82
    var peakAlpha: CGFloat = 0.98
    var duration: CFTimeInterval = 2.0

    func makeNSView(context: Context) -> GPUShimmerHostNSView {
        let view = GPUShimmerHostNSView()
        view.configure(
            text: text,
            color: nsColor,
            font: font,
            animate: animate,
            alignment: alignment,
            baseAlpha: baseAlpha,
            midAlpha: midAlpha,
            peakAlpha: peakAlpha,
            duration: duration
        )
        return view
    }

    func updateNSView(_ nsView: GPUShimmerHostNSView, context: Context) {
        nsView.configure(
            text: text,
            color: nsColor,
            font: font,
            animate: animate,
            alignment: alignment,
            baseAlpha: baseAlpha,
            midAlpha: midAlpha,
            peakAlpha: peakAlpha,
            duration: duration
        )
    }

    static func dismantleNSView(_ nsView: GPUShimmerHostNSView, coordinator: ()) {
        nsView.stopShimmer()
    }
}

private final class GPUShimmerHostNSView: NSView {
    private let gradientLayer = CAGradientLayer()
    private let textMaskLayer = CATextLayer()
    private var lastText = ""
    private var lastFont: NSFont?
    private var lastColor: NSColor?
    private var lastAlignment: CATextLayerAlignmentMode?
    private var lastBaseAlpha: CGFloat = -1
    private var lastMidAlpha: CGFloat = -1
    private var lastPeakAlpha: CGFloat = -1
    private var lastDuration: CFTimeInterval = -1
    private var lastAnimated: Bool?
    private var wantsAnimation = false
    private var shimmerDuration: CFTimeInterval = 2.0

    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        gradientLayer.startPoint = CGPoint(x: 0, y: 0.5)
        gradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
        textMaskLayer.alignmentMode = .right
        textMaskLayer.isWrapped = false
        textMaskLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        gradientLayer.mask = textMaskLayer
        layer?.addSublayer(gradientLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            ensureShimmerAnimationIfNeeded()
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        textMaskLayer.contentsScale = scale
        gradientLayer.frame = bounds
        let font = lastFont ?? NSFont.systemFont(ofSize: 11)
        let textH = ceil(font.ascender - font.descender) + 2
        textMaskLayer.frame = CGRect(x: 0, y: (bounds.height - textH) / 2 - 1, width: bounds.width, height: textH)
        CATransaction.commit()
        ensureShimmerAnimationIfNeeded()
    }

    private func adaptiveShimmerFrameRateRange() -> CAFrameRateRange {
        let screenFPS = Float(FrameTicker.clampedRefreshRate(
            window?.screen?.maximumFramesPerSecond ?? FrameTicker.shared.targetRefreshRate
        ))
        let maxFPS = min(60, screenFPS)
        return CAFrameRateRange(minimum: 30, maximum: maxFPS, preferred: maxFPS)
    }

    private func ensureShimmerAnimationIfNeeded() {
        guard wantsAnimation, window != nil else { return }
        if gradientLayer.animation(forKey: "shimmerSweep") == nil {
            let anim = CABasicAnimation(keyPath: "locations")
            anim.fromValue = [-0.8, -0.55, -0.35, -0.20, -0.05, 0.15, 0.4]
            anim.toValue = [0.6, 0.85, 1.05, 1.20, 1.35, 1.55, 1.8]
            anim.duration = shimmerDuration
            anim.repeatCount = .infinity
            anim.isRemovedOnCompletion = false
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            anim.preferredFrameRateRange = adaptiveShimmerFrameRateRange()
            gradientLayer.locations = [0.0, 0.25, 0.42, 0.50, 0.58, 0.75, 1.0]
            gradientLayer.add(anim, forKey: "shimmerSweep")
        }
    }

    func stopShimmer() {
        wantsAnimation = false
        lastAnimated = false
        gradientLayer.removeAnimation(forKey: "shimmerSweep")
    }

    func configure(
        text: String,
        color: NSColor,
        font: NSFont,
        animate: Bool,
        alignment: CATextLayerAlignmentMode = .right,
        baseAlpha: CGFloat = 0.55,
        midAlpha: CGFloat = 0.82,
        peakAlpha: CGFloat = 0.98,
        duration: CFTimeInterval = 2.0
    ) {
        let appearanceChanged = lastText != text
            || lastFont != font
            || lastColor != color
            || lastAlignment != alignment
            || abs(lastBaseAlpha - baseAlpha) > 0.001
            || abs(lastMidAlpha - midAlpha) > 0.001
            || abs(lastPeakAlpha - peakAlpha) > 0.001
            || abs(lastDuration - duration) > 0.001
            || lastAnimated != animate
        guard appearanceChanged else { return }

        let durationChanged = abs(lastDuration - duration) > 0.001
        shimmerDuration = duration
        lastColor = color
        lastBaseAlpha = baseAlpha
        lastMidAlpha = midAlpha
        lastPeakAlpha = peakAlpha
        lastDuration = duration
        lastAnimated = animate

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if text != lastText {
            lastText = text
            textMaskLayer.string = text
        }
        if lastFont != font {
            lastFont = font
            textMaskLayer.font = font
            textMaskLayer.fontSize = font.pointSize
            needsLayout = true
        }
        if lastAlignment != alignment {
            lastAlignment = alignment
            textMaskLayer.alignmentMode = alignment
        }
        if animate {
            let base = color.withAlphaComponent(baseAlpha).cgColor
            let mid = NSColor.white.withAlphaComponent(midAlpha).cgColor
            let peak = NSColor.white.withAlphaComponent(peakAlpha).cgColor
            gradientLayer.colors = [base, base, mid, peak, mid, base, base]
        } else {
            let staticColor = color.withAlphaComponent(max(baseAlpha, 0.80)).cgColor
            gradientLayer.colors = [staticColor, staticColor]
            gradientLayer.locations = [0, 1]
        }
        CATransaction.commit()

        if animate {
            wantsAnimation = true
            if durationChanged {
                gradientLayer.removeAnimation(forKey: "shimmerSweep")
            }
            ensureShimmerAnimationIfNeeded()
        } else {
            wantsAnimation = false
            gradientLayer.removeAnimation(forKey: "shimmerSweep")
        }
    }
}

/// The pulse on a waiting badge, for as long as an approval or a question
/// waits behind the collapsed bar. It runs on the island's clock (FrameClock):
/// `symbolEffect(.pulse, options: .repeating)` updated on every display frame
/// and laid the island out each time. With Reduce Motion, or while the
/// island's animations are held, the badge holds still (a one-off follow-up
/// bounce still marks a reminder).
private struct WaitingBadgePulse: ViewModifier {
    @ObservedObject private var animationGate = MascotAnimationGate.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if animationGate.animationsActive && !reduceMotion {
            FrameClock(interval: 0.10) { now in
                content.opacity(0.45 + 0.55 * MascotMotion.glowPulse(now))
            }
        } else {
            content
        }
    }
}

// MARK: - Tool Status Helpers

/// Accent color for each tool category — shared between notch and non-notch views
private func toolStatusColor(_ tool: String) -> Color {
    switch tool.lowercased() {
    case "bash", "running command": return Color(red: 0.4, green: 1.0, blue: 0.5)
    case "edit", "write", "editing": return Color(red: 0.5, green: 0.7, blue: 1.0)
    case "read", "reading": return Color(red: 0.9, green: 0.8, blue: 0.4)
    case "grep", "glob", "searching", "calling mcp": return Color(red: 0.8, green: 0.6, blue: 1.0)
    case "agent", "delegating": return Color(red: 1.0, green: 0.6, blue: 0.4)
    case "compacting": return Color(red: 0.4, green: 0.85, blue: 0.9)
    default: return .white.opacity(0.7)
    }
}

enum SessionLiveOutputDisplay {
    static func summary(for session: SessionSnapshot?, maxCharacters: Int = 160) -> String? {
        guard maxCharacters > 0,
              let session,
              session.status != .idle,
              SessionSnapshot.normalizedSupportedSource(session.source) == "codex",
              let liveOutput = session.liveCodexOutput else { return nil }

        // Streamed replies are Markdown; flatten it so the one-line bar shows
        // words, not `##`, `**` or table pipes. Cached: the bar re-renders
        // far more often than the output changes.
        let flattened = ChatMessageTextFormatter.markdownPreview(liveOutput, singleLine: true)
        let normalized = String(flattened.characters)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !normalized.isEmpty else { return nil }
        guard normalized.count > maxCharacters else { return normalized }
        if maxCharacters == 1 { return "\u{2026}" }
        return String(normalized.prefix(maxCharacters - 1)) + "\u{2026}"
    }
}

// MARK: - Compact Tool Status (non-notch center area)

/// What the collapsed bar's centre leads with: the project folder, or the
/// session title when "Show project name" is off. Capped in width — an
/// AI-generated title runs to dozens of characters and would otherwise push
/// the tool and its description out of the bar. A short label still hugs its
/// text.
struct CompactContextLabel: View {
    let text: String

    static let fontSize: CGFloat = 11
    static let maxWidth: CGFloat = 120

    /// The label's widest extent: its text's width, up to `maxWidth`.
    static func width(for text: String) -> CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .medium)
        // A point of slack: Text truncates a label measured to the exact width.
        let ideal = (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 1
        return min(ideal, maxWidth)
    }

    var body: some View {
        Text(text)
            .font(.system(size: Self.fontSize, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.8))
            .lineLimit(1)
            .truncationMode(.tail)
            // minWidth 0 keeps it shrinkable when the bar is narrower still.
            .frame(minWidth: 0, maxWidth: Self.width(for: text), alignment: .leading)
    }
}

/// Shows the current tool activity in the center of the bar on non-notch screens.
/// Keeps the last tool visible for a short linger period to avoid flashing.
private struct CompactToolStatus: View {
    var appState: AppState

    /// Single source of truth: all fields derive from the #1 top main conversation.
    private var displaySessionId: String? {
        appState.primaryDisplaySessionId
    }
    private var displaySession: SessionSnapshot? {
        guard let sid = displaySessionId else { return nil }
        return appState.sessions[sid]
    }
    private var liveTool: String? { displaySession?.currentTool }
    private var liveDesc: String? { displaySession?.toolDescription }
    private var liveOutput: String? { SessionLiveOutputDisplay.summary(for: displaySession) }
    private var displayStatus: AgentStatus { displaySession?.effectiveDisplayStatus ?? .idle }
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    private var projectName: String? {
        let folder = displaySession?.cwd.flatMap { $0.isEmpty ? nil : ($0 as NSString).lastPathComponent }
        return SessionHeadline.contextLabel(
            projectName: folder,
            sessionLabel: displaySession?.sessionLabel,
            showProjectName: showProjectName
        )
    }

    @State private var shownTool: String?
    @State private var shownDesc: String?
    @State private var lingerTimer: Timer?

    /// Extract meaningful part of description — file paths show last component
    private func shortDesc(_ desc: String) -> String {
        let trimmed = desc.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("/") {
            return (trimmed as NSString).lastPathComponent
        }
        return trimmed
    }

    /// Whether the current session is doing any work (not idle)
    private var isWorking: Bool { displayStatus != .idle }

    var body: some View {
        HStack(spacing: 5) {
            // Project name — shown whenever the session is not idle
            if isWorking, let project = projectName {
                CompactContextLabel(text: project)
                    .id("center-project-\(displaySessionId ?? "")")
                    .transition(.opacity)
            }

            // Tool status or thinking indicator
            if let tool = shownTool {
                TypingIndicator(fontSize: 11, label: ToolNameDisplay.localizedActivityVerb(tool: tool, status: displayStatus), bright: true, color: toolStatusColor(tool))
                    .id("tool-\(tool)-\(displaySessionId ?? "")")
                    .help(tool)
                if let desc = shownDesc {
                    MorphText(
                        text: shortDesc(desc),
                        font: .system(size: 11, weight: .medium, design: .monospaced),
                        color: .white.opacity(0.7),
                        streamsRapidly: displaySession.map {
                            SessionSnapshot.rapidStreamingSources.contains($0.source)
                        } ?? false
                    )
                    .truncationMode(.tail)
                }
            } else if let liveOutput {
                Text("$")
                    .fontWeight(.bold)
                    .foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
                MorphText(
                    text: liveOutput,
                    font: .system(size: 11, weight: .medium, design: .monospaced),
                    color: .white.opacity(0.78)
                )
                .truncationMode(.tail)
                .help(liveOutput)
            } else if displayStatus == .processing {
                TypingIndicator(fontSize: 11, label: L10n.shared["typing_thinking"], bright: true)
                    .id("thinking-\(displaySessionId ?? "")")
            }
        }
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .lineLimit(1)
        .padding(.leading, 6)
        .animation(.easeInOut(duration: 0.25), value: shownTool)
        .animation(.easeInOut(duration: 0.15), value: shownDesc)
        .animation(.easeInOut(duration: 0.3), value: displaySessionId)
        .onAppear {
            if displayStatus != .idle {
                shownTool = liveTool
                shownDesc = liveDesc
            }
        }
        .onChange(of: liveTool) { _, newTool in
            lingerTimer?.invalidate()
            lingerTimer = nil
            if let newTool, displayStatus != .idle {
                shownTool = newTool
                shownDesc = liveDesc
            } else if displayStatus == .idle {
                shownTool = nil
                shownDesc = nil
            } else {
                lingerTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { _ in
                    DispatchQueue.main.async {
                        withAnimation(.easeOut(duration: 0.3)) {
                            shownTool = nil
                            shownDesc = nil
                        }
                    }
                }
            }
        }
        .onChange(of: liveDesc) { _, newDesc in
            if liveTool != nil { shownDesc = newDesc }
        }
        .onChange(of: displayStatus) { _, newStatus in
            if newStatus == .idle {
                lingerTimer?.invalidate()
                lingerTimer = nil
                withAnimation(.easeOut(duration: 0.2)) {
                    shownTool = nil
                    shownDesc = nil
                }
            }
        }
        // Session switch or rotation: immediately sync to avoid stale linger from previous session
        .onChange(of: displaySessionId) { _, _ in
            lingerTimer?.invalidate()
            lingerTimer = nil
            withAnimation(.easeInOut(duration: 0.2)) {
                shownTool = displayStatus == .idle ? nil : liveTool
                shownDesc = displayStatus == .idle ? nil : liveDesc
            }
        }
        .onDisappear {
            lingerTimer?.invalidate()
            lingerTimer = nil
        }
    }
}

struct NotchIconButton: View {
    let icon: String
    var tint: Color = .white
    var tooltip: String? = nil
    var accessibilityTitle: String? = nil
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.notchGlassSurface) private var isGlass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @AppStorage(SettingsKey.interfaceStyle) private var interfaceStyleRaw = SettingsDefaults.interfaceStyle
    private var isMinimalStyle: Bool { InterfaceStyle(storedValue: interfaceStyleRaw).isMinimal }

    /// The drawn circle, and the hit target around it.
    static let circleSize: CGFloat = 22
    static let hitSize: CGFloat = 24

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint.opacity(isEnabled ? (hovering ? 1.0 : (isMinimalStyle ? 0.68 : (isGlass ? 0.84 : 0.78))) : 0.3))
                .frame(width: Self.circleSize, height: Self.circleSize)
                .background {
                    if isEnabled && hovering {
                        Circle()
                            .fill(tint.opacity(isGlass ? 0.18 : 0.14))
                    } else if !isMinimalStyle {
                        Circle()
                            .fill(tint.opacity(isGlass ? 0.07 : 0.05))
                    }
                }
                .overlay {
                    if !isMinimalStyle && isGlass && hovering && isEnabled {
                        Circle()
                            .strokeBorder(NotchGlassStyleTokens.iconHoverBorder, lineWidth: 0.5)
                    }
                }
                .scaleEffect(isEnabled && hovering && !reduceMotion ? 1.06 : 1.0)
                .frame(width: Self.hitSize, height: Self.hitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .help(tooltip ?? "")
        // Icon-only: VoiceOver would otherwise read the symbol name
        // ("gearshape"), in English, instead of what the button does.
        .accessibilityLabel(accessibilityTitle ?? tooltip ?? icon)
    }
}

/// The expanded header's buttons: remove idle cards (on the session list,
/// while it has some), sound, Settings, and Quit, which asks once.
private struct ExpandedHeaderControls: View {
    var appState: AppState
    @Binding var soundEnabled: Bool
    @StateObject private var quit = QuitConfirmation()
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.interfaceStyle) private var interfaceStyleRaw = SettingsDefaults.interfaceStyle
    private var isMinimalStyle: Bool { InterfaceStyle(storedValue: interfaceStyleRaw).isMinimal }

    /// Only where it can act: an approval, question or completion card has
    /// nothing to remove, and a greyed-out trash can there only raised the
    /// question why. It leads the row, so coming and going moves nothing else.
    /// (The banner's cards are a subset of these, so it never outlives the button.)
    private var showsRemoveIdle: Bool {
        appState.surface == .sessionList && !appState.idleSessionRemovalSelection.isEmpty
    }

    private var showsArchivedToggle: Bool {
        appState.surface == .sessionList && (appState.archivedSessionCount > 0 || appState.hubShowArchived)
    }

    var body: some View {
        // 4pt between 24pt hit targets keeps the 6pt gap between the circles.
        HStack(spacing: 4) {
            if !isMinimalStyle && appState.surface == .sessionList && appState.unreadSessionCount > 0 {
                NotchIconButton(
                    icon: "checkmark.circle",
                    tint: Color(red: 0.28, green: 0.80, blue: 1.0),
                    tooltip: l10n["hub_mark_all_read"]
                ) {
                    appState.markAllSessionsRead()
                }
                .transition(.opacity)
            }
            if !isMinimalStyle && showsArchivedToggle {
                let count = appState.archivedSessionCount
                let tooltip = count > 0
                    ? "\(l10n["hub_show_archived"]) (\(count))"
                    : l10n["hub_show_archived"]
                ArchivedHeaderTogglePill(
                    count: count,
                    isActive: appState.hubShowArchived,
                    tooltip: tooltip
                ) {
                    appState.hubShowArchived.toggle()
                }
                .accessibilityIdentifier("toggleArchivedSessions")
                .transition(.opacity)
            }
            if !isMinimalStyle && appState.surface == .sessionList {
                NotchIconButton(
                    icon: "magnifyingglass",
                    tint: (appState.hubSearchExpanded || !appState.hubSearchQuery.isEmpty) ? Color(red: 0.38, green: 0.84, blue: 1.0) : .white,
                    tooltip: l10n["hub_search_placeholder"]
                ) {
                    if appState.hubSearchExpanded || !appState.hubSearchQuery.isEmpty {
                        appState.hubSearchQuery = ""
                        appState.hubSearchExpanded = false
                    } else {
                        appState.hubSearchExpanded = true
                    }
                }
            }
            if !isMinimalStyle && showsRemoveIdle {
                // Tinted like the banner while it is up; a second click puts it away.
                NotchIconButton(icon: "trash",
                                tint: appState.pendingIdleSessionRemoval != nil ? IdleSessionRemovalBanner.tint : .white,
                                tooltip: l10n["remove_idle_sessions_help"],
                                accessibilityTitle: l10n["remove_idle_sessions"]) {
                    appState.toggleIdleSessionRemovalRequest()
                }
                .accessibilityIdentifier("removeIdleSessions")
                .transition(.opacity)
            }
            NotchIconButton(icon: soundEnabled ? "speaker.wave.2" : "speaker.slash", tooltip: soundEnabled ? l10n["mute"] : l10n["enable_sound_tooltip"]) {
                soundEnabled.toggle()
            }
            NotchIconButton(icon: "gearshape", tooltip: l10n["settings"]) {
                SettingsWindowController.shared.show()
            }
            if !isMinimalStyle {
                QuitConfirmButton(confirmation: quit)
            }
        }
        // The pill is wider than the icon: the other buttons slide over to
        // make room, or with Reduce Motion simply move.
        .animation(reduceMotion ? nil : NotchAnimation.micro, value: quit.isArmed)
        .animation(reduceMotion ? nil : NotchAnimation.micro, value: showsRemoveIdle)
        .animation(reduceMotion ? nil : NotchAnimation.micro, value: showsArchivedToggle)
    }
}

/// Compact pill button in the expanded header for toggling archived session visibility
/// with an inline archived count so it clearly contrasts with the trash button.
private struct ArchivedHeaderTogglePill: View {
    let count: Int
    let isActive: Bool
    let tooltip: String
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.notchGlassSurface) private var isGlass

    private static let amber = Color(red: 1.0, green: 0.76, blue: 0.28)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3.5) {
                Image(systemName: isActive ? "archivebox.fill" : "archivebox")
                    .font(.system(size: 10, weight: .semibold))
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .foregroundStyle(isActive ? Self.amber : .white.opacity(hovering ? 1.0 : (isGlass ? 0.90 : 0.80)))
            .padding(.horizontal, count > 0 ? 7 : 6)
            .frame(height: NotchIconButton.circleSize)
            .background(
                ZStack {
                    if isGlass {
                        Capsule(style: .continuous).fill(Color.black.opacity(hovering || isActive ? 0.34 : 0.18))
                    }
                    Capsule(style: .continuous)
                        .fill(
                            isActive
                                ? Self.amber.opacity(hovering ? 0.24 : 0.16)
                                : Color.white.opacity(hovering ? (isGlass ? 0.22 : 0.16) : (isGlass ? 0.10 : 0.07))
                        )
                }
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isActive
                            ? Self.amber.opacity(hovering ? 0.55 : 0.38)
                            : Color.white.opacity(hovering ? 0.22 : 0.10),
                        lineWidth: 0.6
                    )
            )
            .frame(minHeight: NotchIconButton.hitSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}

/// The power button, which asks once (QuitConfirmation): the first click
/// turns it into a red "QUIT?" pill, a second click within three seconds
/// quits. The pill grows to the left, so the pointer that armed it stays on
/// it; leaving it reverts the button. The row it sits in owns the
/// confirmation, so it can animate (and make room for) the wider pill.
struct QuitConfirmButton: View {
    @ObservedObject var confirmation: QuitConfirmation
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.interfaceStyle) private var interfaceStyleRaw = SettingsDefaults.interfaceStyle
    private var isMinimalStyle: Bool { InterfaceStyle(storedValue: interfaceStyleRaw).isMinimal }
    @State private var hovering = false

    static let tint = Color(red: 1.0, green: 0.4, blue: 0.4)
    /// The pill's text: lighter than `tint`, for contrast on its red fill.
    static let pillText = Color(red: 1.0, green: 0.55, blue: 0.55)
    static let pillFontSize: CGFloat = 10
    static let pillPadding: CGFloat = 7

    /// The armed pill's width for its (localized) text — kept short enough
    /// to fit beside the notch (see PanelChromeTests).
    static func pillWidth(for text: String) -> CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: pillFontSize, weight: .bold)
        return (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + pillPadding * 2
    }

    init(confirmation: QuitConfirmation) {
        self.confirmation = confirmation
    }

    var body: some View {
        let armed = confirmation.isArmed
        Button {
            confirmation.press()
        } label: {
            ZStack(alignment: .trailing) {
                if armed {
                    Text(l10n["quit_confirm"])
                        .font(.system(size: Self.pillFontSize, weight: .bold, design: .monospaced))
                        .foregroundStyle(Self.pillText)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, Self.pillPadding)
                        .frame(height: NotchIconButton.circleSize)
                        .background(Capsule().fill(Self.tint.opacity(hovering ? 0.26 : 0.18)))
                        .transition(.opacity)
                } else {
                    Image(systemName: "power")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Self.tint.opacity(hovering ? 1.0 : (isMinimalStyle ? 0.72 : 0.85)))
                        .frame(width: NotchIconButton.circleSize, height: NotchIconButton.circleSize)
                        .background(Circle().fill(Self.tint.opacity(hovering ? 0.18 : (isMinimalStyle ? 0.0 : 0.06))))
                        .scaleEffect(hovering && !reduceMotion ? 1.06 : 1.0)
                        .transition(.opacity)
                }
            }
            .frame(minWidth: NotchIconButton.hitSize, minHeight: NotchIconButton.hitSize, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in
            withAnimation(NotchAnimation.micro) { hovering = h }
            if !h { confirmation.cancel() }
        }
        .onDisappear { confirmation.cancel() }
        .onChange(of: armed) { _, isArmed in
            // The label changes under VoiceOver's cursor without being read.
            if isArmed { AccessibilityNotification.Announcement(l10n["quit_confirm_hint"]).post() }
        }
        .help(armed ? l10n["quit_confirm_hint"] : l10n["quit"])
        .accessibilityLabel(armed ? l10n["quit_confirm_hint"] : l10n["quit"])
    }
}

/// The grouping tabs in the 5×7 pixel font, spelled out (ALL · STATUS ·
/// AGENT) where the header has room for them.
private struct SessionGroupingTabs: View {
    @Binding var mode: String
    @Environment(\.sessionGroupingTabsRoom) private var room
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var l10n = L10n.shared
    @State private var hoveredTag: String?

    static let selectedColor = Color(red: 0.3, green: 0.85, blue: 0.4)
    /// ≈7:1 on black — the thin pixel strokes need more than the AA minimum.
    static let inactiveColor = Color.white.opacity(0.62)

    var body: some View {
        let layout = SessionGroupingTabsLayout.self
        let short = layout.usesShortLabels(room: room)
        HStack(spacing: layout.spacing) {
            ForEach(SessionGroupingTab.all, id: \.tag) { tab in
                let selected = mode == tab.tag
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { mode = tab.tag }
                } label: {
                    PixelText(
                        text: short ? tab.shortPixelLabel : tab.pixelLabel,
                        color: selected ? Self.selectedColor
                            : (hoveredTag == tab.tag ? .white.opacity(0.9) : Self.inactiveColor),
                        pixelSize: layout.pixelSize
                    )
                    .padding(.horizontal, layout.horizontalPadding)
                    .frame(height: layout.stripHeight)
                    .background(Rectangle().fill(selected ? .white.opacity(0.1) : .clear))
                    // Taller than the strip it draws: a 24pt target.
                    .frame(height: layout.hitHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveredTag = $0 ? tab.tag : (hoveredTag == tab.tag ? nil : hoveredTag) }
                // The pixel glyphs are drawn, not text: without a label
                // VoiceOver reads nothing.
                .help(l10n[tab.nameKey])
                .accessibilityLabel(l10n[tab.nameKey])
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background(Rectangle().fill(.white.opacity(0.05)).frame(height: layout.stripHeight))
        .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 1).frame(height: layout.stripHeight))
    }
}

// MARK: - Idle Indicator Bar

private struct IdleIndicatorBar: View {
    let mascotSize: CGFloat
    let compactWingWidth: CGFloat
    let notchW: CGFloat
    let notchHeight: CGFloat
    let hasNotch: Bool
    let hovered: Bool
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.soundEnabled) private var soundEnabled = SettingsDefaults.soundEnabled
    @AppStorage(SettingsKey.defaultSource) private var defaultSource = SettingsDefaults.defaultSource
    @StateObject private var quit = QuitConfirmation()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            // Left: mascot
            HStack(spacing: 6) {
                MascotView(source: defaultSource, status: .idle, size: mascotSize)
                    .opacity(hovered ? 0.9 : 0.5)
            }
            .padding(.leading, 6)

            Spacer(minLength: hasNotch ? notchW : 0)

            // Right: expanded shows text + buttons, collapsed shows nothing
            if hovered {
                HStack(spacing: 8) {
                    // Gives way to the quit pill: the hovered bar is only a
                    // little wider than its buttons.
                    if !quit.isArmed {
                        Text("0")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                    }

                    HStack(spacing: 4) {
                        NotchIconButton(icon: soundEnabled ? "speaker.wave.2" : "speaker.slash", tooltip: soundEnabled ? l10n["mute"] : l10n["enable_sound_tooltip"]) {
                            soundEnabled.toggle()
                        }
                        NotchIconButton(icon: "gearshape", tooltip: l10n["settings"]) {
                            SettingsWindowController.shared.show()
                        }
                        QuitConfirmButton(confirmation: quit)
                    }
                }
                .padding(.trailing, 6)
                .transition(.opacity)
            }
        }
        .frame(height: notchHeight)
        .animation(NotchAnimation.micro, value: hovered)
        // The buttons go with the hover, and an armed pill with them
        // (QuitConfirmButton cancels when it disappears).
        .animation(reduceMotion ? nil : NotchAnimation.micro, value: quit.isArmed)
    }
}

// MARK: - Approval Bar (below notch, auto-expanded)

private struct ApprovalToolDetailView: View {
    let tool: String
    let toolInput: [String: Any]?
    var maxLines: Int? = nil
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize

    /// Follows Content Font Size, like the rest of the card (and the session
    /// list, which shows this view under "Details").
    private var type: NotchCardTypography { NotchCardTypography(contentFontSize: contentFontSize) }

    private var filePath: String? {
        toolInput?["file_path"] as? String
    }

    var body: some View {
        Group {
            switch tool {
            case "Bash":
                VStack(alignment: .leading, spacing: 2) {
                    if let cmd = toolInput?["command"] as? String {
                        HStack(alignment: .top, spacing: 4) {
                            Text("$")
                                .font(.system(size: type.body, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color(red: 0.3, green: 0.85, blue: 0.4))
                            Text(cmd)
                                .font(.system(size: type.body, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(maxLines)
                        }
                    }
                    if let desc = toolInput?["description"] as? String, !desc.isEmpty {
                        Text(desc)
                            .font(.system(size: type.secondary, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(maxLines)
                    }
                }

            case "Edit":
                VStack(alignment: .leading, spacing: 3) {
                    if let fp = filePath {
                        Text(fp)
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    if let old = toolInput?["old_string"] as? String {
                        HStack(alignment: .top, spacing: 4) {
                            Text("−")
                                .font(.system(size: type.body, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color(red: 1.0, green: 0.4, blue: 0.4))
                            Text(old.prefix(120))
                                .font(.system(size: type.secondary, design: .monospaced))
                                .foregroundStyle(Color(red: 1.0, green: 0.4, blue: 0.4).opacity(0.85))
                                .lineLimit(maxLines ?? 2)
                        }
                    }
                    if let new = toolInput?["new_string"] as? String {
                        HStack(alignment: .top, spacing: 4) {
                            Text("+")
                                .font(.system(size: type.body, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color(red: 0.3, green: 0.85, blue: 0.4))
                            Text(new.prefix(120))
                                .font(.system(size: type.secondary, design: .monospaced))
                                .foregroundStyle(Color(red: 0.3, green: 0.85, blue: 0.4).opacity(0.7))
                                .lineLimit(maxLines ?? 2)
                        }
                    }
                }

            case "Write":
                VStack(alignment: .leading, spacing: 3) {
                    if let fp = filePath {
                        Text(fp)
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    if let content = toolInput?["content"] as? String {
                        Text(content.prefix(200))
                            .font(.system(size: type.secondary, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(maxLines ?? 4)
                    }
                }

            case "Read":
                VStack(alignment: .leading, spacing: 2) {
                    if let fp = filePath {
                        Text(fp)
                            .font(.system(size: type.secondary, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    if let offset = toolInput?["offset"] as? Int,
                       let limit = toolInput?["limit"] as? Int {
                        Text("\(L10n.shared["lines"]) \(offset + 1)–\(offset + limit)")
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                }

            case "Grep":
                VStack(alignment: .leading, spacing: 2) {
                    if let pattern = toolInput?["pattern"] as? String {
                        HStack(alignment: .top, spacing: 4) {
                            Text("/")
                                .font(.system(size: type.body, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color(red: 0.9, green: 0.6, blue: 0.9))
                            Text(pattern)
                                .font(.system(size: type.body, design: .monospaced))
                                .foregroundStyle(Color(red: 0.9, green: 0.6, blue: 0.9).opacity(0.8))
                                .lineLimit(maxLines ?? 2)
                        }
                    }
                    if let path = toolInput?["path"] as? String {
                        Text(path)
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }

            case "Glob":
                VStack(alignment: .leading, spacing: 2) {
                    if let pattern = toolInput?["pattern"] as? String {
                        Text(pattern)
                            .font(.system(size: type.body, design: .monospaced))
                            .foregroundStyle(Color(red: 0.6, green: 0.8, blue: 1.0))
                            .lineLimit(maxLines ?? 2)
                    }
                    if let path = toolInput?["path"] as? String {
                        Text(path)
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }

            default:
                VStack(alignment: .leading, spacing: 2) {
                    if let input = toolInput {
                        ForEach(Array(input.keys.sorted().prefix(4)), id: \.self) { key in
                            let val = input[key].map { "\($0)" } ?? ""
                            HStack(alignment: .top, spacing: 4) {
                                Text(key)
                                    .font(.system(size: type.caption, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color(red: 0.6, green: 0.7, blue: 0.9))
                                Text(String(val.prefix(160)))
                                    .font(.system(size: type.secondary, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.6))
                                    .lineLimit(maxLines ?? 2)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Tooltips for the approval buttons, shared by the card and the session
/// list's inline row.
enum ApprovalHints {
    /// What "Always" commits to differs by agent: Claude-style hooks add a
    /// rule for the rest of the session, Codex gets a rule saved to disk
    /// (CodexPermissionRules) for the sessions it starts from now on — for
    /// the commands that start with the words it names or, for an MCP tool,
    /// an approval in config.toml — and the island holds it for this one,
    /// which never reads it. Where Codex saves none (a remote Codex, a
    /// request no rule can describe), "Always" lasts the session
    /// (CodexPermissionRules.alwaysSavesRule).
    static func always(scope: ApprovalAlwaysScope) -> String {
        switch scope {
        case .session: return L10n.shared["always_hint_session"]
        case .codexRules(let patterns):
            return String(format: L10n.shared["always_hint_saved"], ApprovalCopy.commandWords(anyOf: patterns))
        case .codexMCPConfig: return L10n.shared["always_hint_saved_mcp"]
        }
    }
}

/// Where "Always allow" puts its rule — what the approval card's link says.
/// Worked out once, when the request is queued (``PermissionRequest``): the
/// card's words and what the click does come from the same value.
enum ApprovalAlwaysScope: Equatable {
    /// This tool, for the rest of the session. Claude Code keeps the rule
    /// itself; for an agent that keeps none, the island does
    /// (AppState.approvePermission) — a remote Codex (its rules are on its
    /// own host), a local Codex request no rule can describe.
    case session
    /// Codex: prefix rules in ~/.codex/rules for the commands that start
    /// with one of `patterns` — the words the link names are the words saved
    /// (CodexPermissionRules.prefixPatterns). Codex reads them in the
    /// sessions it starts from now on; the island holds them for this one.
    case codexRules(patterns: [[String]])
    /// Codex MCP tool: an approval in ~/.codex/config.toml
    /// (CodexPermissionRules.persistAlwaysAllowRule), for the sessions Codex
    /// starts from now on; the island holds it for this one.
    case codexMCPConfig

    /// Where "Always" puts the rule for `event`.
    init(for event: HookEvent) {
        guard CodexPermissionRules.alwaysSavesRule(for: event) else {
            self = .session
            return
        }
        if CodexPermissionRules.mcpToolApprovalTarget(for: event) != nil {
            self = .codexMCPConfig
        } else if let patterns = CodexPermissionRules.prefixPatterns(for: event) {
            self = .codexRules(patterns: patterns)
        } else {
            self = .session
        }
    }

    /// The file the rule is saved to, as the link shows it; nil for a
    /// session rule.
    var savedPath: String? {
        switch self {
        case .session: return nil
        case .codexRules: return "~/.codex/rules"
        case .codexMCPConfig: return "~/.codex/config.toml"
        }
    }
}

/// The approval card's words: its title ("Bash wants to run a command") and
/// the scope its "Always" link spells out.
enum ApprovalCopy {
    /// What a tool does, for the title's verb.
    enum Action: Equatable {
        case command, change, read, search, web, mcp, agent, other
    }

    /// `mcp__server__tool`, split; nil for anything else.
    static func mcpParts(_ tool: String) -> (server: String, tool: String)? {
        guard tool.hasPrefix("mcp__") else { return nil }
        let rest = tool.dropFirst("mcp__".count)
        guard let separator = rest.range(of: "__") else { return nil }
        let server = String(rest[..<separator.lowerBound])
        let name = String(rest[separator.upperBound...])
        guard !server.isEmpty, !name.isEmpty else { return nil }
        return (server, name)
    }

    static func action(for tool: String) -> Action {
        if mcpParts(tool) != nil { return .mcp }
        let name = tool.lowercased().replacingOccurrences(of: "-", with: "_")
        if name == "task" || name == "agent" || name.contains("subagent") || name.contains("spawn_agent") {
            return .agent
        }
        if name.contains("webfetch") || name.contains("websearch") || name.contains("web_fetch")
            || name.contains("web_search") || name.contains("fetch_url") {
            return .web
        }
        // Before "change": Codex's write_stdin feeds a running command.
        if name == "bash" || name == "command" || name.contains("shell") || name.contains("exec_command")
            || name.contains("write_stdin") || name.contains("run_command") || name.contains("execute_command")
            || name.contains("terminal") {
            return .command
        }
        if name.contains("edit") || name.contains("write") || name.contains("apply_patch")
            || name.contains("replace") || name.contains("create_file") || name.contains("delete_file")
            || name.contains("move_file") {
            return .change
        }
        if name == "read" || name.contains("read_file") || name.contains("view_file") || name.contains("list_dir") {
            return .read
        }
        if name == "grep" || name == "glob" || name == "find" || name.contains("search") {
            return .search
        }
        return .other
    }

    /// The tool as the card names it: an MCP tool by its own name, without
    /// the `mcp__server__` prefix.
    static func displayName(_ tool: String) -> String {
        if let mcp = mcpParts(tool) { return mcp.tool }
        return ToolNameDisplay.compact(tool, maxCharacters: 32)
    }

    /// The file a change or read is about, by name.
    static func fileName(_ toolInput: [String: Any]?) -> String? {
        for key in ["file_path", "notebook_path", "path"] {
            if let path = toolInput?[key] as? String {
                let name = (path as NSString).lastPathComponent
                if !name.isEmpty { return name }
            }
        }
        return nil
    }

    static func title(tool: String, toolInput: [String: Any]?) -> String {
        let l10n = L10n.shared
        let name = displayName(tool)
        switch action(for: tool) {
        case .command:
            return String(format: l10n["approval_title_command"], name)
        case .change:
            if let file = fileName(toolInput) {
                return String(format: l10n["approval_title_change_file"], name, file)
            }
            return String(format: l10n["approval_title_change"], name)
        case .read:
            if let file = fileName(toolInput) {
                return String(format: l10n["approval_title_read_file"], name, file)
            }
            return String(format: l10n["approval_title_read"], name)
        case .search:
            return String(format: l10n["approval_title_search"], name)
        case .web:
            return String(format: l10n["approval_title_web"], name)
        case .mcp:
            let parts = mcpParts(tool) ?? (server: tool, tool: tool)
            return String(format: l10n["approval_title_mcp"], parts.server, parts.tool)
        case .agent:
            return String(format: l10n["approval_title_agent"], name)
        case .other:
            return String(format: l10n["approval_title_generic"], name)
        }
    }

    /// "Always allow Bash this session", or where Codex saves the rule — and
    /// for a command's rules, the words they cover.
    static func alwaysLink(tool: String, scope: ApprovalAlwaysScope) -> String {
        if case .codexRules(let patterns) = scope, let path = scope.savedPath {
            return String(format: L10n.shared["card_always_saved_prefix"], commandWords(anyOf: patterns), path)
        }
        if let path = scope.savedPath {
            return String(format: L10n.shared["card_always_saved"], path)
        }
        return String(format: L10n.shared["card_always_session"], displayName(tool))
    }

    /// The session list's "Always" button: the tool, or the words Codex
    /// rules cover.
    static func inlineAlwaysTitle(tool: String, scope: ApprovalAlwaysScope) -> String {
        if case .codexRules(let patterns) = scope {
            // "git add -A … or git commit -m …": the format ends the last one.
            let words = patterns.map(commandWords)
                .joined(separator: " …" + L10n.shared["always_patterns_joiner"])
            return String(format: L10n.shared["session_inline_always_prefix"], words)
        }
        return String(format: L10n.shared["session_inline_always"], ToolNameDisplay.compact(tool))
    }

    /// A rule's pattern as the card spells it: the command's words, each one a
    /// shell would split or expand quoted, and control characters made
    /// visible — so the words shown are the words saved.
    static func commandWords(_ pattern: [String]) -> String {
        pattern.map(shellWord).joined(separator: " ")
    }

    /// Several rules' patterns, as the card names them: "git add -A or git
    /// commit -m".
    static func commandWords(anyOf patterns: [[String]]) -> String {
        patterns.map(commandWords).joined(separator: L10n.shared["always_patterns_joiner"])
    }

    private static let plainShellWordCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@%+=:,./_-"
    )

    private static func shellWord(_ word: String) -> String {
        if !word.isEmpty, word.unicodeScalars.allSatisfy(plainShellWordCharacters.contains) {
            return word
        }
        let visible = word
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
            .replacingOccurrences(of: "'", with: #"'\''"#)
        return "'" + visible + "'"
    }
}

/// Badge text for a global shortcut on a card's button, shown only when the
/// user has turned that shortcut on in Settings (they are all off but the
/// panel toggle by default) — the shortcut existed but nothing surfaced it
/// (#12 UX).
enum CardShortcutHint {
    static func text(for action: ShortcutAction) -> String? {
        guard action.isEnabled else { return nil }
        return action.binding.displayString
    }
}

/// Text sizes on the approval and question cards. They follow Settings ›
/// Content Font Size like the session list, from the setting clamped to the
/// sizes Settings offers: a hand-edited 40 would otherwise push the buttons
/// out of the window, and a 4 would be unreadable.
struct NotchCardTypography: Equatable {
    /// The clamped Content Font Size.
    let base: CGFloat

    init(contentFontSize: Int) {
        let smallest = ContentFontSize.choices.min() ?? 10
        let largest = ContentFontSize.choices.max() ?? 16
        base = CGFloat(min(max(contentFontSize, smallest), largest))
    }

    /// Card title and the question itself.
    var title: CGFloat { base + 1 }
    /// Command, option labels, the project in the context row.
    var body: CGFloat { base }
    /// Command description, diff lines, the branch, the queue position.
    var secondary: CGFloat { base - 1 }
    /// File paths, option descriptions, MCP argument names.
    var caption: CGFloat { max(9, base - 2) }
    /// The PERMISSION tag and shortcut badges.
    var badge: CGFloat { max(8.5, base - 2) }
    /// Button labels. Held back at the largest sizes so the decision row
    /// keeps to one line in the 580pt panel.
    var button: CGFloat { min(base + 1, 15) }
    /// The "Always allow …" link and the answer field.
    var link: CGFloat { base - 0.5 }
    /// Agent icon in the context row.
    var icon: CGFloat { base + 2 }
}

/// How much a card's action is worth, which sets how loud its button is:
/// one filled primary per card, outlined alternatives, a quiet way out.
enum NotchCardButtonRole {
    /// The answer most often given — "Allow once", "Confirm". Filled green.
    case primary
    /// Refuses the request — "Deny". Outlined red.
    case destructive
    /// Another answer — "Skip". Outlined grey.
    case secondary
    /// Leaves the decision for later — "Hide", "Back". Text only.
    case quiet
}

/// Colours of the card buttons. Shared with nothing else on purpose: the
/// session list's inline approval row mirrors these values.
enum NotchCardPalette {
    /// White on it is 5:1 (WCAG AA); the prototype's brighter green was 3.4:1.
    static let allowFill = Color(red: 0.16, green: 0.50, blue: 0.24)
    /// Still 4.5:1 under white text.
    static let allowFillHover = Color(red: 0.17, green: 0.53, blue: 0.26)
    static let deny = Color(red: 0.92, green: 0.38, blue: 0.38)
    static let link = Color(red: 0.45, green: 0.72, blue: 1.0)
    static let permission = Color(red: 1.0, green: 0.6, blue: 0.2)
}

private struct NotchCardButton: View {
    let label: String
    let role: NotchCardButtonRole
    let fontSize: CGFloat
    /// Keyboard-shortcut badge (e.g. "⌘⇧A"), only when the shortcut is on.
    var hint: String? = nil
    /// Tooltip spelling out what the short label does.
    var help: String? = nil
    var isEnabled = true
    /// Share a narrow row equally instead of hugging the label.
    var expands = false
    var systemImage: String? = nil
    let action: () -> Void
    @State private var hovering = false

    private var foreground: Color {
        switch role {
        case .primary: return .white.opacity(isEnabled ? 1 : 0.6)
        case .destructive: return NotchCardPalette.deny
        case .secondary: return .white.opacity(0.85)
        case .quiet: return .white.opacity(hovering ? 0.85 : 0.6)
        }
    }

    private var fill: Color {
        switch role {
        case .primary:
            guard isEnabled else { return NotchCardPalette.allowFill.opacity(0.35) }
            return hovering ? NotchCardPalette.allowFillHover : NotchCardPalette.allowFill
        case .destructive: return NotchCardPalette.deny.opacity(hovering ? 0.14 : 0)
        case .secondary: return .white.opacity(hovering ? 0.10 : 0.03)
        case .quiet: return .white.opacity(hovering ? 0.07 : 0)
        }
    }

    private var stroke: Color {
        switch role {
        case .primary: return .clear
        case .destructive: return NotchCardPalette.deny.opacity(hovering ? 0.9 : 0.7)
        case .secondary: return .white.opacity(hovering ? 0.4 : 0.28)
        case .quiet: return .clear
        }
    }

    /// The badge stays at AA contrast on the button's own fill.
    private var hintOpacity: Double {
        switch role {
        case .primary: return 0.9
        case .destructive: return 0.85
        case .secondary, .quiet: return 0.75
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: fontSize - 2, weight: .semibold))
                }
                Text(label)
                    .font(.system(size: fontSize, weight: role == .quiet ? .medium : .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(expands ? 0.8 : 1)
                if let hint {
                    Text(hint)
                        .font(.system(size: max(8.5, fontSize - 3), weight: .medium, design: .monospaced))
                        .opacity(hintOpacity)
                        .fixedSize()
                }
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, role == .quiet ? 8 : (role == .primary ? 14 : 11))
            .padding(.vertical, 6)
            .frame(minHeight: 26)
            .frame(maxWidth: expands ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: 6).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(stroke, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h && isEnabled } }
        .help(help ?? "")
        .accessibilityLabel(label)
        .accessibilityHint(help ?? "")
    }
}

/// "Always allow Bash this session" — the approval card's leading link. A
/// link rather than a fourth button: it is the one answer that outlives the
/// request, so it says what it commits to and doesn't sit where a hand
/// reaching for Allow lands.
private struct NotchCardTextLink: View {
    let label: String
    let fontSize: CGFloat
    var hint: String? = nil
    var help: String? = nil
    var lineLimit = 1
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(label)
                    .font(.system(size: fontSize, weight: .medium))
                    .underline()
                    .lineLimit(lineLimit)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.leading)
                if let hint {
                    Text(hint)
                        .font(.system(size: max(8.5, fontSize - 2), weight: .medium, design: .monospaced))
                        .opacity(0.8)
                        .fixedSize()
                }
            }
            .foregroundStyle(NotchCardPalette.link.opacity(hovering ? 1 : 0.9))
            .padding(.vertical, 4)
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .help(help ?? "")
        .accessibilityLabel(label)
        .accessibilityHint(help ?? "")
    }
}

/// Small coloured caps tag ahead of a card title — "PERMISSION".
private struct NotchCardTag: View {
    let text: String
    let color: Color
    let fontSize: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
    }
}

/// A card's place among the requests waiting ("1 of 3"); nil when it is the
/// only one.
enum NotchCardQueueLabel {
    static func text(position: Int, total: Int) -> String? {
        guard total > 1 else { return nil }
        return String(format: L10n.shared["card_queue_position"], position, total)
    }
}

/// CLI icon + project folder (or session title) + branch heading an approval
/// or question card, so a card always says which session is asking — with
/// several agents queued, "! Bash" alone gave no clue whose command it was.
/// Clicking it focuses that session's terminal, where the full transcript is.
/// With more than one request waiting it ends in the card's place in the
/// queue ("1 of 3").
private struct NotchCardContextRow: View {
    let source: String?
    let cwd: String?
    let session: SessionSnapshot?
    let canJump: Bool
    var queuePosition = 1
    var queueTotal = 1
    let type: NotchCardTypography
    let onJump: () -> Void
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    @AppStorage(SettingsKey.showGitBranch) private var showGitBranch = SettingsDefaults.showGitBranch
    @State private var hovering = false

    static func isShown(source: String?, cwd: String?, canJump: Bool, queueTotal: Int = 1) -> Bool {
        source != nil || cwd != nil || canJump || queueTotal > 1
    }

    private var branchLabel: String? {
        guard showGitBranch, let branch = session?.gitBranch, !branch.isEmpty else { return nil }
        return session?.gitIsWorktree == true ? "\(branch) ⧉" : branch
    }

    var body: some View {
        HStack(spacing: 6) {
            if let src = source, let icon = cliIcon(source: src, size: type.icon) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: type.icon, height: type.icon)
                    .help(session?.sourceLabel ?? src)
                    .accessibilityLabel(session?.sourceLabel ?? src)
            }
            if let label = SessionHeadline.contextLabel(
                projectName: cwd.map { ($0 as NSString).lastPathComponent },
                sessionLabel: session?.sessionLabel,
                showProjectName: showProjectName
            ) {
                Text(label)
                    .font(.system(size: type.body, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(2)
            }
            if let branch = branchLabel {
                HStack(spacing: 2) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: type.secondary - 1, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(branch)
                        .font(.system(size: type.secondary, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(minWidth: BranchLabelMetrics.minimumWidth(for: branch, fontSize: type.secondary))
                }
                .foregroundStyle(.white.opacity(0.6))
                .help(branch)
                .layoutPriority(1)
            }
            if canJump {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: type.secondary))
                    .foregroundStyle(.white.opacity(hovering ? 0.85 : 0.55))
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 8)
            if let queue = NotchCardQueueLabel.text(position: queuePosition, total: queueTotal) {
                Text(queue)
                    .font(.system(size: type.secondary, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(hovering ? Color.white.opacity(0.09) : Color.clear)
        )
        // The hover wash reaches past the column; the text lines up with it.
        .padding(.horizontal, -6)
        .contentShape(Rectangle())
        .onTapGesture { onJump() }
        .onHover { h in
            guard canJump else { return }
            withAnimation(NotchAnimation.micro) { hovering = h }
        }
        .help(canJump ? L10n.shared["card_jump_hint"] : "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(canJump ? .isButton : [])
        .accessibilityHint(canJump ? L10n.shared["card_jump_hint"] : "")
        .accessibilityAction { if canJump { onJump() } }
    }
}

private struct ApprovalBar: View {
    let tool: String
    let toolInput: [String: Any]?
    let queuePosition: Int
    let queueTotal: Int
    let session: SessionSnapshot?
    let sessionId: String
    let appState: AppState
    /// Where "Always" puts its rule: a session one, or a Codex rule saved
    /// for the commands its link names.
    var alwaysScope: ApprovalAlwaysScope = .session
    let onAllow: () -> Void
    let onAlwaysAllow: () -> Void
    let onDeny: () -> Void
    let onDismiss: () -> Void

    // Jump validation state for click-to-jump functionality
    @State private var failureShakeOffset: CGFloat = 0
    @State private var jumpValidationTask: Task<Void, Never>?
    @AppStorage(SettingsKey.showToolStatus) private var showToolStatus = SettingsDefaults.showToolStatus
    @AppStorage(SettingsKey.autoCollapseAfterSessionJump) private var autoCollapseAfterSessionJump = SettingsDefaults.autoCollapseAfterSessionJump
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize

    private var serverName: String? {
        toolInput?["server_name"] as? String
    }

    /// Same rule as QuestionBar: no local terminal (remote, unknown harness)
    /// means no jump affordance.
    private var canJumpToTerminal: Bool { session?.canJumpFromNotch ?? false }

    var body: some View {
        let type = NotchCardTypography(contentFontSize: contentFontSize)
        VStack(alignment: .leading, spacing: 8) {
            // Which session is asking — doubles as the click-to-jump target
            if NotchCardContextRow.isShown(source: session?.source, cwd: session?.cwd,
                                           canJump: canJumpToTerminal, queueTotal: queueTotal) {
                NotchCardContextRow(
                    source: session?.source,
                    cwd: session?.cwd,
                    session: session,
                    canJump: canJumpToTerminal,
                    queuePosition: queuePosition,
                    queueTotal: queueTotal,
                    type: type,
                    onJump: handleCardClick
                )
            }

            // What is being asked
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                NotchCardTag(text: L10n.shared["card_permission_tag"], color: NotchCardPalette.permission, fontSize: type.badge)
                let title = ApprovalCopy.title(tool: tool, toolInput: toolInput)
                Text(title)
                    .font(.system(size: type.title, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(tool == title ? title : "\(title)\n\(tool)")
                if let server = serverName {
                    Text("(\(server))")
                        .font(.system(size: type.secondary))
                        .foregroundStyle(Color(red: 0.6, green: 0.7, blue: 0.9))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture { handleCardClick() }

            // Tool-specific detail view. A long command scrolls inside the
            // window rather than pushing the buttons off its bottom edge.
            if toolInput != nil {
                PanelFittedScrollArea(minimumHeight: Self.detailMinimumHeight(type)) {
                    ApprovalToolDetailView(tool: tool, toolInput: toolInput)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
                .contentShape(Rectangle())
                .onTapGesture { handleCardClick() }
            }

            actionRow(type)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .offset(x: failureShakeOffset)
        .onDisappear {
            jumpValidationTask?.cancel()
            jumpValidationTask = nil
        }
    }

    /// Three lines of command, so a scrolled detail never shrinks to a sliver.
    static func detailMinimumHeight(_ type: NotchCardTypography) -> CGFloat {
        (type.body * 1.25 * 3 + 16).rounded(.up)
    }

    // MARK: - Actions

    /// Always (a link stating its scope) on the leading edge; Hide, Deny and
    /// the one filled button, Allow once, on the trailing edge — the slot a
    /// macOS dialog keeps for its default. Where the row can't hold them all
    /// (a long tool name, German labels, a large font) the link takes its own
    /// line above, and in a very narrow panel the buttons share the width.
    private func actionRow(_ type: NotchCardTypography) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                alwaysLink(type, lineLimit: 1)
                Spacer(minLength: 12)
                decisionButtons(type, expands: false)
            }
            VStack(alignment: .leading, spacing: 4) {
                alwaysLink(type, lineLimit: 2)
                    .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    decisionButtons(type, expands: false)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                alwaysLink(type, lineLimit: 2)
                    .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    decisionButtons(type, expands: true)
                }
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
            }
        }
    }

    private func alwaysLink(_ type: NotchCardTypography, lineLimit: Int) -> some View {
        NotchCardTextLink(
            label: ApprovalCopy.alwaysLink(tool: tool, scope: alwaysScope),
            fontSize: type.link,
            hint: CardShortcutHint.text(for: .approveAlways),
            help: ApprovalHints.always(scope: alwaysScope),
            lineLimit: lineLimit,
            action: onAlwaysAllow
        )
    }

    @ViewBuilder
    private func decisionButtons(_ type: NotchCardTypography, expands: Bool) -> some View {
        NotchCardButton(label: L10n.shared["card_hide"], role: .quiet, fontSize: type.button,
                        help: L10n.shared["dismiss_card_hint"], action: onDismiss)
        NotchCardButton(label: L10n.shared["card_deny"], role: .destructive, fontSize: type.button,
                        hint: CardShortcutHint.text(for: .deny), expands: expands, action: onDeny)
        NotchCardButton(label: L10n.shared["card_allow_once"], role: .primary, fontSize: type.button,
                        hint: CardShortcutHint.text(for: .approve), expands: expands, action: onAllow)
    }

    // MARK: - Click-to-jump handling

    /// Handle click on the approval card to jump to the owning terminal.
    /// Behaviour lives in `startNotchCardJump`, shared with QuestionBar:
    /// - nil session: play error sound + shake animation
    /// - remote session: skip (no terminal to jump to)
    /// - valid local session: activate terminal + optionally auto-collapse
    private func handleCardClick() {
        jumpValidationTask?.cancel()
        jumpValidationTask = startNotchCardJump(
            kind: .approval,
            session: session,
            sessionId: sessionId,
            appState: appState,
            autoCollapseAfterJump: autoCollapseAfterSessionJump,
            shakeOffset: $failureShakeOffset
        )
    }
}

// MARK: - Question Bar (below notch, auto-expanded)

func makeQuestionBarFreeTextAnswer(
    question: String,
    text: String
) -> AskUserQuestionAnswer? {
    guard !text.isEmpty else { return nil }
    return AskUserQuestionAnswer(
        question: question,
        answer: text,
        selectedOptions: [],
        customInput: text
    )
}

/// Answer state of one question card: which question of the wizard is up,
/// the answers given so far, and the in-progress selection or text.
///
/// It belongs to one `QuestionRequest`. SwiftUI keeps a view's `@State` for
/// as long as the view keeps its identity, and the card slot keeps its
/// identity when one request replaces another in place — answering session
/// A's card promotes session B's straight into the same `QuestionBar`. The
/// answers collected for A then led B's submission, and since answers are
/// mapped onto questions by position, B's question was sent A's answer.
/// Recording against a different request therefore starts over. (#333)
struct QuestionWizardState: Equatable {
    private(set) var requestId: UUID?
    private(set) var currentQuestionIndex = 0
    private(set) var collectedAnswers: [AskUserQuestionAnswer] = []
    var selectedIndex: Int?
    var selectedIndices: Set<Int> = []
    var showOtherInput = false
    var otherText = ""
    var textInput = ""

    init(requestId: UUID? = nil) {
        self.requestId = requestId
    }

    /// Drop everything collected for any other request.
    mutating func bind(to requestId: UUID?) {
        guard self.requestId != requestId else { return }
        self = QuestionWizardState(requestId: requestId)
    }

    /// Record the answer to the current question of the request `requestId`,
    /// which asks `questionCount` questions. Returns the submission — one
    /// answer per question, all given on that request — once the last one is
    /// answered, and nil while more remain.
    ///
    /// The final answer is not kept: if the submission is refused, answering
    /// again must not append a second copy.
    mutating func record(
        _ answer: AskUserQuestionAnswer,
        for requestId: UUID?,
        questionCount: Int
    ) -> [AskUserQuestionAnswer]? {
        bind(to: requestId)
        guard currentQuestionIndex + 1 < questionCount else {
            return collectedAnswers + [answer]
        }
        collectedAnswers.append(answer)
        currentQuestionIndex += 1
        resetInput()
        return nil
    }

    mutating func goBack() {
        guard currentQuestionIndex > 0, !collectedAnswers.isEmpty else { return }
        collectedAnswers.removeLast()
        currentQuestionIndex -= 1
        resetInput()
    }

    mutating func resetInput() {
        selectedIndex = nil
        selectedIndices = []
        showOtherInput = false
        otherText = ""
        textInput = ""
    }

    // What the card's primary button would send. While it would send
    // nothing, the button shows as unavailable instead of doing nothing.

    /// Submit on a question answered by typing.
    var canSubmitText: Bool { !textInput.isEmpty }
    /// Submit under "Other" on a single-choice question.
    var canSubmitOther: Bool { !otherText.isEmpty }
    /// Confirm on a multiple-choice question: something ticked, or an
    /// "Other" answer typed.
    var canConfirmMultiSelect: Bool {
        !selectedIndices.isEmpty || (showOtherInput && !otherText.isEmpty)
    }
}

enum QuestionTextMetrics {
    /// Lines the question itself may take. At three, a question that sets out
    /// its options first lost the actual ask ("Which approach should I
    /// take?") to the ellipsis. The options scroll now, so the question gets
    /// the room; the tooltip has anything past this.
    static let lineLimit = 8
}

/// When a notch card may pull keyboard focus into its own text field (#297).
enum NotchCardFocusPolicy {
    /// The island is a non-activating overlay: a question card usually appears
    /// while the user is typing in their editor, or opens under a mouse that is
    /// only passing over to read it. Focusing the answer field then took the
    /// keystrokes meant for the editor. Only do it when the user is already
    /// working in the panel (it is key because they clicked into it); otherwise
    /// the field takes focus when clicked, like any text field.
    static func shouldFocusQuestionFieldOnAppear(panelIsKeyWindow: Bool) -> Bool {
        panelIsKeyWindow
    }
}

private struct QuestionBar: View {
    let question: String
    let options: [String]?
    let descriptions: [String]?
    /// All AskUserQuestion items (1-4). Empty for legacy Notification questions.
    let allQuestions: [AskUserQuestionItem]
    /// The `QuestionRequest` this card answers; nil for the debug preview.
    let requestId: UUID?
    let sessionSource: String?
    let sessionContext: String?
    /// Owning session, so the card can focus its terminal on click the same way
    /// ApprovalBar does. Optional: the session may be gone while the card is
    /// still on screen.
    let session: SessionSnapshot?
    let sessionId: String
    let appState: AppState
    let queuePosition: Int
    let queueTotal: Int
    let onAnswer: (String) -> Void
    let onAnswerMulti: ([AskUserQuestionAnswer]) -> Void
    let onSkip: () -> Void
    /// Close the card without answering; the request keeps waiting.
    let onDismiss: () -> Void

    @FocusState private var isFocused: Bool

    // Click-to-jump state, mirroring ApprovalBar
    @State private var failureShakeOffset: CGFloat = 0
    @State private var jumpValidationTask: Task<Void, Never>?
    @AppStorage(SettingsKey.showToolStatus) private var showToolStatus = SettingsDefaults.showToolStatus
    @AppStorage(SettingsKey.autoCollapseAfterSessionJump) private var autoCollapseAfterSessionJump = SettingsDefaults.autoCollapseAfterSessionJump
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize

    // Multi-question wizard state, bound to `requestId` (#333)
    @State private var wizard = QuestionWizardState()
    @FocusState private var otherFocused: Bool

    private let cyan = Color(red: 0.4, green: 0.7, blue: 1.0)
    /// The options never shrink below about two rows.
    static let optionsMinimumHeight: CGFloat = 72

    private var type: NotchCardTypography { NotchCardTypography(contentFontSize: contentFontSize) }

    private var currentItem: AskUserQuestionItem? {
        guard !allQuestions.isEmpty, wizard.currentQuestionIndex < allQuestions.count else { return nil }
        return allQuestions[wizard.currentQuestionIndex]
    }

    /// Remote sessions run on another machine — there is no local terminal to
    /// focus, so the affordance stays hidden rather than dead. Same for a
    /// harness-hosted session (T3 Code) whose harness URL is unknown (#321).
    private var canJumpToTerminal: Bool {
        guard let session else { return false }
        return session.canJumpFromNotch
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Session context — doubles as the click-to-jump target
            if NotchCardContextRow.isShown(source: sessionSource, cwd: sessionContext,
                                           canJump: canJumpToTerminal, queueTotal: queueTotal) {
                sessionContextRow
            }

            if let item = currentItem {
                multiQuestionContent(item)
            } else {
                legacyQuestionContent
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .offset(x: failureShakeOffset)
        .onAppear {
            let panelIsKey = (NSApp.delegate as? AppDelegate)?.panelController?.isPanelKeyWindow ?? false
            if NotchCardFocusPolicy.shouldFocusQuestionFieldOnAppear(panelIsKeyWindow: panelIsKey) {
                isFocused = true
            }
        }
        .onChange(of: requestId, initial: true) { _, newId in
            // The caller keys this view by request, so a new request normally
            // gets a fresh view; this keeps the wizard honest if it does not.
            // A view rebuilt under the same request — the island moving to
            // another display, the displays changing — takes up what the user
            // had typed and picked there.
            if let newId, let draft = appState.questionDraft(for: newId) {
                wizard = draft
            } else {
                wizard.bind(to: newId)
            }
        }
        .onChange(of: wizard) { _, draft in
            appState.saveQuestionDraft(draft)
        }
        .onDisappear {
            jumpValidationTask?.cancel()
            jumpValidationTask = nil
        }
    }

    private var sessionContextRow: some View {
        NotchCardContextRow(
            source: sessionSource,
            cwd: sessionContext,
            session: session,
            canJump: canJumpToTerminal,
            queuePosition: queuePosition,
            queueTotal: queueTotal,
            type: type,
            onJump: handleCardClick
        )
    }

    // MARK: - Click-to-jump handling

    /// Focus the terminal that asked the question. Same contract as
    /// ApprovalBar.handleCardClick(): the question stays queued, so collapsing
    /// after a successful jump never discards it — unlike Skip, which denies.
    private func handleCardClick() {
        jumpValidationTask?.cancel()
        jumpValidationTask = startNotchCardJump(
            kind: .question,
            session: session,
            sessionId: sessionId,
            appState: appState,
            autoCollapseAfterJump: autoCollapseAfterSessionJump,
            shakeOffset: $failureShakeOffset
        )
    }

    // MARK: - Shared pieces

    /// "?" + optional header chip + the whole question (up to
    /// QuestionTextMetrics.lineLimit lines; the tooltip has the rest).
    private func questionHeader(_ text: String, header: String?, progress: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("?")
                .font(.system(size: type.title, weight: .bold))
                .foregroundStyle(cyan)
                .accessibilityHidden(true)
            if let header, !header.isEmpty {
                NotchCardTag(text: header, color: cyan, fontSize: type.badge)
            }
            Text(text)
                .font(.system(size: type.title, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(QuestionTextMetrics.lineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .help(text)
            Spacer(minLength: 0)
            if let progress {
                Text(progress)
                    .font(.system(size: type.badge, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                    .fixedSize()
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.white.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            }
        }
    }

    private func answerField(_ text: Binding<String>, focus: FocusState<Bool>.Binding, onSubmit: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Text(">")
                .font(.system(size: type.secondary, weight: .bold, design: .monospaced))
                .foregroundStyle(Color(red: 0.3, green: 0.85, blue: 0.4))
                .accessibilityHidden(true)
            TextField(L10n.shared["type_answer"], text: text)
                .textFieldStyle(.plain)
                .font(.system(size: type.link))
                .foregroundStyle(.white)
                .focused(focus)
                .onSubmit(onSubmit)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.05))
        .cornerRadius(4)
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
        )
    }

    /// The card's one filled button, when the question needs one: a tap on
    /// a single-choice option already answers it.
    private struct PrimaryAction {
        let label: String
        let isEnabled: Bool
        let action: () -> Void
    }

    /// Back (later wizard steps) leading; Hide, Skip and the primary trailing
    /// — the approval card's order, Skip standing where Deny does.
    private func actionRow(showsBack: Bool, primary: PrimaryAction?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                if showsBack { backButton(expands: false) }
                Spacer(minLength: 12)
                trailingButtons(primary: primary, expands: false)
            }
            HStack(spacing: 6) {
                if showsBack { backButton(expands: false) }
                trailingButtons(primary: primary, expands: true)
            }
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
        }
    }

    private func backButton(expands: Bool) -> some View {
        NotchCardButton(label: L10n.shared["card_back"], role: .quiet, fontSize: type.button,
                        expands: expands, systemImage: "chevron.left", action: goBack)
    }

    @ViewBuilder
    private func trailingButtons(primary: PrimaryAction?, expands: Bool) -> some View {
        NotchCardButton(label: L10n.shared["card_hide"], role: .quiet, fontSize: type.button,
                        help: L10n.shared["dismiss_card_hint"], action: onDismiss)
        NotchCardButton(label: L10n.shared["card_skip"], role: .secondary, fontSize: type.button,
                        hint: CardShortcutHint.text(for: .skipQuestion),
                        help: L10n.shared["skip_question_hint"], expands: expands, action: onSkip)
        if let primary {
            NotchCardButton(label: primary.label, role: .primary, fontSize: type.button,
                            isEnabled: primary.isEnabled, expands: expands, action: primary.action)
        }
    }

    // MARK: - Multi-question content (AskUserQuestion)

    @ViewBuilder
    private func multiQuestionContent(_ item: AskUserQuestionItem) -> some View {
        // Header with the wizard's progress. Top-aligned: the question may wrap.
        questionHeader(
            item.payload.question,
            header: item.payload.header,
            progress: allQuestions.count > 1 ? "\(wizard.currentQuestionIndex + 1)/\(allQuestions.count)" : nil
        )

        // Options — scroll past what the window holds, so a long list never
        // pushes "Other" and the buttons out of reach.
        if let opts = item.payload.options, !opts.isEmpty {
            PanelFittedScrollArea(minimumHeight: Self.optionsMinimumHeight) {
                VStack(spacing: 4) {
                    ForEach(Array(opts.enumerated()), id: \.offset) { idx, option in
                        let desc = item.payload.descriptions?.indices.contains(idx) == true ? item.payload.descriptions?[idx] : nil
                        if item.multiSelect {
                            MultiSelectRow(index: idx + 1, label: option, description: desc,
                                           isChecked: wizard.selectedIndices.contains(idx), accent: cyan, type: type) {
                                if wizard.selectedIndices.contains(idx) {
                                    wizard.selectedIndices.remove(idx)
                                } else {
                                    wizard.selectedIndices.insert(idx)
                                }
                            }
                        } else {
                            OptionRow(index: idx + 1, label: option, description: desc,
                                      isSelected: wizard.selectedIndex == idx, accent: cyan, type: type) {
                                wizard.selectedIndex = idx
                                wizard.showOtherInput = false
                                advanceWithAnswer(option, selectedOptions: [option])
                            }
                        }
                    }

                    // "Other" option
                    otherOptionRow(isMultiSelect: item.multiSelect)

                    // "Other" text input, indented under its row
                    if wizard.showOtherInput {
                        answerField($wizard.otherText, focus: $otherFocused) {
                            if !item.multiSelect && wizard.canSubmitOther {
                                advanceWithAnswer(wizard.otherText, customInput: wizard.otherText)
                            }
                        }
                        .padding(.horizontal, 14)
                        .onAppear { otherFocused = true }
                    }
                }
                .padding(.horizontal, 8)
            }
            // The scroller sits in the outer gutter without reaching the panel's 5pt edge strip.
            .padding(.horizontal, -8)
        } else {
            // No options — text input only
            answerField($wizard.textInput, focus: $isFocused, onSubmit: submitFreeText)
        }

        actionRow(showsBack: wizard.currentQuestionIndex > 0, primary: primaryAction(for: item))
    }

    private func primaryAction(for item: AskUserQuestionItem) -> PrimaryAction? {
        if item.payload.options?.isEmpty != false {
            return PrimaryAction(label: L10n.shared["card_submit"], isEnabled: wizard.canSubmitText, action: submitFreeText)
        }
        if item.multiSelect {
            return PrimaryAction(label: L10n.shared["card_confirm"], isEnabled: wizard.canConfirmMultiSelect,
                                 action: confirmMultiSelect)
        }
        if wizard.showOtherInput {
            return PrimaryAction(label: L10n.shared["card_submit"], isEnabled: wizard.canSubmitOther) {
                if wizard.canSubmitOther { advanceWithAnswer(wizard.otherText, customInput: wizard.otherText) }
            }
        }
        return nil
    }

    // MARK: - "Other" option row

    @ViewBuilder
    private func otherOptionRow(isMultiSelect: Bool) -> some View {
        if isMultiSelect {
            MultiSelectRow(index: -1, label: L10n.shared["other"], description: nil,
                           isChecked: wizard.showOtherInput, accent: cyan, type: type) {
                wizard.showOtherInput.toggle()
                if !wizard.showOtherInput { wizard.otherText = "" }
            }
        } else {
            OptionRow(index: -1, label: L10n.shared["other"], description: nil,
                      isSelected: wizard.showOtherInput, accent: cyan, type: type) {
                wizard.showOtherInput = true
                wizard.selectedIndex = nil
            }
        }
    }

    // MARK: - Navigation

    private func submitFreeText() {
        guard let item = currentItem,
              let answer = makeQuestionBarFreeTextAnswer(
                  question: item.payload.question,
                  text: wizard.textInput
              ) else { return }
        advance(with: answer)
    }

    private func advanceWithAnswer(
        _ answer: String,
        selectedOptions: [String] = [],
        customInput: String? = nil
    ) {
        guard let item = currentItem else { return }
        advance(with: AskUserQuestionAnswer(
            question: item.payload.question,
            answer: answer,
            selectedOptions: selectedOptions,
            customInput: customInput
        ))
    }

    private func advance(with answer: AskUserQuestionAnswer) {
        var next = wizard
        if let submission = next.record(answer, for: requestId, questionCount: allQuestions.count) {
            wizard = next
            onAnswerMulti(submission)
        } else {
            withAnimation(NotchAnimation.micro) {
                wizard = next
            }
        }
    }

    private func confirmMultiSelect() {
        guard let item = currentItem, let opts = item.payload.options else { return }
        let selectedOptions = wizard.selectedIndices.sorted().compactMap { idx in
            opts.indices.contains(idx) ? opts[idx] : nil
        }
        let customInput = wizard.showOtherInput && !wizard.otherText.isEmpty ? wizard.otherText : nil
        let parts = selectedOptions + (customInput.map { [$0] } ?? [])
        guard !parts.isEmpty else { return }
        advanceWithAnswer(
            parts.joined(separator: ", "),
            selectedOptions: selectedOptions,
            customInput: customInput
        )
    }

    private func goBack() {
        withAnimation(NotchAnimation.micro) {
            wizard.goBack()
        }
    }

    // MARK: - Legacy single-question content (Notification-based)

    @ViewBuilder
    private var legacyQuestionContent: some View {
        questionHeader(question, header: nil, progress: nil)

        if let options = options, !options.isEmpty {
            PanelFittedScrollArea(minimumHeight: Self.optionsMinimumHeight) {
                VStack(spacing: 4) {
                    ForEach(Array(options.enumerated()), id: \.offset) { idx, option in
                        let desc = descriptions?.indices.contains(idx) == true ? descriptions?[idx] : nil
                        OptionRow(index: idx + 1, label: option, description: desc,
                                  isSelected: wizard.selectedIndex == idx, accent: cyan, type: type) {
                            wizard.selectedIndex = idx
                            onAnswer(option)
                        }
                    }
                }
                .padding(.horizontal, 14)
            }
            .padding(.horizontal, -14)
            actionRow(showsBack: false, primary: nil)
        } else {
            answerField($wizard.textInput, focus: $isFocused) {
                if wizard.canSubmitText { onAnswer(wizard.textInput) }
            }
            actionRow(showsBack: false, primary: PrimaryAction(
                label: L10n.shared["card_submit"], isEnabled: wizard.canSubmitText
            ) {
                if wizard.canSubmitText { onAnswer(wizard.textInput) }
            })
        }
    }
}

// MARK: - Multi-Select Row (checkbox style)

private struct MultiSelectRow: View {
    let index: Int
    let label: String
    let description: String?
    let isChecked: Bool
    let accent: Color
    let type: NotchCardTypography
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                    .font(.system(size: type.body))
                    .foregroundStyle(isChecked ? accent : .white.opacity(0.55))
                    .frame(width: type.body + 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: type.body, weight: hovering || isChecked ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(hovering || isChecked ? 1 : 0.8))
                    if let description, !description.isEmpty {
                        Text(description)
                            .font(.system(size: type.caption))
                            .foregroundStyle(.white.opacity(0.58))
                            .lineLimit(2)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(isChecked ? accent.opacity(0.08) : (hovering ? Color.white.opacity(0.08) : Color.white.opacity(0.03)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(isChecked ? accent.opacity(0.4) : (hovering ? accent.opacity(0.2) : Color.clear), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .accessibilityAddTraits(isChecked ? .isSelected : [])
    }
}

// MARK: - Option Row

private struct OptionRow: View {
    let index: Int
    let label: String
    let description: String?
    let isSelected: Bool
    let accent: Color
    let type: NotchCardTypography
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Selector arrow
                Text(hovering ? "▸" : " ")
                    .font(.system(size: type.caption, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 10)
                    .accessibilityHidden(true)
                // Number (or ellipsis for "Other"), in a fixed column so the
                // labels line up whatever the digit ("1." is narrower than
                // "2.", "10." wider still).
                Text(index > 0 ? "\(index)." : "…")
                    .font(.system(size: type.secondary, weight: .semibold))
                    .foregroundStyle(accent.opacity(hovering ? 1 : 0.8))
                    .frame(minWidth: (type.secondary * 1.8).rounded(), alignment: .trailing)
                // Label + Description
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: type.body, weight: hovering ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(hovering ? 1 : 0.8))
                    if let description, !description.isEmpty {
                        Text(description)
                            .font(.system(size: type.caption))
                            .foregroundStyle(.white.opacity(0.58))
                            .lineLimit(2)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(hovering ? Color.white.opacity(0.08) : Color.white.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(hovering ? accent.opacity(0.4) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Session List

/// When the expanded session list scrolls, and how tall it may get.
enum SessionListMetrics {
    /// The window budgets this much per visible session
    /// (PanelHeightMetrics.desiredHeight).
    static let heightPerSession: CGFloat = 90

    static func scrollHeight(maxVisibleSessions: Int) -> CGFloat {
        CGFloat(maxVisibleSessions) * heightPerSession
    }

    /// Scroll once there are more sessions than the setting shows — or fewer,
    /// but taller than the room budgeted for them: cards with a task list, an
    /// approval row or a recap run well past 90pt each, and four of them used
    /// to push the list and its footer off the bottom of the window with no
    /// way to reach them.
    ///
    /// Compact rows go by height alone: the window is still sized for
    /// `maxVisibleSessions` cards, and one-line rows fill that room — eight
    /// fit where five cards did — before the list scrolls.
    static func needsScroll(
        isCompletionCard: Bool,
        sessionCount: Int,
        contentHeight: CGFloat,
        maxVisibleSessions: Int,
        density: SessionListDensity = .comfortable
    ) -> Bool {
        guard !isCompletionCard else { return false }
        let tooTall = contentHeight > scrollHeight(maxVisibleSessions: maxVisibleSessions) + 0.5
        switch density {
        case .comfortable: return sessionCount > maxVisibleSessions || tooTall
        case .compact, .minimal: return tooTall
        }
    }

    /// Adaptive scroll-viewport ceiling inside `availableHeight`.
    ///
    /// When `sessionCount <= maxVisibleSessions`, let all visible cards grow
    /// naturally up to the window's real `screenBudget` instead of capping
    /// early at `maxVisibleSessions * 90pt` (which clipped tall checklist /
    /// subagent cards even when plenty of screen room remained). When more
    /// sessions exist than `maxVisibleSessions`, scale the viewport by the
    /// measured average card height so `maxVisibleSessions` cards fit cleanly
    /// before scrolling, bounded by `screenBudget`.
    static func adaptiveScrollMaxHeight(
        sessionCount: Int,
        maxVisibleSessions: Int,
        contentHeight: CGFloat,
        reservedHeight: CGFloat,
        footerHeight: CGFloat,
        availableHeight: CGFloat?
    ) -> CGFloat {
        let defaultBudget = scrollHeight(maxVisibleSessions: maxVisibleSessions) - reservedHeight
        guard let availableHeight else {
            return max(120, defaultBudget)
        }
        let screenBudget = max(120, availableHeight - reservedHeight - footerHeight)
        if sessionCount <= maxVisibleSessions {
            return screenBudget
        }
        if contentHeight > 1, sessionCount > 0 {
            let avgCardHeight = contentHeight / CGFloat(sessionCount)
            let estimatedForMax = (avgCardHeight * CGFloat(maxVisibleSessions)).rounded(.up)
            return max(120, min(screenBudget, max(defaultBudget, estimatedForMax)))
        }
        return max(120, min(screenBudget, defaultBudget))
    }

    static func needsAdaptiveScroll(
        isCompletionCard: Bool,
        sessionCount: Int,
        contentHeight: CGFloat,
        maxVisibleSessions: Int,
        scrollMaxHeight: CGFloat,
        density: SessionListDensity = .comfortable
    ) -> Bool {
        guard !isCompletionCard else { return false }
        let overflowsBudget = contentHeight > scrollMaxHeight + 0.5
        switch density {
        case .comfortable: return sessionCount > maxVisibleSessions || overflowsBudget
        case .compact, .minimal: return overflowsBudget
        }
    }

    static func foldExcessIdleRows(
        _ groupedRows: [(header: String, source: String?, rows: [SessionForkRow])],
        maxReadIdle: Int = 3,
        isPriority: (String) -> Bool
    ) -> (visible: [(header: String, source: String?, rows: [SessionForkRow])], hiddenCount: Int) {
        var keptIdleCount = 0
        var hiddenCount = 0
        var visibleGroups: [(header: String, source: String?, rows: [SessionForkRow])] = []

        for group in groupedRows {
            var visibleRows: [SessionForkRow] = []
            var lastRootKept = true
            for row in group.rows {
                if row.depth > 0 {
                    if lastRootKept {
                        visibleRows.append(row)
                    }
                    continue
                }
                if isPriority(row.id) {
                    visibleRows.append(row)
                    lastRootKept = true
                } else if keptIdleCount < maxReadIdle {
                    keptIdleCount += 1
                    visibleRows.append(row)
                    lastRootKept = true
                } else {
                    hiddenCount += 1
                    lastRootKept = false
                }
            }
            if !visibleRows.isEmpty {
                visibleGroups.append((group.header, group.source, visibleRows))
            }
        }
        return (visibleGroups, hiddenCount)
    }
}

private struct SessionListView: View {
    var appState: AppState
    /// When set, only show this session (auto-expand on completion)
    var onlySessionId: String? = nil
    /// Height the panel shows above the list inside the window's budget (the
    /// remove-idle banner): the list scrolls that much sooner, so its footer
    /// and the panel's bottom stay in the window.
    var reservedHeight: CGFloat = 0
    /// Total height available below the notch bar inside the panel window
    /// (excluding bottom margin), so tall notch bars or large fonts keep the
    /// session list and its footer inside the window.
    var availableHeight: CGFloat? = nil
    @AppStorage(SettingsKey.sessionGroupingMode) private var groupingMode = SettingsDefaults.sessionGroupingMode
    @AppStorage(SettingsKey.maxVisibleSessions) private var maxVisibleSessions = SettingsDefaults.maxVisibleSessions
    @AppStorage(SettingsKey.showUsageStats) private var showUsageStats = SettingsDefaults.showUsageStats
    @AppStorage(SettingsKey.showClaudeQuota) private var showClaudeQuota = SettingsDefaults.showClaudeQuota
    @AppStorage(SettingsKey.sessionListDensity) private var densityRaw = SettingsDefaults.sessionListDensity
    @AppStorage(SettingsKey.interfaceStyle) private var interfaceStyleRaw = SettingsDefaults.interfaceStyle
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Natural height of the session cards, scrolling or not.
    @State private var contentHeight: CGFloat = 0
    /// Measured height of `SessionListFooter` so `ThinScrollView` leaves room for it.
    @State private var footerHeight: CGFloat = 0
    /// The order on screen is held while the pointer is over the list.
    @State private var orderFreeze = SessionOrderFreeze()
    @State private var thawTask: Task<Void, Never>?
    @FocusState private var inlineSearchFocused: Bool
    @ObservedObject private var l10n = L10n.shared
    @State private var collapsedForkParentIds: Set<String> = []
    @State private var showAllIdleSessions = false

    private var density: SessionListDensity {
        // The completion card is one full card whatever the setting.
        guard onlySessionId == nil else { return .comfortable }
        if InterfaceStyle(storedValue: interfaceStyleRaw).isMinimal {
            return .minimal
        }
        return SessionListDensity(storedValue: densityRaw)
    }

    /// Pinned first, then newest main conversation creation time (`startTime` descending) —
    /// held in place while the pointer is over the list.
    private var orderedSessionIds: [String] {
        orderFreeze.apply(appState.sessionListOrder())
    }

    private var groupedSessions: [(header: String, source: String?, ids: [String])] {
        if let only = onlySessionId {
            // A card whose session is gone shows nothing (the AiWork
            // watchers drop sessions without moving the surface). Falling
            // through would render every session as a completion card, and
            // their replies size against each other without settling (#357).
            return appState.sessions[only] != nil ? [("", nil, [only])] : []
        }

        let baseSorted = orderedSessionIds
        let sorted = appState.hubVisibleSessionIds(
            filter: appState.hubFilter,
            searchQuery: appState.hubSearchQuery,
            showArchived: appState.hubShowArchived,
            baseOrder: baseSorted
        )

        switch groupingMode {
        case "status":
            // What waits on you heads the list here too (SessionListGrouping);
            // while the order is held, so is each card's section.
            let freeze = orderFreeze
            let sessions = appState.sessions
            return SessionListGrouping.byStatus(sorted) { id in
                freeze.status(of: id, live: sessions[id]?.status)
            }.map { group in
                ("\(L10n.shared[group.labelKey]) (\(group.ids.count))", nil, group.ids)
            }

        case "cli":
            let cliOrder = SessionListGrouping.cliSections
            var result: [(String, String?, [String])] = []
            var seen = Set<String>()
            for cli in cliOrder {
                let ids = sorted.filter { id in
                    guard let source = appState.sessions[id]?.source else { return false }
                    if source == cli.source { return true }
                    // Bundle promoted -cli variants with their IDE group (#248).
                    if cli.source == "cursor", source == "cursor-cli" { return true }
                    if cli.source == "qoder", source == "qoder-cli" { return true }
                    return false
                }
                ids.forEach { seen.insert($0) }
                if !ids.isEmpty {
                    result.append(("\(cli.name) (\(ids.count))", cli.source, ids))
                }
            }
            let remaining = sorted.filter { !seen.contains($0) }
            if !remaining.isEmpty {
                result.append(("\(L10n.shared["other"]) (\(remaining.count))", nil, remaining))
            }
            return result

        default: // "all"
            return [("", nil, sorted)]
        }
    }

    private func forkTreeRows(for ids: [String]) -> [SessionForkRow] {
        guard onlySessionId == nil else {
            return ids.enumerated().map { idx, id in
                SessionForkRow(id: id, depth: 0, isLastSibling: idx == ids.count - 1)
            }
        }
        let sessions = appState.sessions
        return SessionForkTree.flatten(
            ids: ids,
            hostId: { sessions[$0]?.claudeDesktopSessionId },
            forkedFromHostId: { sessions[$0]?.forkedFromHostSessionId },
            collapsedParentIds: collapsedForkParentIds,
            isActive: { id in
                guard let status = sessions[id]?.effectiveDisplayStatus else { return false }
                return status != .idle
            },
            isUnread: { appState.isSessionUnread($0) }
        )
    }

    var body: some View {
        // Compute once per render — groupedSessions, totalCount, needsScroll
        let groups = groupedSessions
        let groupedRows: [(header: String, source: String?, rows: [SessionForkRow])] = groups.map {
            ($0.header, $0.source, forkTreeRows(for: $0.ids))
        }
        let canFoldIdle = onlySessionId == nil && appState.hubSearchQuery.isEmpty && appState.hubFilter == .all
        let folded = SessionListMetrics.foldExcessIdleRows(
            groupedRows,
            maxReadIdle: 3,
            isPriority: { id in
                appState.sessions[id]?.effectiveDisplayStatus != .idle
                    || appState.isSessionUnread(id)
                    || appState.isSessionPinned(id)
            }
        )
        let displayedGroupedRows = (canFoldIdle && !showAllIdleSessions) ? folded.visible : groupedRows
        let hiddenIdleCount = (canFoldIdle && !showAllIdleSessions) ? folded.hiddenCount : 0
        let foldableIdleCount = canFoldIdle ? folded.hiddenCount : 0
        let totalSessionCount = displayedGroupedRows.reduce(0) { $0 + $1.rows.count }
        let density = self.density
        let scrollMaxHeight = SessionListMetrics.adaptiveScrollMaxHeight(
            sessionCount: totalSessionCount,
            maxVisibleSessions: maxVisibleSessions,
            contentHeight: contentHeight,
            reservedHeight: reservedHeight,
            footerHeight: footerHeight,
            availableHeight: availableHeight
        )
        let needsScroll = SessionListMetrics.needsAdaptiveScroll(
            isCompletionCard: onlySessionId != nil,
            sessionCount: totalSessionCount,
            contentHeight: contentHeight,
            maxVisibleSessions: maxVisibleSessions,
            scrollMaxHeight: scrollMaxHeight,
            density: density
        )
        // Compact rows share their column widths so the status words line up.
        let fontSize = CGFloat(contentFontSize)
        let compactColumns: (project: CGFloat, status: CGFloat) = density == .compact
            ? (
                CompactSessionRowMetrics.projectColumnWidth(
                    names: groups.flatMap(\.ids).compactMap {
                        appState.sessions[$0]?.headline(showProjectName: showProjectName).text
                    },
                    fontSize: fontSize,
                    cap: CompactSessionRowMetrics.projectColumnCap(fontSize: fontSize)
                ),
                CompactSessionRowMetrics.statusColumnWidth(fontSize: CompactSessionRowMetrics.statusFontSize(fontSize))
            )
            : (0, 0)
        // While the remove-idle banner asks, the cards it would take are marked.
        let markedForRemoval = onlySessionId == nil
            ? appState.pendingIdleSessionRemoval?.sessionIDs ?? []
            : []
        let flatVisibleIds = displayedGroupedRows.flatMap { $0.rows.map(\.id) }
        let shortcutMap: [String: Int] = Dictionary(
            uniqueKeysWithValues: flatVisibleIds.prefix(9).enumerated().map { ($0.element, $0.offset + 1) }
        )
        let content = VStack(spacing: density == .compact ? CompactSessionRowMetrics.spacing : (density == .minimal ? 2 : 6)) {
            if onlySessionId == nil && (appState.hubSearchExpanded || !appState.hubSearchQuery.isEmpty) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                    TextField(
                        l10n["hub_search_placeholder"],
                        text: Binding(
                            get: { appState.hubSearchQuery },
                            set: { appState.hubSearchQuery = $0 }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.92))
                    .focused($inlineSearchFocused)
                    if !appState.hubSearchQuery.isEmpty {
                        Button {
                            appState.hubSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.42))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                )
                .padding(.horizontal, 8)
                .padding(.top, 2)
                .onAppear { inlineSearchFocused = true }
            }

            ForEach(displayedGroupedRows, id: \.header) { group in
                if !group.header.isEmpty {
                    HStack(spacing: 6) {
                        if let src = group.source, let icon = cliIcon(source: src) {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 14, height: 14)
                        }
                        Text(group.header)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 2)
                }

                ForEach(Array(group.rows.enumerated()), id: \.element.id) { rowIndex, row in
                    if let session = appState.sessions[row.id] {
                        let sessionId = row.id
                        let marked = markedForRemoval.contains(sessionId)
                        let card = SessionCard(
                            appState: appState,
                            sessionId: sessionId,
                            session: session,
                            isCompletion: onlySessionId != nil,
                            density: density,
                            compactProjectWidth: compactColumns.project,
                            compactStatusWidth: compactColumns.status,
                            markedForRemoval: marked,
                            isKeyboardSelected: onlySessionId == nil && appState.keyboardSelectedSessionId == sessionId,
                            shortcutIndex: onlySessionId == nil ? shortcutMap[sessionId] : nil,
                            forkBranchCount: row.descendantBranchCount,
                            isForkBranchesCollapsed: row.isCollapsed,
                            hasActiveForkBranch: row.hasActiveBranch,
                            hasUnreadForkBranch: row.hasUnreadBranch,
                            onToggleForkBranches: row.descendantBranchCount > 0 ? {
                                withAnimation(NotchAnimation.micro) {
                                    if collapsedForkParentIds.contains(sessionId) {
                                        collapsedForkParentIds.remove(sessionId)
                                    } else {
                                        collapsedForkParentIds.insert(sessionId)
                                    }
                                }
                            } : nil
                        )
                        .opacity(marked ? 0.6 : 1)
                        .accessibilityHint(marked ? Text(L10n.shared["remove_idle_sessions_marked"]) : Text(""))

                        if row.depth > 0 {
                            ForkBranchCardRow(
                                depth: row.depth,
                                isLastSibling: row.isLastSibling,
                                ancestorHasMoreSiblings: row.ancestorHasMoreSiblings
                            ) {
                                card
                            }
                        } else {
                            card
                        }

                        if density == .minimal && rowIndex < group.rows.count - 1 {
                            Rectangle()
                                .fill(Color.white.opacity(0.055))
                                .frame(height: 0.5)
                                .padding(.leading, 56)
                                .padding(.trailing, 18)
                        }
                    }
                }
            }

            if onlySessionId == nil && totalSessionCount == 0 {
                let hasAnySessions = !appState.sessions.isEmpty
                let isZh = l10n.effectiveLanguage.hasPrefix("zh")
                let emptyIcon = hasAnySessions ? "line.3.horizontal.decrease.circle" : "tray"
                let emptyMessage = hasAnySessions
                    ? (isZh ? "没有匹配的会话" : "No matching sessions")
                    : (isZh ? "暂无活跃会话" : "No active sessions")
                HStack(spacing: 8) {
                    Image(systemName: emptyIcon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.38))
                    Text(emptyMessage)
                        .font(.system(size: max(11, fontSize - 0.5), weight: .medium))
                        .foregroundStyle(.white.opacity(0.46))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            }

            // "Show all sessions" — hover with delay to expand
            if onlySessionId != nil && appState.sessions.count > 1 {
                SessionsExpandLink(count: appState.sessions.count) {
                    withAnimation(NotchAnimation.open) {
                        appState.surface = .sessionList
                        appState.cancelCompletionQueue()
                    }
                }
            }

            if canFoldIdle && (hiddenIdleCount > 0 || (showAllIdleSessions && foldableIdleCount > 0)) {
                let isZh = l10n.effectiveLanguage.hasPrefix("zh")
                Button {
                    withAnimation(reduceMotion ? nil : NotchAnimation.micro) {
                        showAllIdleSessions.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: showAllIdleSessions ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(showAllIdleSessions
                             ? (isZh ? "收起空闲会话" : "Show fewer")
                             : (isZh ? "展开其余 \(hiddenIdleCount) 条空闲会话" : "Show \(hiddenIdleCount) more idle"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.62))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.white.opacity(0.06)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
        // The same in both branches: inside the scroll view the content still
        // lays out at its natural height, so switching never flips it back.
        // Hysteresis (> 1pt) avoids subpixel feedback loops during spring animations.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { newHeight in
            if abs(contentHeight - newHeight) > 1 {
                contentHeight = newHeight
            }
        }
        .onAppear {
            if onlySessionId == nil {
                appState.lastVisibleHubSessionIds = flatVisibleIds
            }
        }
        .onChange(of: flatVisibleIds) { _, newIds in
            if onlySessionId == nil {
                appState.lastVisibleHubSessionIds = newIds
                if let sel = appState.keyboardSelectedSessionId, !newIds.contains(sel) {
                    appState.keyboardSelectedSessionId = newIds.first
                }
            }
        }
        // Cards needing you sort to the top — but not while the pointer is on
        // the list, where a card moving would put another under the cursor
        // just as it clicks. The list re-sorts once the pointer leaves. The
        // whole area counts (gaps between cards included), and a brief exit
        // past the edge doesn't release the hold.
        .contentShape(Rectangle())
        .onHover { inside in
            guard onlySessionId == nil else { return }
            thawTask?.cancel()
            thawTask = nil
            if inside {
                orderFreeze.freeze(
                    appState.sessionListOrder(),
                    statuses: appState.sessions.mapValues(\.status)
                )
            } else {
                thawTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: SessionOrderFreeze.releaseDelay)
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : NotchAnimation.micro) { orderFreeze.thaw() }
                }
            }
        }

        VStack(spacing: 0) {
            if needsScroll {
                ThinScrollView(
                    maxHeight: scrollMaxHeight,
                    selectedIndex: appState.keyboardSelectedSessionId.flatMap { flatVisibleIds.firstIndex(of: $0) },
                    totalCount: flatVisibleIds.count
                ) {
                    content
                }
                .frame(height: contentHeight > 1 ? min(contentHeight, scrollMaxHeight) : scrollMaxHeight)
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0, bottomLeadingRadius: 20,
                        bottomTrailingRadius: 20, topTrailingRadius: 0,
                        style: .continuous
                    )
                )
            } else {
                content
            }

            // Full session list only — the completion card stays focused on
            // the finished session.
            if onlySessionId == nil {
                SessionListFooter(appState: appState, showUsageStats: showUsageStats, showClaudeQuota: showClaudeQuota)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                        if abs(footerHeight - h) > 0.5 {
                            footerHeight = h
                        }
                    }
            }
        }
        .onDisappear {
            showAllIdleSessions = false
        }
    }
}

// MARK: - Plan limits (Anthropic subscription windows)

private enum QuotaStyle {
    static let normal = Color.white.opacity(0.85)
    static let warning = Color(red: 1.0, green: 0.7, blue: 0.28)
    static let critical = Color(red: 1.0, green: 0.4, blue: 0.4)
    /// A weekly window in surplus — budget worth burning before it resets.
    static let surplus = Color(red: 0.42, green: 0.85, blue: 0.58)

    static func color(_ level: ClaudeQuotaLimit.Level) -> Color {
        switch level {
        case .normal: return normal
        case .warning: return warning
        case .critical: return critical
        }
    }

    /// Chip colour for the picked window: green for a weekly in surplus,
    /// otherwise the severity colour.
    static func color(_ limit: ClaudeQuotaLimit) -> Color {
        if limit.level == .normal, ClaudeQuotaSelector.isSurplus(limit) { return surplus }
        return color(limit.level)
    }

    /// Pace mark colour: amber when spending faster than even pace, green
    /// when behind it, dim within the neutral band.
    static func color(_ tone: ClaudeQuotaLimit.Pace.Tone) -> Color {
        switch tone {
        case .ahead: return warning
        case .behind: return surplus
        case .neutral: return .white.opacity(0.4)
        }
    }

    /// "32 pts ahead of pace (≈1h36m) · runs out in 47m at this rate".
    static func paceSentence(_ pace: ClaudeQuotaLimit.Pace, l10n: L10n) -> String {
        let points = "\(abs(Int(pace.points.rounded())))"
        let span = ClaudeQuotaFormat.duration(pace.duration)
        var parts: [String]
        switch pace.tone {
        case .ahead: parts = [String(format: l10n["quota_pace_ahead"], points, span)]
        case .behind: parts = [String(format: l10n["quota_pace_behind"], points, span)]
        case .neutral: parts = [l10n["quota_pace_even"]]
        }
        if let exhaustsIn = pace.exhaustsIn {
            parts.append(String(format: l10n["quota_pace_exhausts"], ClaudeQuotaFormat.duration(exhaustsIn)))
        } else {
            parts.append(String(format: l10n["quota_pace_projected"], ClaudeQuotaFormat.percent(pace.projectedPercent)))
        }
        return parts.joined(separator: " · ")
    }

    static func label(_ limit: ClaudeQuotaLimit, l10n: L10n) -> String {
        switch limit.kind {
        case .session: return "5h"
        case .weeklyAll: return l10n["quota_week"]
        case .weeklyScoped: return limit.scopeLabel ?? l10n["quota_week"]
        }
    }

    /// One line per window for tooltips: "5h 3% · resets in 1h20m".
    static func tooltip(_ snapshot: ClaudeQuotaSnapshot, stale: Bool, l10n: L10n, now: Date = Date()) -> String {
        var lines = snapshot.ordered.map { limit -> String in
            var line = "\(label(limit, l10n: l10n)) \(ClaudeQuotaFormat.percent(limit.percent))"
            if let resetsAt = limit.resetsAt, let cd = ClaudeQuotaFormat.countdown(until: resetsAt, now: now) {
                line += " · ↻ \(cd)"
            }
            if let pace = limit.pace(now: now) {
                line += " · " + paceSentence(pace, l10n: l10n)
            }
            return line
        }
        if stale { lines.append(l10n["quota_stale"]) }
        return lines.joined(separator: "\n")
    }
}

/// How the collapsed bar makes room for the plan-limit chip.
///
/// The bar is centred on the notch, so extra width added to it is split
/// evenly: the chip, which sits in the left wing, would only get half and
/// its tail would slide under the notch. On notched screens the bar instead
/// grows by exactly what the left wing lacks and shifts left by half of it,
/// so the right wing stays put and the gap between the wings still lands on
/// the notch. Nothing is spent on the right: menu-bar space on a MacBook is
/// too scarce to pad for symmetry.
enum QuotaChipLayout {
    struct Reserve: Equatable {
        /// Added to the collapsed bar's width.
        let extraWidth: CGFloat
        /// Horizontal offset of the whole bar (negative = left).
        let shift: CGFloat

        static let none = Reserve(extraWidth: 0, shift: 0)
    }

    /// Left wing padding before the mascot, and the spacing after it.
    static let wingLeading: CGFloat = 6
    static let wingSpacing: CGFloat = 6
    /// Clearance between the chip's tail and the notch edge.
    static let notchGap: CGFloat = 4

    /// - Parameters:
    ///   - wing: base width of each wing (`compactWingWidth`).
    ///   - statusExtra: the status / tool-status reserves the bar already
    ///     splits between both wings; half of it is left-wing room.
    ///   - spareWidth: how much wider the bar can get before it runs past
    ///     the panel window (window width minus the bar without the chip).
    static func reserve(
        chipWidth: CGFloat,
        mascotSize: CGFloat,
        wing: CGFloat,
        statusExtra: CGFloat,
        hasNotch: Bool,
        spareWidth: CGFloat = .infinity
    ) -> Reserve {
        // No notch to clear: the flexible row just needs the chip's width.
        // On a wide external display at a large width scale with tool status
        // on, that can run past the window; capped, the centre tool status
        // (or the spacer) gives up the difference instead.
        guard hasNotch else {
            return Reserve(extraWidth: Swift.min(chipWidth + wingSpacing, Swift.max(0, spareWidth)), shift: 0)
        }
        let needed = wingLeading + mascotSize + wingSpacing + chipWidth + notchGap
        let room = wing + statusExtra / 2
        let missing = Swift.max(0, needed - room)
        return Reserve(extraWidth: missing, shift: -missing / 2)
    }
}

/// Reports the collapsed chip's laid-out width up to the bar for its reserve.
struct QuotaChipWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = Swift.max(value, nextValue())
    }
}

/// How the collapsed bar makes room for its right wing on a notched screen.
///
/// The right wing (quiet-hours moon, completion dot, question badge, session
/// count) sits at the bar's right end, and whatever it is wider than its room
/// reaches back under the notch. Its room is a wing plus half the status
/// reserve — enough for the count and one badge. With tool status in simple
/// mode nothing else pads it, so a waiting question's badge slid under the
/// notch and the completion dot beside it vanished behind it. The bar grows by
/// what the wing lacks and shifts right by half of it, so the left end and the
/// gap over the notch stay put — the mirror of `QuotaChipLayout`.
enum CompactRightWingLayout {
    /// - Parameter contentWidth: the right wing's laid-out width, trailing
    ///   padding included; 0 until it has been measured.
    static func missing(contentWidth: CGFloat, wing: CGFloat, statusExtra: CGFloat, hasNotch: Bool) -> CGFloat {
        guard hasNotch, contentWidth > 0 else { return 0 }
        return Swift.max(0, contentWidth + QuotaChipLayout.notchGap - (wing + statusExtra / 2))
    }
}

/// Reports the collapsed right wing's laid-out width up to the bar.
struct CompactRightWingWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = Swift.max(value, nextValue())
    }
}

/// Signed pace points hung under a percent like a subscript: drawn as an
/// overlay so it never moves or widens what it annotates.
private struct QuotaPaceMark: ViewModifier {
    let pace: ClaudeQuotaLimit.Pace?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let pace {
                Text(ClaudeQuotaFormat.paceDelta(pace.points))
                    .font(.system(size: 7, weight: .medium, design: .monospaced))
                    .foregroundStyle(QuotaStyle.color(pace.tone))
                    .fixedSize()
                    // Bottom-aligned, then pushed down by about its own line
                    // height so it hangs just under the percent.
                    .offset(y: 7.5)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Collapsed-island chip: window label, a 9pt ring, and percent with its
/// pace mark hung underneath.
struct QuotaChip: View {
    let limit: ClaudeQuotaLimit
    let snapshot: ClaudeQuotaSnapshot
    let stale: Bool
    /// Whether the pace mark has room under the percent (see `paceFits`).
    let showsPace: Bool
    @ObservedObject private var l10n = L10n.shared

    /// Longest window label the chip shows. A model-scoped window is named by
    /// the server, and a long display name would push the bar past the panel
    /// window; the tooltip still shows it in full.
    static let maxLabelLength = 8

    /// The pace mark hangs under the percent, inside a wing as tall as the
    /// mascot. Below this mascot size (a menu-bar-height bar, ≈25pt) there is
    /// no room for it and it would be cut in half; the tooltip still has it.
    static func paceFits(mascotSize: CGFloat) -> Bool { mascotSize >= 24 }

    static func label(for limit: ClaudeQuotaLimit, l10n: L10n) -> String {
        let full = QuotaStyle.label(limit, l10n: l10n)
        guard full.count > maxLabelLength else { return full }
        return full.prefix(maxLabelLength - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// First-frame guess at the chip's width before it is measured: ring and
    /// percent plus the window label (10pt monospaced ≈ 6.2pt per glyph).
    static func estimatedWidth(for limit: ClaudeQuotaLimit) -> CGFloat {
        38 + CGFloat(label(for: limit, l10n: L10n.shared).count) * 6.2
    }

    init(limit: ClaudeQuotaLimit, snapshot: ClaudeQuotaSnapshot, stale: Bool, showsPace: Bool) {
        self.limit = limit
        self.snapshot = snapshot
        self.stale = stale
        self.showsPace = showsPace
    }

    /// Shared resolution for the chip's limit so the bar width and the wing
    /// agree on whether it is shown.
    static func limit(appState: AppState, enabled: Bool, modeRaw: String) -> ClaudeQuotaLimit? {
        guard enabled, let mode = ClaudeQuotaChipMode(rawValue: modeRaw), mode != .off,
              let snapshot = appState.claudeQuota.snapshot else { return nil }
        return ClaudeQuotaSelector.pick(from: snapshot, mode: mode)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            chip(now: context.date)
        }
    }

    private func chip(now: Date) -> some View {
        let color = QuotaStyle.color(limit)
        return HStack(spacing: 3) {
            // Which window this is: 5h / week / model name.
            Text(Self.label(for: limit, l10n: l10n))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
            ZStack {
                Circle().stroke(.white.opacity(0.18), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: min(limit.percent / 100, 1))
                    .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 9, height: 9)
            Text(ClaudeQuotaFormat.percent(limit.percent))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
                .modifier(QuotaPaceMark(pace: showsPace ? limit.pace(now: now) : nil))
        }
        .opacity(stale ? 0.55 : 1)
        .help(QuotaStyle.tooltip(snapshot, stale: stale, l10n: l10n, now: now))
    }
}

// MARK: - Session list footer (plan limits, token usage)

/// Which lines the session list's footer shows.
struct SessionListFooterContent: Equatable {
    /// Plan limits on one line, the token totals in its tooltip.
    var limits = false
    /// The token totals in words, on a line of their own.
    var tokens = false
    /// "Plan limits: could not reach Anthropic" — limits on, nothing fetched.
    var quotaMessage = false

    /// With plan limits on and fetched, they lead and the tokens fold into
    /// their line; otherwise (setting off, first fetch pending or failed) the
    /// token line shows as before, with the fetch error under it.
    static func resolve(showClaudeQuota: Bool, hasSnapshot: Bool, hasError: Bool, hasUsage: Bool) -> Self {
        if showClaudeQuota && hasSnapshot { return Self(limits: true) }
        return Self(tokens: hasUsage, quotaMessage: showClaudeQuota && hasError)
    }
}

/// The footer's words: token totals ("last 5h: 422K in · 96K out") and the
/// plan-limit tooltip ("5h 64% · resets in 2h20m · …").
enum UsageFooterText {
    /// A model-scoped window is named by the server; past this many
    /// characters the line shows it cut, the tooltip in full.
    static let maxWindowLabelLength = 10

    /// Token usage worth a footer: the setting is on and there is some.
    static func shownUsage(_ usage: ClaudeUsageScanner.Snapshot?, enabled: Bool) -> ClaudeUsageScanner.Snapshot? {
        guard enabled, let usage, !(usage.last5h.isEmpty && usage.today.isEmpty) else { return nil }
        return usage
    }

    /// "422K in · 96K out". In is billed input: new input plus cache writes.
    static func inOut(_ totals: ClaudeUsageTotals, l10n: L10n) -> String {
        String(
            format: l10n["usage_in_out"],
            ClaudeUsageScanner.formatTokens(totals.inputTokens + totals.cacheCreationTokens),
            ClaudeUsageScanner.formatTokens(totals.outputTokens)
        )
    }

    /// "last 5h: 422K in · 96K out"
    static func last5h(_ usage: ClaudeUsageScanner.Snapshot, l10n: L10n) -> String {
        String(format: l10n["usage_span"], l10n["usage_last_5h"], inOut(usage.last5h, l10n: l10n))
    }

    /// "Today: 922K in · 233K out"
    static func today(_ usage: ClaudeUsageScanner.Snapshot, l10n: L10n) -> String {
        String(format: l10n["usage_span"], l10n["usage_today"], inOut(usage.today, l10n: l10n))
    }

    /// Capitalises a span that starts a line ("last 5h" → "Last 5h").
    static func leading(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Token totals for a tooltip: where they come from, then each window
    /// with what its "in" is made of.
    static func usageTooltip(_ usage: ClaudeUsageScanner.Snapshot, l10n: L10n) -> String {
        func breakdown(_ t: ClaudeUsageTotals) -> String {
            "  " + String(
                format: l10n["usage_tooltip_breakdown"],
                ClaudeUsageScanner.formatTokens(t.inputTokens),
                ClaudeUsageScanner.formatTokens(t.cacheCreationTokens),
                ClaudeUsageScanner.formatTokens(t.cacheReadTokens)
            )
        }
        return [
            l10n["usage_tooltip_title"],
            leading(last5h(usage, l10n: l10n)), breakdown(usage.last5h),
            today(usage, l10n: l10n), breakdown(usage.today),
        ].joined(separator: "\n")
    }

    /// The footer's name for a window: "5h", "Week", or the model's name, cut
    /// to `maxWindowLabelLength`.
    static func windowLabel(_ limit: ClaudeQuotaLimit, l10n: L10n) -> String {
        let full = QuotaStyle.label(limit, l10n: l10n)
        guard full.count > maxWindowLabelLength else { return full }
        return full.prefix(maxWindowLabelLength - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Colour level in the footer: the server's severity, raised to a warning
    /// near the cap (the alert threshold the chip's Auto mode uses) in case
    /// the server still calls it normal there.
    static func level(_ limit: ClaudeQuotaLimit) -> ClaudeQuotaLimit.Level {
        if limit.level == .normal, limit.percent >= ClaudeQuotaSelector.alertPercent { return .warning }
        return limit.level
    }

    /// "5h 64% · resets in 2h20m · 11 pts ahead of even pace (≈33m) · runs
    /// out in 1h40m at this rate".
    static func limitLine(_ limit: ClaudeQuotaLimit, l10n: L10n, now: Date) -> String {
        var parts = ["\(QuotaStyle.label(limit, l10n: l10n)) \(ClaudeQuotaFormat.percent(limit.percent))"]
        if let resetsAt = limit.resetsAt, let countdown = ClaudeQuotaFormat.countdown(until: resetsAt, now: now) {
            parts.append(String(format: l10n["quota_resets_in"], countdown))
        }
        if let pace = limit.pace(now: now) {
            parts.append(QuotaStyle.paceSentence(pace, l10n: l10n))
        }
        return parts.joined(separator: " · ")
    }

    /// The limit line's tooltip: every window with its reset and pace, a
    /// stale note, then the token totals the line no longer shows.
    static func limitsTooltip(
        _ snapshot: ClaudeQuotaSnapshot,
        stale: Bool,
        usage: ClaudeUsageScanner.Snapshot?,
        l10n: L10n,
        now: Date
    ) -> String {
        var lines = snapshot.ordered.map { limitLine($0, l10n: l10n, now: now) }
        if stale { lines.append(l10n["quota_stale"]) }
        if let usage { lines += ["", usageTooltip(usage, l10n: l10n)] }
        return lines.joined(separator: "\n")
    }
}

/// The session list's footer (SessionListFooterContent): plan limits first
/// when they're on, otherwise the token totals in words.
private struct SessionListFooter: View {
    var appState: AppState
    let showUsageStats: Bool
    let showClaudeQuota: Bool

    var body: some View {
        let usage = UsageFooterText.shownUsage(appState.claudeUsage, enabled: showUsageStats)
        let snapshot = appState.claudeQuota.snapshot
        let error = appState.claudeQuota.lastError
        let content = SessionListFooterContent.resolve(
            showClaudeQuota: showClaudeQuota,
            hasSnapshot: snapshot != nil,
            hasError: error != nil,
            hasUsage: usage != nil
        )
        if content.limits, let snapshot {
            QuotaFooterLine(snapshot: snapshot, error: error, usage: usage)
        }
        if content.tokens, let usage {
            UsageFooterLine(usage: usage)
        }
        if content.quotaMessage, let error {
            QuotaFooterMessage(error: error)
        }
    }
}

/// Plan limits on one line, what can stop you first: each window's bar,
/// percent (warning colours near the cap) and reset countdown, then the
/// token sparkline. Token totals and pace numbers are in the tooltip.
private struct QuotaFooterLine: View {
    let snapshot: ClaudeQuotaSnapshot
    let error: ClaudeQuotaClientError?
    let usage: ClaudeUsageScanner.Snapshot?
    @ObservedObject private var l10n = L10n.shared

    static let barWidth: CGFloat = 46

    var body: some View {
        // Countdowns tick once a minute; the panel is only open briefly.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date
            let tooltip = UsageFooterText.limitsTooltip(
                snapshot, stale: error != nil, usage: usage, l10n: l10n, now: now
            )
            HStack(spacing: 8) {
                // Too narrow for every window with its countdown (long
                // model name, large text): the countdowns go first, to the
                // tooltip.
                ViewThatFits(in: .horizontal) {
                    windows(now: now, countdowns: true)
                    windows(now: now, countdowns: false)
                }
                Spacer(minLength: 0)
                if error != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(QuotaStyle.warning)
                        .help(l10n["quota_stale"])
                }
                if let usage {
                    UsageSparkline(buckets: usage.hourlyOutputTokens)
                }
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .padding(.horizontal, 14)
            .padding(.top, 7)
            .padding(.bottom, 9)
            .contentShape(Rectangle())
            .help(tooltip)
            // The tooltip is the whole story, tokens included.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tooltip)
        }
    }

    private func windows(now: Date, countdowns: Bool) -> some View {
        HStack(spacing: 12) {
            ForEach(Array(snapshot.ordered.enumerated()), id: \.offset) { _, limit in
                segment(limit, now: now, countdown: countdowns)
            }
        }
        .lineLimit(1)
    }

    private func segment(_ limit: ClaudeQuotaLimit, now: Date, countdown: Bool) -> some View {
        let color = QuotaStyle.color(UsageFooterText.level(limit))
        return HStack(spacing: 5) {
            Text(UsageFooterText.windowLabel(limit, l10n: l10n))
                .foregroundStyle(.white.opacity(0.6))
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.14))
                Capsule().fill(color)
                    .frame(width: Self.barWidth * min(limit.percent / 100, 1))
                // Even-pace tick: where usage would be if spread evenly.
                if let elapsed = limit.elapsedFraction(now: now) {
                    Rectangle()
                        .fill(.white.opacity(0.6))
                        .frame(width: 1, height: 8)
                        .offset(x: Self.barWidth * elapsed - 0.5)
                }
            }
            .frame(width: Self.barWidth, height: 5)
            Text(ClaudeQuotaFormat.percent(limit.percent))
                .fontWeight(.semibold)
                .foregroundStyle(color)
            if countdown, let resetsAt = limit.resetsAt,
               let left = ClaudeQuotaFormat.countdown(until: resetsAt, now: now) {
                Text(left)
                    .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .fixedSize()
    }
}

/// Footer fallback when there is no snapshot yet but the fetch failed.
private struct QuotaFooterMessage: View {
    let error: ClaudeQuotaClientError
    @ObservedObject private var l10n = L10n.shared

    private var text: String {
        switch error {
        case .unauthorized, .noCredential: return l10n["quota_login_needed"]
        default: return l10n["quota_unreachable"]
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 9, weight: .semibold))
            Text(text)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(.white.opacity(0.55))
        .padding(.horizontal, 14)
        .padding(.top, 5)
        .padding(.bottom, 8)
        .help(text)
    }
}

/// Token totals from the local Claude transcripts, in words: "Claude · last
/// 5h: 422K in · 96K out   Today: 922K in · 233K out". "In" is billed input
/// (new input + cache writes); the tooltip breaks it down.
private struct UsageFooterLine: View {
    let usage: ClaudeUsageScanner.Snapshot
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let last5h = UsageFooterText.last5h(usage, l10n: l10n)
        let today = UsageFooterText.today(usage, l10n: l10n)
        let tooltip = UsageFooterText.usageTooltip(usage, l10n: l10n)
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "gauge.with.needle")
                .font(.system(size: 9, weight: .semibold))
            // A long translation ("Eingabe" / "Ausgabe") sheds the "Claude ·"
            // lead, then takes a second line rather than cut a number off.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    span5h(last5h, brand: true)
                    Text(today)
                }
                .fixedSize()
                HStack(spacing: 14) {
                    span5h(last5h, brand: false)
                    Text(today)
                }
                .fixedSize()
                VStack(alignment: .leading, spacing: 3) {
                    span5h(last5h, brand: true)
                    Text(today)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            Spacer(minLength: 8)
            UsageSparkline(buckets: usage.hourlyOutputTokens)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(.white.opacity(0.6))
        .padding(.horizontal, 14)
        .padding(.top, 5)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .help(tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tooltip)
    }

    /// "Claude · last 5h: 422K in · 96K out", or without the lead
    /// ("Last 5h: …").
    private func span5h(_ last5h: String, brand: Bool) -> some View {
        HStack(spacing: 5) {
            if brand {
                Text("Claude").fontWeight(.semibold)
                Text("·").foregroundStyle(.white.opacity(0.5))
                Text(last5h)
            } else {
                Text(UsageFooterText.leading(last5h))
            }
        }
    }
}

/// Trailing-hours output-token activity, one 2.5pt bar per hour (right = now).
private struct UsageSparkline: View {
    let buckets: [Int]

    var body: some View {
        let peak = max(buckets.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(Array(buckets.enumerated()), id: \.offset) { _, value in
                RoundedRectangle(cornerRadius: 0.75)
                    .fill(.white.opacity(value == 0 ? 0.12 : 0.45))
                    .frame(width: 2.5, height: max(1.5, CGFloat(value) / CGFloat(peak) * 10))
            }
        }
        .frame(height: 10, alignment: .bottom)
        // Decorative: the tooltip and the line's label carry the numbers.
        .accessibilityHidden(true)
    }
}

/// Thin overlay scrollbar via NSScrollView — ignores system "show scrollbar" preference.
private struct ThinScrollView<Content: View>: NSViewRepresentable {
    let maxHeight: CGFloat
    var selectedIndex: Int? = nil
    var totalCount: Int = 0
    @ViewBuilder let content: Content

    /// The height cap, kept so it can follow `maxHeight` (the session list
    /// gives up room to the remove-idle banner while it is up).
    final class Coordinator {
        var maxHeightConstraint: NSLayoutConstraint?
        var lastScrolledIndex: Int?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// AppKit puts the system's preferred style back (legacy with a mouse
    /// attached or "Show scroll bars: Always") on its own schedule; a legacy
    /// scroller took 13pt off the session list's width until the next update.
    /// Also accept first-mouse clicks inside the non-activating floating panel
    /// so clicking a session card jumps on the very first click instead of being
    /// swallowed to activate the scroll view.
    private final class OverlayScrollView: NSScrollView {
        override var scrollerStyle: NSScroller.Style {
            get { super.scrollerStyle }
            set { super.scrollerStyle = .overlay }
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private final class FirstMouseHostingView<HostedContent: View>: NSHostingView<HostedContent> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.makeKey()
            super.mouseDown(with: event)
        }
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = OverlayScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScroller?.controlSize = .mini
        scrollView.drawsBackground = false
        scrollView.scrollerKnobStyle = .light

        let hosting = FirstMouseHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = hosting

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        let maxHeightConstraint = scrollView.heightAnchor.constraint(lessThanOrEqualToConstant: maxHeight)
        context.coordinator.maxHeightConstraint = maxHeightConstraint
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            maxHeightConstraint,
        ])

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        if let hosting = scrollView.documentView as? NSHostingView<Content> {
            hosting.rootView = content
        }
        if let constraint = context.coordinator.maxHeightConstraint, constraint.constant != maxHeight {
            constraint.constant = maxHeight
        }
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScroller?.controlSize = .mini

        if selectedIndex != context.coordinator.lastScrolledIndex {
            context.coordinator.lastScrolledIndex = selectedIndex
            if let idx = selectedIndex, totalCount > 0 {
                let count = totalCount
                DispatchQueue.main.async {
                    guard let docView = scrollView.documentView else { return }
                    let docBounds = docView.bounds
                    guard docBounds.height > 1 else { return }
                    let rowH = docBounds.height / CGFloat(count)
                    let targetRect = NSRect(
                        x: 0,
                        y: CGFloat(idx) * rowH,
                        width: docBounds.width,
                        height: rowH
                    )
                    docView.scrollToVisible(targetRect)
                }
            }
        }
    }
}

/// The card header's git branch next to a long project name.
enum BranchLabelMetrics {
    /// Characters a squeezed branch keeps. The project name outranks it,
    /// and with no floor a long name left the branch an icon and "…".
    static let minimumCharacters = 12

    /// The branch's full width when it is short, else room for
    /// `minimumCharacters` (middle-truncated).
    static func minimumWidth(for label: String, fontSize: CGFloat) -> CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .medium)
        let glyph = ("M" as NSString).size(withAttributes: [.font: font]).width
        let full = (label as NSString).size(withAttributes: [.font: font]).width
        return (min(full, glyph * CGFloat(minimumCharacters)) + 1).rounded(.up)
    }
}

private struct SessionIdentityLine: View {
    let session: SessionSnapshot
    let sessionId: String
    let projectFontSize: CGFloat
    let projectColor: Color
    let sessionFontSize: CGFloat
    let sessionColor: Color
    let dividerColor: Color
    var allowsPromptFallback: Bool = true
    var isHovered: Bool = false
    var minimalHierarchy: Bool = false
    @AppStorage(SettingsKey.showGitBranch) private var showGitBranch = SettingsDefaults.showGitBranch
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName

    var body: some View {
        if minimalHierarchy {
            minimalLine
        } else {
            line
        }
    }

    /// Minimal list hierarchy: session title leads in semibold; git branch appears only on hover.
    private var minimalLine: some View {
        let headline = session.headline(showProjectName: showProjectName)
        let promptFallback = (headline.trailingSessionLabel == nil && headline.kind == .project && allowsPromptFallback)
            ? SessionTextSanitizer.fallbackPromptHeadline(session.lastUserPrompt)
            : nil
        let primaryText = headline.trailingSessionLabel ?? promptFallback ?? headline.text
        return HStack(spacing: 5) {
            Text(primaryText)
                .font(.system(size: projectFontSize, weight: .semibold))
                .foregroundStyle(projectColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(2)

            if showGitBranch, isHovered, let branch = session.gitBranch {
                let label = session.gitIsWorktree ? "\(branch) ⧉" : branch
                HStack(spacing: 2) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: max(sessionFontSize - 1, 8.5), weight: .medium))
                    Text(label)
                        .font(.system(size: sessionFontSize, weight: .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .help(label)
                .foregroundStyle(sessionColor.opacity(0.68))
                .layoutPriority(1)
            }
        }
    }

    private var line: some View {
        let headline = session.headline(showProjectName: showProjectName)
        let promptFallback = (headline.trailingSessionLabel == nil && headline.kind == .project && allowsPromptFallback)
            ? SessionTextSanitizer.fallbackPromptHeadline(session.lastUserPrompt)
            : nil
        return HStack(spacing: 4) {
            if headline.kind == .project {
                ProjectNameLink(
                    name: headline.text,
                    cwd: session.cwd,
                    isInteractive: !session.isRemote,
                    fontSize: projectFontSize,
                    color: projectColor
                )
                .layoutPriority(2)
            } else {
                // Project name hidden: no folder link and no path tooltip either,
                // or hovering the card would still reveal it.
                Text(headline.text)
                    .font(.system(size: projectFontSize, weight: .bold, design: .monospaced))
                    .foregroundStyle(projectColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(2)
            }

            if showGitBranch, let branch = session.gitBranch {
                let label = session.gitIsWorktree ? "\(branch) ⧉" : branch
                HStack(spacing: 2) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: max(sessionFontSize - 1, 8.5), weight: .medium))
                    Text(label)
                        .font(.system(size: sessionFontSize, weight: .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(minWidth: BranchLabelMetrics.minimumWidth(for: label, fontSize: sessionFontSize))
                }
                .help(label)
                .foregroundStyle(sessionColor.opacity(0.68))
                .layoutPriority(1)
            }

            if let sessionLabel = headline.trailingSessionLabel {
                Text("·")
                    .font(.system(size: sessionFontSize, weight: .semibold))
                    .foregroundStyle(dividerColor)
                    .lineLimit(1)
                    .fixedSize()

                Text(sessionLabel)
                    .font(.system(size: projectFontSize - 0.5, weight: .semibold))
                    .foregroundStyle(projectColor.opacity(0.88))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
            } else if let promptFallback {
                Text("·")
                    .font(.system(size: sessionFontSize, weight: .semibold))
                    .foregroundStyle(dividerColor)
                    .lineLimit(1)
                    .fixedSize()

                Text(promptFallback)
                    .font(.system(size: projectFontSize - 0.5, weight: .medium))
                    .foregroundStyle(sessionColor.opacity(0.82))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
            }
        }
    }
}

private struct ProjectNameLink: View {
    let name: String
    let cwd: String?
    let isInteractive: Bool
    let fontSize: CGFloat
    let color: Color

    var body: some View {
        Text(name)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

/// A folder a hook named (the session's cwd), as something safe to hand to
/// Finder.
enum HookFolder {
    /// `path` when it is a folder Finder shows — nil for a file, an app or
    /// other package, or nothing at all. The path arrives in a hook payload,
    /// and opening an app bundle or a script launches it.
    static func openableURL(_ path: String, fileManager: FileManager = .default) -> URL? {
        guard path.hasPrefix("/") else { return nil }
        let resolved = (path as NSString).resolvingSymlinksInPath
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: resolved, isDirectory: &isDirectory),
              isDirectory.boolValue,
              !NSWorkspace.shared.isFilePackage(atPath: resolved) else { return nil }
        return URL(fileURLWithPath: path)
    }
}

private struct SessionsExpandLink: View {
    let count: Int
    let action: () -> Void
    @State private var hovering = false
    @State private var hoverTimer: Timer?

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Rectangle().fill(.white.opacity(0.15)).frame(height: 1)
                Text("\(count) \(L10n.shared["n_sessions"])")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(hovering ? 0.75 : 0.55))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(hovering ? 0.5 : 0.3))
                Rectangle().fill(.white.opacity(0.15)).frame(height: 1)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in
            withAnimation(NotchAnimation.micro) { hovering = h }
            hoverTimer?.invalidate()
            hoverTimer = nil
            if h {
                hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { _ in
                    Task { @MainActor in
                        hoverTimer = nil
                        action()
                    }
                }
            }
        }
        .onDisappear {
            hoverTimer?.invalidate()
            hoverTimer = nil
        }
    }
}

func shouldTriggerJumpFailureFeedback(_ jumpChecks: [Bool]) -> Bool {
    !jumpChecks.contains(true)
}

/// Namespace for jump animation utilities shared between ApprovalBar and SessionCard
enum JumpAnimationHelper {
    static let shakeSequence = [8, -8, 6, -6, 3, -3, 0]
    static let shakeStepDuration: UInt64 = 35_000_000

    @MainActor
    static func runShake(offset: Binding<CGFloat>) async {
        for value in shakeSequence {
            withAnimation(.easeInOut(duration: 0.035)) {
                offset.wrappedValue = CGFloat(value)
            }
            try? await Task.sleep(nanoseconds: shakeStepDuration)
        }
    }
}

enum JumpValidationOutcome: Equatable {
    case success
    case failed
    case cancelled
}

func evaluateJumpValidation(
    delays: [UInt64],
    isCancelled: () -> Bool = { Task.isCancelled },
    sleep: (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) },
    checkSucceeded: () async -> Bool
) async -> JumpValidationOutcome {
    for delay in delays {
        await sleep(delay)
        if isCancelled() { return .cancelled }
        if await checkSucceeded() { return .success }
    }

    return isCancelled() ? .cancelled : .failed
}

/// Which notch card a click-to-jump was started from.
///
/// The jump validation runs asynchronously, so by the time it lands the panel
/// may already be showing a different card. Collapsing on a surface the jump
/// did not originate from would discard a live card the user never touched —
/// the same class of cross-card mix-up as #308.
enum NotchCardKind: Equatable {
    case approval
    case question

    /// Is `surface` still the card this jump started from?
    func matches(_ surface: IslandSurface) -> Bool {
        switch (self, surface) {
        case (.approval, .approvalCard), (.question, .questionCard):
            return true
        default:
            return false
        }
    }
}

/// Retry schedule for checking whether a click-to-jump actually landed.
let sessionJumpValidationDelays: [UInt64] = [120_000_000, 320_000_000, 640_000_000]

/// Did the terminal owning `session` come to the front, onto the session?
func sessionJumpSucceeded(_ session: SessionSnapshot) async -> Bool {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            continuation.resume(returning: TerminalVisibilityDetector.didJumpLand(session))
        }
    }
}

/// Shared click-to-jump driver for the notch cards (approval + question).
///
/// Both cards behave identically on click: activate the owning terminal, then
/// poll a few times to see whether the jump landed — collapsing the notch on
/// success, error sound + shake on failure. Only the surface allowed to
/// collapse differs, which is what `kind` selects.
///
/// Returns the validation task so the caller can cancel it on disappear, or
/// nil when there is nothing to validate.
@MainActor
func startNotchCardJump(
    kind: NotchCardKind,
    session: SessionSnapshot?,
    sessionId: String,
    appState: AppState,
    autoCollapseAfterJump: Bool,
    shakeOffset: Binding<CGFloat>,
    delays: [UInt64] = sessionJumpValidationDelays
) -> Task<Void, Never>? {
    // Session may be nil if it was removed while the card is still visible
    guard let session else {
        return Task { @MainActor in
            SoundManager.shared.preview("8bit_error")
            await JumpAnimationHelper.runShake(offset: shakeOffset)
        }
    }

    // Remote sessions have no local terminal to focus; an unverified harness
    // (T3 Code server whose URL is unknown) has nowhere to go either.
    guard session.canJumpFromNotch else { return nil }

    appState.markSessionRead(sessionId)
    TerminalActivator.activate(session: session, sessionId: sessionId)

    guard autoCollapseAfterJump else { return nil }

    // Validate jump: retry 3x with increasing delays (120ms, 320ms, 640ms)
    // Collapse on success; play error sound + shake on failure
    return Task {
        let outcome = await evaluateJumpValidation(
            delays: delays,
            checkSucceeded: { await sessionJumpSucceeded(session) }
        )

        switch outcome {
        case .success:
            guard !Task.isCancelled else { return }
            // Auto-collapse to collapsed surface on successful jump
            await MainActor.run {
                guard kind.matches(appState.surface) else { return }
                withAnimation(NotchAnimation.close) {
                    appState.surface = .collapsed
                }
            }
        case .failed:
            guard !Task.isCancelled else { return }
            await MainActor.run {
                SoundManager.shared.preview("8bit_error")
            }
            guard !Task.isCancelled else { return }
            await JumpAnimationHelper.runShake(offset: shakeOffset)
        case .cancelled:
            return
        }
    }
}

enum ApprovalInlineSummary: Equatable {
    case text(String)
    case bashCommand(String)
}

func approvalInlineSummary(tool: String, toolDescription: String?, toolInput: [String: Any]?) -> ApprovalInlineSummary? {
    let desc = toolDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let desc, !desc.isEmpty {
        return .text(desc)
    }
    if tool == "Bash", let cmd = toolInput?["command"] as? String {
        let trimmed = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return .bashCommand(trimmed)
        }
    }
    return nil
}

/// Indented tree-branch wrapper for forked Claude Desktop conversations
/// (`(fork)` / `btw:` side-chats) nested directly beneath their parent card.
private struct ForkBranchCardRow<Content: View>: View {
    let depth: Int
    let isLastSibling: Bool
    let ancestorHasMoreSiblings: [Bool]
    @ViewBuilder let content: () -> Content

    private var indentPerLevel: CGFloat { 16 }

    var body: some View {
        let totalIndent = CGFloat(depth) * indentPerLevel
        HStack(spacing: 0) {
            Color.clear
                .frame(width: totalIndent)
                .overlay {
                    Canvas { context, size in
                        let stroke = Color.white.opacity(0.20)
                        let lineWidth: CGFloat = 1.2
                        let step = indentPerLevel

                        // Ancestor continuation verticals for multi-level forks.
                        for (level, hasMore) in ancestorHasMoreSiblings.enumerated() where hasMore {
                            let x = CGFloat(level) * step + step * 0.55 + 6
                            var path = Path()
                            path.move(to: CGPoint(x: x, y: -4))
                            path.addLine(to: CGPoint(x: x, y: size.height + 4))
                            context.stroke(path, with: .color(stroke), lineWidth: lineWidth)
                        }

                        // Current branch connector (rounded ├ or └ into the card).
                        let x = CGFloat(max(0, depth - 1)) * step + step * 0.55 + 6
                        let midY = min(22, size.height * 0.5)
                        let radius: CGFloat = 5
                        let endX = size.width + 5

                        var branch = Path()
                        branch.move(to: CGPoint(x: x, y: -4))
                        branch.addLine(to: CGPoint(x: x, y: midY - radius))
                        branch.addQuadCurve(
                            to: CGPoint(x: x + radius, y: midY),
                            control: CGPoint(x: x, y: midY)
                        )
                        branch.addLine(to: CGPoint(x: endX, y: midY))
                        context.stroke(
                            branch,
                            with: .color(stroke),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                        )

                        if !isLastSibling {
                            var tail = Path()
                            tail.move(to: CGPoint(x: x, y: midY - radius))
                            tail.addLine(to: CGPoint(x: x, y: size.height + 4))
                            context.stroke(tail, with: .color(stroke), lineWidth: lineWidth)
                        }
                    }
                    .allowsHitTesting(false)
                }

            content()
        }
    }
}

private struct SessionCard: View {
    var appState: AppState
    let sessionId: String
    let session: SessionSnapshot
    var isCompletion: Bool = false
    var density: SessionListDensity = .comfortable
    /// Compact rows: column widths every row shares, so the words line up.
    var compactProjectWidth: CGFloat = 150
    var compactStatusWidth: CGFloat = 64
    /// The remove-idle banner is up and would take this card.
    var markedForRemoval = false
    /// Highlighted via keyboard navigation (`↑`/`↓`, `Ctrl+P`/`Ctrl+N`).
    var isKeyboardSelected: Bool = false
    /// 1-based quick-jump slot (`⌘1`..`⌘9`) when shown in the expanded Hub list.
    var shortcutIndex: Int? = nil
    /// Number of visible forked child conversations nested below this card.
    var forkBranchCount: Int = 0
    var isForkBranchesCollapsed: Bool = false
    var hasActiveForkBranch: Bool = false
    var hasUnreadForkBranch: Bool = false
    var onToggleForkBranches: (() -> Void)? = nil
    @State private var hovering = false
    @State private var failureShakeOffset: CGFloat = 0
    @State private var jumpValidationTask: Task<Void, Never>?
    @AppStorage(SettingsKey.showToolStatus) private var showToolStatus = SettingsDefaults.showToolStatus
    @State private var showApprovalDetails = false
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize
    @AppStorage(SettingsKey.aiMessageLines) private var aiMessageLines = SettingsDefaults.aiMessageLines
    @AppStorage(SettingsKey.showAgentDetails) private var showAgentDetails = SettingsDefaults.showAgentDetails
    @AppStorage(SettingsKey.autoCollapseAfterSessionJump) private var autoCollapseAfterSessionJump = SettingsDefaults.autoCollapseAfterSessionJump
    @AppStorage(SettingsKey.showTaskProgress) private var showTaskProgress = SettingsDefaults.showTaskProgress
    @AppStorage(SettingsKey.taskProgressStyle) private var taskProgressStyleRaw = SettingsDefaults.taskProgressStyle
    @AppStorage(SettingsKey.panelAccentTheme) private var panelAccentThemeRaw = SettingsDefaults.panelAccentTheme
    @Environment(\.notchGlassSurface) private var isGlassSurface
    @AppStorage(SettingsKey.showSessionRecap) private var showSessionRecap = SettingsDefaults.showSessionRecap
    @AppStorage(SettingsKey.showModelLabel) private var showModelLabel = SettingsDefaults.showModelLabel
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    @AppStorage(SettingsKey.interfaceStyle) private var interfaceStyleRaw = SettingsDefaults.interfaceStyle
    private var isMinimalStyle: Bool { InterfaceStyle(storedValue: interfaceStyleRaw).isMinimal }
    private var fontSize: CGFloat { CGFloat(contentFontSize) }
    private var aiLineLimit: Int? { aiMessageLines > 0 ? aiMessageLines : nil }
    private var approvalQueueIndex: Int? {
        appState.permissionQueue.firstIndex { ($0.event.sessionId ?? "default") == sessionId }
    }
    private var isActiveApproval: Bool { approvalQueueIndex == 0 }
    /// Cursor is blocked on a question answered inside its own UI (#265) —
    /// a display-only wait with no in-panel answer flow.
    private var showsExternalCursorQuestion: Bool {
        session.status == .waitingQuestion && session.cursorPendingQuestion != nil
    }
    /// A question waiting on this session that is not on screen (auto-expand
    /// off, Smart Suppress, or queued behind another card): the card itself
    /// cannot answer it, so it offers the way to its card rather than only a
    /// jump to the terminal.
    private var showsQuestionWaitingRow: Bool {
        session.status == .waitingQuestion
            && !showsExternalCursorQuestion
            && appState.pendingQuestion(forSession: sessionId) != nil
            && appState.surface.questionSessionId != sessionId
    }
    private var cardStatus: SessionCardStatus { SessionCardStatus(session) }
    /// The completion card is a full card whatever the density.
    private var isCompactRow: Bool { density == .compact && !isCompletion }
    private var isMinimalRow: Bool { density == .minimal && !isCompletion }
    private var chipFontSize: CGFloat { SessionStatusChip.fontSize(content: fontSize) }
    private var buttonFontSize: CGFloat { max(10, fontSize) }
    /// Matches `SessionHubPalette.unreadAccent` (`● 未读` badge and filter tab)
    /// so unread cards stand out as one unified visual language.
    private static let unreadFrameColor = Color(red: 0.28, green: 0.80, blue: 1.0)

    /// What the card's live row shows: the running tool, or that the model is
    /// thinking. A card waiting on you shows its request instead, so only a
    /// tool that is not already on an approval row appears there.
    private enum LiveRow: Equatable {
        case tool(String)
        case thinking
    }

    private var liveRow: LiveRow? {
        switch cardStatus {
        case .working, .thinking:
            return session.currentTool.map(LiveRow.tool) ?? .thinking
        case .needsYou:
            guard !showsExternalCursorQuestion,
                  !(session.status == .waitingApproval && approvalQueueIndex != nil),
                  let tool = session.currentTool else { return nil }
            return .tool(tool)
        case .done, .idle, .stopped, .error:
            return nil
        }
    }

    private var shouldShowTerminalBadge: Bool {
        !(session.isNativeAppMode && !session.isRemote && session.multiplexerLabel == nil)
    }

    private var hoverActionsView: some View {
        SessionCardHoverActionsView(
            isPinned: appState.isSessionPinned(sessionId),
            isArchived: appState.isSessionArchived(sessionId),
            onToggleArchive: { appState.toggleSessionArchive(sessionId) },
            onTogglePin: { appState.toggleSessionPin(sessionId) },
            onRemove: { appState.removeSingleSessionCard(sessionId) },
            l10n: L10n.shared
        )
    }

    var body: some View {
        let isArchived = !isCompletion && appState.isSessionArchived(sessionId)
        Group {
            if isMinimalRow {
                minimalBody
            } else if isCompactRow {
                compactBody
            } else {
                comfortableBody
            }
        }
        .opacity(isArchived && !markedForRemoval ? 0.74 : 1.0)
        .modifier(ReplyLinks())
        .offset(x: failureShakeOffset)
        .contentShape(Rectangle())
        .onTapGesture { handleSessionClick() }
        .contextMenu {
            SessionCardHubContextMenu(
                isUnread: appState.isSessionUnread(sessionId),
                isPinned: appState.isSessionPinned(sessionId),
                isArchived: appState.isSessionArchived(sessionId),
                bypassMode: appState.bypassMode(forSession: sessionId),
                hasCwd: !(session.cwd ?? "").isEmpty,
                hasPrompt: !(session.lastUserPrompt ?? "").isEmpty,
                onToggleRead: { appState.toggleSessionRead(sessionId) },
                onTogglePin: { appState.toggleSessionPin(sessionId) },
                onToggleArchive: { appState.toggleSessionArchive(sessionId) },
                onRemove: { appState.removeSingleSessionCard(sessionId) },
                onToggleBypass: { appState.toggleSessionBypass(sessionId) },
                onSilenceDirectory: { appState.silenceDirectory(forSession: sessionId) },
                onSilencePromptPrefix: { appState.silencePromptPrefix(forSession: sessionId) },
                l10n: L10n.shared
            )
        }
        .onHover { h in
            guard appState.surface.isExpanded else { return }
            hovering = h
        }
        .onChange(of: appState.surface.isExpanded) { _, expanded in
            if !expanded, hovering {
                var tx = Transaction(animation: nil)
                tx.disablesAnimations = true
                withTransaction(tx) { hovering = false }
            }
        }
        .onDisappear {
            jumpValidationTask?.cancel()
            jumpValidationTask = nil
        }
    }

    // MARK: Minimalist single-row card

    private var minimalBody: some View {
        let isUnread = appState.isSessionUnread(sessionId)
        let isRestingUnread = isUnread && (cardStatus == .idle || cardStatus == .done)
        let dotColor: Color = isRestingUnread ? Self.unreadFrameColor : cardStatus.color
        let showStatusDot = shouldShowStatusDot(isUnread: isUnread)
        let needsAttention = (session.status == .waitingApproval && approvalQueueIndex != nil)
            || showsExternalCursorQuestion
            || showsQuestionWaitingRow
        let headline = session.headline(showProjectName: showProjectName)
        let promptFallback = (headline.trailingSessionLabel == nil && headline.kind == .project)
            ? SessionTextSanitizer.fallbackPromptHeadline(session.lastUserPrompt)
            : nil
        let displayedTitle = headline.trailingSessionLabel ?? promptFallback ?? headline.text
        let dedupedPreview = SessionTextSanitizer.deduplicatedPreview(
            session.lastUserPrompt,
            againstTitle: displayedTitle
        )
        let projectSubtitle: String? = (headline.kind == .project && displayedTitle != headline.text)
            ? headline.text
            : nil
        let secondaryParts = [projectSubtitle, dedupedPreview].compactMap { $0 }.filter { !$0.isEmpty }
        let secondaryText = secondaryParts.isEmpty ? nil : secondaryParts.joined(separator: " · ")

        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 7) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                    .shadow(color: dotColor.opacity(0.65), radius: 2.5)
                    .opacity(showStatusDot ? 1 : 0)
                let isDone = isCompletion || appState.isSessionUnread(sessionId)
                MascotView(source: session.mascotSource, status: session.effectiveDisplayStatus, size: 24, animate: session.effectiveDisplayStatus != .idle || isDone, toolName: session.currentTool, isCompleted: isDone)
                    .frame(width: 24, height: 24)
                SessionIdentityLine(
                    session: session,
                    sessionId: sessionId,
                    projectFontSize: fontSize + 1.0,
                    projectColor: .white.opacity(0.94),
                    sessionFontSize: fontSize - 0.5,
                    sessionColor: .white.opacity(0.56),
                    dividerColor: .white.opacity(0.28),
                    isHovered: hovering,
                    minimalHierarchy: true
                )
                .frame(maxWidth: .infinity, alignment: .leading)

                Group {
                    if hovering && !isCompletion {
                        hoverActionsView
                            .transition(.opacity)
                    } else {
                        HStack(spacing: 5) {
                            if !isMinimalStyle, showToolStatus, let tool = session.currentTool, session.status != .idle {
                                Text(ToolNameDisplay.localizedActivityVerb(tool: tool, status: session.status))
                                    .font(.system(size: max(9.5, fontSize - 0.5), weight: .medium))
                                    .foregroundStyle(.white.opacity(0.56))
                                    .lineLimit(1)
                            }
                            if shouldShowTerminalBadge {
                                TerminalBadge(session: session)
                            }
                            Text(timeAgo(session.lastActivity))
                                .font(.system(size: max(9.5, fontSize - 0.5), weight: .medium))
                                .foregroundStyle(.white.opacity(0.42))
                                .fixedSize()
                        }
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)
            }
            .frame(height: max(SessionCardHoverActionsView.fixedHeight, ceil(fontSize + 6)))
            if let secondaryText {
                Text(secondaryText)
                    .font(.system(size: max(10.0, fontSize - 0.5), weight: .regular))
                    .foregroundStyle(.white.opacity(isUnread ? 0.66 : 0.48))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, 38)
                    .padding(.trailing, 4)
            }
            if needsAttention {
                if session.status == .waitingApproval, let idx = approvalQueueIndex {
                    approvalBlock(queueIndex: idx)
                }
                if showsExternalCursorQuestion {
                    cursorQuestionBlock
                }
                if showsQuestionWaitingRow {
                    questionWaitingRow
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(cardBackground(cornerRadius: 9))
        .padding(.horizontal, 6)
    }

    // MARK: Comfortable card

    private var sanitizedRecentMessages: [ChatMessage] {
        session.recentMessages.filter { msg in
            !(msg.isUser && SessionTextSanitizer.isInternalPlaceholder(msg.text))
        }
    }

    private var comfortableVisibleMessages: [ChatMessage] {
        let suppressHistoryForRecap = isQuietIdleCard && showSessionRecap && session.visibleRecap != nil
        if suppressHistoryForRecap { return [] }
        let base = sanitizedRecentMessages
        if isQuietIdleCard {
            if let latestReply = base.last(where: { !$0.isUser }) {
                return [latestReply]
            }
            return Array(base.suffix(1))
        }
        return session.status != .idle
            ? Array(base.suffix(2))
            : base
    }

    private var comfortableBody: some View {
        let cleanPrompt = SessionTextSanitizer.cleanedPreviewText(session.lastUserPrompt)
        let visibleMessages = comfortableVisibleMessages
        let live = liveRow
        let hasLiveIndicator = live != nil && showToolStatus
        let hasRecap = showSessionRecap && session.visibleRecap != nil
        let showsPromptLine = cleanPrompt != nil && visibleMessages.isEmpty && !hasRecap
        let showsInterruptedSummary = visibleMessages.isEmpty && !showsPromptLine && !hasLiveIndicator && !hasRecap && session.interrupted
        let hasSecondaryRows = (session.status == .waitingApproval && approvalQueueIndex != nil)
            || showsExternalCursorQuestion
            || (showTaskProgress && !session.agentTasks.isEmpty)
            || showsQuestionWaitingRow
            || showsPromptLine
            || !visibleMessages.isEmpty
            || hasLiveIndicator
            || showsInterruptedSummary
            || (showAgentDetails && !session.subagents.isEmpty)
            || hasRecap

        return HStack(alignment: hasSecondaryRows ? .top : .center, spacing: 10) {
            mascotColumn(topPadding: hasSecondaryRows ? 2 : 0)

            VStack(alignment: .leading, spacing: 5) {
                comfortableHeader(allowsPromptFallback: !showsPromptLine)

                // Inline approval controls (when user keeps panel in session list)
                if session.status == .waitingApproval, let idx = approvalQueueIndex {
                    approvalBlock(queueIndex: idx)
                }

                if showsExternalCursorQuestion {
                    cursorQuestionBlock
                }

                // Agent checklist progress (TaskCreate / TodoWrite / update_plan / update_steps).
                if showTaskProgress && !session.agentTasks.isEmpty {
                    AgentTaskProgressView(
                        tasks: session.agentTasks,
                        fontSize: fontSize,
                        agentIsIdle: session.status == .idle,
                        style: TaskProgressStyle(storedValue: taskProgressStyleRaw),
                        accentColor: PanelAccentTheme(storedValue: panelAccentThemeRaw).color
                    )
                }

                if showsQuestionWaitingRow {
                    questionWaitingRow
                }

                // Session title: first user prompt (hide when detailed mode shows chat history)
                if showsPromptLine, let prompt = cleanPrompt {
                    SessionGlyphLine(kind: .prompt, text: prompt, fontSize: fontSize)
                }

                chatAndLiveRows(visibleMessages: visibleMessages, live: live, showsInterruptedSummary: showsInterruptedSummary)

                // Tree-branch visualization for subagents & Swarm workers (user-configurable
                // via "Show Agent Details" toggle in Appearance settings).
                if showAgentDetails && !session.subagents.isEmpty {
                    SubagentTreeView(
                        subagents: Array(session.subagents.values),
                        fontSize: fontSize
                    )
                    .padding(.top, 2)
                }

                // Claude Code's idle recap — the newest thing in an idle session,
                // so it sits under the chat rows. visibleRecap is nil while working.
                if showSessionRecap, let recap = session.visibleRecap {
                    SessionRecapRow(
                        text: recap.text,
                        fontSize: fontSize,
                        lineLimit: isCompletion
                            ? CompletionReplyMetrics.recapLineLimit
                            : (isQuietIdleCard ? 1 : aiLineLimit.map { max($0, 2) })
                    )
                    .equatable()
                    // On the completion card the reply's scroll area is sized
                    // around this row; squeezed to one line it would be measured
                    // short and never get its second line back.
                    .fixedSize(horizontal: false, vertical: isCompletion)
                }
            }
            .frame(minHeight: hasSecondaryRows ? nil : 36, alignment: .leading)
        }
        .padding(.leading, 14)
        .padding(.trailing, 14)
        .padding(.vertical, 9)
        .background(cardBackground(cornerRadius: 10))
        .padding(.horizontal, 6)
    }

    /// Character + subagent icons (kept steady across thinking/tool transitions).
    private func mascotColumn(topPadding: CGFloat) -> some View {
        let isDone = isCompletion || appState.isSessionUnread(sessionId)
        return VStack(spacing: 3) {
            MascotView(source: session.mascotSource, status: session.effectiveDisplayStatus, size: 44, animate: session.effectiveDisplayStatus != .idle || isDone, toolName: session.currentTool, isCompleted: isDone)
            if showAgentDetails && !session.subagents.isEmpty {
                let sorted = session.subagents.values.sorted { $0.startTime < $1.startTime }
                // Grid: 4 per row, 8px icons
                let rows = stride(from: 0, to: sorted.count, by: 4).map {
                    Array(sorted[$0..<min($0 + 4, sorted.count)])
                }
                VStack(spacing: 1) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 1) {
                            ForEach(row, id: \.agentId) { sub in
                                MiniAgentIcon(active: sub.status != .idle, size: 8)
                                    .help(subagentTooltipText(sub, showModel: showModelLabel))
                            }
                        }
                    }
                }
            }
        }
        .padding(.top, topPadding)
        .frame(width: 36)
    }

    private func forkBranchBadge(action: @escaping () -> Void) -> some View {
        let highlightActive = isForkBranchesCollapsed && hasActiveForkBranch
        let highlightUnread = isForkBranchesCollapsed && !highlightActive && hasUnreadForkBranch
        let tint: Color = highlightActive
            ? Color(red: 0.34, green: 0.90, blue: 0.50)
            : (highlightUnread ? Self.unreadFrameColor : .white.opacity(0.68))
        return Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 8.5, weight: .semibold))
                Text("\(forkBranchCount)")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Image(systemName: isForkBranchesCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        (highlightActive || highlightUnread)
                            ? tint.opacity(0.16)
                            : Color.white.opacity(0.08)
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(tint.opacity(highlightActive || highlightUnread ? 0.38 : 0.14), lineWidth: 0.6)
            )
        }
        .buttonStyle(.plain)
    }

    /// Only show a glowing status dot when the session is actively running,
    /// waiting on the user, errored, or carries an unread reply. Idle/read
    /// sessions omit the dim grey dot so the title aligns cleanly.
    private func shouldShowStatusDot(isUnread: Bool) -> Bool {
        switch cardStatus {
        case .working, .thinking, .needsYou, .error:
            return true
        case .idle, .done, .stopped:
            return isUnread
        }
    }

    /// Clean Vibe Island-style header: glowing status dot only when active/unread, crisp SF Pro title, calm right metadata.
    private func comfortableHeader(allowsPromptFallback: Bool) -> some View {
        let isUnread = appState.isSessionUnread(sessionId)
        let isArchived = appState.isSessionArchived(sessionId)
        let isRestingUnread = isUnread && (cardStatus == .idle || cardStatus == .done)
        let dotColor: Color = isRestingUnread
            ? Self.unreadFrameColor
            : cardStatus.color
        let showStatusDot = shouldShowStatusDot(isUnread: isUnread)
        return HStack(alignment: .center, spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
                .shadow(color: dotColor.opacity(0.75), radius: 3)
                .opacity(showStatusDot ? 1 : 0)
                .accessibilityLabel(cardStatus.label)
                .layoutPriority(3)

            SessionIdentityLine(
                session: session,
                sessionId: sessionId,
                projectFontSize: fontSize + 2.5,
                projectColor: .white.opacity(0.95),
                sessionFontSize: fontSize + 0.5,
                sessionColor: .white.opacity(0.68),
                dividerColor: .white.opacity(0.32),
                allowsPromptFallback: allowsPromptFallback,
                isHovered: hovering
            )
            // The line itself fills the gap up to the tags: a Spacer here took
            // a share of the row and truncated a short name beside blank space.
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                if forkBranchCount > 0, let onToggleForkBranches {
                    forkBranchBadge(action: onToggleForkBranches)
                }
                SessionCardHubBadgesView(
                    isUnread: isUnread,
                    isPinned: appState.isSessionPinned(sessionId),
                    isArchived: isArchived,
                    bypassMode: appState.bypassMode(forSession: sessionId),
                    compactionText: session.status != .idle ? appState.compactionElapsedText(forSession: sessionId) : nil,
                    shortcutIndex: nil
                )
                if hovering && !isCompletion {
                    hoverActionsView
                        .transition(.opacity)
                } else {
                    if let remote = session.remoteDisplayName {
                        SessionTag("@\(remote)", color: .white.opacity(0.65), maxWidth: 100)
                            .help("@\(remote)")
                    }
                    if !showAgentDetails && !session.subagents.isEmpty {
                        let activeSubs = session.subagents.values.filter { $0.status != .idle }.count
                        let label = activeSubs > 0 ? "+\(activeSubs)/\(session.subagents.count)" : "+\(session.subagents.count)"
                        SessionTag(label, color: .white.opacity(0.62))
                    }
                    if session.isYoloMode == true {
                        SessionTag("YOLO", color: Color(red: 1.0, green: 0.45, blue: 0.45))
                    }
                    if showModelLabel, let modelLabel = session.compactModelLabel {
                        SessionTag(modelLabel, color: .white.opacity(0.68), maxWidth: 165)
                            .help(session.modelLabel ?? session.model ?? modelLabel)
                    }
                    if shouldShowTerminalBadge {
                        TerminalBadge(session: session)
                    }
                    SessionTag(timeAgo(session.lastActivity), color: .white.opacity(0.45))
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(2)
        }
        .frame(height: max(SessionCardHoverActionsView.fixedHeight, ceil(fontSize + 8)))
    }

    /// Idle cards inside the full list (not the dedicated completion popup) stay
    /// compact: one concise summary line so resting sessions never crowd out active work.
    private var isQuietIdleCard: Bool { !isCompletion && session.effectiveDisplayStatus == .idle }

    /// Chat history + live status.
    @ViewBuilder
    private func chatAndLiveRows(
        visibleMessages: [ChatMessage],
        live: LiveRow?,
        showsInterruptedSummary: Bool
    ) -> some View {
        if !visibleMessages.isEmpty || (live != nil && showToolStatus) || showsInterruptedSummary {
            VStack(alignment: .leading, spacing: 3) {
                let fullReplyId = CompletionReplyMetrics.fullReplyId(in: visibleMessages, isCompletionCard: isCompletion)
                let olderReplyLimit: Int? = isCompletion
                    ? CompletionReplyMetrics.olderReplyLineLimit(aiLineLimit)
                    : (isQuietIdleCard ? 1 : aiLineLimit)
                ForEach(visibleMessages) { msg in
                    // Extracted to separate view so SwiftUI skips re-rendering
                    // when only the parent's hover state changes (#52 perf).
                    ChatMessageRow(
                        text: msg.text,
                        isUser: msg.isUser,
                        fontSize: fontSize,
                        aiLineLimit: olderReplyLimit,
                        isCompletionReply: msg.id == fullReplyId,
                        pinsHeight: isCompletion
                    )
                }

                if showsInterruptedSummary {
                    Text(L10n.shared["session_interrupted_summary"])
                        .font(.system(size: fontSize, weight: .regular))
                        .italic()
                        .foregroundStyle(.white.opacity(0.46))
                        .lineLimit(1)
                }

                // What the agent is doing right now.
                if let live {
                    liveRowView(live)
                }
            }
        }
    }

    @ViewBuilder
    private func liveRowView(_ row: LiveRow) -> some View {
        let rowMinHeight = ceil(fontSize + 5)
        switch row {
        case .tool(let tool):
            if showToolStatus {
                HStack(alignment: .center, spacing: 5) {
                    Text(ToolNameDisplay.localizedActivityVerb(tool: tool, status: session.status))
                        .font(.system(size: fontSize + 0.5, weight: .medium))
                        .foregroundStyle(.white.opacity(isGlassSurface ? 0.78 : 0.62))
                        .lineLimit(1)
                        .fixedSize()
                    if let detail = session.toolDescription, !detail.isEmpty {
                        Text("·")
                            .font(.system(size: fontSize + 0.5))
                            .foregroundStyle(.white.opacity(isGlassSurface ? 0.45 : 0.32))
                        MorphText(
                            text: detail,
                            font: .system(size: fontSize + 0.5),
                            color: .white.opacity(isGlassSurface ? 0.66 : 0.50),
                            streamsRapidly: SessionSnapshot.rapidStreamingSources
                                .contains(session.source)
                        )
                        .truncationMode(.tail)
                    }
                }
                .frame(minHeight: rowMinHeight, alignment: .leading)
            }
        case .thinking:
            if showToolStatus {
                TypingIndicator(
                    fontSize: fontSize + 0.5,
                    label: L10n.shared["typing_thinking"],
                    bright: isGlassSurface
                )
                .frame(minHeight: rowMinHeight, alignment: .leading)
            }
        }
    }

    // MARK: Requests (approval, questions)

    /// The waiting approval: what it wants to run, and the actions — in the
    /// approval card's order, so a hand that learned one finds the same
    /// button in the same place on the other.
    @ViewBuilder
    private func approvalBlock(queueIndex idx: Int) -> some View {
        // Approval details require the provider's raw tool name; the
        // session itself may hold a friendly Codex activity label.
        let request = appState.permissionQueue[idx]
        let event = request.event
        let tool = event.toolName ?? session.currentTool ?? "Unknown"
        let input = event.toolInput
        approvalRequestLine(tool: tool, input: input, position: idx + 1, total: appState.permissionQueue.count)
        inlineApprovalActions(tool: tool, alwaysScope: request.alwaysScope)

        // Expanded detail view
        if showApprovalDetails {
            ApprovalToolDetailView(tool: tool, toolInput: input, maxLines: 6)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                        )
                )
        }
    }

    /// `▸ Bash  python scripts/backfill.py …   2/3` — always one line, so
    /// the list keeps the approval's context without opening Details.
    private func approvalRequestLine(tool: String, input: [String: Any]?, position: Int, total: Int) -> some View {
        let summary = Self.summaryText(approvalInlineSummary(tool: tool, toolDescription: session.toolDescription, toolInput: input))
        return HStack(alignment: .center, spacing: 6) {
            SessionToolChip(tool: tool, color: SessionCardStatus.needsYou.color, fontSize: fontSize)
            if let summary {
                Text(summary)
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if total > 1 {
                Text("\(position)/\(total)")
                    .font(.system(size: max(9, fontSize - 2), weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.62))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.1)))
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            String(format: L10n.shared["approval_queue_label"], position, total, tool)
                + (summary.map { ", \($0)" } ?? "")
        )
    }

    private static func summaryText(_ summary: ApprovalInlineSummary?) -> String? {
        switch summary {
        case .text(let text): return text
        case .bashCommand(let command): return command
        case nil: return nil
        }
    }

    /// Always (a link that names its scope) … Details · Deny · Allow once.
    /// Allow once is the only filled button. Only the head of the queue can
    /// be answered from here; the others say why their buttons are dim.
    private func inlineApprovalActions(tool: String, alwaysScope: ApprovalAlwaysScope) -> some View {
        let enabled = isActiveApproval
        let queuedHint = enabled ? nil : L10n.shared["session_inline_queued_hint"]
        return HStack(spacing: 8) {
            SessionInlineButton(
                title: ApprovalCopy.inlineAlwaysTitle(tool: tool, scope: alwaysScope),
                style: .link,
                fontSize: buttonFontSize,
                enabled: enabled,
                help: queuedHint ?? ApprovalHints.always(scope: alwaysScope),
                action: { appState.approvePermission(always: true, expectedSessionId: sessionId) }
            )
            Spacer(minLength: 8)
            SessionInlineButton(
                title: showApprovalDetails ? L10n.shared["approval_details_collapse"] : L10n.shared["approval_details_expand"],
                style: .quiet,
                fontSize: buttonFontSize,
                action: { withAnimation(NotchAnimation.micro) { showApprovalDetails.toggle() } }
            )
            SessionInlineButton(
                title: L10n.shared["session_inline_deny"],
                style: .destructive,
                fontSize: buttonFontSize,
                enabled: enabled,
                help: queuedHint,
                action: { appState.denyPermission(expectedSessionId: sessionId) }
            )
            SessionInlineButton(
                title: L10n.shared["session_inline_allow_once"],
                style: .primary,
                fontSize: buttonFontSize,
                enabled: enabled,
                help: queuedHint,
                action: { appState.approvePermission(always: false, expectedSessionId: sessionId) }
            )
        }
    }

    /// Cursor asked a question in its own UI (#265). There is no hook
    /// channel to answer from here, so show the question plus a hint
    /// instead of an endless "thinking" indicator.
    private var cursorQuestionBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let question = session.cursorPendingQuestion, !question.isEmpty {
                HStack(alignment: .top, spacing: 5) {
                    Text("?")
                        .font(.system(size: fontSize, weight: .bold, design: .monospaced))
                        .foregroundStyle(SessionCardStatus.needsYou.color)
                    Text(question)
                        .font(.system(size: fontSize, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            }
            Text(L10n.shared["cursor_question_answer_hint"])
                .font(.system(size: max(10, fontSize - 1), design: .monospaced))
                .foregroundStyle(SessionCardStatus.needsYou.color.opacity(0.85))
        }
    }

    private var questionWaitingRow: some View {
        HStack(spacing: 8) {
            Text(L10n.shared["question_waiting_inline"])
                .font(.system(size: fontSize, weight: .medium, design: .monospaced))
                .foregroundStyle(SessionCardStatus.needsYou.color.opacity(0.85))
                .lineLimit(1)
            Spacer(minLength: 8)
            SessionInlineButton(
                title: L10n.shared["question_answer"],
                style: .primary,
                fontSize: buttonFontSize,
                action: { appState.openPendingQuestionCard(sessionId: sessionId) }
            )
        }
    }

    // MARK: Compact row

    /// Opens up under the row only for a session that needs you, and only
    /// when there is something to show there.
    private var compactExpands: Bool {
        guard cardStatus == .needsYou else { return false }
        return (session.status == .waitingApproval && approvalQueueIndex != nil)
            || showsExternalCursorQuestion
            || showsQuestionWaitingRow
            || session.currentTool != nil
    }

    private var compactBody: some View {
        let status = cardStatus
        let expands = compactExpands
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                let isDone = isCompletion || appState.isSessionUnread(sessionId)
                MascotView(source: session.mascotSource, status: session.effectiveDisplayStatus, size: 26, animate: session.effectiveDisplayStatus != .idle || isDone, toolName: session.currentTool, isCompleted: isDone)
                    .frame(width: 28)
                Text(session.headline(showProjectName: showProjectName).text)
                    .font(.system(size: fontSize, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: compactProjectWidth, alignment: .leading)
                Text(status.label)
                    .font(.system(size: CompactSessionRowMetrics.statusFontSize(fontSize), weight: .bold, design: .monospaced))
                    .foregroundStyle(status.color)
                    .lineLimit(1)
                    .frame(width: compactStatusWidth, alignment: .leading)
                compactActivity
                    .frame(maxWidth: .infinity, alignment: .leading)
                if hovering && !isCompletion {
                    hoverActionsView
                        .transition(.opacity)
                }
            }
            .frame(minHeight: CompactSessionRowMetrics.rowHeight)

            if expands {
                VStack(alignment: .leading, spacing: 5) {
                    compactRequest
                }
                // Under the project name, clear of the mascot column.
                .padding(.leading, 30)
                .padding(.bottom, 8)
            }
        }
        .padding(.horizontal, 10)
        .background(cardBackground(
            cornerRadius: 8,
            tint: expands ? SessionCardStatus.needsYou.color.opacity(0.08) : nil
        ))
        .help(compactTooltip)
        .padding(.horizontal, 6)
    }

    /// One line. A session that needs you shows its prompt here and its
    /// request below; a working one its tool; a resting one the newest of
    /// recap / reply / prompt.
    @ViewBuilder
    private var compactActivity: some View {
        let cleanPrompt = SessionTextSanitizer.cleanedPreviewText(session.lastUserPrompt)
        if cardStatus == .needsYou {
            if let prompt = cleanPrompt {
                SessionGlyphLine(kind: .prompt, text: prompt, fontSize: max(10, fontSize - 1))
            }
        } else if case .tool(let tool)? = liveRow {
            HStack(spacing: 6) {
                SessionToolChip(tool: tool, color: cardStatus.color, fontSize: fontSize)
                if let detail = session.toolDescription, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: max(10, fontSize - 1), design: .monospaced))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        } else if cardStatus == .working || cardStatus == .thinking {
            if let prompt = cleanPrompt {
                SessionGlyphLine(kind: .prompt, text: prompt, fontSize: max(10, fontSize - 1))
            } else if liveRow == .thinking {
                TypingIndicator(fontSize: max(10, fontSize - 1), label: L10n.shared["typing_thinking"])
            }
        } else if showSessionRecap, let recap = session.visibleRecap {
            // Written after the reply, as a summary of where things stand.
            SessionGlyphLine(kind: .recap, text: recap.text, fontSize: max(10, fontSize - 1))
        } else if let reply = session.lastAssistantMessage {
            SessionGlyphLine(kind: .reply, text: reply, fontSize: max(10, fontSize - 1))
        } else if let prompt = cleanPrompt {
            SessionGlyphLine(kind: .prompt, text: prompt, fontSize: max(10, fontSize - 1))
        } else if session.interrupted {
            Text(L10n.shared["session_interrupted_summary"])
                .font(.system(size: max(10, fontSize - 1)))
                .italic()
                .foregroundStyle(.white.opacity(0.46))
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var compactRequest: some View {
        if session.status == .waitingApproval, let idx = approvalQueueIndex {
            approvalBlock(queueIndex: idx)
        } else if showsExternalCursorQuestion {
            cursorQuestionBlock
        } else if showsQuestionWaitingRow {
            questionWaitingRow
        } else if let tool = session.currentTool {
            HStack(spacing: 6) {
                SessionToolChip(tool: tool, color: SessionCardStatus.needsYou.color, fontSize: fontSize)
                if let detail = session.toolDescription, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: fontSize, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }

    /// The row keeps one line; the hover shows who it is and the latest reply.
    private var compactTooltip: String {
        CompactSessionRowMetrics.tooltip(
            name: session.headline(showProjectName: showProjectName).text,
            latest: session.lastAssistantMessage.map(stripDirectives)
                ?? session.visibleRecap?.text
                ?? session.lastUserPrompt
        )
    }

    // MARK: Shared

    /// Card fill with a clean colored border frame for unread conversations (no interior tint/filter).
    private func cardBackground(cornerRadius: CGFloat, tint: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius + 2, style: .continuous)
        let isUnread = appState.isSessionUnread(sessionId)
        let isActiveRow = cardStatus == .working || cardStatus == .thinking || cardStatus == .needsYou || cardStatus == .error
        let isEmphasizedMinimal = hovering || isUnread || isActiveRow || isKeyboardSelected || markedForRemoval
        let accentColor = PanelAccentTheme(storedValue: panelAccentThemeRaw).color
        return ZStack(alignment: .leading) {
            if isMinimalRow && !isEmphasizedMinimal {
                Color.clear
            } else if isGlassSurface {
                shape.fill(Color.black.opacity(hovering ? 0.24 : 0.14))
                shape.fill(hovering ? Color.white.opacity(0.09) : Color.white.opacity(0.04))
            } else {
                shape.fill(hovering ? Color.white.opacity(0.075) : Color.white.opacity(0.035))
            }
            if isKeyboardSelected && !markedForRemoval {
                shape.fill(accentColor.opacity(0.14))
            }
            if let tint {
                shape.fill(tint)
            }
        }
        .clipShape(shape)
        .overlay {
            if markedForRemoval {
                shape.strokeBorder(IdleSessionRemovalBanner.tint.opacity(0.8),
                                   style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            } else if isKeyboardSelected {
                shape.strokeBorder(accentColor.opacity(0.92), lineWidth: 1.5)
            } else if isUnread {
                shape.strokeBorder(
                    Self.unreadFrameColor.opacity(hovering ? 0.78 : 0.42),
                    lineWidth: 0.9
                )
            } else if isMinimalRow {
                if hovering || isActiveRow {
                    shape.strokeBorder(Color.white.opacity(hovering ? 0.12 : 0.06), lineWidth: 0.5)
                }
            } else if isGlassSurface {
                shape.strokeBorder(
                    hovering ? NotchGlassStyleTokens.cardHoverBorder : NotchGlassStyleTokens.cardIdleBorder,
                    lineWidth: 0.65
                )
            } else {
                shape.strokeBorder(Color.white.opacity(hovering ? 0.15 : 0.065), lineWidth: 0.5)
            }
        }
        .accessibilityHidden(true)
    }

    private func handleSessionClick() {
        appState.markSessionRead(sessionId)

        if NSEvent.modifierFlags.contains(.command),
           let cwd = session.cwd,
           let folder = HookFolder.openableURL(cwd) {
            NSWorkspace.shared.open(folder)
            return
        }

        // Collapse immediately on click so the 120 Hz GPU collapse animation is
        // committed to WindowServer before macOS switches app focus / Spaces.
        var collapsedForJump = false
        if autoCollapseAfterSessionJump, session.canJumpFromNotch {
            jumpValidationTask?.cancel()
            jumpValidationTask = nil
            switch appState.surface {
            case .sessionList, .completionCard:
                appState.surface = .collapsed
                appState.cancelCompletionQueue()
                collapsedForJump = true
            default:
                break
            }
        }

        // Suppress hover while the pointer remains inside the collapsed pill rect right
        // after clicking a top card; evaluatePointerHover clears it once the pointer leaves.
        appState.suppressHoverUntilPointerLeaves = collapsedForJump

        let targetSession = session
        let targetSessionId = sessionId
        // Yield 1 display frame (~16ms) when collapsing so Core Animation flushes
        // the GPU collapse flight to WindowServer before app activation / Space switch
        // competes for WindowServer focus — eliminates stutter on rapid completion clicks.
        if collapsedForJump {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) {
                TerminalActivator.activate(session: targetSession, sessionId: targetSessionId)
            }
        } else {
            DispatchQueue.main.async {
                TerminalActivator.activate(session: targetSession, sessionId: targetSessionId)
            }
        }
    }

    private func checkJumpSucceeded() async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: TerminalVisibilityDetector.didJumpLand(session))
            }
        }
    }

    @MainActor
    private func runJumpFailureShakeAnimation() async {
        await JumpAnimationHelper.runShake(offset: $failureShakeOffset)
    }

    private func timeAgo(_ date: Date) -> String {
        let seconds = Int(-date.timeIntervalSinceNow)
        if seconds < 60 { return "<1m" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86400 { return "\(seconds / 3600)h" }
        return "\(seconds / 86400)d"
    }
}

// MARK: - Session card parts

/// The card's status word: NEEDS YOU, WORKING, DONE … in its status colour.
/// Also drawn by the Appearance settings preview.
struct SessionStatusChip: View {
    let status: SessionCardStatus
    let fontSize: CGFloat

    /// The word stays small at large text sizes — the header row has the
    /// project, branch and tags to fit too.
    static func fontSize(content: CGFloat) -> CGFloat {
        min(10, max(9, content - 2))
    }

    var body: some View {
        Text(status.label)
            .font(.system(size: fontSize, weight: .bold, design: .monospaced))
            .foregroundStyle(status.color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(status.color.opacity(0.15))
            )
    }
}

/// `▸ Bash` — the running (or requested) tool, set apart from the chat lines.
struct SessionToolChip: View {
    let tool: String
    let color: Color
    let fontSize: CGFloat

    var body: some View {
        Text("▸ \(ToolNameDisplay.compact(tool))")
            .font(.system(size: max(9, fontSize - 1), weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(
                RoundedRectangle(cornerRadius: 3)
                    .fill(color.opacity(0.12))
            )
            // VoiceOver would read the triangle's Unicode name.
            .accessibilityLabel(String(format: L10n.shared["session_a11y_running_tool"], ToolNameDisplay.compact(tool)))
    }
}

/// The glyphs that tell chat lines apart: `›` your prompt, `●` the agent's
/// reply, `↻` a recap. Each sits in a box one monospaced character wide, so
/// the text after it starts at the same x whatever the glyph.
enum SessionGlyph {
    static let prompt = "›"
    static let reply = "●"
    static let recap = "↻"
    static let promptColor = Color.white.opacity(0.5)
    static let replyColor = Color(red: 0.85, green: 0.47, blue: 0.34)
    /// Your own words, a step quieter than the agent's.
    static let promptTextColor = Color.white.opacity(0.62)
    /// The dot is drawn smaller than a letter, but laid out at full size so
    /// it centres on the first line.
    static let replyScale: CGFloat = 0.72

    /// One monospaced character: the glyph column's width. `↻` has no glyph
    /// in SF Mono and falls back to a narrower font.
    static func columnWidth(_ fontSize: CGFloat) -> CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
        return ("M" as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }

    /// What VoiceOver says for each glyph instead of its Unicode name.
    static var promptSpoken: String { L10n.shared["session_a11y_prompt"] }
    static var replySpoken: String { L10n.shared["session_a11y_reply"] }
    static var recapSpoken: String { L10n.shared["session_recap"] }
}

/// One line led by a glyph — the prompt line on a full card, and the latest
/// activity on a compact row.
private struct SessionGlyphLine: View {
    enum Kind { case prompt, reply, recap }
    let kind: Kind
    let text: String
    let fontSize: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            glyph
            switch kind {
            case .prompt:
                Text(ChatMessageTextFormatter.literalText(text))
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(SessionGlyph.promptTextColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            case .reply:
                AssistantReplyText(text: stripDirectives(text), fontSize: fontSize, lineLimit: 1)
            case .recap:
                Text(text)
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private var glyph: some View {
        let font = Font.system(size: fontSize, weight: .bold, design: .monospaced)
        return Group {
            switch kind {
            case .prompt:
                Text(SessionGlyph.prompt).font(font).foregroundStyle(SessionGlyph.promptColor)
                    .accessibilityLabel(SessionGlyph.promptSpoken)
            case .reply:
                Text(SessionGlyph.reply).font(font).foregroundStyle(SessionGlyph.replyColor)
                    .scaleEffect(SessionGlyph.replyScale)
                    .accessibilityLabel(SessionGlyph.replySpoken)
            case .recap:
                Text(SessionGlyph.recap).font(font).foregroundStyle(SessionMetadataStyle.recapAccent)
                    .accessibilityLabel(SessionGlyph.recapSpoken)
            }
        }
        .frame(width: SessionGlyph.columnWidth(fontSize))
    }
}

/// The session card's inline buttons, in the approval card's hierarchy:
/// one filled primary, an outlined destructive, quiet secondaries and a
/// link. At least 24pt tall.
private struct SessionInlineButton: View {
    enum Style {
        /// Filled green — the one action the row leads with.
        case primary
        /// Outlined red.
        case destructive
        /// Low-key fill (Details).
        case quiet
        /// Underlined text (Always allow …): gives way first when the row is tight.
        case link
    }

    // The approval card's colours (white on either green ≥ 4.5:1).
    static let primaryFill = Color(red: 0.16, green: 0.50, blue: 0.24)
    static let primaryHover = Color(red: 0.17, green: 0.53, blue: 0.26)
    static let destructive = Color(red: 0.92, green: 0.38, blue: 0.38)
    static let link = Color(red: 0.45, green: 0.72, blue: 1.0)
    /// A little under the card's 26pt — the row sits inside a list.
    static let minHeight: CGFloat = 24

    let title: String
    let style: Style
    let fontSize: CGFloat
    var enabled = true
    var help: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) { label }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .help(help ?? "")
            .onHover { hovering = $0 }
    }

    @ViewBuilder
    private var label: some View {
        let text = Text(title)
            .font(.system(size: fontSize, weight: .semibold))
            .lineLimit(1)
        let shape = RoundedRectangle(cornerRadius: 6)
        let lit = hovering && enabled
        switch style {
        case .primary:
            text
                .foregroundStyle(.white.opacity(enabled ? 1 : 0.6))
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(minHeight: Self.minHeight)
                .background(shape.fill((lit ? Self.primaryHover : Self.primaryFill).opacity(enabled ? 1 : 0.4)))
        case .destructive:
            text
                .foregroundStyle(Self.destructive.opacity(enabled ? 1 : 0.5))
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(minHeight: Self.minHeight)
                .background(shape.fill(Self.destructive.opacity(lit ? 0.14 : 0)))
                .overlay(shape.strokeBorder(Self.destructive.opacity(enabled ? (lit ? 0.9 : 0.7) : 0.3), lineWidth: 1))
        case .quiet:
            text
                .foregroundStyle(.white.opacity(enabled ? 0.85 : 0.5))
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(minHeight: Self.minHeight)
                .background(shape.fill(Color.white.opacity(lit ? 0.14 : 0.08)))
        case .link:
            Text(title)
                .font(.system(size: fontSize - 0.5, weight: .medium))
                .underline()
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(Self.link.opacity(enabled ? (lit ? 1 : 0.9) : 0.5))
                .frame(minHeight: Self.minHeight)
                .contentShape(Rectangle())
        }
    }
}

// MARK: - Claude Logo (official sunburst from simple-icons, viewBox 0 0 24 24)

private struct ClaudeLogo: View {
    var size: CGFloat = 22
    private static let color = Color(red: 0.85, green: 0.47, blue: 0.34) // #D97757

    // Official Claude logo SVG path (source: simple-icons)
    fileprivate static let svgPath = "m4.7144 15.9555 4.7174-2.6471.079-.2307-.079-.1275h-.2307l-.7893-.0486-2.6956-.0729-2.3375-.0971-2.2646-.1214-.5707-.1215-.5343-.7042.0546-.3522.4797-.3218.686.0608 1.5179.1032 2.2767.1578 1.6514.0972 2.4468.255h.3886l.0546-.1579-.1336-.0971-.1032-.0972L6.973 9.8356l-2.55-1.6879-1.3356-.9714-.7225-.4918-.3643-.4614-.1578-1.0078.6557-.7225.8803.0607.2246.0607.8925.686 1.9064 1.4754 2.4893 1.8336.3643.3035.1457-.1032.0182-.0728-.164-.2733-1.3539-2.4467-1.445-2.4893-.6435-1.032-.17-.6194c-.0607-.255-.1032-.4674-.1032-.7285L6.287.1335 6.6997 0l.9957.1336.419.3642.6192 1.4147 1.0018 2.2282 1.5543 3.0296.4553.8985.2429.8318.091.255h.1579v-.1457l.1275-1.706.2368-2.0947.2307-2.6957.0789-.7589.3764-.9107.7468-.4918.5828.2793.4797.686-.0668.4433-.2853 1.8517-.5586 2.9021-.3643 1.9429h.2125l.2429-.2429.9835-1.3053 1.6514-2.0643.7286-.8196.85-.9046.5464-.4311h1.0321l.759 1.1293-.34 1.1657-1.0625 1.3478-.8804 1.1414-1.2628 1.7-.7893 1.36.0729.1093.1882-.0183 2.8535-.607 1.5421-.2794 1.8396-.3157.8318.3886.091.3946-.3278.8075-1.967.4857-2.3072.4614-3.4364.8136-.0425.0304.0486.0607 1.5482.1457.6618.0364h1.621l3.0175.2247.7892.522.4736.6376-.079.4857-1.2142.6193-1.6393-.3886-3.825-.9107-1.3113-.3279h-.1822v.1093l1.0929 1.0686 2.0035 1.8092 2.5075 2.3314.1275.5768-.3218.4554-.34-.0486-2.2039-1.6575-.85-.7468-1.9246-1.621h-.1275v.17l.4432.6496 2.3436 3.5214.1214 1.0807-.17.3521-.6071.2125-.6679-.1214-1.3721-1.9246L14.38 17.959l-1.1414-1.9428-.1397.079-.674 7.2552-.3156.3703-.7286.2793-.6071-.4614-.3218-.7468.3218-1.4753.3886-1.9246.3157-1.53.2853-1.9004.17-.6314-.0121-.0425-.1397.0182-1.4328 1.9672-2.1796 2.9446-1.7243 1.8456-.4128.164-.7164-.3704.0667-.6618.4008-.5889 2.386-3.0357 1.4389-1.882.929-1.0868-.0062-.1579h-.0546l-6.3385 4.1164-1.1293.1457-.4857-.4554.0608-.7467.2307-.2429 1.9064-1.3114Z"

    var body: some View {
        ClaudeLogoShape()
            .fill(Self.color)
            .frame(width: size, height: size)
    }
}

private struct ClaudeLogoShape: Shape {
    private static let basePath: Path = ClaudeLogoShape.parseSVGPath(ClaudeLogo.svgPath)

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24.0
        let transform = CGAffineTransform(scaleX: scale, y: scale)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
        return Self.basePath.applying(transform)
    }

    // Minimal SVG path parser for m/l/h/v/c/z commands
    private static func parseSVGPath(_ d: String) -> Path {
        var path = Path()
        var x: CGFloat = 0, y: CGFloat = 0
        var i = d.startIndex
        var cmd: Character = "m"

        func skipWS() {
            while i < d.endIndex && (d[i] == " " || d[i] == ",") { i = d.index(after: i) }
        }

        func peekNum() -> Bool {
            guard i < d.endIndex else { return false }
            let c = d[i]
            return c == "-" || c == "." || c.isNumber
        }

        func num() -> CGFloat {
            skipWS()
            var s = ""
            if i < d.endIndex && d[i] == "-" { s.append(d[i]); i = d.index(after: i) }
            var hasDot = false
            while i < d.endIndex {
                let c = d[i]
                if c == "." {
                    if hasDot { break }
                    hasDot = true; s.append(c); i = d.index(after: i)
                } else if c.isNumber {
                    s.append(c); i = d.index(after: i)
                } else { break }
            }
            return CGFloat(Double(s) ?? 0)
        }

        while i < d.endIndex {
            skipWS()
            guard i < d.endIndex else { break }
            let c = d[i]
            if c.isLetter {
                cmd = c; i = d.index(after: i)
            }

            switch cmd {
            case "m":
                let dx = num(), dy = num(); x += dx; y += dy
                path.move(to: CGPoint(x: x, y: y))
                cmd = "l" // subsequent coords are implicit lineTo
            case "M":
                x = num(); y = num()
                path.move(to: CGPoint(x: x, y: y))
                cmd = "L"
            case "l":
                let dx = num(), dy = num(); x += dx; y += dy
                path.addLine(to: CGPoint(x: x, y: y))
            case "L":
                x = num(); y = num()
                path.addLine(to: CGPoint(x: x, y: y))
            case "h":
                x += num(); path.addLine(to: CGPoint(x: x, y: y))
            case "H":
                x = num(); path.addLine(to: CGPoint(x: x, y: y))
            case "v":
                y += num(); path.addLine(to: CGPoint(x: x, y: y))
            case "V":
                y = num(); path.addLine(to: CGPoint(x: x, y: y))
            case "c":
                let dx1 = num(), dy1 = num(), dx2 = num(), dy2 = num(), dx = num(), dy = num()
                path.addCurve(to: CGPoint(x: x+dx, y: y+dy),
                              control1: CGPoint(x: x+dx1, y: y+dy1),
                              control2: CGPoint(x: x+dx2, y: y+dy2))
                x += dx; y += dy
            case "C":
                let x1 = num(), y1 = num(), x2 = num(), y2 = num()
                x = num(); y = num()
                path.addCurve(to: CGPoint(x: x, y: y),
                              control1: CGPoint(x: x1, y: y1),
                              control2: CGPoint(x: x2, y: y2))
            case "Z", "z":
                path.closeSubpath()
            default:
                i = d.index(after: i)
            }

            // Handle repeated implicit commands
            skipWS()
            if i < d.endIndex && peekNum() && "mlhvcMLHVC".contains(cmd) {
                continue
            }
        }
        return path
    }
}

// MARK: - Notch Panel Shape (inverse radius at top, regular radius at bottom)

private struct OptionalNotchClip<S: Shape>: ViewModifier {
    let active: Bool
    let shape: S

    func body(content: Content) -> some View {
        if active {
            content.clipShape(shape)
        } else {
            content
        }
    }
}

private struct NotchPanelShape: Shape {
    var topExtension: CGFloat
    var bottomRadius: CGFloat
    /// Fixed minimum height — NOT animated, prevents spring overshoot from exposing the notch
    var minHeight: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topExtension, bottomRadius) }
        set {
            topExtension = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let maxY = max(rect.maxY, rect.minY + minHeight)
        let ext = min(topExtension, rect.width / 6, (maxY - rect.minY) / 2)
        let leftWall = rect.minX + ext
        let rightWall = rect.maxX - ext
        let bodyWidth = max(0, rightWall - leftWall)
        let br = min(bottomRadius, bodyWidth / 4, (maxY - rect.minY) / 2)
        // Smoothness factor for continuous-curvature corners (superellipse approximation).
        // 0.5523 = perfect circle; higher values tighten the curve for an Apple squircle feel.
        let k: CGFloat = 0.62

        var p = Path()
        // Top edge spans full `rect.minX ... rect.maxX` so the concave top ears
        // render strictly inside the layer bounds (never clipped by Vibrancy/Mask).
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        // Right concave shoulder: tangent to top bezel (horizontal) and right wall (vertical)
        p.addCurve(
            to: CGPoint(x: rightWall, y: rect.minY + ext),
            control1: CGPoint(x: rightWall + ext * 0.42, y: rect.minY),
            control2: CGPoint(x: rightWall, y: rect.minY + ext * 0.42)
        )
        // Right wall down to bottom-right corner
        p.addLine(to: CGPoint(x: rightWall, y: maxY - br))
        // Bottom-right: cubic bezier for continuous-curvature corner
        p.addCurve(
            to: CGPoint(x: rightWall - br, y: maxY),
            control1: CGPoint(x: rightWall, y: maxY - br * (1 - k)),
            control2: CGPoint(x: rightWall - br * (1 - k), y: maxY)
        )
        // Bottom edge
        p.addLine(to: CGPoint(x: leftWall + br, y: maxY))
        // Bottom-left: cubic bezier for continuous-curvature corner
        p.addCurve(
            to: CGPoint(x: leftWall, y: maxY - br),
            control1: CGPoint(x: leftWall + br * (1 - k), y: maxY),
            control2: CGPoint(x: leftWall, y: maxY - br * (1 - k))
        )
        // Left wall up to left concave shoulder
        p.addLine(to: CGPoint(x: leftWall, y: rect.minY + ext))
        // Left concave shoulder: tangent to left wall (vertical) and top bezel (horizontal)
        p.addCurve(
            to: CGPoint(x: rect.minX, y: rect.minY),
            control1: CGPoint(x: leftWall, y: rect.minY + ext * 0.42),
            control2: CGPoint(x: leftWall - ext * 0.42, y: rect.minY)
        )
        p.closeSubpath()
        return p
    }
}

/// Terminal icon + name badge (display only, not a button)
private struct TerminalBadge: View {
    let session: SessionSnapshot

    /// The card header keeps its tags at full size, so a long terminal or
    /// host name is cut here rather than squeezing the project name.
    static let labelMaxWidth: CGFloat = 96

    private static let sourceBundleIds: [String: String] = [
        "cursor": "com.todesktop.230313mzl4w4u92",
        "trae": "com.trae.app",
        "traecn": "cn.trae.app",
        "qoder": "com.qoder.ide",
        "droid": "com.factory.app",
        "codebuddy": "com.tencent.codebuddy",
        "codybuddycn": "com.tencent.codebuddy.cn",
        "stepfun": "com.stepfun.app",
        "codex": "com.openai.codex",
        "opencode": "ai.opencode.desktop",
        "aiwork": "com.alipay.dtcoder.ide",
        "aiwork-cli": "com.alipay.dtcoder.ide",
    ]
    private static var termIconCache: [String: NSImage] = [:]

    private var termIcon: NSImage? {
        // CLI hosted in a foreign IDE: show the agent icon, not the host IDE.
        if session.isCLIHostedInForeignApp,
           let src = SessionSnapshot.normalizedSupportedSource(session.source),
           let icon = cliIcon(source: src, size: 13) {
            return icon
        }
        let bid = session.termBundleId ?? Self.sourceBundleIds[session.mascotSource]
        guard let bid else { return nil }
        if let cached = Self.termIconCache[bid] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        Self.termIconCache[bid] = icon
        return icon
    }

    private var badgeLabel: String? {
        session.terminalBadgeLabel
    }

    private let remoteColor = Color(red: 0.3, green: 0.75, blue: 0.5)

    /// Small chip naming the multiplexer the CLI sits in (tmux, zellij), shown
    /// next to — never instead of — the terminal it runs inside. Same chip
    /// vocabulary as the queue counter and the AskUserQuestion header.
    @ViewBuilder
    private func multiplexerChip(fg: Color, bg: Color) -> some View {
        if let mux = session.multiplexerLabel {
            Text(mux)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(fg)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(bg)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        }
    }

    /// Same chip for the UI harness that spawned the CLI (T3 Code): the
    /// terminal badge still names where the harness server runs, the chip
    /// says the conversation itself lives in the harness (#321).
    @ViewBuilder
    private func hostHarnessChip(fg: Color, bg: Color) -> some View {
        if let harness = session.hostHarnessLabel {
            Text(harness)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(fg)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(bg)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .help(String(format: L10n.shared["hosted_by_harness_hint"], harness))
        }
    }

    var body: some View {
        Group {
            if session.isRemote {
                HStack(spacing: 4) {
                    Image(systemName: "network")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(remoteColor)
                    if let term = session.terminalName {
                        Text(term)
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(remoteColor)
                            .lineLimit(1)
                            .hugWidth(of: term, fontSize: 9.5, upTo: Self.labelMaxWidth)
                    }
                    multiplexerChip(fg: remoteColor, bg: remoteColor.opacity(0.16))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(remoteColor.opacity(0.08))
                )
            } else {
                HStack(spacing: 3) {
                    if let icon = termIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 13, height: 13)
                    }
                    if let term = badgeLabel {
                        Text(term)
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .hugWidth(of: term, fontSize: 9.5, upTo: Self.labelMaxWidth)
                    }
                    multiplexerChip(fg: .white.opacity(0.5), bg: .white.opacity(0.1))
                    hostHarnessChip(fg: .white.opacity(0.5), bg: .white.opacity(0.1))
                }
            }
        }
    }
}

/// Collapsed single-line row for idle sessions >15 min
// MARK: - Pixel Text (5×7 dot matrix style)

struct PixelText: View {
    let text: String
    let color: Color
    var pixelSize: CGFloat = 2

    private static let W = 5  // glyph width
    private static let H = 7  // glyph height
    /// Rows any glyph draws in: the bottom two are always blank, and framing
    /// them too set the letters high in a centred strip.
    private static let inkRows = 5

    // 5×7 bitmaps — each row is 5 bits, 7 rows per glyph
    static let glyphs: [Character: [UInt8]] = [
        "0": [0,1,1,1,0, 1,0,0,1,1, 1,0,1,0,1, 1,1,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "1": [0,0,1,0,0, 0,1,1,0,0, 0,0,1,0,0, 0,0,1,0,0, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "2": [0,1,1,1,0, 1,0,0,0,1, 0,0,1,1,0, 0,1,0,0,0, 1,1,1,1,1, 0,0,0,0,0, 0,0,0,0,0],
        "3": [0,1,1,1,0, 1,0,0,0,1, 0,0,1,1,0, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "4": [0,0,0,1,0, 0,0,1,1,0, 0,1,0,1,0, 1,1,1,1,1, 0,0,0,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "5": [1,1,1,1,1, 1,0,0,0,0, 1,1,1,1,0, 0,0,0,0,1, 1,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "6": [0,1,1,1,0, 1,0,0,0,0, 1,1,1,1,0, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "7": [1,1,1,1,1, 0,0,0,0,1, 0,0,0,1,0, 0,0,1,0,0, 0,0,1,0,0, 0,0,0,0,0, 0,0,0,0,0],
        "8": [0,1,1,1,0, 1,0,0,0,1, 0,1,1,1,0, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "9": [0,1,1,1,0, 1,0,0,0,1, 0,1,1,1,1, 0,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "A": [0,0,1,0,0, 0,1,0,1,0, 1,0,0,0,1, 1,1,1,1,1, 1,0,0,0,1, 0,0,0,0,0, 0,0,0,0,0],
        "B": [1,1,1,1,0, 1,0,0,0,1, 1,1,1,1,0, 1,0,0,0,1, 1,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "C": [0,1,1,1,0, 1,0,0,0,1, 1,0,0,0,0, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "D": [1,1,1,1,0, 1,0,0,0,1, 1,0,0,0,1, 1,0,0,0,1, 1,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "E": [1,1,1,1,1, 1,0,0,0,0, 1,1,1,1,0, 1,0,0,0,0, 1,1,1,1,1, 0,0,0,0,0, 0,0,0,0,0],
        "F": [1,1,1,1,1, 1,0,0,0,0, 1,1,1,1,0, 1,0,0,0,0, 1,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0],
        "G": [0,1,1,1,0, 1,0,0,0,0, 1,0,0,1,1, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "H": [1,0,0,0,1, 1,0,0,0,1, 1,1,1,1,1, 1,0,0,0,1, 1,0,0,0,1, 0,0,0,0,0, 0,0,0,0,0],
        "I": [0,1,1,1,0, 0,0,1,0,0, 0,0,1,0,0, 0,0,1,0,0, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "K": [1,0,0,1,0, 1,0,1,0,0, 1,1,0,0,0, 1,0,1,0,0, 1,0,0,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "L": [1,0,0,0,0, 1,0,0,0,0, 1,0,0,0,0, 1,0,0,0,0, 1,1,1,1,1, 0,0,0,0,0, 0,0,0,0,0],
        "N": [1,0,0,0,1, 1,1,0,0,1, 1,0,1,0,1, 1,0,0,1,1, 1,0,0,0,1, 0,0,0,0,0, 0,0,0,0,0],
        "O": [0,1,1,1,0, 1,0,0,0,1, 1,0,0,0,1, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "P": [1,1,1,1,0, 1,0,0,0,1, 1,1,1,1,0, 1,0,0,0,0, 1,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0],
        "R": [1,1,1,1,0, 1,0,0,0,1, 1,1,1,1,0, 1,0,0,1,0, 1,0,0,0,1, 0,0,0,0,0, 0,0,0,0,0],
        "S": [0,1,1,1,1, 1,0,0,0,0, 0,1,1,1,0, 0,0,0,0,1, 1,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "T": [1,1,1,1,1, 0,0,1,0,0, 0,0,1,0,0, 0,0,1,0,0, 0,0,1,0,0, 0,0,0,0,0, 0,0,0,0,0],
        "U": [1,0,0,0,1, 1,0,0,0,1, 1,0,0,0,1, 1,0,0,0,1, 0,1,1,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "W": [1,0,0,0,1, 1,0,0,0,1, 1,0,1,0,1, 1,0,1,0,1, 0,1,0,1,0, 0,0,0,0,0, 0,0,0,0,0],
        "X": [1,0,0,0,1, 0,1,0,1,0, 0,0,1,0,0, 0,1,0,1,0, 1,0,0,0,1, 0,0,0,0,0, 0,0,0,0,0],
        "/": [0,0,0,0,1, 0,0,0,1,0, 0,0,1,0,0, 0,1,0,0,0, 1,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0],
        "-": [0,0,0,0,0, 0,0,0,0,0, 1,1,1,1,1, 0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0],
        " ": [0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0],
    ]

    var body: some View {
        let chars = Array(text.uppercased())
        let px = pixelSize
        let gap: CGFloat = px

        Canvas { ctx, size in
            var xOff: CGFloat = 0
            for ch in chars {
                guard let glyph = Self.glyphs[ch] else {
                    xOff += 3 * px
                    continue
                }
                for row in 0..<Self.H {
                    for col in 0..<Self.W {
                        if glyph[row * Self.W + col] == 1 {
                            let rect = CGRect(x: xOff + CGFloat(col) * px, y: CGFloat(row) * px, width: px, height: px)
                            ctx.fill(Path(rect), with: .color(color))
                        }
                    }
                }
                xOff += CGFloat(Self.W) * px + gap
            }
        }
        .frame(width: charWidth(chars.count), height: CGFloat(Self.inkRows) * pixelSize)
    }

    private func charWidth(_ count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        let px = pixelSize
        return CGFloat(count) * (CGFloat(Self.W) * px + px) - px
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}

// MARK: - Shared Helpers

private let cliIconFiles: [String: String] = [
    "claude": "claude",
    "codex": "codex",
    "gemini": "gemini",
    "antigravity": "antigravity",
    "google-antigravity": "gemini",
    "cursor": "cursor",
    "cursor-cli": "cursor",
    "trae": "trae",
    "traecn": "trae",
    "traecli": "trae",
    "traecli-next": "trae",
    "copilot": "copilot",
    "qoder": "qoder",
    "qoder-cli": "qoder",
    "qoderwork": "qoder",
    "droid": "factory",
    "codebuddy": "codebuddy",
    "codybuddycn": "codebuddy",
    "stepfun": "stepfun",
    "workbuddy": "workbuddy",
    "hermes": "hermes",
    "grok": "grok",
    "qwen": "qwen",
    "kimi": "kimi",
    "pi": "pi",
    "omp": "pi",
    "opencode": "opencode",
    "cline": "cline",
    "dsh": "dsh",
    // AiWork (formerly DTCoder). GUI and CLI share one asset, as qoder/qoder-cli
    // and cursor/cursor-cli do; the NSWorkspace branch in cliIcon() prefers the
    // installed app's own icon and falls back to this when AiWork is absent.
    "aiwork": "aiwork",
    "aiwork-cli": "aiwork",
    // Rendered from the in-house pixel mascots via
    // MascotRenderHarness/testRenderCliIcons (MASCOT_ICON_DIR=…).
    "kiro": "kiro",
    "openclaw": "openclaw",
    "minimax": "minimax",
    "mimo": "mimo",
]

private var cliIconCache: [String: NSImage] = [:]

func cliIcon(source: String, size: CGFloat = 16) -> NSImage? {
    let key = "\(source)_\(Int(size))"
    if let cached = cliIconCache[key] { return cached }

    // AiWork (formerly DTCoder): prefer the installed app's own icon, falling
    // back to the bundled aiwork.png below when AiWork is not installed.
    if source == "aiwork" || source == "aiwork-cli",
       let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.alipay.dtcoder.ide") {
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: size, height: size)
        cliIconCache[key] = icon
        return icon
    }

    guard let filename = cliIconFiles[source],
          let url = Bundle.appModule.url(forResource: filename, withExtension: "png", subdirectory: "Resources/cli-icons"),
          let image = NSImage(contentsOf: url)
    else {
        // No asset (new integrations, custom CLIs): draw a monogram tile so
        // every row in the settings CLI list still gets an icon.
        let fallback = monogramIcon(for: source, size: size)
        cliIconCache[key] = fallback
        return fallback
    }
    image.size = NSSize(width: size, height: size)
    cliIconCache[key] = image
    return image
}

/// Rounded tile with the source's first letter; hue derived from the source
/// name so distinct CLIs get stable, distinct colors.
private func monogramIcon(for source: String, size: CGFloat) -> NSImage {
    let letter = String(source.trimmingCharacters(in: CharacterSet(charactersIn: ".")).prefix(1)).uppercased()
    // Deterministic hash — Swift's hashValue is seeded per launch and would
    // repaint the tile a different color every run.
    let stableHash = source.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
    let hue = Double(stableHash % 360) / 360.0
    let scale: CGFloat = 4  // draw at 4x so small sizes stay crisp
    let px = size * scale
    let image = NSImage(size: NSSize(width: px, height: px), flipped: false) { rect in
        let bg = NSColor(hue: hue, saturation: 0.55, brightness: 0.72, alpha: 1)
        NSBezierPath(roundedRect: rect.insetBy(dx: px * 0.02, dy: px * 0.02),
                     xRadius: px * 0.22, yRadius: px * 0.22).addClip()
        bg.setFill()
        rect.fill()
        let font = NSFont.systemFont(ofSize: px * 0.58, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
        ]
        let text = NSAttributedString(string: letter, attributes: attrs)
        let textSize = text.size()
        text.draw(at: NSPoint(x: (px - textSize.width) / 2, y: (px - textSize.height) / 2))
        return true
    }
    image.size = NSSize(width: size, height: size)
    return image
}

private struct SessionTag: View {
    let text: String
    var color: Color = .white.opacity(0.7)
    /// Widest the tag gets (host names, model labels); it still hugs a
    /// short text and gives way when the header runs out of room.
    var maxWidth: CGFloat?

    static let fontSize: CGFloat = 9.5

    init(_ text: String, color: Color = .white.opacity(0.7), maxWidth: CGFloat? = nil) {
        self.text = text
        self.color = color
        self.maxWidth = maxWidth
    }

    var body: some View {
        Text(text)
            .font(.system(size: Self.fontSize + 0.5, weight: .medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .hugWidth(of: text, fontSize: Self.fontSize + 0.5, upTo: maxWidth.map { $0 - 12 }, monospaced: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(0.08))
            )
    }
}

private enum TextWidthCache {
    private static let lock = NSLock()
    private static var cache: [String: CGFloat] = [:]

    static func monospacedMediumWidth(of text: String, fontSize: CGFloat) -> CGFloat {
        mediumWidth(of: text, fontSize: fontSize, monospaced: true)
    }

    static func systemMediumWidth(of text: String, fontSize: CGFloat) -> CGFloat {
        mediumWidth(of: text, fontSize: fontSize, monospaced: false)
    }

    private static func mediumWidth(of text: String, fontSize: CGFloat, monospaced: Bool) -> CGFloat {
        let prefix = monospaced ? "m" : "s"
        let key = "\(prefix):\(Int((fontSize * 10).rounded())):\(text)"
        lock.lock()
        if let hit = cache[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let font = monospaced
            ? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .medium)
            : NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let width = ((text as NSString).size(withAttributes: [.font: font]).width + 1).rounded(.up)

        lock.lock()
        if cache.count > 512 { cache.removeAll(keepingCapacity: true) }
        cache[key] = width
        lock.unlock()
        return width
    }
}

private extension View {
    /// Label that hugs its text up to `cap` and truncates below that only when
    /// its row runs out of room. `.frame(maxWidth:)` alone would stretch a
    /// short label to the cap.
    @ViewBuilder
    func hugWidth(of text: String, fontSize: CGFloat, upTo cap: CGFloat?, monospaced: Bool = true) -> some View {
        if let cap {
            let measured = monospaced
                ? TextWidthCache.monospacedMediumWidth(of: text, fontSize: fontSize)
                : TextWidthCache.systemMediumWidth(of: text, fontSize: fontSize)
            let width = min(measured, cap)
            frame(minWidth: 0, idealWidth: width, maxWidth: width, alignment: .leading)
        } else {
            self
        }
    }
}

// MARK: - Typing Indicator (GPU-driven adaptive ProMotion shimmer)

private struct TypingIndicator: View {
    let fontSize: CGFloat
    var label: String? = nil
    var bright: Bool = false
    var color: Color? = nil
    @ObservedObject private var animationGate = MascotAnimationGate.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let sweepDuration: CFTimeInterval = 2.4

    var body: some View {
        if let label {
            let baseColor: Color = color ?? .white
            let baseOpacity: CGFloat = bright ? 0.68 : 0.48
            let midOpacity: CGFloat = bright ? 0.68 : 0.50
            let peakOpacity: CGFloat = bright ? 0.96 : 0.84

            if animationGate.animationsActive && !reduceMotion {
                let nsFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
                let measured = (label as NSString).size(withAttributes: [.font: nsFont])
                let width = ceil(measured.width) + 2
                let height = max(ceil(measured.height) + 2, ceil(fontSize + 4))

                GPUShimmerTextView(
                    text: label,
                    nsColor: NSColor(baseColor),
                    font: nsFont,
                    animate: true,
                    alignment: .left,
                    baseAlpha: baseOpacity,
                    midAlpha: midOpacity,
                    peakAlpha: peakOpacity,
                    duration: Self.sweepDuration
                )
                .frame(width: max(20, width), height: height, alignment: .leading)
            } else {
                Text(label)
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(baseColor.opacity(Double(baseOpacity)))
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Mini Agent Icon (8-bit robot head)

struct MiniAgentIcon: View {
    let active: Bool
    var size: CGFloat = 12

    // 0=empty, 1=body, 2=eye, 3=antenna tip, 4=highlight, 5=shadow
    private let grid: [[Int]] = [
        [0, 0, 0, 3, 0, 0, 0],  // antenna tip (glows)
        [0, 0, 0, 1, 0, 0, 0],  // antenna stem
        [0, 4, 1, 1, 1, 5, 0],  // head top
        [0, 1, 2, 1, 2, 1, 0],  // eyes
        [0, 1, 1, 1, 1, 1, 0],  // face
        [0, 5, 1, 0, 1, 5, 0],  // mouth
        [0, 0, 1, 0, 1, 0, 0],  // legs
    ]

    var body: some View {
        let base = active ? Color.green : Color.gray
        let bright = active ? Color(red: 0.5, green: 1.0, blue: 0.5) : Color(white: 0.7)
        let dark = active ? Color(red: 0.1, green: 0.5, blue: 0.15) : Color(white: 0.35)
        let eye = active ? Color.white : Color(white: 0.85)
        let glow = active ? Color(red: 0.4, green: 1.0, blue: 0.4) : Color(white: 0.6)

        Canvas { ctx, sz in
            let px = sz.width / 7
            for row in 0..<7 {
                for col in 0..<7 {
                    let v = grid[row][col]
                    guard v != 0 else { continue }
                    let color: Color = switch v {
                    case 2: eye
                    case 3: glow
                    case 4: bright
                    case 5: dark
                    default: base
                    }
                    ctx.fill(
                        Path(CGRect(x: CGFloat(col) * px, y: CGFloat(row) * px, width: px, height: px)),
                        with: .color(color)
                    )
                }
            }
        }
        .frame(width: size, height: size)
        .shadow(color: active ? .green.opacity(0.4) : .clear, radius: 2)
    }
}

// MARK: - Shared Helpers

/// Generate a short session ID with better disambiguation.
private func shortSessionId(_ id: String) -> String {
    let clean = id.replacingOccurrences(of: "-", with: "")
    if clean.count >= 8 {
        return String(clean.suffix(4))
    }
    return String(id.prefix(4))
}

/// Build the help-tooltip string for a subagent mini-icon. Lives outside
/// the SwiftUI ViewBuilder so the body stays trivial — complex inline
/// expressions in ForEach were measurably slowing the hover-expand
/// animation per #141 review.
private func subagentTooltipText(_ sub: SubagentState, showModel: Bool = false) -> String {
    var typeLabel = sub.agentType.isEmpty ? "Subagent" : sub.agentType
    // The subagent's own model — it often differs from the parent card's tag.
    if showModel, let model = sub.modelLabel {
        typeLabel += " · \(model)"
    }
    var detail = ""
    if let tool = sub.currentTool, !tool.isEmpty {
        detail = tool
        if let desc = sub.toolDescription, !desc.isEmpty {
            detail += " " + desc
        }
    }
    return detail.isEmpty ? typeLabel : "\(typeLabel) — \(detail)"
}

// MARK: - Session metadata (recap + model tag)

enum SessionMetadataStyle {
    static let modelTagColor = Color(red: 0.55, green: 0.82, blue: 0.78)
    /// Recap glyph tint — distinct from the green ">" user and orange "$"
    /// reply markers so a recap never reads as the agent speaking.
    static let recapAccent = Color(red: 0.6, green: 0.68, blue: 1.0)

    /// Tooltip for the collapsed bar: the displayed idle session's recap,
    /// headed like its card — so with "Show project name" off it names the
    /// session title (or the agent), never the folder.
    static func collapsedRecapTooltip(for session: SessionSnapshot?, showProjectName: Bool) -> String {
        guard let session, let recap = session.visibleRecap else { return "" }
        return "↻ \(session.headline(showProjectName: showProjectName).text)\n\(recap.text)"
    }
}

/// Claude Code's "while you were away" recap on an idle card: a ↻ marker and
/// secondary-colored text, set apart from the "●" reply rows.
private struct SessionRecapRow: View, Equatable {
    let text: String
    let fontSize: CGFloat
    let lineLimit: Int?

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            Text(SessionGlyph.recap)
                .font(.system(size: fontSize, weight: .bold, design: .monospaced))
                .foregroundStyle(SessionMetadataStyle.recapAccent)
                .frame(width: SessionGlyph.columnWidth(fontSize))
            Text(text)
                .font(.system(size: fontSize, design: .monospaced))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(lineLimit)
                .truncationMode(.tail)
        }
        .help(text)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(L10n.shared["session_recap"]): \(text)")
    }
}

/// Strip internal directives (::code-comment{}, ::git-*{}, etc.) from message text
/// so they don't leak into the UI preview.
// MARK: - Chat Message Row (extracted for render-skip optimization)

/// Separate view so SwiftUI skips body re-evaluation when only the parent's
/// hover state changes — avoids expensive text processing on every hover.
private struct ChatMessageRow: View, Equatable {
    let text: String
    let isUser: Bool
    let fontSize: CGFloat
    let aiLineLimit: Int?
    /// The finished reply on the completion card: rendered in full, ignoring
    /// aiLineLimit.
    var isCompletionReply = false
    /// Keep a capped reply at its full height (up to the cap) instead of
    /// letting a crowded card squeeze it — on the completion card, where the
    /// reply's scroll area is sized around these rows.
    var pinsHeight = false

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text == rhs.text && lhs.isUser == rhs.isUser
        && lhs.fontSize == rhs.fontSize && lhs.aiLineLimit == rhs.aiLineLimit
        && lhs.isCompletionReply == rhs.isCompletionReply && lhs.pinsHeight == rhs.pinsHeight
    }

    var body: some View {
        let isChinese = L10n.shared.effectiveLanguage.hasPrefix("zh")
        if isUser {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(isChinese ? "你：" : "You:")
                    .font(.system(size: fontSize + 1, weight: .regular))
                    .foregroundStyle(.white.opacity(0.48))
                    .fixedSize()
                Text(ChatMessageTextFormatter.literalText(text))
                    .font(.system(size: fontSize + 1, weight: .regular))
                    .foregroundStyle(.white.opacity(0.84))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        } else {
            AssistantReplyText(
                text: stripDirectives(text),
                fontSize: fontSize + 0.5,
                lineLimit: aiLineLimit,
                isCompletionReply: isCompletionReply
            )
            .foregroundStyle(.white.opacity(0.54))
            .fixedSize(horizontal: false, vertical: pinsHeight && !isCompletionReply)
        }
    }
}

private func stripDirectives(_ text: String) -> String {
    // Match ::directive-name{...} patterns (may span multiple lines)
    // Use a simple approach: remove lines that start with ::word{ or are continuation of a directive
    var result: [String] = []
    var inDirective = false
    var braceDepth = 0

    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
        if inDirective {
            for ch in line {
                if ch == "{" { braceDepth += 1 }
                if ch == "}" { braceDepth -= 1 }
            }
            if braceDepth <= 0 {
                inDirective = false
                braceDepth = 0
            }
            continue
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("::") && trimmed.contains("{") {
            // Count braces to handle single-line vs multi-line directives
            braceDepth = 0
            for ch in line {
                if ch == "{" { braceDepth += 1 }
                if ch == "}" { braceDepth -= 1 }
            }
            if braceDepth > 0 {
                inDirective = true
            }
            // Either way, skip this line
            continue
        }
        result.append(String(line))
    }

    let cleaned = result.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned
}
