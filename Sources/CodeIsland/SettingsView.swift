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
    SidebarGroup(titleKey: "settings_group_advanced", pages: [.shortcuts, .remote, .buddy]),
    SidebarGroup(literalTitle: "Orim Island", pages: [.about]),
]

// MARK: - Main Settings View

struct SettingsView: View {
    @ObservedObject private var l10n = L10n.shared
    @State private var selectedPage: SettingsPage
    @State private var navigationHistory: [SettingsPage]
    @State private var historyIndex = 0
    @State private var isHistoryNavigation = false
    var appState: AppState?

    /// `initialPage` opens the window on that page (the offscreen UI gallery
    /// renders every page through it).
    init(appState: AppState? = nil, initialPage: SettingsPage = .general) {
        self.appState = appState
        _selectedPage = State(initialValue: initialPage)
        _navigationHistory = State(initialValue: [initialPage])
    }

    private var selectedPageBinding: Binding<SettingsPage?> {
        Binding(
            get: { selectedPage },
            set: { newValue in
                if let newValue {
                    selectedPage = newValue
                }
            }
        )
    }

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            SettingsSidebarList(selectedPage: selectedPageBinding, l10n: l10n)
                .frame(minWidth: 202)
                .navigationSplitViewColumnWidth(min: 202, ideal: 212, max: 228)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            SettingsDetailContainer(page: selectedPage, appState: appState)
                .navigationTitle(l10n[selectedPage.rawValue])
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 680, minHeight: 500)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    goBack()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(!canGoBack)

                Button {
                    goForward()
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(!canGoForward)
            }
        }
        .onChange(of: selectedPage) { _, _ in
            recordNavigation()
        }
    }

    private var canGoBack: Bool { historyIndex > 0 }
    private var canGoForward: Bool { historyIndex < navigationHistory.count - 1 }

    private func goBack() {
        guard canGoBack else { return }
        isHistoryNavigation = true
        historyIndex -= 1
        selectedPage = navigationHistory[historyIndex]
        DispatchQueue.main.async { isHistoryNavigation = false }
    }

    private func goForward() {
        guard canGoForward else { return }
        isHistoryNavigation = true
        historyIndex += 1
        selectedPage = navigationHistory[historyIndex]
        DispatchQueue.main.async { isHistoryNavigation = false }
    }

    private func recordNavigation() {
        guard !isHistoryNavigation else { return }
        if navigationHistory.last == selectedPage { return }
        if historyIndex < navigationHistory.count - 1 {
            navigationHistory = Array(navigationHistory.prefix(historyIndex + 1))
        }
        navigationHistory.append(selectedPage)
        historyIndex = navigationHistory.count - 1
    }
}

private struct SettingsSidebarList: View {
    @Binding var selectedPage: SettingsPage?
    @ObservedObject var l10n: L10n

    var body: some View {
        List(selection: $selectedPage) {
            ForEach(Array(sidebarGroups.enumerated()), id: \.offset) { _, group in
                if let header = group.resolvedTitle(l10n) {
                    Section(header) {
                        ForEach(group.pages) { page in
                            SidebarNavRow(page: page, title: l10n[page.rawValue])
                                .tag(page)
                        }
                    }
                } else {
                    ForEach(group.pages) { page in
                        SidebarNavRow(page: page, title: l10n[page.rawValue])
                            .tag(page)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollEdgeEffectStyleSoftIfAvailable()
        .navigationTitle(l10n["settings_title"])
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

    var body: some View {
        HStack(spacing: 9) {
            SettingsIconBadge(
                systemName: page.icon,
                topColor: page.gradientTop,
                bottomColor: page.gradientBottom,
                size: 20
            )
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}
