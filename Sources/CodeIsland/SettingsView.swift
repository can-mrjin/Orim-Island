import SwiftUI
import AppKit
import CodeIslandCore

// MARK: - Navigation Model

enum SettingsPage: String, Identifiable, Hashable {
    case general
    case hooks
    case behavior
    case appearance
    case sound
    case mascots
    case shortcuts
    case remote
    case buddy
    case about

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .hooks: return "puzzlepiece.extension.fill"
        case .behavior: return "bell.badge.fill"
        case .appearance: return "textformat.size"
        case .sound: return "speaker.wave.2.fill"
        case .mascots: return "sparkles"
        case .shortcuts: return "keyboard.fill"
        case .remote: return "globe"
        case .buddy: return "dot.radiowaves.left.and.right"
        case .about: return "info.circle.fill"
        }
    }

    var gradientTop: Color {
        switch self {
        case .general: return Color(red: 0.59, green: 0.60, blue: 0.63)
        case .hooks: return Color(red: 0.08, green: 0.74, blue: 0.88)
        case .behavior: return Color(red: 1.00, green: 0.32, blue: 0.28)
        case .appearance: return Color(red: 0.44, green: 0.45, blue: 0.96)
        case .sound: return Color(red: 0.24, green: 0.82, blue: 0.39)
        case .mascots: return Color(red: 0.98, green: 0.24, blue: 0.42)
        case .shortcuts: return Color(red: 0.72, green: 0.35, blue: 0.94)
        case .remote: return Color(red: 0.10, green: 0.70, blue: 0.85)
        case .buddy: return Color(red: 1.00, green: 0.62, blue: 0.14)
        case .about: return Color(red: 0.10, green: 0.54, blue: 0.98)
        }
    }

    var gradientBottom: Color {
        switch self {
        case .general: return Color(red: 0.46, green: 0.47, blue: 0.50)
        case .hooks: return Color(red: 0.00, green: 0.58, blue: 0.76)
        case .behavior: return Color(red: 0.88, green: 0.20, blue: 0.24)
        case .appearance: return Color(red: 0.33, green: 0.34, blue: 0.84)
        case .sound: return Color(red: 0.16, green: 0.70, blue: 0.31)
        case .mascots: return Color(red: 0.84, green: 0.14, blue: 0.32)
        case .shortcuts: return Color(red: 0.58, green: 0.20, blue: 0.84)
        case .remote: return Color(red: 0.04, green: 0.54, blue: 0.74)
        case .buddy: return Color(red: 0.92, green: 0.44, blue: 0.04)
        case .about: return Color(red: 0.00, green: 0.40, blue: 0.88)
        }
    }
}

private struct SidebarGroup: Hashable {
    let titleKey: String?
    let literalTitle: String?
    let pages: [SettingsPage]

    init(titleKey: String? = nil, literalTitle: String? = nil, pages: [SettingsPage]) {
        self.titleKey = titleKey
        self.literalTitle = literalTitle
        self.pages = pages
    }

    func resolvedTitle(_ l10n: L10n) -> String? {
        if let literalTitle { return literalTitle }
        if let titleKey { return l10n[titleKey] }
        return nil
    }
}

private let sidebarGroups: [SidebarGroup] = [
    SidebarGroup(pages: [.general, .hooks, .behavior, .appearance, .sound, .mascots]),
    SidebarGroup(titleKey: "settings_group_advanced", pages: [.shortcuts, .remote]),
    SidebarGroup(literalTitle: "Orim Island", pages: [.about]),
]

// MARK: - Main Settings View

struct SettingsView: View {
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.colorScheme) private var scheme
    @State private var selectedPage: SettingsPage
    var appState: AppState?

    /// `initialPage` opens the window on that page (the offscreen UI gallery
    /// renders every page through it).
    init(appState: AppState? = nil, initialPage: SettingsPage = .general) {
        self.appState = appState
        _selectedPage = State(initialValue: initialPage)
    }

    var body: some View {
        HStack(spacing: 0) {
            // Inset floating sidebar card (Vibe Island / macOS 26 style)
            SettingsSidebarList(selectedPage: $selectedPage, l10n: l10n)
                .frame(width: 204)
                .background(
                    ZStack {
                        FlowVisualEffectBackdrop(material: .sidebar)
                        FlowSettingsPalette.sidebarFill(scheme)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(FlowSettingsPalette.cardBorder(scheme), lineWidth: 0.6)
                )
                .padding(.leading, 8)
                .padding(.vertical, 8)

            SettingsDetailContainer(page: selectedPage, appState: appState)
        }
        .background(
            ZStack {
                FlowVisualEffectBackdrop(material: .underWindowBackground)
                FlowSettingsPalette.windowBackground(scheme).opacity(0.76)
            }
        )
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 680, minHeight: 520)
    }
}

private struct SettingsSidebarList: View {
    @Binding var selectedPage: SettingsPage
    @ObservedObject var l10n: L10n
    @State private var hoveredPage: SettingsPage? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(sidebarGroups.enumerated()), id: \.offset) { groupIndex, group in
                    if let header = group.resolvedTitle(l10n) {
                        Text(header)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.top, groupIndex == 0 ? 4 : 14)
                            .padding(.bottom, 4)
                    }
                    ForEach(group.pages) { page in
                        let isSelected = selectedPage == page
                        let isHovered = hoveredPage == page
                        Button {
                            selectedPage = page
                        } label: {
                            SidebarNavRow(page: page, title: l10n[page.rawValue], isSelected: isSelected)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(
                                            isSelected
                                                ? FlowSettingsPalette.sidebarSelected(scheme)
                                                : (isHovered ? FlowSettingsPalette.sidebarHovered(scheme) : Color.clear)
                                        )
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .onHover { inside in
                            hoveredPage = inside ? page : (hoveredPage == page ? nil : hoveredPage)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 48)
            .padding(.bottom, 14)
        }
    }
}

private struct SettingsDetailContainer: View {
    let page: SettingsPage
    var appState: AppState?

    var body: some View {
        Group {
            switch page {
            case .general: GeneralPage()
            case .hooks: HooksPage(appState: appState)
            case .behavior: BehaviorPage(appState: appState)
            case .appearance: AppearancePage()
            case .sound: SoundPage()
            case .mascots: MascotsPage()
            case .shortcuts: ShortcutsPage()
            case .remote: RemoteHostsPage()
            case .buddy: BuddyPage()
            case .about: AboutPage()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct SidebarNavRow: View {
    let page: SettingsPage
    let title: String
    var isSelected: Bool = false

    var body: some View {
        HStack(spacing: 9) {
            SettingsIconBadge(
                systemName: page.icon,
                topColor: page.gradientTop,
                bottomColor: page.gradientBottom,
                size: 20
            )
            Text(title)
                .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }
}
