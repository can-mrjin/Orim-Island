import AppKit
import ApplicationServices
import CodeIslandCore

/// Activates the window, tab, or session for a tracked agent card.
/// Supports terminal tab-level switching (Ghostty, iTerm2, Terminal.app, WezTerm, kitty),
/// desktop app deep links (Codex Desktop, OpenCode Desktop), IDE/Antigravity window
/// activation, and app-level fallback (Alacritty, Warp, Hyper, Tabby, Rio).
struct TerminalActivator {
    // Internal (not private) so support tests can assert a terminal is recognized,
    // matching sourceToNativeAppBundleId's visibility. See TeraxSupportTests.
    static let knownTerminals: [(name: String, bundleId: String)] = [
        ("cmux", "com.cmuxterm.app"),
        ("Ghostty", "com.mitchellh.ghostty"),
        ("iTerm2", "com.googlecode.iterm2"),
        ("WezTerm", "com.github.wez.wezterm"),
        ("Kaku", "fun.tw93.kaku"),
        ("kitty", "net.kovidgoyal.kitty"),
        ("Alacritty", "org.alacritty"),
        ("Terax", "app.crynta.terax"),
        ("Warp", "dev.warp.Warp-Stable"),
        ("Terminal", "com.apple.Terminal"),
    ]

    /// Bundle IDs that commonly host Zellij as a child multiplexer process.
    /// When we detect a Zellij session, we activate the parent terminal first,
    /// then drive `zellij action go-to-tab` inside it to focus the right pane.
    private static let zellijParentBundleIDs: [String] = [
        "com.mitchellh.ghostty",
        "com.googlecode.iterm2",
        "com.github.wez.wezterm",
        "fun.tw93.kaku",
        "net.kovidgoyal.kitty",
        "dev.warp.Warp-Stable",
        "com.apple.Terminal",
        "com.cmuxterm.app",
    ]

    /// Fallback: source-based app jump for CLIs with NO terminal mode.
    /// Most sources should use nativeAppBundles instead (by bundle ID).
    private static let appSources: [String: String] = [:]

    /// IDEs whose integrated terminal is only identifiable by `TERM_PROGRAM`,
    /// because they hand the terminal a rebuilt environment that carries no
    /// `__CFBundleIdentifier`. Keys are lowercased TERM_PROGRAM values. (#307)
    static let termProgramToIDEBundleId: [String: String] = [
        "zed": "dev.zed.Zed",
    ]

    /// Bundle ID of OpenCode Desktop. Stable builds register the `opencode://`
    /// deep-link scheme, including `opencode://session/<id>`.
    static let openCodeAppBundleId = "ai.opencode.desktop"

    /// Reverse map: source → native app bundle ID. Used as a fallback when
    /// termBundleId is missing but the source's desktop app is running.
    static let sourceToNativeAppBundleId: [String: String] = [
        // Codex has both CLI and desktop sessions. Only an explicit desktop
        // bundle ID should route to Codex.app; a source-only fallback steals
        // Ghostty/tmux CLI jumps whenever the desktop app is also running.
        // Callers with no session use desktopAppBundleId(forSource:).
        "cursor": "com.todesktop.230313mzl4w4u92",
        "trae": "com.trae.app",
        // Trae CN is its own install with its own bundle id (Homebrew trae-cn
        // cask; TraeCode CN 3.3.104 Info.plist), not the international Trae.app.
        "traecn": "cn.trae.app",
        "qoder": "com.qoder.ide",
        "droid": "com.factory.app",
        "codebuddy": "com.tencent.codebuddy",
        "codybuddycn": "com.tencent.codebuddy.cn",
        "stepfun": "com.stepfun.app",
        "opencode": openCodeAppBundleId,
        "workbuddy": "com.workbuddy.workbuddy",
        // AiWork GUI only. `aiwork-cli` is deliberately absent: a TUI session runs
        // in a terminal, so it must fall through to terminal tab-matching instead
        // of raising — or launching — the IDE.
        "aiwork": "com.alipay.dtcoder.ide",
        "google-antigravity": "com.google.antigravity",
    ]

    /// The source's desktop app for a caller with no session to route, such as
    /// Buddy's focus button when no card of that agent exists. Codex is kept
    /// out of the map above so a running Codex.app can't steal a CLI session's
    /// jump; with no session there is no jump to steal.
    static func desktopAppBundleId(forSource source: String) -> String? {
        sourceToNativeAppBundleId[source] ?? (source == "codex" ? AppState.codexAppBundleId : nil)
    }

    /// Bundle IDs of apps that have both APP and CLI modes.
    /// When termBundleId matches, bring that app to front;
    /// otherwise fall through to terminal tab-matching.
    private static let nativeAppBundles: [String: String] = [
        "com.openai.codex": "Codex",
        "com.todesktop.230313mzl4w4u92": "Cursor",
        "com.trae.app": "Trae",
        "cn.trae.app": "Trae CN",
        "com.qoder.ide": "Qoder IDE",
        "com.qoder.app": "Qoder",
        "com.factory.app": "Factory",
        "com.tencent.codebuddy": "CodeBuddy",
        "com.tencent.codebuddy.cn": "CodyBuddyCN",
        "com.stepfun.app": "StepFun",
        openCodeAppBundleId: "OpenCode",
        "com.workbuddy.workbuddy": "WorkBuddy",
        "com.alipay.dtcoder.ide": "AiWork",
        // Xiaomi MiMo desktop, mainland and overseas editions. Like Claude
        // Desktop, deliberately NOT in sourceToNativeAppBundleId: the `mimo`
        // CLI is a separate product, and an open MiMo app must not steal the
        // jump of a terminal session. The app registers `xiaomi-mimo://`, but
        // only for share-join links — nothing opens a given session — so the
        // jump raises the app's window.
        "com.xiaomi.mimo.desktop": "Xiaomi MiMo",
        "com.xiaomi.mimo.desktop-ai": "Xiaomi MiMo AI",
        // Claude Code Desktop (#211). Deliberately NOT in sourceToNativeAppBundleId:
        // most "claude" sessions are terminal CLI runs, and that fallback would
        // steal their click-to-jump whenever the desktop app happens to be open.
        "com.anthropic.claudefordesktop": "Claude",
        "com.google.antigravity": "Antigravity",
        "com.google.antigravity-ide": "Antigravity IDE",
    ]

    /// Thread-safe cache mapping Claude CLI session IDs -> Claude Desktop `local_<uuid>`
    /// host session IDs so repeated clicks jump in <0.1 ms without touching disk.
    private static let claudeHostIdCacheLock = NSLock()
    private static var claudeHostIdCache: [String: String] = [:]
    /// Monotonic generation incremented on every `activate(...)` call so superseded
    /// async Claude Desktop host-ID resolutions still populate the cache but never
    /// yank focus back from a newer click.
    private static let activationGenerationLock = NSLock()
    private static var activationGeneration: UInt64 = 0

    @discardableResult
    static func nextActivationGeneration() -> UInt64 {
        activationGenerationLock.lock()
        defer { activationGenerationLock.unlock() }
        activationGeneration &+= 1
        return activationGeneration
    }

    static func currentActivationGeneration() -> UInt64 {
        activationGenerationLock.lock()
        defer { activationGenerationLock.unlock() }
        return activationGeneration
    }

    static func isCurrentActivationGeneration(_ generation: UInt64) -> Bool {
        activationGenerationLock.lock()
        defer { activationGenerationLock.unlock() }
        return activationGeneration == generation
    }

    static func activate(
        session: SessionSnapshot,
        sessionId: String? = nil,
        allowHerdr: Bool = true
    ) {
        guard !session.isRemote else { return }
        let generation = nextActivationGeneration()
        // Every caller is a user action (click, shortcut, Buddy button): the
        // user is now dealing with this session, so its follow-ups stop.
        if let sessionId {
            NotificationCenter.default.post(
                name: .codeIslandDidJumpToSession, object: nil, userInfo: ["sessionId": sessionId]
            )
        }
        // Claude Desktop Cowork/Chat cards come from Claude's session store, not
        // a terminal: open that exact conversation in Claude Desktop.
        if let sessionId, AppState.openCoworkSession(sessionKey: sessionId) {
            return
        }
        // A Claude Code session run from Claude Desktop's Code tab:
        // Use `claude://claude.ai/epitaxy/<local_uuid>` (verified in Claude Desktop
        // v6 app.asar as `getSessionRoute(id)`), which routes directly in both
        // standard and 3P builds without requiring the OS entry-points flag.
        if let explicitHostId = session.claudeDesktopSessionId,
           ClaudeDesktopCodeSession.isValidHostSessionId(explicitHostId),
           let primaryURL = ClaudeDesktopCodeSession.epitaxyDeepLinkURL(hostSessionId: explicitHostId)
                ?? ClaudeDesktopCodeSession.deepLinkURL(hostSessionId: explicitHostId) {
            let fallbackURL = ClaudeDesktopCodeSession.deepLinkURL(hostSessionId: explicitHostId)
            AppState.openInClaudeDesktop(primaryURL, fallbackDeepLink: fallbackURL == primaryURL ? nil : fallbackURL)
            return
        }
        // Claude Desktop v6 / 3P does not export CLAUDE_CODE_HOST_SESSION_ID into
        // the CLI env; resolve `cliSessionId -> local_<uuid>` off the main thread
        // (with an in-memory cache for instant repeat jumps) while immediately
        // activating Claude Desktop so clicks feel instantaneous with 0ms UI lag.
        if session.source == "claude",
           session.termBundleId == "com.anthropic.claudefordesktop" {
            let cliId = sessionId
            claudeHostIdCacheLock.lock()
            let cachedHostId = cliId.flatMap { claudeHostIdCache[$0] }
            claudeHostIdCacheLock.unlock()

            if let cachedHostId,
               let primaryURL = ClaudeDesktopCodeSession.epitaxyDeepLinkURL(hostSessionId: cachedHostId)
                    ?? ClaudeDesktopCodeSession.deepLinkURL(hostSessionId: cachedHostId) {
                let fallbackURL = ClaudeDesktopCodeSession.deepLinkURL(hostSessionId: cachedHostId)
                AppState.openInClaudeDesktop(primaryURL, fallbackDeepLink: fallbackURL == primaryURL ? nil : fallbackURL)
                return
            }

            // Bring Claude Desktop forward right away, then resolve + navigate off-main.
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: AppState.claudeDesktopBundleId).first {
                if app.isHidden { app.unhide() }
                app.activate(options: [.activateAllWindows])
            }
            DispatchQueue.global(qos: .userInteractive).async {
                let resolved = cliId.flatMap { ClaudeDesktopCodeSession.resolveHostSessionId(forCliSessionId: $0) }
                if let resolved, let cliId {
                    claudeHostIdCacheLock.lock()
                    claudeHostIdCache[cliId] = resolved
                    claudeHostIdCacheLock.unlock()
                }
                guard isCurrentActivationGeneration(generation) else { return }
                let primary = resolved.flatMap {
                    ClaudeDesktopCodeSession.epitaxyDeepLinkURL(hostSessionId: $0)
                        ?? ClaudeDesktopCodeSession.deepLinkURL(hostSessionId: $0)
                }
                let fallback = resolved.flatMap { ClaudeDesktopCodeSession.deepLinkURL(hostSessionId: $0) }
                AppState.openInClaudeDesktop(primary, fallbackDeepLink: fallback == primary ? nil : fallback)
            }
            return
        }
        // A UI harness (T3 Code) owns the conversation: the terminal/multiplexer
        // env the CLI inherited belongs to wherever the harness server was
        // started, so jump to the harness instead — before Herdr/tmux routing,
        // which would otherwise aim at that unrelated pane (#321).
        if let harness = session.hostHarness {
            HostHarnessSupport.activate(harness: harness, session: session, sessionId: sessionId)
            return
        }
        // Google Antigravity desktop app (Hub) keeps all conversations inside one Electron
        // window and does not yet implement `antigravity://conversation/<id>`. Bring it
        // forward immediately and jump via its `Search Conversations` AX dialog (~30–60
        // AX nodes, zero `AXEnhancedUserInterface`, zero Sidebar popup, zero clipboard
        // mutation). Antigravity IDE (`com.google.antigravity-ide`) uses workspace-level
        // IDE windows and falls through to `activateIDEWindow`.
        if shouldUseAntigravityHubActivation(session: session) {
            activateAntigravityConversation(
                session: session,
                sessionId: sessionId,
                generation: generation
            )
            return
        }

        if allowHerdr && activateHerdrIfAvailable(session: session, sessionId: sessionId) {
            return
        }

        // Native app by bundle ID (e.g. Codex APP vs Codex CLI). These are IDE-style
        // apps (Cursor, Trae, Qoder, Factory, …) that can hold several workspace
        // windows at once, so match the one whose title contains the session's
        // project folder instead of just raising the most-recently-used window (#199).
        // activateIDEWindow falls back to a plain app-level activation when there's
        // no cwd or no matching window, so this never regresses single-window apps.
        if let bundleId = session.termBundleId,
           nativeAppBundles[bundleId] != nil {
            // Codex Desktop keeps every thread in one window: open the card's
            // own thread. Raising the app left the user on whichever thread it
            // last showed.
            if let link = codexDesktopThreadLink(for: session) {
                openInCodexDesktop(link, fallbackCwd: session.cwd, generation: generation)
                return
            }
            // OpenCode Desktop keeps sessions as tabs in one window: open the
            // card's own session by deep link. Raising the app alone leaves
            // the user on whichever session happened to be showing.
            if let link = openCodeDesktopSessionLink(for: session, sessionId: sessionId) {
                openInOpenCodeDesktop(link, fallbackCwd: session.cwd, generation: generation)
                return
            }
            activateIDEWindow(bundleId: bundleId, cwd: session.cwd)
            return
        }

        // IDE integrated terminal: try window-level matching by CWD, fall back to app-level
        if session.isIDETerminal,
           let bundleId = session.termBundleId {
            activateIDEWindow(bundleId: bundleId, cwd: session.cwd)
            return
        }

        // IDE sources: just bring the app to front
        if let appName = appSources[session.source] {
            if let app = NSWorkspace.shared.runningApplications.first(where: {
                $0.localizedName == appName
            }) {
                if app.isHidden { app.unhide() }
                app.activate()
            } else {
                bringToFront(appName)
            }
            return
        }

        // --- Host GUI client detection (e.g. OpenChamber embedding OpenCode as a server) ---
        // When an agent is spawned by a GUI client app — not from a terminal and not the
        // agent's own desktop app — clicking the session should bring that host client to
        // front instead of falling through to the terminal or the agent's native desktop
        // app. Walk the CLI process ancestry looking for the nearest running regular GUI
        // app that is neither a known terminal nor a known agent-native app; that app is
        // the host. Generic by design: any current/future client (OpenChamber, …) works
        // without hardcoding bundle IDs. Runs BEFORE the sourceToNativeAppBundleId branch
        // below so a coincidentally-running agent desktop app never wins over the real host.
        if let hostBid = resolveHostClientBundleId(for: session) {
            activateByBundleId(hostBid)
            return
        }

        // When the source has a known desktop app that's running, prefer the desktop
        // app over the terminal. This handles e.g. OpenCode CLI launched from Ghostty but
        // editing in VS Code — without this, the inherited TERM_PROGRAM=ghostty would jump
        // to the wrong terminal. Also covers cases where the terminal bundle ID is present
        // but the user wants to focus the desktop IDE instead (e.g. opencode → OpenCode).
        if let nativeBundleId = sourceToNativeAppBundleId[session.source],
           NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == nativeBundleId }) {
            activateByBundleId(nativeBundleId)
            return
        }

        activateTerminal(session: session, sessionId: sessionId)
    }

    private static func activateTerminal(
        session: SessionSnapshot, sessionId: String?, tmuxAlreadySelected: Bool = false
    ) {
        // Resolve terminal: bundle ID (most accurate) → TERM_PROGRAM → scan running apps
        let termApp: String
        if let bundleId = session.termBundleId,
           let resolved = knownTerminals.first(where: { $0.bundleId == bundleId })?.name {
            termApp = resolved
        } else {
            let raw = session.termApp ?? ""
            // "tmux" / "screen" etc. are not GUI apps — fall back to scanning
            if raw.isEmpty || raw.lowercased() == "tmux" || raw.lowercased() == "screen" {
                termApp = detectRunningTerminal()
            } else {
                termApp = raw
            }
        }
        let lower = termApp.lowercased()

        // --- Superset (Electron agent-orchestration terminal): app-level activation ---
        // Must come before the kitty/cmux/iTerm branches. Superset spoofs TERM_PROGRAM to
        // "kitty" (so claude-code parses CSI-u keyboard input) and strips __CFBundleIdentifier
        // from the PTY env, so without this the loose `lower.contains("kitty")` branch would
        // launch/raise the REAL kitty app instead. Superset is a single-window Electron app with
        // internal xterm.js panes and ships no focus/activate CLI or AppleScript dictionary, so
        // pane precision is impossible upstream — we can only bring the Superset window forward
        // (same app-level behavior as Warp / Alacritty fallback). The presence of any SUPERSET_*
        // env var (captured into supersetWorkspaceId / supersetPaneId) uniquely identifies it.
        // __CFBundleIdentifier is stripped so we can't tell canary from stable; default to the
        // stable bundle and fall back to whichever variant is actually running. (#213)
        if session.supersetWorkspaceId != nil || session.supersetPaneId != nil {
            let supersetBundles = ["com.superset.desktop", "com.superset.desktop.canary"]
            let runningBundle = supersetBundles.first(where: { bid in
                NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == bid })
            })
            activateByBundleId(runningBundle ?? "com.superset.desktop")
            return
        }

        // --- Orca (Electron ADE: one git worktree + terminal per task) ---
        // Must come before the generic branches: Orca sets TERM_PROGRAM="Orca" on
        // most launch paths but DELETES it for Claude Agent Teams sessions, and its
        // PTY env carries no __CFBundleIdentifier — so those sessions used to fall
        // through to `bringToFront("Terminal")` and pop a blank Terminal.app window.
        // Its own ORCA_* vars survive every path, and ORCA_TERMINAL_HANDLE is what
        // `orca terminal switch` takes, which is the only way to reach one specific
        // worktree tab when several worktrees of the same repo are open (#302).
        if session.orcaTerminalHandle != nil
            || session.orcaWorktreeId != nil
            || session.termBundleId == orcaBundleId
            || lower == "orca" {
            activateOrca(terminalHandle: session.orcaTerminalHandle)
            return
        }

        // --- Zellij multiplexer: precise pane → tab focus, then activate parent terminal ---
        // Must come before tmux/cmux/iTerm/Ghostty branches AND the Terax branch below:
        // Zellij runs *inside* one of those terminals, so termApp/termBundleId points to
        // the host shell. The presence of zellijPaneId is what disambiguates "running
        // inside Zellij" from "plain shell".
        if let zellijPane = session.zellijPaneId, !zellijPane.isEmpty {
            activateZellij(
                paneId: zellijPane,
                sessionName: session.zellijSessionName,
                preferredParentBundleId: session.termBundleId
            )
            return
        }

        // --- Terax (native webview terminal): app-level activation only ---
        // Like Superset, Terax (app.crynta.terax) is a single-window app whose tabs are
        // drawn inside a webview. It exports no per-pane env id (only TERAX_TERMINAL /
        // TERAX_BLOCKS) and ships no URL scheme, AppleScript dictionary, focus CLI, or
        // native tab shortcut — and its tabs are absent from the accessibility tree — so
        // per-tab precision is impossible upstream. Without this branch Terax has no
        // TERM_PROGRAM, so detectRunningTerminal() would misroute the click to whichever
        // other terminal happens to be running. Bring its window forward (Space-aware,
        // same as Superset) via bundle id. Kept AFTER the Zellij branch so a Zellij
        // session hosted in Terax still gets precise pane focus first.
        if session.termBundleId == "app.crynta.terax" || lower == "terax" {
            activateByBundleId("app.crynta.terax")
            return
        }

        // --- tmux: switch pane first, then fall through to terminal-specific activation ---
        if !tmuxAlreadySelected, session.source == "codex",
           let pane = session.tmuxPane, !pane.isEmpty {
            activateCodexTmux(session: session, sessionId: sessionId, termApp: termApp)
            return
        }
        if !tmuxAlreadySelected, let pane = session.tmuxPane, !pane.isEmpty {
            activateTmux(pane: pane, tmuxEnv: session.tmuxEnv)
        }

        // In tmux, use the client TTY (outer terminal) for tab matching,
        // since ttyPath is the inner tmux pty which won't match the terminal's tab.
        // When tmux is detached (no client TTY), set effectiveTty to nil so terminal-specific
        // handlers skip useless TTY matching and fall back to CWD or app-level activation.
        let inTmux = session.tmuxPane != nil && !(session.tmuxPane ?? "").isEmpty
        let effectiveTty: String?
        if inTmux {
            effectiveTty = session.tmuxClientTty  // nil when detached — intentional
        } else {
            effectiveTty = session.ttyPath
        }

        // --- cmux: surface-level precise jump (workspace + surface) ---
        // Must be handled before generic tab-switching logic to avoid degrading to bringToFront
        if lower.contains("cmux") {
            activateCmux(
                surfaceId: session.cmuxSurfaceId,
                workspaceId: session.cmuxWorkspaceId
            )
            return
        }

        // --- Tab-level switching (5 terminals) ---

        if lower.contains("iterm") {
            if let itermId = session.itermSessionId, !itermId.isEmpty {
                activateITerm(sessionId: itermId)
            } else {
                // No session ID — fall back to tty or cwd matching
                activateITermByTtyOrCwd(tty: effectiveTty, cwd: session.cwd)
            }
            return
        }

        if lower == "ghostty" {
            activateGhostty(
                cwd: session.cwd,
                tty: effectiveTty,
                sessionId: sessionId,
                source: session.source,
                tmuxPane: session.tmuxPane,
                tmuxEnv: session.tmuxEnv
            )
            return
        }

        // Match Terminal.app by bundle ID only — Warp sets TERM_PROGRAM=Apple_Terminal
        if session.termBundleId == "com.apple.Terminal" || (session.termBundleId == nil && lower == "terminal") {
            activateTerminalApp(ttyPath: effectiveTty, cwd: session.cwd)
            return
        }

        // Kaku is a WezTerm fork: same `cli list` JSON shape, different binary + bundle id.
        // Match by bundle id (most reliable) or termApp string fallback.
        if session.termBundleId == "fun.tw93.kaku" || lower == "kaku" {
            activateKaku(ttyPath: effectiveTty, cwd: session.cwd, paneId: session.weztermPaneId, cliPid: session.cliPid)
            return
        }

        if lower.contains("wezterm") || lower.contains("wez") {
            activateWezTerm(ttyPath: effectiveTty, cwd: session.cwd, paneId: session.weztermPaneId, cliPid: session.cliPid)
            return
        }

        if lower.contains("kitty") {
            activateKitty(windowId: session.kittyWindowId, cwd: session.cwd, source: session.source)
            return
        }

        // --- Warp (SQLite pane precision jump + Cmd+N tab switch) ---
        if lower.contains("warp") {
            activateWarp(cwd: session.cwd)
            return
        }

        // --- IDEs identified only by TERM_PROGRAM ---
        // Zed replaces the environment it hands its integrated terminal, so
        // __CFBundleIdentifier never reaches the hook and `isIDETerminal` (which
        // keys off the bundle id) is false. TERM_PROGRAM=zed is all that survives,
        // and `bringToFront("zed")` below looks for an app literally named "zed"
        // and silently does nothing — which is what clicking such a session did.
        // Resolve the bundle id from TERM_PROGRAM and match the workspace window
        // by project folder, same as any other IDE terminal. (#307)
        if let ideBundleId = termProgramToIDEBundleId[lower] {
            activateIDEWindow(bundleId: ideBundleId, cwd: session.cwd)
            return
        }

        // --- Other terminals (Alacritty, Hyper, Tabby, Rio, etc.) ---
        // Try window-level matching via System Events (title contains CWD folder name),
        // similar to IDE window matching. Falls back to app-level if no match.
        if let bundleId = session.termBundleId, let cwd = session.cwd, !cwd.isEmpty {
            activateTerminalWindow(bundleId: bundleId, cwd: cwd, fallbackName: termApp)
        } else {
            bringToFront(termApp)
        }
    }

    /// Walks the CLI process ancestry looking for the nearest running GUI app that is
    /// neither a known terminal nor a known agent-native app. Returns its bundle ID, or
    /// nil when the agent runs in a plain terminal / its own desktop app / under launchd.
    /// Used to jump back to GUI host clients (e.g. OpenChamber) that embed an agent such
    /// as OpenCode as a managed server process. The ancestor walk is bounded (≤32 hops)
    /// and click-driven, so cost is negligible.
    private static func resolveHostClientBundleId(for session: SessionSnapshot) -> String? {
        guard let pid = session.cliPid, pid > 0 else { return nil }

        // Bundle IDs that must NEVER be treated as a "host client": known terminals
        // (handled by tab/window-level switching further down) and agent-native desktop
        // apps (handled by the nativeAppBundles / sourceToNativeAppBundleId branches).
        var excluded = Set(knownTerminals.map { $0.bundleId })
        excluded.formUnion(nativeAppBundles.keys)
        excluded.formUnion(sourceToNativeAppBundleId.values)

        // Snapshot once; match by processIdentifier while walking up the tree.
        let regularApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != nil
        }

        var current = pid
        var seen = Set<pid_t>()
        for _ in 0..<32 {
            guard current > 1, !seen.contains(current) else { break }
            seen.insert(current)
            if let app = regularApps.first(where: { $0.processIdentifier == current }),
               let bid = app.bundleIdentifier,
               !excluded.contains(bid) {
                return bid
            }
            guard let ppid = parentPID(of: current), ppid > 1 else { break }
            current = ppid
        }
        return nil
    }

    private static func parentPID(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let ret = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        guard ret > 0, info.pbi_ppid > 0 else { return nil }
        return pid_t(info.pbi_ppid)
    }

    // MARK: - Ghostty (AppleScript: match by CWD + session ID in title)

    private static func activateGhostty(
        cwd: String?,
        tty: String? = nil,
        sessionId: String? = nil,
        source: String = "claude",
        tmuxPane: String? = nil,
        tmuxEnv: String? = nil
    ) {
        guard let cwd = cwd, !cwd.isEmpty else { bringToFront("Ghostty"); return }
        // Ensure app is running, unhidden, and brought to front (Space switching)
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.mitchellh.ghostty"
        }) else {
            bringToFront("Ghostty")
            return
        }
        if app.isHidden { app.unhide() }
        // Don't call app.activate() here — it triggers Ghostty's quick terminal.
        // The AppleScript's `focus t; activate` below will activate after focusing
        // the correct terminal window.

        // The remaining work (tmux key resolution + AppleScript construction +
        // osascript dispatch) is the last subprocess-bound path that wasn't
        // already off-main — match the rest of the activator and run it on a
        // userInitiated background queue so a stuck `tmux display-message`
        // can't freeze the UI. See #139.
        let scriptRunner = AppleScriptRunner.current
        DispatchQueue.global(qos: .userInitiated).async {
        // Resolve tmux title prefix (most reliable for tmux sessions in Ghostty).
        // Example Ghostty title often contains: "<session>:<winIdx>:<winName> - ..."
        var tmuxKey = ""
        var tmuxSession = ""
        if let pane = tmuxPane?.trimmingCharacters(in: .whitespacesAndNewlines),
           !pane.isEmpty,
           let tmuxBin = findBinary("tmux") {
            // Try full key first, fall back to session name only
            let formats = [
                "#{session_name}:#{window_index}:#{window_name}",
                "#{session_name}",
            ]
            for fmt in formats {
                if let data = runProcess(tmuxBin, args: ["display-message", "-p", "-t", pane, "-F", fmt], env: tmuxProcessEnv(tmuxEnv)),
                   let result = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !result.isEmpty {
                    if fmt.contains("window_index") {
                        tmuxKey = result
                        if let first = result.split(separator: ":").first { tmuxSession = String(first) }
                    } else {
                        tmuxSession = result
                    }
                    break
                }
            }
        }

        // Normalize CWD variants:
        // - trim whitespace
        // - strip trailing slashes (except "/")
        // - include symlink-resolved path variant
        func stripTrailingSlashes(_ path: String) -> String {
            var p = path
            while p.count > 1, p.hasSuffix("/") { p.removeLast() }
            return p
        }
        let trimmedCwd = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        let cwd1 = stripTrailingSlashes(trimmedCwd)
        let cwd2 = stripTrailingSlashes(URL(fileURLWithPath: cwd1).resolvingSymlinksInPath().path)
        let dirName = (cwd1 as NSString).lastPathComponent

        let home = NSHomeDirectory()
        let tildeCwd: String = {
            if cwd1 == home { return "~" }
            if cwd1.hasPrefix(home + "/") {
                return "~" + String(cwd1.dropFirst(home.count))
            }
            return ""
        }()

        let escapedCwd1 = escapeAppleScript(cwd1)
        let escapedCwd2 = escapeAppleScript(cwd2)
        let escapedDir = escapeAppleScript(dirName)
        let escapedTilde = escapeAppleScript(tildeCwd)
        let escapedTmux = escapeAppleScript(tmuxKey)
        let escapedTmuxSession = escapeAppleScript(tmuxSession)

        // Match order:
        // 1) tmux title prefix (when available)
        // 2) session ID in title (disambiguates same-CWD sessions)
        // 3) source keyword in title ("claude"/"codex"/...)
        // 4) CWD match (working directory), then title-based fallback
        let idFilter: String
        if let sid = sessionId, !sid.isEmpty {
            let escapedSid = escapeAppleScript(String(sid.prefix(8)))
            idFilter = """
                repeat with t in matches
                    if name of t contains "\(escapedSid)" then
                        focus t
                        activate
                        return
                    end if
                end repeat
            """
        } else {
            idFilter = ""
        }
        let keyword = escapeAppleScript(source)
        let script = """
        tell application "Ghostty"
            set allTerms to terminals

            -- 1) tmux: match by tmux title prefix first (more robust than CWD in tmux)
            set tmuxKey to "\(escapedTmux)"
            set tmuxSession to "\(escapedTmuxSession)"

            -- 1a) exact window key when available: "<session>:<winIdx>:<winName>"
            if tmuxKey is not "" then
                repeat with t in allTerms
                    try
                        if name of t contains tmuxKey then
                            focus t
                            activate
                            return
                        end if
                    end try
                end repeat
            end if

            -- 1b) tmuxcc-style fallback: title starts with "<session>:"
            if tmuxSession is not "" then
                repeat with t in allTerms
                    try
                        set tname to (name of t as text)
                        if tname starts with (tmuxSession & ":") then
                            focus t
                            activate
                            return
                        end if
                    end try
                end repeat
            end if

            -- 2) TTY: Ghostty does not currently expose a `tty` property (only uuid,
            -- title, working directory). This block is kept for future-proofing and
            -- silently skips via try if the property doesn't exist.
            \(tty.map { t in
                let escaped = escapeAppleScript(t)
                return """
                if "\(escaped)" is not "" then
                    try
                        set ttyMatches to (every terminal whose tty is "\(escaped)")
                        if (count of ttyMatches) > 0 then
                            focus (item 1 of ttyMatches)
                            activate
                            return
                        end if
                    end try
                end if
                """
            } ?? "")

            -- 3) CWD: exact match on Ghostty's working directory property
            set matches to {}
            set cwd1 to "\(escapedCwd1)"
            set cwd2 to "\(escapedCwd2)"
            if cwd1 is not "" then
                try
                    set matches to (every terminal whose working directory is cwd1)
                end try
            end if
            if (count of matches) = 0 and cwd2 is not "" and cwd2 is not cwd1 then
                try
                    set matches to (every terminal whose working directory is cwd2)
                end try
            end if

            -- 4) Fallback: match by title when Ghostty can't report the true working directory (common in tmux)
            if (count of matches) = 0 then
                set dirName to "\(escapedDir)"
                set tildeCwd to "\(escapedTilde)"
                repeat with t in allTerms
                    try
                        set tname to (name of t as text)
                        if (tildeCwd is not "" and tname contains tildeCwd) or (cwd1 is not "" and tname contains cwd1) or (dirName is not "" and tname contains dirName) then
                            set end of matches to t
                        end if
                    end try
                end repeat
            end if

            \(idFilter)
            repeat with t in matches
                if name of t contains "\(keyword)" then
                    focus t
                    activate
                    return
                end if
            end repeat
            if (count of matches) > 0 then
                focus (item 1 of matches)
            end if
            activate
        end tell

        -- Final fallback via System Events: Ghostty's own `focus`/`activate` is unreliable
        -- in some versions (issue #84), and even when it brings the app to front it doesn't
        -- deminiaturize a window that's currently minimized to the dock. System Events
        -- Accessibility API forces both. Wrapped in `try` so it silently no-ops if the
        -- user hasn't granted Accessibility permission.
        try
            tell application "System Events"
                tell process "Ghostty"
                    set frontmost to true
                    repeat with w in windows
                        try
                            if value of attribute "AXMinimized" of w is true then
                                set value of attribute "AXMinimized" of w to false
                            end if
                        end try
                    end repeat
                end tell
            end tell
        end try
        """
        // Out of process like every other activation script (see AppleScriptRunner).
        // Already on a background queue (see DispatchQueue.global wrap above), so
        // launch directly instead of paying runAppleScript's extra dispatch hop.
        scriptRunner.launch(script)
        } // end DispatchQueue.global async
    }

    // MARK: - iTerm2 (AppleScript: match by session ID, tty, or cwd)

    /// Fallback when iTerm2 session ID is unavailable: try tty match, then cwd/name match.
    private static func activateITermByTtyOrCwd(tty: String?, cwd: String?) {
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.googlecode.iterm2"
        }) else {
            bringToFront("iTerm2")
            return
        }
        if app.isHidden { app.unhide() }
        app.activate(options: [.activateAllWindows])
        // Strategy 1: match by tty (precise)
        if let tty = tty, !tty.isEmpty {
            let fullTty = tty.hasPrefix("/dev/") ? tty : "/dev/\(tty)"
            let script = """
            try
                tell application "iTerm2"
                    repeat with w in windows
                        repeat with t in tabs of w
                            repeat with s in sessions of t
                                try
                                    if tty of s is "\(escapeAppleScript(fullTty))" then
                                        try
                                            select w
                                        end try
                                        select t
                                        select s
                                        set index of w to 1
                                        return
                                    end if
                                end try
                            end repeat
                        end repeat
                    end repeat
                end tell
            end try
            """
            runAppleScript(script)
            return
        }
        // Strategy 2: match by cwd directory name in session name/path
        guard let cwd = cwd, !cwd.isEmpty else { return }
        let dirName = (cwd as NSString).lastPathComponent
        let script = """
        try
            tell application "iTerm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            try
                                if name of s contains "\(escapeAppleScript(dirName))" or path of s contains "\(escapeAppleScript(dirName))" then
                                    try
                                        select w
                                    end try
                                    select t
                                    select s
                                    set index of w to 1
                                    return
                                end if
                            end try
                        end repeat
                    end repeat
                end repeat
            end tell
        end try
        """
        runAppleScript(script)
    }

    private static func activateITerm(sessionId: String) {
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.googlecode.iterm2"
        }) else {
            bringToFront("iTerm2")
            return
        }
        if app.isHidden { app.unhide() }
        app.activate(options: [.activateAllWindows])
        let script = """
        try
            tell application "iTerm2"
                repeat with aWindow in windows
                    if miniaturized of aWindow then set miniaturized of aWindow to false
                    repeat with aTab in tabs of aWindow
                        repeat with aSession in sessions of aTab
                            if unique ID of aSession is "\(escapeAppleScript(sessionId))" then
                                set miniaturized of aWindow to false
                                try
                                    select aWindow
                                end try
                                select aTab
                                select aSession
                                return
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
        end try
        """
        runAppleScript(script)
    }

    // MARK: - Terminal.app (AppleScript: match by TTY, fallback to CWD)

    private static func activateTerminalApp(ttyPath: String?, cwd: String?) {
        // If Terminal.app is not running, launch it and return — no tab matching possible.
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.apple.Terminal"
        }) else {
            bringToFront("Terminal")
            return
        }
        if app.isHidden { app.unhide() }
        app.activate(options: [.activateAllWindows])

        let ttyEscaped = ttyPath.map(escapeAppleScript) ?? ""
        let dirEscaped = cwd.map { escapeAppleScript(($0 as NSString).lastPathComponent) } ?? ""

        // Try tty → tab auto-name → user custom title → deminiaturize any window as a last resort.
        // Terminal.app auto-generates `name of t` containing the running command + cwd; `custom title`
        // only exists when the user set it explicitly, so matching against `name` works for the
        // overwhelming default case.
        // Note: locals named `targetTty` / `targetDir` (NOT `tty` / `dir`). AppleScript's
        // resolver can't reliably tell `if tty of t is tty` apart from `if tty of t is
        // tty of <implicit object>` — `tty` is also a tab property name, so reusing it as
        // a local variable causes Strategy 1 to silently misfire and Strategy 2 to
        // fall through, which manifested as "click any session, jumps to the same tab"
        // (issue #124).
        let script = """
        tell application "Terminal"
            set targetTty to "\(ttyEscaped)"
            set targetDir to "\(dirEscaped)"
            set found to false

            -- Strategy 1: precise tty match
            -- `tabs of w` is wrapped in its own try: Terminal.app can keep a window
            -- with no tabs at all (invisible utility window: name "", visible false).
            -- Asking it for tabs raises -10000, which would abort the whole tell block
            -- and skip every later window plus the final `activate`.
            if targetTty is not "" then
                repeat with w in windows
                    try
                        repeat with t in tabs of w
                            try
                                if tty of t is targetTty then
                                    if miniaturized of w then set miniaturized of w to false
                                    set selected tab of w to t
                                    set index of w to 1
                                    set found to true
                                    exit repeat
                                end if
                            end try
                        end repeat
                    end try
                    if found then exit repeat
                end repeat
            end if

            -- Strategy 2: auto tab title contains the cwd folder name
            if not found and targetDir is not "" then
                repeat with w in windows
                    try
                        repeat with t in tabs of w
                            try
                                if (name of t as text) contains targetDir then
                                    if miniaturized of w then set miniaturized of w to false
                                    set selected tab of w to t
                                    set index of w to 1
                                    set found to true
                                    exit repeat
                                end if
                            end try
                        end repeat
                    end try
                    if found then exit repeat
                end repeat
            end if

            -- Strategy 3: user-set custom title
            if not found and targetDir is not "" then
                repeat with w in windows
                    try
                        repeat with t in tabs of w
                            try
                                if custom title of t contains targetDir then
                                    if miniaturized of w then set miniaturized of w to false
                                    set selected tab of w to t
                                    set index of w to 1
                                    set found to true
                                    exit repeat
                                end if
                            end try
                        end repeat
                    end try
                    if found then exit repeat
                end repeat
            end if

            -- Fallback: unminimize the first miniaturized window so the user always sees something.
            if not found then
                repeat with w in windows
                    try
                        if miniaturized of w then
                            set miniaturized of w to false
                            set index of w to 1
                            exit repeat
                        end if
                    end try
                end repeat
            end if

            activate
        end tell

        -- Final fallback via System Events: when Terminal.app's `windows` collection doesn't
        -- include a minimized window (some macOS 14 cases), or when osascript silently no-ops,
        -- force both frontmost and AXMinimized=false through Accessibility (issue #124).
        try
            tell application "System Events"
                tell process "Terminal"
                    set frontmost to true
                    repeat with w in windows
                        try
                            if value of attribute "AXMinimized" of w is true then
                                set value of attribute "AXMinimized" of w to false
                            end if
                        end try
                    end repeat
                end tell
            end tell
        end try
        """
        runAppleScript(script)
    }

    // MARK: - WezTerm (CLI: wezterm cli list + activate-tab)

    private static func activateWezTerm(ttyPath: String?, cwd: String?, paneId: String? = nil, cliPid: pid_t? = nil) {
        activateWeztermFamily(
            displayName: "WezTerm",
            cliName: "wezterm",
            bundleCandidates: [
                "/Applications/WezTerm.app/Contents/MacOS/wezterm",
                NSHomeDirectory() + "/Applications/WezTerm.app/Contents/MacOS/wezterm",
            ],
            ttyPath: ttyPath,
            cwd: cwd,
            paneId: paneId,
            cliPid: cliPid
        )
    }

    // MARK: - Kaku (WezTerm fork, bundle id fun.tw93.kaku, CLI: `kaku cli ...`)

    private static func activateKaku(ttyPath: String?, cwd: String?, paneId: String? = nil, cliPid: pid_t? = nil) {
        activateWeztermFamily(
            displayName: "Kaku",
            cliName: "kaku",
            bundleCandidates: [
                "/Applications/Kaku.app/Contents/MacOS/kaku",
                NSHomeDirectory() + "/Applications/Kaku.app/Contents/MacOS/kaku",
            ],
            ttyPath: ttyPath,
            cwd: cwd,
            paneId: paneId,
            cliPid: cliPid
        )
    }

    /// Shared WezTerm-family pane activation: bring app to front, then ask its CLI
    /// to focus the matching pane. Match precedence: explicit paneId → TTY → CWD.
    private static func activateWeztermFamily(
        displayName: String,
        cliName: String,
        bundleCandidates: [String],
        ttyPath: String?,
        cwd: String?,
        paneId: String?,
        cliPid: pid_t?
    ) {
        bringToFront(displayName)
        guard let bin = findBinary(cliName, extraPaths: bundleCandidates) else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            // Fast path: bridge captured WEZTERM_PANE — activate that pane directly without listing.
            if let pid = paneId,
               !pid.isEmpty,
               Int(pid) != nil {
                if runProcess(bin, args: ["cli", "activate-pane", "--pane-id", pid]) != nil {
                    return
                }
                // Fall through to list-based matching if activate-pane failed (older CLI etc.)
            }

            guard let json = runProcess(bin, args: ["cli", "list", "--format", "json"]),
                  let panes = try? JSONSerialization.jsonObject(with: json) as? [[String: Any]] else { return }

            // Find pane: prefer process-resolved TTY, then captured TTY, then CWD.
            var matchedPaneId: Int?
            var matchedTabId: Int?
            let processTty = cliPid.flatMap(ProcessRunner.ttyForPid)
            let candidateTtys = [processTty, ttyPath]
                .compactMap { $0 }
                .filter { !$0.isEmpty && $0 != "/dev/tty" }
            for tty in candidateTtys where matchedPaneId == nil && matchedTabId == nil {
                if let pane = panes.first(where: { ($0["tty_name"] as? String) == tty }) {
                    matchedPaneId = pane["pane_id"] as? Int
                    matchedTabId = pane["tab_id"] as? Int
                }
            }
            if matchedPaneId == nil, matchedTabId == nil, let cwd = cwd {
                let cwdUrl = "file://" + cwd
                if let pane = panes.first(where: {
                    guard let paneCwd = $0["cwd"] as? String else { return false }
                    return paneCwd == cwdUrl || paneCwd == cwd
                }) {
                    matchedPaneId = pane["pane_id"] as? Int
                    matchedTabId = pane["tab_id"] as? Int
                }
            }

            // Prefer pane-level activation (more precise — picks the right pane within a split tab),
            // fall back to tab-level if pane id wasn't reported.
            if let pid = matchedPaneId {
                _ = runProcess(bin, args: ["cli", "activate-pane", "--pane-id", "\(pid)"])
            } else if let tid = matchedTabId {
                _ = runProcess(bin, args: ["cli", "activate-tab", "--tab-id", "\(tid)"])
            }
        }
    }

    // MARK: - kitty (CLI: kitten @ focus-window/focus-tab)

    private static func activateKitty(windowId: String?, cwd: String?, source: String = "claude") {
        bringToFront("kitty")
        guard let bin = findBinary("kitten") else { return }

        // Prefer window ID for precise switching
        if let windowId = windowId, !windowId.isEmpty {
            DispatchQueue.global(qos: .userInitiated).async {
                _ = runProcess(bin, args: ["@", "focus-window", "--match", "id:\(windowId)"])
            }
            return
        }

        // Fallback to CWD matching, then title with source keyword
        guard let cwd = cwd, !cwd.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            if runProcess(bin, args: ["@", "focus-tab", "--match", "cwd:\(cwd)"]) == nil {
                _ = runProcess(bin, args: ["@", "focus-tab", "--match", "title:\(source)"])
            }
        }
    }

    // MARK: - Orca (CLI: orca terminal switch)

    static let orcaBundleId = "com.stablyai.orca"

    /// Raise Orca and, when we know which terminal the session runs in, switch the
    /// UI to that tab. Window-title matching cannot do this job: two worktrees of
    /// one repo share the repo name, which is exactly the case that was broken.
    private static func activateOrca(terminalHandle: String?) {
        if NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == orcaBundleId }) {
            activateByBundleId(orcaBundleId)
        } else {
            bringToFront("Orca")
        }

        // The CLI ships inside the app bundle as well as on PATH, so check both.
        guard let handle = terminalHandle, !handle.isEmpty,
              let bin = findBinary("orca", extraPaths: [
                  "/Applications/Orca.app/Contents/Resources/bin/orca",
                  NSHomeDirectory() + "/Applications/Orca.app/Contents/Resources/bin/orca",
              ]) else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            _ = runProcess(bin, args: ["terminal", "switch", "--terminal", handle, "--json"])
        }
    }

    /// Re-resolve the target before touching tmux. Hooks from a shared Codex
    /// daemon can all carry the pane where that daemon originally started.
    /// The target is `CodexTmuxRouting.resolution(for:tmuxPath:)`, the same
    /// answer TerminalVisibilityDetector checks the jump against. When nothing
    /// can be checked (no tmux binary, no server answer, the process is gone)
    /// the hook's pane is used exactly as for every other source.
    private static func activateCodexTmux(session: SessionSnapshot, sessionId: String?, termApp: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            var target = session
            if let bin = findBinary("tmux") {
                let env = tmuxProcessEnv(session.tmuxEnv)
                switch CodexTmuxRouting.resolution(for: session, tmuxPath: bin) {
                case .located(let pane):
                    let clients = runProcess(bin, args: ["list-clients", "-F", CodexTmuxRouting.clientFormat], env: env)
                        .flatMap { String(data: $0, encoding: .utf8) }
                        .map(CodexTmuxRouting.parseClients) ?? []
                    let client = CodexTmuxRouting.client(for: pane, clients: clients, preferred: session.tmuxClientTty)
                    // Complete the switch before matching the outer terminal's window.
                    selectTmuxPane(bin, pane: pane.id, env: env, client: client)
                    target.tmuxPane = pane.id
                    if let client { target.tmuxClientTty = client }
                case .ambiguous:
                    // The hook's pane is another session's and no single pane shows
                    // this one: bring the terminal forward and leave tmux as it is.
                    // The jump check reports this as not landed (see the detector).
                    DispatchQueue.main.async {
                        raiseTerminalApp(termApp, termBundleId: session.termBundleId)
                    }
                    return
                case .unverified:
                    if let pane = session.tmuxPane { selectTmuxPane(bin, pane: pane, env: env) }
                }
            }
            DispatchQueue.main.async {
                activateTerminal(session: target, sessionId: sessionId, tmuxAlreadySelected: true)
            }
        }
    }

    /// App level only: no tab, window or tmux pane is picked, and CodeIsland
    /// itself never comes forward.
    private static func raiseTerminalApp(_ termApp: String, termBundleId: String?) {
        if let bundleId = appLevelTerminalBundleId(termApp: termApp, termBundleId: termBundleId) {
            raiseAppWithoutQuickTerminal(bundleId: bundleId)
        } else {
            bringToFront(termApp)
        }
    }

    /// The app `raiseTerminalApp` brings forward: the hook's bundle ID, else
    /// the known terminal `termApp` names; nil leaves it to `bringToFront`.
    static func appLevelTerminalBundleId(termApp: String, termBundleId: String?) -> String? {
        if let termBundleId, !termBundleId.isEmpty { return termBundleId }
        return knownTerminals.first { $0.name.caseInsensitiveCompare(termApp) == .orderedSame }?.bundleId
    }

    // MARK: - tmux (CLI: tmux switch-client + select-window/select-pane)

    private static func activateTmux(pane: String, tmuxEnv: String? = nil) {
        guard let bin = findBinary("tmux") else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            selectTmuxPane(bin, pane: pane, env: tmuxProcessEnv(tmuxEnv))
        }
    }

    /// Blocking; call off the main thread. `client` nil lets tmux pick the client.
    private static func selectTmuxPane(_ bin: String, pane: String, env: [String: String]?, client: String? = nil) {
        // 1) Switch the attached client to the target session — needed when the user is
        //    currently attached to session A but the agent runs in session B. tmux derives
        //    the session from the pane target, so "switch-client -t <pane>" is sufficient.
        //    Failure is fine (e.g. no client attached, or pane belongs to current session).
        _ = runProcess(bin, args: ["switch-client"] + (client.map { ["-c", $0] } ?? []) + ["-t", pane], env: env)
        // 2) Within that session, switch to the window containing the pane, then select the pane
        _ = runProcess(bin, args: ["select-window", "-t", pane], env: env)
        _ = runProcess(bin, args: ["select-pane", "-t", pane], env: env)
    }

    // MARK: - Zellij (CLI: zellij action list-panes → go-to-tab + activate parent terminal)

    /// Zellij is a terminal multiplexer (no .app bundle of its own); it lives inside a parent
    /// terminal emulator. Activation strategy:
    ///   1. Look up the tab position for the given pane id via `zellij action list-panes`
    ///   2. Drive `zellij action go-to-tab <position>` (1-indexed in Zellij)
    ///   3. Bring the parent terminal forward so the user actually sees the focus change
    private static func activateZellij(
        paneId: String,
        sessionName: String?,
        preferredParentBundleId: String?
    ) {
        // Fire-and-forget: subprocess + parent activation can take a couple hundred ms,
        // we don't want to block the click handler thread.
        DispatchQueue.global(qos: .userInitiated).async {
            // Activate the parent terminal as soon as we know which one — even if zellij CLI
            // is missing or list-panes fails, the user at least gets the right window forward.
            // Use the non-activating raise path: `app.activate()` triggers Ghostty's quick
            // terminal pop-up (issue same shape as #84 / activateGhostty's note), which is
            // worse UX than just bringing the existing window forward via openApplication.
            let parentBundleId = resolveZellijParentBundleId(preferred: preferredParentBundleId)
            if let parent = parentBundleId {
                DispatchQueue.main.async { raiseAppWithoutQuickTerminal(bundleId: parent) }
            }

            guard let zellijBin = findBinary("zellij", extraPaths: [
                NSHomeDirectory() + "/.local/bin/zellij",
            ]) else {
                return
            }

            // ZELLIJ_PANE_ID may be a bare integer "N" or prefixed "terminal_N"
            // depending on Zellij version. list-panes JSON returns numeric `id`,
            // so we have to normalise the env-derived value back to Int.
            guard let paneIDInt = parseZellijPaneId(paneId) else { return }

            // List panes (optionally scoped to a specific session) and find the tab position.
            var listArgs: [String] = []
            if let sessionName, !sessionName.isEmpty {
                listArgs += ["--session", sessionName]
            }
            listArgs += ["action", "list-panes", "--json", "--tab"]

            guard let listJSON = runProcess(zellijBin, args: listArgs) else { return }

            // Zellij prints either `[ {pane}, ... ]` or `{tabIndex: [ {pane}, ... ]}` depending
            // on version; handle both shapes by flattening.
            let parsed = try? JSONSerialization.jsonObject(with: listJSON)
            let panes: [[String: Any]] = {
                if let arr = parsed as? [[String: Any]] { return arr }
                if let dict = parsed as? [String: [[String: Any]]] {
                    return dict.values.flatMap { $0 }
                }
                return []
            }()

            let tabPosition = panes.first(where: {
                ($0["id"] as? Int) == paneIDInt
            })?["tab_position"] as? Int

            guard let tabPosition else { return }

            // Zellij `go-to-tab` is 1-indexed
            var goArgs: [String] = []
            if let sessionName, !sessionName.isEmpty {
                goArgs += ["--session", sessionName]
            }
            goArgs += ["action", "go-to-tab", "\(tabPosition + 1)"]
            _ = runProcess(zellijBin, args: goArgs)
        }
    }

    /// Parse Zellij's `ZELLIJ_PANE_ID` env value into a numeric pane id.
    /// Zellij's `PaneId` enum Display impl formats as `"terminal_N"` / `"plugin_N"`, so
    /// recent versions may inject the prefixed form; older versions / docs suggest a
    /// bare integer N (documented as equivalent to terminal_N). Plugin panes are not
    /// terminal panes — agents don't run there, so we return nil and skip activation.
    static func parseZellijPaneId(_ raw: String) -> Int? {
        if let n = Int(raw) { return n }
        if raw.hasPrefix("terminal_"), let n = Int(raw.dropFirst("terminal_".count)) { return n }
        return nil
    }

    /// Pick the parent terminal app to raise for a Zellij session. Prefer the bundle id the
    /// hook captured (`__CFBundleIdentifier`); fall back to the first running app from the
    /// known-host list so we always raise *something* and don't leave the user staring at
    /// the previous app.
    private static func resolveZellijParentBundleId(preferred: String?) -> String? {
        let running = NSWorkspace.shared.runningApplications
        if let preferred,
           !preferred.isEmpty,
           zellijParentBundleIDs.contains(preferred),
           running.contains(where: { $0.bundleIdentifier == preferred }) {
            return preferred
        }
        return zellijParentBundleIDs.first { id in
            running.contains(where: { $0.bundleIdentifier == id })
        }
    }

    // MARK: - IDE window-level activation (JetBrains, VS Code, Zed, etc.)

    /// Activate the specific IDE window whose title contains the project folder name.
    /// Falls back to app-level activation if no CWD or no matching window found.
    private static func activateIDEWindow(bundleId: String, cwd: String?) {
        guard let cwd = cwd, !cwd.isEmpty else {
            activateByBundleId(bundleId)
            return
        }
        let folderName = (cwd as NSString).lastPathComponent
        guard !folderName.isEmpty else {
            activateByBundleId(bundleId)
            return
        }

        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == bundleId
        }) else {
            activateByBundleId(bundleId)
            return
        }

        let generation = Self.currentActivationGeneration()
        let wasFrontmost = app.isActive
        if app.isHidden { app.unhide() }
        app.activate(options: [.activateAllWindows])
        // Only nudge via LaunchServices when switching from another app/Space;
        // redundant openApplication calls add 100-300ms bounce when already active,
        // and running off the main thread keeps notch collapse frame 1 stall-free.
        if !wasFrontmost {
            DispatchQueue.global(qos: .userInteractive).async {
                guard Self.isCurrentActivationGeneration(generation),
                      let url = Self.appURL(forBundleId: bundleId) else { return }
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: cfg)
            }
        }

        // Fast native Accessibility API window raise (~3ms in-process vs ~600ms osascript).
        // Fall back to System Events AppleScript only if AX fails to raise a matching window.
        let pid = app.processIdentifier
        let appName = app.localizedName ?? "Application"
        let runner = AppleScriptRunner.current
        DispatchQueue.global(qos: .userInteractive).async {
            guard Self.isCurrentActivationGeneration(generation) else { return }
            if Self.raiseWindowViaAX(pid: pid, matchingFolder: folderName) {
                return
            }
            guard Self.isCurrentActivationGeneration(generation) else { return }
            let escapedFolder = escapeAppleScript(folderName)
            let script = """
            tell application "System Events"
                tell process "\(escapeAppleScript(appName))"
                    set frontmost to true
                    set bestWindow to missing value
                    set bestLen to 999999
                    repeat with w in windows
                        try
                            set wName to name of w as text
                            if wName contains "\(escapedFolder)" then
                                set wLen to count of wName
                                if wLen < bestLen then
                                    set bestWindow to w
                                    set bestLen to wLen
                                end if
                            end if
                        end try
                    end repeat
                    if bestWindow is not missing value then
                        perform action "AXRaise" of bestWindow
                    end if
                end tell
            end tell
            """
            runner.launch(script)
        }
    }

    /// In-process Accessibility window matcher — avoids spawning `osascript`
    /// and talking to `System Events` on every click. Returns true ONLY when AX
    /// actually raised a window (so empty list / no match / failed raise fall back).
    private static func raiseWindowViaAX(pid: pid_t, matchingFolder folderName: String) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let appElement = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef)
        guard status == .success, let windows = windowsRef as? [AXUIElement], !windows.isEmpty else {
            return false
        }
        // Single-window apps don't need title iteration at all.
        if windows.count == 1, let only = windows.first {
            return AXUIElementPerformAction(only, kAXRaiseAction as CFString) == .success
        }
        var bestWindow: AXUIElement?
        var bestLen = Int.max
        let needle = folderName.lowercased()
        for w in windows {
            var titleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &titleRef) == .success,
               let title = titleRef as? String,
               title.lowercased().contains(needle),
               title.count < bestLen {
                bestLen = title.count
                bestWindow = w
            }
        }
        guard let bestWindow else { return false }
        return AXUIElementPerformAction(bestWindow, kAXRaiseAction as CFString) == .success
    }

    // MARK: - Generic terminal window matching (Alacritty, Warp, Hyper, etc.)

    /// For terminals without tab-switching APIs, try to raise the window whose title
    /// contains the project folder name via AX first, falling back to System Events.
    private static func activateTerminalWindow(bundleId: String, cwd: String, fallbackName: String) {
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == bundleId
        }) else {
            bringToFront(fallbackName)
            return
        }
        let wasActive = app.isActive
        if app.isHidden { app.unhide() }
        app.activate(options: [.activateAllWindows])
        // Also nudge via LaunchServices so macOS switches Space reliably when
        // triggered from a non-activating floating panel (skip if already active).
        if !wasActive, let url = appURL(forBundleId: bundleId) {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: cfg)
        }

        let folderName = (cwd as NSString).lastPathComponent
        guard !folderName.isEmpty else { return }

        let pid = app.processIdentifier
        let appName = app.localizedName ?? fallbackName
        let runner = AppleScriptRunner.current
        DispatchQueue.global(qos: .userInteractive).async {
            if raiseWindowViaAX(pid: pid, matchingFolder: folderName) {
                return
            }
            let script = """
            tell application "System Events"
                tell process "\(escapeAppleScript(appName))"
                    repeat with w in windows
                        try
                            if name of w contains "\(escapeAppleScript(folderName))" then
                                perform action "AXRaise" of w
                                return
                            end if
                        end try
                    end repeat
                end tell
            end tell
            """
            runner.launch(script)
        }
    }

    private static func activateHerdrIfAvailable(
        session: SessionSnapshot,
        sessionId: String?
    ) -> Bool {
        guard HerdrController.shouldRoute(session),
              let identity = HerdrController.identity(from: session) else {
            return false
        }
        DispatchQueue.global(qos: .userInitiated).async {
            if HerdrController.focus(identity) {
                if let bundleId = herdrHostBundleId(for: session) {
                    DispatchQueue.main.async {
                        raiseAppWithoutQuickTerminal(bundleId: bundleId)
                    }
                }
            } else {
                DispatchQueue.main.async {
                    activate(session: session, sessionId: sessionId, allowHerdr: false)
                }
            }
        }
        return true
    }

    private static func herdrHostBundleId(for session: SessionSnapshot) -> String? {
        if let bundleId = session.termBundleId, !bundleId.isEmpty {
            return bundleId
        }
        guard let app = session.termApp?.lowercased() else { return nil }
        return knownTerminals.first { terminal in
            let name = terminal.name.lowercased()
            return app == name || app == "\(name).app"
        }?.bundleId
    }

    // MARK: - Activate by bundle ID

    /// `codex://threads/<id>`, the link Codex Desktop itself uses for a local
    /// thread. Desktop cards are keyed `codexapp:<id>` here, but the thread's
    /// own id stays in `providerSessionId`. Nil for anything but a Desktop
    /// session with a well-formed thread id, so a click never opens a guessed
    /// URL — a Codex CLI run in Codex's own terminal included.
    static func codexDesktopThreadLink(for session: SessionSnapshot) -> URL? {
        guard session.termBundleId == AppState.codexAppBundleId,
              session.isNativeAppMode,
              let threadId = session.providerSessionId,
              UUID(uuidString: threadId) != nil
        else { return nil }
        return URL(string: "codex://threads/\(threadId)")
    }

    /// Hands the link to the Codex that is running. More than one installed
    /// app can claim Codex's bundle id and the `codex:` scheme, and the
    /// system's default handler need not be the one holding the thread. Codex
    /// brings its window back (minimized included) and shows the thread; if
    /// macOS can't deliver the link, the jump raises the app as before.
    private static func openInCodexDesktop(
        _ link: URL,
        fallbackCwd: String?,
        generation: UInt64
    ) {
        openInDesktopApp(
            link,
            bundleId: AppState.codexAppBundleId,
            fallbackCwd: fallbackCwd,
            generation: generation
        )
    }

    /// `opencode://session/<id>` opens the card's own session in OpenCode
    /// Desktop (`packages/desktop/apps/desktop/src/workspace/system/deep_links/session.rs`).
    /// Desktop cards are keyed `opencode-<id>`; only a well-formed `ses...` id
    /// from a native OpenCode Desktop session yields a link. A CLI run in a
    /// terminal and malformed ids return nil so the click never opens a
    /// guessed URL and falls back to app-level activation instead.
    static func openCodeDesktopSessionLink(
        for session: SessionSnapshot,
        sessionId: String? = nil
    ) -> URL? {
        guard session.source == "opencode",
              session.termBundleId == openCodeAppBundleId,
              session.isNativeAppMode,
              let rawId = openCodeProviderSessionId(for: session, sessionId: sessionId)
        else { return nil }
        return URL(string: "opencode://session/\(rawId)")
    }

    /// The server session id hidden in the card's key (`opencode-<id>`) or the
    /// provider id, validated the way OpenCode's own parser does: `ses` + a
    /// non-empty ASCII token of at most 256 bytes with no `..` traversal.
    private static func openCodeProviderSessionId(
        for session: SessionSnapshot,
        sessionId: String?
    ) -> String? {
        var candidates: [String] = []
        if let sessionId { candidates.append(sessionId) }
        if let providerSessionId = session.providerSessionId { candidates.append(providerSessionId) }
        for candidate in candidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = trimmed.hasPrefix("opencode-")
                ? String(trimmed.dropFirst("opencode-".count))
                : trimmed
            if isValidOpenCodeSessionId(raw) { return raw }
        }
        return nil
    }

    private static let allowedOpenCodeSessionIdChars = Set(
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"
    )

    private static func isValidOpenCodeSessionId(_ id: String) -> Bool {
        guard id.utf8.count <= 256,
              !id.contains(".."),
              id.hasPrefix("ses") else { return false }
        let tail = id.dropFirst(3)
        guard !tail.isEmpty else { return false }
        return tail.allSatisfy { allowedOpenCodeSessionIdChars.contains($0) }
    }

    /// Hands the link to the running OpenCode Desktop. Its deep-link machine
    /// opens the session and brings the window forward; if macOS can't
    /// deliver the link, the jump raises the app as before.
    private static func openInOpenCodeDesktop(
        _ link: URL,
        fallbackCwd: String?,
        generation: UInt64
    ) {
        openInDesktopApp(
            link,
            bundleId: openCodeAppBundleId,
            fallbackCwd: fallbackCwd,
            generation: generation
        )
    }

    /// Delivers a deep link to a native desktop app and falls back to
    /// `activateIDEWindow` on error only when `generation` is still current,
    /// so a stale failure cannot steal focus from a newer jump.
    static func openInDesktopApp(
        _ link: URL,
        bundleId: String,
        fallbackCwd: String?,
        generation: UInt64,
        appURLProvider: (String) -> URL? = appURL(forBundleId:),
        unhideRunningApp: (String) -> Void = { bundleId in
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first,
               running.isHidden {
                running.unhide()
            }
        },
        urlOpener: (URL, URL, @escaping (Error?) -> Void) -> Void = { link, appURL, completion in
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.open([link], withApplicationAt: appURL, configuration: configuration) { _, error in
                completion(error)
            }
        },
        fallbackActivator: @escaping (String, String?) -> Void = { activateIDEWindow(bundleId: $0, cwd: $1) },
        generationValidator: @escaping (UInt64) -> Bool = isCurrentActivationGeneration(_:)
    ) {
        guard let targetURL = appURLProvider(bundleId) else {
            if generationValidator(generation) {
                fallbackActivator(bundleId, fallbackCwd)
            }
            return
        }
        unhideRunningApp(bundleId)
        urlOpener(link, targetURL) { error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                guard generationValidator(generation) else { return }
                fallbackActivator(bundleId, fallbackCwd)
            }
        }
    }

    /// The copy of an app to hand an open to: the one running, else the one
    /// Launch Services prefers. Several installs can share a bundle id (an old
    /// Codex.app next to ChatGPT.app, a beta, a second copy in Downloads), and
    /// opening the preferred one would launch it next to the copy holding the
    /// user's windows.
    static func appURL(forBundleId bundleId: String) -> URL? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
    }

    private static func activateByBundleId(_ bundleId: String) {
        let generation = Self.currentActivationGeneration()
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == bundleId
        }) {
            if app.isHidden { app.unhide() }
            app.activate()
        }
        // Also use openApplication for reliable Space switching (Electron apps like VSCode),
        // off the main thread so LaunchServices IPC never stalls UI collapse animations.
        DispatchQueue.global(qos: .userInteractive).async {
            guard Self.isCurrentActivationGeneration(generation),
                  let url = Self.appURL(forBundleId: bundleId) else { return }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Bring an app forward without calling `NSRunningApplication.activate()`.
    /// `activate()` triggers Ghostty's quick-terminal pop-up when Ghostty has no visible
    /// window — that's why activateGhostty avoids it too. Using only unhide +
    /// `NSWorkspace.openApplication` is safe across all parent terminals (Ghostty, iTerm2,
    /// WezTerm, Kaku, kitty, Warp, Terminal.app, cmux) and still handles Space switching.
    private static func raiseAppWithoutQuickTerminal(bundleId: String) {
        let generation = Self.currentActivationGeneration()
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == bundleId
        }) {
            if app.isHidden { app.unhide() }
        }
        DispatchQueue.global(qos: .userInteractive).async {
            guard Self.isCurrentActivationGeneration(generation),
                  let url = Self.appURL(forBundleId: bundleId) else { return }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    // MARK: - Generic (bring app to front)

    private static func bringToFront(_ termApp: String) {
        let name: String
        let lower = termApp.lowercased()
        if lower.contains("cmux") { name = "cmux" }
        else if lower == "ghostty" { name = "Ghostty" }
        else if lower.contains("iterm") { name = "iTerm2" }
        else if lower.contains("terminal") || lower.contains("apple_terminal") { name = "Terminal" }
        else if lower == "kaku" { name = "Kaku" }
        else if lower.contains("wezterm") || lower.contains("wez") { name = "WezTerm" }
        else if lower.contains("alacritty") || lower.contains("lacritty") { name = "Alacritty" }
        else if lower.contains("kitty") { name = "kitty" }
        else if lower.contains("warp") { name = "Warp" }
        else if lower.contains("hyper") { name = "Hyper" }
        else if lower.contains("tabby") { name = "Tabby" }
        else if lower.contains("rio") { name = "Rio" }
        else { name = termApp }

        // Try NSRunningApplication first — handles Space switching and unhide
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.localizedName == name || ($0.bundleIdentifier ?? "").localizedCaseInsensitiveContains(name)
        }) {
            if app.isHidden { app.unhide() }
            app.activate()
            return
        }
        // Fallback: open -a (app not running yet)
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            proc.arguments = ["-a", name]
            try? proc.run()
        }
    }

    // MARK: - Helpers

    private static func detectRunningTerminal() -> String {
        let running = NSWorkspace.shared.runningApplications
        for (name, bundleId) in knownTerminals {
            if running.contains(where: { $0.bundleIdentifier == bundleId }) {
                return name
            }
        }
        return "Terminal"
    }

    /// Fire-and-forget, off the caller's queue as before, so a click on the main
    /// thread never waits for osascript to spawn. Out of process rather than
    /// NSAppleScript, which is main-thread-only — see AppleScriptRunner. The
    /// runner is read here, not on the queue, so a test that swaps it around a
    /// call sees that call's script.
    private static func runAppleScript(_ source: String) {
        let runner = AppleScriptRunner.current
        DispatchQueue.global(qos: .userInitiated).async {
            runner.launch(source)
        }
    }

    /// Escape special characters for AppleScript string interpolation
    private static func escapeAppleScript(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Find a CLI binary in common paths (Homebrew Intel + Apple Silicon, system)
    /// Support extraPaths for priority search (e.g. app-bundled binaries like cmux)
    private static func findBinary(_ name: String, extraPaths: [String] = []) -> String? {
        let paths = extraPaths + [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
        ]
        return paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Run a process and return stdout. Returns nil on failure or timeout.
    /// 10s cap on each call so a stuck osascript / tmux invocation can't
    /// freeze the UI when activate() is dispatched on the main thread (#139).
    @discardableResult
    private static func runProcess(_ path: String, args: [String], env: [String: String]? = nil) -> Data? {
        ProcessRunner.run(path: path, args: args, env: env, timeout: 10)
    }

    private static func tmuxProcessEnv(_ tmuxEnv: String?) -> [String: String]? {
        guard let tmuxEnv = tmuxEnv?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tmuxEnv.isEmpty else { return nil }
        return ["TMUX": tmuxEnv]
    }

    // MARK: - cmux (CLI: focus-panel cross-workspace surface jump)

    /// Activate cmux and precisely focus on the specified surface.
    /// Prefers surface UUID (CMUX_SURFACE_ID); optionally pass workspace UUID to narrow scope.
    /// - Parameters:
    ///   - surfaceId: cmux surface UUID string (from CMUX_SURFACE_ID env var)
    ///   - workspaceId: cmux workspace UUID string (from CMUX_WORKSPACE_ID env var, optional)
    private static func activateCmux(surfaceId: String?, workspaceId: String?) {
        // Reuse activateByBundleId: unified handling of Space switching, hidden state, app not running, etc.
        activateByBundleId("com.cmuxterm.app")

        // No surface ID — degrade to app-level activation (already done above)
        guard let sid = surfaceId, !sid.isEmpty else { return }

        // Prefer bundle-embedded binary, then fall back to Homebrew / system paths
        guard let cmuxBin = findBinary("cmux", extraPaths: [
            "/Applications/cmux.app/Contents/Resources/bin/cmux",
            NSHomeDirectory() + "/Applications/cmux.app/Contents/Resources/bin/cmux",
        ]) else { return }

        // Invoke focus-panel CLI asynchronously to avoid blocking the main thread
        DispatchQueue.global(qos: .userInitiated).async {
            var args = ["focus-panel", "--panel", sid]
            if let wid = workspaceId, !wid.isEmpty {
                args += ["--workspace", wid]
            }
            _ = runProcess(cmuxBin, args: args)
        }
    }

    // MARK: - Warp (SQLite pane lookup + optional tab keystroke)

    /// Bring Warp forward, and when the SQLite state shows that the target cwd lives
    /// in a non-active tab, send the default "go to tab N" keystroke (Cmd+digit).
    ///
    /// The keystroke path requires Accessibility permission; without it CGEvent.post
    /// becomes a silent no-op and we gracefully degrade to plain app activation —
    /// which is what the previous implementation did unconditionally, so this is a
    /// strict improvement rather than a regression risk.
    private static func activateWarp(cwd: String?) {
        let warpBundleId = "dev.warp.Warp-Stable"

        guard let warpApp = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == warpBundleId
        }) else {
            bringToFront("Warp")
            return
        }
        raiseAppWithoutQuickTerminal(bundleId: warpBundleId)

        guard let cwd, !cwd.isEmpty else { return }

        // SQLite I/O is fast (sub-ms on a warm cache) but run it off the main thread
        // anyway; we've already handed the user a visible activation.
        DispatchQueue.global(qos: .userInitiated).async {
            let resolver = WarpPaneResolver()
            let matches: [WarpPaneMatch]
            do {
                matches = try resolver.resolve(cwd: cwd)
            } catch {
                return
            }
            guard let best = matches.first else { return }
            if best.isActiveTab { return }

            guard let targetPosition = warpShortcutPosition(for: best) else {
                return
            }
            guard hasAccessibilityPermission(prompt: true) else { return }

            sendWarpGoToTabWhenFrontmost(
                position: targetPosition,
                bundleId: warpBundleId,
                pid: warpApp.processIdentifier
            )
        }
    }

    /// Convert Warp's 0-based tab index to its built-in shortcut semantics:
    /// Cmd+1...Cmd+8 select tabs 1...8, and Cmd+9 selects the last tab.
    private static func warpShortcutPosition(for match: WarpPaneMatch) -> Int? {
        let targetPosition = match.tabIndexInWindow + 1
        if (1...8).contains(targetPosition) { return targetPosition }
        if targetPosition == match.tabCountInWindow { return 9 }
        return nil
    }

    /// Synthesize Warp's default "jump to tab" shortcut for the frontmost window.
    /// Positions 1...8 mean tabs 1...8; position 9 means the last tab.
    private static func sendWarpGoToTab(position: Int, pid: pid_t) {
        guard (1...9).contains(position) else { return }
        // ANSI virtual keycodes for digits 1..9 (QWERTY layout).
        let digitKeyCodes: [CGKeyCode] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
        let keyCode = digitKeyCodes[position - 1]
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }

        if let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) {
            down.flags = .maskCommand
            down.postToPid(pid)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) {
            up.flags = .maskCommand
            up.postToPid(pid)
        }
    }

    private static func sendWarpGoToTabWhenFrontmost(
        position: Int,
        bundleId: String,
        pid: pid_t,
        attemptsRemaining: Int = 6
    ) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let frontBundleId = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            if frontBundleId == bundleId {
                sendWarpGoToTab(position: position, pid: pid)
                return
            }

            guard attemptsRemaining > 0 else { return }
            if let url = appURL(forBundleId: bundleId) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
            sendWarpGoToTabWhenFrontmost(
                position: position,
                bundleId: bundleId,
                pid: pid,
                attemptsRemaining: attemptsRemaining - 1
            )
        }
    }

    // MARK: - Google Antigravity Conversation Jump

    /// Ordered candidate Antigravity conversation IDs to locate in the sidebar:
    /// prefer the card's own conversation ID (providerSessionId / sessionId), then
    /// fall back to its parent conversation ID when clicking a folded subagent.
    static func antigravityCandidateConversationIDs(
        session: SessionSnapshot,
        sessionId: String?
    ) -> [String] {
        var candidates: [String] = []
        let rawValues: [String?] = [
            session.providerSessionId,
            sessionId,
            session.parentSessionId,
        ]
        for raw in rawValues {
            guard var id = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty else { continue }
            if let colon = id.lastIndex(of: ":") {
                id = String(id[id.index(after: colon)...])
            }
            guard !id.isEmpty, !id.contains("/"), !candidates.contains(id) else { continue }
            candidates.append(id)
        }
        return candidates
    }

    /// True when an Antigravity Sidebar `AXLink` URL points to `/c/<conversationId>`.
    static func antigravityConversationLinkMatches(
        urlString: String,
        conversationId: String
    ) -> Bool {
        let trimmedId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty,
              let extracted = extractAntigravityConversationId(from: urlString) else {
            return false
        }
        return extracted.caseInsensitiveCompare(trimmedId) == .orderedSame
    }

    /// Extracts `<conversationId>` from an Antigravity `/c/<conversationId>` URL.
    static func extractAntigravityConversationId(from urlString: String) -> String? {
        guard let url = URL(string: urlString) else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count == 2,
              components[0].caseInsensitiveCompare("c") == .orderedSame,
              !components[1].isEmpty else {
            return nil
        }
        return components[1]
    }

    /// Disabled by default: forcing `AXEnhancedUserInterface` / `AXManualAccessibility`
    /// and crawling up to 12,000 Electron AX nodes stalls Google Antigravity.
    /// Titles are read cheaply from `~/.gemini/antigravity/annotations/<id>.pbtxt`
    /// via `SessionTitleStore.antigravityTitle(sessionId:)` instead.
    static func readOpenAntigravitySidebarTitles() -> [String: String] {
        [:]
    }

    static func prioritizedAntigravityCollapsedGroupNames(
        _ groupNames: [String],
        preferredProjectName: String?
    ) -> [String] {
        let ignoredHeaders: Set<String> = ["projects", "项目"]
        let preferred = preferredProjectName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        var seen: Set<String> = []
        var preferredMatches: [String] = []
        var others: [String] = []
        for raw in groupNames {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            guard !ignoredHeaders.contains(key), !seen.contains(key) else { continue }
            seen.insert(key)
            if let preferred, !preferred.isEmpty, key == preferred {
                preferredMatches.append(trimmed)
            } else {
                others.append(trimmed)
            }
        }
        return preferredMatches + others
    }

    static func shouldUseAntigravityHubActivation(session: SessionSnapshot) -> Bool {
        if session.termBundleId == "com.google.antigravity" {
            return true
        }
        if session.source == "google-antigravity" {
            return session.termBundleId == nil
        }
        return false
    }

    enum AntigravitySidebarToggleAction: Equatable {
        case waitForHydration
        case expandThenRestore
        case skip
    }

    static func antigravitySidebarToggleAction(isExpanded: Bool?) -> AntigravitySidebarToggleAction {
        switch isExpanded {
        case .some(false): return .expandThenRestore
        case .some(true): return .waitForHydration
        case .none: return .skip
        }
    }

    /// Resolves the best exact conversation title for Antigravity's `Cmd+K` quick switcher.
    /// Returns `nil` when no conversation title is known so jumping falls back cleanly
    /// to plain window activation rather than selecting a random conversation.
    static func antigravityQuickOpenQuery(
        for session: SessionSnapshot,
        sessionId: String?,
        annotationsDir: String = NSHomeDirectory() + "/.gemini/antigravity/annotations"
    ) -> String? {
        if let raw = session.sessionTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            return raw
        }
        for candidateId in antigravityCandidateConversationIDs(session: session, sessionId: sessionId) {
            if let resolved = SessionTitleStore.antigravityTitle(
                sessionId: candidateId,
                annotationsDir: annotationsDir
            )?.title.trimmingCharacters(in: .whitespacesAndNewlines),
               !resolved.isEmpty {
                return resolved
            }
        }
        return nil
    }

    /// True when an Antigravity Hub window title already displays the target conversation,
    /// handling truncation suffixes such as `"Continue Optimization - O..."`.
    static func antigravityWindowTitleMatches(windowTitle: String, query: String) -> Bool {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedQuery.isEmpty else { return false }

        var cleanedTitle = windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let wasTruncated = cleanedTitle.hasSuffix("...") || cleanedTitle.hasSuffix("…")
        if cleanedTitle.hasSuffix("...") {
            cleanedTitle = String(cleanedTitle.dropLast(3))
        } else if cleanedTitle.hasSuffix("…") {
            cleanedTitle = String(cleanedTitle.dropLast(1))
        }
        let normalizedTitle = cleanedTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedTitle.isEmpty, normalizedTitle != "antigravity" else { return false }

        if normalizedTitle.contains(normalizedQuery) {
            return true
        }
        // Handle truncated titles like "Mobile Interface Redesign..." matching
        // "Mobile Interface Redesign Suggestion".
        if wasTruncated {
            let titlePrefix = normalizedTitle.components(separatedBy: " - ").first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? normalizedTitle
            if titlePrefix.count >= 6, normalizedQuery.hasPrefix(titlePrefix) {
                return true
            }
        }
        return false
    }

    /// Scores a row inside Antigravity's `Search Conversations` dialog against the
    /// target conversation title. Returns `0` for non-matching rows or `"Show N more..."`.
    static func antigravitySearchResultScore(
        itemText: String,
        primaryTitle: String? = nil,
        query: String,
        preferredProjectName: String? = nil
    ) -> Int {
        let normQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normItem = itemText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normQuery.isEmpty, !normItem.isEmpty else { return 0 }
        if normItem.hasPrefix("show ") && normItem.contains("more...") {
            return 0
        }

        let normPrimary = primaryTitle?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        var score = 0
        if !normPrimary.isEmpty && normPrimary == normQuery {
            score = 120
        } else if normItem == normQuery || normItem.hasPrefix(normQuery + " ") {
            score = 100
        } else if !normPrimary.isEmpty && normPrimary.contains(normQuery) {
            score = 70
        } else if normItem.contains(normQuery) {
            score = 50
        }
        if score == 0,
           let prefix = truncatedTitlePrefix(from: normPrimary),
           prefix.count >= 6,
           normQuery.hasPrefix(prefix) {
            score = 90
        }
        if score == 0 {
            let firstLine = normItem.components(separatedBy: .newlines).first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? normItem
            if let prefix = truncatedTitlePrefix(from: firstLine, allowBeforeMetadata: true),
               prefix.count >= 6,
               normQuery.hasPrefix(prefix) {
                score = 65
            }
        }
        guard score > 0 else { return 0 }

        if let project = preferredProjectName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !project.isEmpty,
           normItem.contains(project) {
            score += 20
        }
        return score
    }

    private static func truncatedTitlePrefix(
        from text: String,
        allowBeforeMetadata: Bool = false
    ) -> String? {
        guard !text.isEmpty else { return nil }
        if text.hasSuffix("...") {
            return text.dropLast(3).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if text.hasSuffix("…") {
            return text.dropLast(1).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if allowBeforeMetadata {
            if let range = text.range(of: "...") {
                return text[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let range = text.range(of: "…") {
                return text[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private static func antigravityAXChildren(of el: AXUIElement) -> [AXUIElement] {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &ref) == .success else {
            return []
        }
        return ref as? [AXUIElement] ?? []
    }

    private static func findAntigravityHubWebArea(in window: AXUIElement) -> (element: AXUIElement, url: String)? {
        var queue: [(AXUIElement, Int)] = [(window, 0)]
        var head = 0
        while head < queue.count && head < 400 {
            let (el, depth) = queue[head]
            head += 1
            if axStringAttribute(el, kAXRoleAttribute as CFString) == "AXWebArea",
               let urlStr = axURLStringAttribute(el),
               (urlStr.hasPrefix("http://127.0.0.1:") || urlStr.hasPrefix("http://localhost:")) {
                return (el, urlStr)
            }
            if depth < 12 {
                for child in antigravityAXChildren(of: el) {
                    queue.append((child, depth + 1))
                }
            }
        }
        return nil
    }

    private static func findAntigravitySearchConversationsButton(in hub: AXUIElement) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(hub, 0)]
        var head = 0
        while head < queue.count && head < 450 {
            let (el, depth) = queue[head]
            head += 1
            if axStringAttribute(el, kAXRoleAttribute as CFString) == "AXButton" {
                let desc = axStringAttribute(el, kAXDescriptionAttribute as CFString) ?? ""
                let title = axStringAttribute(el, kAXTitleAttribute as CFString) ?? ""
                let label = desc.isEmpty ? title : desc
                if label == "Search Conversations" || label == "搜索对话" || label == "搜索会话" {
                    return el
                }
            }
            if depth < 14 {
                for child in antigravityAXChildren(of: el) {
                    queue.append((child, depth + 1))
                }
            }
        }
        return nil
    }

    private static func findAntigravitySearchDialog(in hub: AXUIElement) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(hub, 0)]
        var head = 0
        while head < queue.count && head < 600 {
            let (el, depth) = queue[head]
            head += 1
            if axStringAttribute(el, kAXSubroleAttribute as CFString) == "AXApplicationDialog" {
                return el
            }
            if depth < 12 {
                for child in antigravityAXChildren(of: el) {
                    queue.append((child, depth + 1))
                }
            }
        }
        return nil
    }

    private static func searchDialogControls(in dialog: AXUIElement) -> (combo: AXUIElement?, list: AXUIElement?) {
        var queue: [(AXUIElement, Int)] = [(dialog, 0)]
        var head = 0
        var combo: AXUIElement?
        var list: AXUIElement?
        while head < queue.count && head < 200 {
            let (el, depth) = queue[head]
            head += 1
            let role = axStringAttribute(el, kAXRoleAttribute as CFString) ?? ""
            if role == "AXComboBox" || role == "AXTextField" {
                let placeholder = axStringAttribute(el, "AXPlaceholderValue" as CFString) ?? ""
                if placeholder.localizedCaseInsensitiveContains("search") || placeholder.contains("搜索") {
                    combo = el
                }
            } else if role == "AXList" && list == nil {
                list = el
            }
            if combo != nil && list != nil { break }
            if depth < 8 {
                for child in antigravityAXChildren(of: el) {
                    queue.append((child, depth + 1))
                }
            }
        }
        return (combo, list)
    }

    private static func findBestAntigravitySearchResult(
        in list: AXUIElement,
        query: String,
        preferredProjectName: String?
    ) -> (element: AXUIElement, score: Int)? {
        let topChildren = antigravityAXChildren(of: list)
        let candidateRows: [AXUIElement]
        if topChildren.count == 1,
           axStringAttribute(topChildren[0], kAXRoleAttribute as CFString) == "AXGroup" {
            candidateRows = antigravityAXChildren(of: topChildren[0])
        } else {
            candidateRows = topChildren
        }

        var best: (element: AXUIElement, score: Int)?
        for row in candidateRows {
            let itemText = axStringAttribute(row, kAXValueAttribute as CFString) ?? ""
            let subChildren = antigravityAXChildren(of: row)
            let primaryTitle = subChildren.first.flatMap { axStringAttribute($0, kAXValueAttribute as CFString) }
            let score = antigravitySearchResultScore(
                itemText: itemText,
                primaryTitle: primaryTitle,
                query: query,
                preferredProjectName: preferredProjectName
            )
            if score > (best?.score ?? 0) {
                best = (row, score)
            }
        }
        return best
    }

    private static func postAntigravityKeyCombo(
        pid: pid_t,
        virtualKey: CGKeyCode,
        flags: CGEventFlags = []
    ) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let source = CGEventSource(stateID: .combinedSessionState) else { return }
        if let down = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false) {
            up.flags = flags
            up.post(tap: .cghidEventTap)
        }
    }

    private static func postAntigravityUnicodeString(pid: pid_t, text: String) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let utf16 = Array(text.utf16)
        guard !utf16.isEmpty else { return }
        let chunkSize = 20
        var offset = 0
        while offset < utf16.count {
            let end = min(offset + chunkSize, utf16.count)
            var chunk = Array(utf16[offset..<end])
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                up.post(tap: .cghidEventTap)
            }
            offset = end
        }
    }

    private static func dismissAntigravitySearchDialog(pid: pid_t) {
        postAntigravityKeyCombo(pid: pid, virtualKey: 53) // kVK_Escape
    }

    private static func activateAntigravityConversation(
        session: SessionSnapshot,
        sessionId: String?,
        generation: UInt64
    ) {
        let bundleId = "com.google.antigravity"
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first else {
            activateByBundleId(bundleId)
            return
        }
        let wasFrontmost = app.isActive
        if app.isHidden { app.unhide() }
        app.activate()

        let candidates = antigravityCandidateConversationIDs(session: session, sessionId: sessionId)
        let query = antigravityQuickOpenQuery(for: session, sessionId: sessionId)
        let hasAX = hasAccessibilityPermission(prompt: false)
        if !hasAX, (!candidates.isEmpty || query != nil) {
            _ = hasAccessibilityPermission(prompt: true)
        }
        let pid = app.processIdentifier
        let projectName: String? = {
            guard let cwd = session.cwd, !cwd.isEmpty else { return nil }
            let resolved = session.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            return resolved.isEmpty ? nil : resolved
        }()

        DispatchQueue.global(qos: .userInteractive).async {
            // Electron apps require `openApplication` (off main thread) for reliable
            // macOS cross-Space window switching; `app.activate()` alone often stays
            // on the current Space.
            if !wasFrontmost,
               isCurrentActivationGeneration(generation),
               let appURL = Self.appURL(forBundleId: bundleId) {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.openApplication(at: appURL, configuration: cfg)
                for _ in 0..<7 {
                    guard isCurrentActivationGeneration(generation) else { return }
                    if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                        break
                    }
                    usleep(80_000)
                }
            }

            guard hasAX, (!candidates.isEmpty || query != nil) else { return }

            // Targeted Hub lookup only (~20–60 nodes). Chromium/Electron keeps its
            // AXWebArea unexposed on freshly launched processes until accessibility
            // is enabled once per process; enable it lazily ONLY when no Hub WebArea
            // is found yet, and never click Toggle Sidebar or crawl the full tree.
            let appEl = AXUIElementCreateApplication(pid)
            var didEnableAX = false
            var targetWindow: AXUIElement?
            var targetHub: AXUIElement?
            var searchBtn: AXUIElement?
            var existingDialog: AXUIElement?
            var fallbackWindow: AXUIElement?
            var fallbackHub: AXUIElement?

            for waitUs: useconds_t in [0, 120_000, 180_000, 220_000, 260_000, 300_000, 350_000] {
                if waitUs > 0 { usleep(waitUs) }
                guard isCurrentActivationGeneration(generation) else { return }
                guard let windows = antigravityWindows(of: appEl), !windows.isEmpty else { continue }

                var foundHubWin: AXUIElement?
                var foundHub: AXUIElement?
                var foundHubURL: String?
                for window in windows {
                    if let hubMatch = findAntigravityHubWebArea(in: window) {
                        if candidates.contains(where: { antigravityConversationLinkMatches(urlString: hubMatch.url, conversationId: $0) }) {
                            guard isCurrentActivationGeneration(generation) else { return }
                            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                            return
                        }
                        if foundHub == nil {
                            foundHubWin = window
                            foundHub = hubMatch.element
                            foundHubURL = hubMatch.url
                        }
                    } else if candidates.isEmpty,
                              let query,
                              let title = axStringAttribute(window, kAXTitleAttribute as CFString),
                              antigravityWindowTitleMatches(windowTitle: title, query: query) {
                        guard isCurrentActivationGeneration(generation) else { return }
                        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                        return
                    }
                }

                guard let win = foundHubWin, let hub = foundHub else {
                    if !didEnableAX {
                        didEnableAX = true
                        // Electron 3x requires AXEnhancedUserInterface (even when it returns
                        // kAXErrorNoValue) alongside AXManualAccessibility to expose AXWebArea.
                        AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
                        AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
                    }
                    continue
                }
                guard let query else {
                    AXUIElementPerformAction(win, kAXRaiseAction as CFString)
                    return
                }
                // Only short-circuit by window title when the Hub URL does not carry
                // a distinct `/c/<id>` (prevents sticking on duplicate-titled threads).
                let hasDistinctConversationURL = foundHubURL.map { extractAntigravityConversationId(from: $0) != nil } ?? false
                if !hasDistinctConversationURL,
                   let title = axStringAttribute(win, kAXTitleAttribute as CFString),
                   antigravityWindowTitleMatches(windowTitle: title, query: query) {
                    AXUIElementPerformAction(win, kAXRaiseAction as CFString)
                    return
                }
                fallbackWindow = win
                fallbackHub = hub
                if let alreadyOpen = findAntigravitySearchDialog(in: hub) {
                    targetWindow = win
                    targetHub = hub
                    existingDialog = alreadyOpen
                    break
                }
                if let btn = findAntigravitySearchConversationsButton(in: hub) {
                    targetWindow = win
                    targetHub = hub
                    searchBtn = btn
                    break
                }
            }

            if targetHub == nil {
                targetWindow = fallbackWindow
                targetHub = fallbackHub
            }
            guard let window = targetWindow,
                  let hub = targetHub,
                  let query else { return }

            var dialog: AXUIElement? = existingDialog
            if dialog == nil {
                if let searchBtn {
                    AXUIElementPerformAction(searchBtn, kAXPressAction as CFString)
                } else if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                    postAntigravityKeyCombo(pid: pid, virtualKey: 40, flags: .maskCommand) // Cmd+K
                } else {
                    return
                }

                for waitUs: useconds_t in [60_000, 60_000, 80_000, 100_000, 120_000] {
                    usleep(waitUs)
                    guard isCurrentActivationGeneration(generation) else { return }
                    if let found = findAntigravitySearchDialog(in: hub) {
                        dialog = found
                        break
                    }
                }
            }
            guard let dialog else { return }

            let controls = searchDialogControls(in: dialog)
            guard let list = controls.list else {
                dismissAntigravitySearchDialog(pid: pid)
                return
            }

            // Fast path: if the conversation is already in the top ~30 visible rows,
            // press it directly without filtering (~200–300ms total).
            if let fastMatch = findBestAntigravitySearchResult(
                in: list,
                query: query,
                preferredProjectName: projectName
            ), fastMatch.score >= 100 {
                guard isCurrentActivationGeneration(generation) else { return }
                AXUIElementPerformAction(fastMatch.element, kAXPressAction as CFString)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                return
            }

            // Filtered path: focus + set the input value directly (no clipboard
            // touched, no IME races). If React ignores the direct AXValue write,
            // fall back once to Cmd+A + Unicode CGEvent typing so `onChange` fires.
            if let combo = controls.combo {
                AXUIElementSetAttributeValue(combo, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                AXUIElementSetAttributeValue(combo, kAXValueAttribute as CFString, query as CFString)
                var didTrySyntheticTyping = false
                let filterWaits: [useconds_t] = [80_000, 80_000, 100_000, 120_000, 120_000]
                for (attempt, waitUs) in filterWaits.enumerated() {
                    usleep(waitUs)
                    guard isCurrentActivationGeneration(generation) else { return }
                    let currentList = searchDialogControls(in: dialog).list ?? list
                    let minFilterScore = didTrySyntheticTyping ? 65 : 90
                    if let filteredMatch = findBestAntigravitySearchResult(
                        in: currentList,
                        query: query,
                        preferredProjectName: projectName
                    ), filteredMatch.score >= minFilterScore {
                        AXUIElementPerformAction(filteredMatch.element, kAXPressAction as CFString)
                        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                        return
                    }
                    if attempt == 0,
                       !didTrySyntheticTyping,
                       NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                        didTrySyntheticTyping = true
                        AXUIElementSetAttributeValue(combo, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                        postAntigravityKeyCombo(pid: pid, virtualKey: 0, flags: .maskCommand) // Cmd+A
                        postAntigravityUnicodeString(pid: pid, text: query)
                    }
                }
            }

            // Clean up so no orphan dialog remains if nothing matched.
            dismissAntigravitySearchDialog(pid: pid)
        }
    }

    private static func postObservedAntigravityTitles(_ titles: [String: String]) {
        guard !titles.isEmpty else { return }
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .codeIslandAntigravityTitlesObserved,
                object: nil,
                userInfo: ["titles": titles]
            )
        }
    }

    private static func antigravityWindows(of appEl: AXUIElement) -> [AXUIElement]? {
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &winRef) == .success,
              let windows = winRef as? [AXUIElement] else {
            return nil
        }
        return windows
    }

    private static func findLoadedAntigravityWebArea(in window: AXUIElement) -> AXUIElement? {
        var found: AXUIElement?
        traverseAntigravityBFS(root: window, maxDepth: 12, maxVisited: 800) { el in
            let role = axStringAttribute(el, kAXRoleAttribute as CFString) ?? ""
            guard role == "AXWebArea" else { return false }
            if let urlStr = axURLStringAttribute(el), urlStr.hasPrefix("http") {
                found = el
                return true
            }
            return false
        }
        return found
    }

    private static func blurAntigravityToggleSidebarButton(_ button: AXUIElement, in window: AXUIElement) {
        AXUIElementSetAttributeValue(button, kAXFocusedAttribute as CFString, kCFBooleanFalse)
        if let webArea = findLoadedAntigravityWebArea(in: window) {
            AXUIElementSetAttributeValue(webArea, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        }
    }

    private static func windowHasLoadedAntigravityHub(_ window: AXUIElement) -> Bool {
        findLoadedAntigravityWebArea(in: window) != nil
    }

    private static func windowWebAreaMatchesAnyConversation(
        _ window: AXUIElement,
        candidates: [String]
    ) -> Bool {
        var matched = false
        traverseAntigravityBFS(root: window, maxDepth: 12, maxVisited: 800) { el in
            let role = axStringAttribute(el, kAXRoleAttribute as CFString) ?? ""
            guard role == "AXWebArea" else { return false }
            if let urlStr = axURLStringAttribute(el),
               candidates.contains(where: { antigravityConversationLinkMatches(urlString: urlStr, conversationId: $0) }) {
                matched = true
                return true
            }
            return false
        }
        return matched
    }

    private static func selectAntigravityConversation(
        in sidebars: [(window: AXUIElement, sidebar: AXUIElement)],
        candidates: [String],
        preferredProjectName: String?,
        generation: UInt64
    ) -> Bool {
        var visibleTitles: [String: String] = [:]
        for (_, sidebar) in sidebars {
            for (id, title) in collectAntigravitySidebarTitles(in: sidebar) where visibleTitles[id] == nil {
                visibleTitles[id] = title
            }
        }
        postObservedAntigravityTitles(visibleTitles)

        if pressMatchingAntigravitySidebarLink(
            in: sidebars,
            candidates: candidates,
            generation: generation
        ) {
            return true
        }

        for (window, sidebar) in sidebars {
            guard isCurrentActivationGeneration(generation) else { return true }
            if let projectsBtn = findAntigravityHeadingButton(in: sidebar, name: "Projects", requiredExpanded: false)
                ?? findAntigravityHeadingButton(in: sidebar, name: "项目", requiredExpanded: false) {
                AXUIElementPerformAction(projectsBtn, "AXScrollToVisible" as CFString)
                AXUIElementPerformAction(projectsBtn, kAXPressAction as CFString)
                usleep(140_000)
                guard isCurrentActivationGeneration(generation) else { return true }
                postObservedAntigravityTitles(collectAntigravitySidebarTitles(in: sidebar))
                if pressMatchingAntigravitySidebarLink(
                    in: [(window, sidebar)],
                    candidates: candidates,
                    generation: generation
                ) {
                    return true
                }
            }

            let collapsedNames = findAntigravityHeadingButtons(in: sidebar)
                .filter { !$0.isExpanded }
                .map(\.name)
            let orderedGroups = prioritizedAntigravityCollapsedGroupNames(
                collapsedNames,
                preferredProjectName: preferredProjectName
            )
            for groupName in orderedGroups {
                guard isCurrentActivationGeneration(generation) else { return true }
                guard let btn = findAntigravityHeadingButton(
                    in: sidebar,
                    name: groupName,
                    requiredExpanded: false
                ) else { continue }

                AXUIElementPerformAction(btn, "AXScrollToVisible" as CFString)
                AXUIElementPerformAction(btn, kAXPressAction as CFString)

                for waitUs: useconds_t in [90_000, 110_000] {
                    usleep(waitUs)
                    guard isCurrentActivationGeneration(generation) else { return true }
                    let hasCandidate = candidates.contains {
                        findAntigravityConversationLink(in: sidebar, conversationId: $0, maxDepth: 24) != nil
                    }
                    if hasCandidate {
                        postObservedAntigravityTitles(collectAntigravitySidebarTitles(in: sidebar))
                        if pressMatchingAntigravitySidebarLink(
                            in: [(window, sidebar)],
                            candidates: candidates,
                            generation: generation
                        ) {
                            return true
                        }
                    }
                }

                postObservedAntigravityTitles(collectAntigravitySidebarTitles(in: sidebar))
                if isCurrentActivationGeneration(generation),
                   let openBtn = findAntigravityHeadingButton(
                       in: sidebar,
                       name: groupName,
                       requiredExpanded: true
                   ) {
                    AXUIElementPerformAction(openBtn, kAXPressAction as CFString)
                }
            }
        }
        return false
    }

    private static func sidebarHasHydratedContent(_ sidebar: AXUIElement) -> Bool {
        var hasContent = false
        traverseAntigravityBFS(root: sidebar, maxDepth: 16, maxVisited: 4000) { el in
            let role = axStringAttribute(el, kAXRoleAttribute as CFString) ?? ""
            if role == "AXLink" || role == "AXHeading" {
                hasContent = true
                return true
            }
            return false
        }
        return hasContent
    }

    private static func findAntigravitySidebar(in window: AXUIElement) -> AXUIElement? {
        var found: AXUIElement?
        traverseAntigravityBFS(
            root: window,
            maxDepth: 24,
            maxVisited: 12_000,
            shouldDescend: { el in
                (axStringAttribute(el, kAXDescriptionAttribute as CFString) ?? "") != "Conversation turns"
            }
        ) { el in
            let role = axStringAttribute(el, kAXRoleAttribute as CFString) ?? ""
            let label = axStringAttribute(el, kAXDescriptionAttribute as CFString)
                ?? axStringAttribute(el, kAXTitleAttribute as CFString)
                ?? ""
            if (role == "AXGroup" && (label == "Sidebar" || label == "侧边栏"))
                || (role == "AXLandmarkNavigation" && label != "Breadcrumb" && label != "Conversation turns") {
                found = el
                return true
            }
            return false
        }
        return found
    }

    private static func findAntigravityToggleSidebarButton(in window: AXUIElement) -> AXUIElement? {
        var found: AXUIElement?
        traverseAntigravityBFS(root: window, maxDepth: 18, maxVisited: 3000) { el in
            let role = axStringAttribute(el, kAXRoleAttribute as CFString) ?? ""
            guard role == "AXButton" else { return false }
            let label = axStringAttribute(el, kAXDescriptionAttribute as CFString)
                ?? axStringAttribute(el, kAXTitleAttribute as CFString)
                ?? ""
            if label == "Toggle Sidebar" || label == "切换侧边栏" {
                found = el
                return true
            }
            return false
        }
        return found
    }

    private static func findAntigravityHeadingButtons(
        in sidebar: AXUIElement
    ) -> [(name: String, button: AXUIElement, isExpanded: Bool)] {
        var results: [(name: String, button: AXUIElement, isExpanded: Bool)] = []
        traverseAntigravityBFS(root: sidebar, maxDepth: 22, maxVisited: 8000) { el in
            let role = axStringAttribute(el, kAXRoleAttribute as CFString) ?? ""
            guard role == "AXHeading" else { return false }
            var matchedButton: AXUIElement?
            traverseAntigravityBFS(root: el, maxDepth: 3, maxVisited: 16) { child in
                let childRole = axStringAttribute(child, kAXRoleAttribute as CFString) ?? ""
                if childRole == "AXButton" {
                    matchedButton = child
                    return true
                }
                return false
            }
            guard let btn = matchedButton else { return false }
            let name = axStringAttribute(btn, kAXTitleAttribute as CFString)
                ?? axStringAttribute(btn, kAXDescriptionAttribute as CFString)
                ?? axStringAttribute(el, kAXTitleAttribute as CFString)
            if let name, !name.isEmpty {
                let isExpanded = axBoolAttribute(btn, kAXExpandedAttribute as CFString) ?? true
                results.append((name: name, button: btn, isExpanded: isExpanded))
            }
            return false
        }
        return results
    }

    private static func findAntigravityHeadingButton(
        in sidebar: AXUIElement,
        name: String,
        requiredExpanded: Bool?
    ) -> AXUIElement? {
        findAntigravityHeadingButtons(in: sidebar).first { entry in
            guard entry.name.caseInsensitiveCompare(name) == .orderedSame else { return false }
            if let requiredExpanded {
                return entry.isExpanded == requiredExpanded
            }
            return true
        }?.button
    }

    private static func pressMatchingAntigravitySidebarLink(
        in sidebars: [(window: AXUIElement, sidebar: AXUIElement)],
        candidates: [String],
        generation: UInt64
    ) -> Bool {
        for (window, sidebar) in sidebars {
            for candidateId in candidates {
                if let link = findAntigravityConversationLink(in: sidebar, conversationId: candidateId, maxDepth: 24) {
                    guard isCurrentActivationGeneration(generation) else { return true }
                    AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                    AXUIElementPerformAction(link, "AXScrollToVisible" as CFString)
                    AXUIElementPerformAction(link, kAXPressAction as CFString)
                    usleep(70_000)
                    guard isCurrentActivationGeneration(generation) else { return true }
                    if windowWebAreaMatchesAnyConversation(window, candidates: [candidateId]) {
                        return true
                    }
                    AXUIElementPerformAction(link, kAXPressAction as CFString)
                    usleep(60_000)
                    guard isCurrentActivationGeneration(generation) else { return true }
                    if windowWebAreaMatchesAnyConversation(window, candidates: [candidateId]) {
                        return true
                    }
                }
            }
        }
        return false
    }

    private static func findAntigravityConversationLink(
        in sidebar: AXUIElement,
        conversationId: String,
        maxDepth: Int
    ) -> AXUIElement? {
        var preferredLink: AXUIElement?
        var fallbackMatch: AXUIElement?
        traverseAntigravityBFS(root: sidebar, maxDepth: maxDepth, maxVisited: 16_000) { el in
            guard let urlString = axURLStringAttribute(el),
                  antigravityConversationLinkMatches(urlString: urlString, conversationId: conversationId) else {
                return false
            }
            let role = axStringAttribute(el, kAXRoleAttribute as CFString) ?? ""
            if role == "AXLink" {
                preferredLink = el
                return true
            }
            if fallbackMatch == nil {
                fallbackMatch = el
            }
            return false
        }
        return preferredLink ?? fallbackMatch
    }

    private static func collectAntigravitySidebarTitles(in sidebar: AXUIElement) -> [String: String] {
        var titles: [String: String] = [:]
        traverseAntigravityBFS(root: sidebar, maxDepth: 24, maxVisited: 16_000) { el in
            let role = axStringAttribute(el, kAXRoleAttribute as CFString) ?? ""
            guard role == "AXLink",
                  let urlString = axURLStringAttribute(el),
                  let conversationId = extractAntigravityConversationId(from: urlString) else {
                return false
            }
            if let title = axStringAttribute(el, kAXDescriptionAttribute as CFString)
                ?? axStringAttribute(el, kAXTitleAttribute as CFString),
               !title.isEmpty {
                titles[conversationId.lowercased()] = title
            }
            return false
        }
        return titles
    }

    private static func traverseAntigravityBFS(
        root: AXUIElement,
        maxDepth: Int,
        maxVisited: Int,
        shouldDescend: ((AXUIElement) -> Bool)? = nil,
        visitor: (AXUIElement) -> Bool
    ) {
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var head = 0
        var visited = 0
        while head < queue.count, visited < maxVisited {
            let (el, depth) = queue[head]
            head += 1
            visited += 1
            if visitor(el) { return }
            guard depth < maxDepth else { continue }
            if let shouldDescend, !shouldDescend(el) { continue }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children {
                    queue.append((child, depth + 1))
                }
            }
        }
    }

    private static func axURLStringAttribute(_ el: AXUIElement) -> String? {
        var urlRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXURLAttribute as CFString, &urlRef) == .success else {
            return nil
        }
        if let url = urlRef as? URL {
            return url.absoluteString
        }
        if let s = urlRef as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    private static func axStringAttribute(_ el: AXUIElement, _ attr: CFString) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr, &ref) == .success,
              let s = ref as? String else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func axBoolAttribute(_ el: AXUIElement, _ attr: CFString) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr, &ref) == .success else { return nil }
        if let value = ref as? Bool { return value }
        return (ref as? NSNumber)?.boolValue
    }

    private static func hasAccessibilityPermission(prompt: Bool) -> Bool {
        let options = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt
        ] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
}

extension Notification.Name {
    static let codeIslandAntigravityTitlesObserved = Notification.Name("CodeIslandAntigravityTitlesObserved")
}
