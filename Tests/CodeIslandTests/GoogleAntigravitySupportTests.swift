import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Locks in the wire-level pieces of Google Antigravity support (#215). Google
/// Antigravity is a Gemini-based IDE/CLI and a SEPARATE product from the existing
/// "antigravity" source (a Claude-Code fork reading .antigravity/settings.json).
/// These assertions guard the parts that don't need a live Antigravity install:
/// source recognition + aliasing (must NOT collide with the fork), the new
/// `.antigravityNamed` HookFormat, the Claude-style PascalCase event list, and the
/// named-config wrapper the installer writes to ~/.gemini/config/hooks.json.
final class GoogleAntigravitySupportTests: XCTestCase {

    // MARK: - Source recognition / aliasing (no collision with the Claude fork)

    func testGoogleAntigravityIsRecognizedAsSupportedSource() {
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("google-antigravity"), "google-antigravity")
    }

    func testGoogleAntigravityAliasesNormalizeToGoogleAntigravity() {
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("googleantigravity"), "google-antigravity")
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("google antigravity"), "google-antigravity")
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("antigravity-ide"), "google-antigravity")
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("antigravity-cli"), "google-antigravity")
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("agy"), "google-antigravity")
        // Prefix-match path: any future "google-antigravity-*" sub-brand folds in.
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("google-antigravity-pro"), "google-antigravity")
    }

    func testExistingAntigravityForkAliasesStayPointedAtTheFork() {
        // CRITICAL: retargeting these would break existing AntiGravity-fork users.
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("antigravity"), "antigravity")
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("ag"), "antigravity")
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("anti-gravity"), "antigravity")
        // A bare "antigravity-something" still resolves to the fork, NOT Google's.
        XCTAssertEqual(SessionSnapshot.normalizedSupportedSource("antigravity-pro"), "antigravity")
    }

    func testGoogleAntigravityDisplayLabel() {
        var snapshot = SessionSnapshot()
        snapshot.source = "google-antigravity"
        XCTAssertEqual(snapshot.sourceLabel, "Google Antigravity")
    }

    // MARK: - EventNormalizer (Antigravity uses Claude-style PascalCase)

    func testAntigravityEventNamesPassThroughNormalizerUnchanged() {
        // Antigravity hooks.json uses PreToolUse/PostToolUse/Stop — already internal
        // names — so they must survive normalize() verbatim (NOT the Gemini
        // Before/After mapping, which targets settings.json, not hooks.json).
        XCTAssertEqual(EventNormalizer.normalize("PreToolUse"), "PreToolUse")
        XCTAssertEqual(EventNormalizer.normalize("PostToolUse"), "PostToolUse")
        XCTAssertEqual(EventNormalizer.normalize("Stop"), "Stop")
    }

    func testBeforeToolNormalizesToPermissionRequest() {
        XCTAssertEqual(EventNormalizer.normalize("BeforeTool"), "PermissionRequest")
    }

    // MARK: - HookFormat round-trip

    func testHookFormatAntigravityNamedRoundTripsThroughStorageValue() {
        XCTAssertEqual(HookFormat.antigravityNamed.storageValue, "antigravityNamed")
        XCTAssertEqual(HookFormat(storageValue: "antigravityNamed"), .antigravityNamed)
        XCTAssertEqual(HookFormat(storageValue: "antigravitynamed"), .antigravityNamed) // case-insensitive
    }

    // MARK: - Default events

    func testAntigravityDefaultEventsAreClaudeStylePascalCase() {
        let names = ConfigInstaller.defaultEvents(for: .antigravityNamed).map { $0.0 }
        XCTAssertEqual(names, ["PreInvocation", "PostToolUse", "Stop"])
    }

    // MARK: - Named-config writer (~/.gemini/config/hooks.json shape)

    func testAntigravityNamedWriterEmitsNamedConfigWrapperWithEventFlag() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let configPath = tempDir.appendingPathComponent("hooks.json").path
        let cli = CLIConfig(
            name: "Google Antigravity",
            source: "google-antigravity",
            configPath: configPath,
            configKey: "codeisland",
            format: .antigravityNamed,
            events: ConfigInstaller.defaultEvents(for: .antigravityNamed)
        )

        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))

        let data = try XCTUnwrap(fm.contents(atPath: configPath))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        // Outer object MUST be keyed by the named-config wrapper "codeisland"
        // (NOT a bare "hooks" key — Antigravity would not recognize that).
        let wrapper = try XCTUnwrap(root["codeisland"] as? [String: Any])
        XCTAssertNil(root["hooks"], "Antigravity must NOT use the bare hooks root key")

        // Tool events nest {matcher, hooks:[{type,command,timeout}]}; model events
        // (Stop / Pre|PostInvocation) are a DIRECT handler list. Antigravity
        // silently ignores a model event wrapped in `hooks`, which is how every
        // session ended up stuck on "thinking" — Stop never fired (#297).
        XCTAssertNil(wrapper["PreToolUse"], "Antigravity must not install PreToolUse")
        for event in ["PostToolUse"] {
            let entries = try XCTUnwrap(wrapper[event] as? [[String: Any]], "missing event \(event)")
            let entry = try XCTUnwrap(entries.first)
            XCTAssertEqual(entry["matcher"] as? String, "*")
            let hookList = try XCTUnwrap(entry["hooks"] as? [[String: Any]])
            let hook = try XCTUnwrap(hookList.first)
            XCTAssertEqual(hook["type"] as? String, "command")
            XCTAssertNotNil(hook["timeout"])
            let command = try XCTUnwrap(hook["command"] as? String)
            // stdin lacks hook_event_name, so the command MUST carry --event.
            XCTAssertTrue(command.contains("codeisland-bridge --source google-antigravity"))
            XCTAssertTrue(command.contains("--event \(event)"))
        }

        for modelEvent in ["PreInvocation", "Stop"] {
            let entries = try XCTUnwrap(wrapper[modelEvent] as? [[String: Any]], "missing event \(modelEvent)")
            let entry = try XCTUnwrap(entries.first)
            XCTAssertNil(entry["hooks"], "\(modelEvent) takes a direct handler, not a hooks array")
            XCTAssertNil(entry["matcher"], "\(modelEvent) ignores matcher; we must not emit one")
            XCTAssertEqual(entry["type"] as? String, "command")
            XCTAssertNotNil(entry["timeout"])
            let command = try XCTUnwrap(entry["command"] as? String)
            XCTAssertTrue(command.contains("codeisland-bridge --source google-antigravity"))
            XCTAssertTrue(command.contains("--event \(modelEvent)"))
        }
    }

    func testLegacyThreeEventAntigravityInstallTriggersPreInvocationUpgrade() throws {
        let cmd = "\(NSHomeDirectory())/.codeisland/codeisland-bridge --source google-antigravity"
        let legacyThreeEvent: [String: Any] = [
            "PreToolUse": [["matcher": "*", "hooks": [["type": "command", "command": "\(cmd) --event PreToolUse", "timeout": 30]]]],
            "PostToolUse": [["matcher": "*", "hooks": [["type": "command", "command": "\(cmd) --event PostToolUse", "timeout": 5]]]],
            "Stop": [["type": "command", "command": "\(cmd) --event Stop", "timeout": 5]],
        ]
        XCTAssertTrue(ConfigInstaller.needsAntigravityPreInvocationUpgrade(legacyThreeEvent))

        var upgraded = legacyThreeEvent
        upgraded["PreInvocation"] = [["type": "command", "command": "\(cmd) --event PreInvocation", "timeout": 5]]
        XCTAssertFalse(ConfigInstaller.needsAntigravityPreInvocationUpgrade(upgraded))
    }

    /// A config written before #297 (Stop wrapped in a `hooks` array) must read
    /// as "needs repair" so verifyAndRepair rewrites it — `containsOurHook`
    /// accepts both shapes, so without the shape check it looked healthy forever.
    func testLegacyNestedStopEntryIsReportedAsNeedingRepair() throws {
        let legacy: [String: Any] = [
            "Stop": [[
                "hooks": [[
                    "type": "command",
                    "command": "\(NSHomeDirectory())/.codeisland/codeisland-bridge --source google-antigravity --event Stop",
                    "timeout": 5,
                ]],
            ]],
        ]
        XCTAssertTrue(ConfigInstaller.hasNestedAntigravityModelEvent(legacy))

        let fixed: [String: Any] = [
            "Stop": [[
                "type": "command",
                "command": "\(NSHomeDirectory())/.codeisland/codeisland-bridge --source google-antigravity --event Stop",
                "timeout": 5,
            ]],
        ]
        XCTAssertFalse(ConfigInstaller.hasNestedAntigravityModelEvent(fixed))
    }

    // MARK: - PreToolUse is observed, never held for an island card (#339)

    /// Antigravity ignores a hook's `allow` (it prompts natively anyway) and
    /// runs PreToolUse for every tool, so an island card here only stacked a
    /// second, useless approval in front of each call.
    func testGoogleAntigravityPreToolUseRoutesAsActivityNotPermission() async throws {
        let event = try makeAgyEvent(["hook_event_name": "PreToolUse", "_source": "google-antigravity"])
        let kind = await MainActor.run { HookServer.routeKind(for: event) }
        XCTAssertEqual(kind, .event)
    }

    func testGeminiTaggedPreToolUseFromAgyRoutesAsActivityNotPermission() async throws {
        // agy reading hooks wired with --source gemini names the event
        // PreToolUse on stdin; Gemini CLI itself never does.
        let event = try makeAgyEvent(["hook_event_name": "PreToolUse", "_source": "gemini"])
        let kind = await MainActor.run { HookServer.routeKind(for: event) }
        XCTAssertEqual(kind, .event)
    }

    func testGeminiCLIBeforeToolStillRoutesToPermission() async throws {
        let payload: [String: Any] = [
            "hook_event_name": "BeforeTool",
            "session_id": "gemini-cli-sess",
            "_source": "gemini",
            "tool_name": "run_shell_command",
        ]
        let event = try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
        let kind = await MainActor.run { HookServer.routeKind(for: event) }
        XCTAssertEqual(kind, .permission, "Gemini CLI's own approval hook keeps its card")
    }

    /// The whole Antigravity tool round trip leaves nothing to click: the call
    /// shows as running, and whatever the user answers in Antigravity, the next
    /// tool/model event moves the session on by itself.
    @MainActor
    func testAntigravityToolCallShowsRunningWithoutACardAndClearsOnTheNextEvent() throws {
        let appState = AppState()
        let sessionId = "agy-conv-339"

        appState.handleEvent(try makeAgyEvent([
            "hook_event_name": "PreToolUse",
            "_source": "google-antigravity",
            "conversationId": sessionId,
            "session_id": sessionId,
        ]))
        XCTAssertTrue(appState.permissionQueue.isEmpty, "no approval card for Antigravity")
        XCTAssertEqual(appState.surface, .collapsed)
        XCTAssertEqual(appState.sessions[sessionId]?.status, .running)
        XCTAssertEqual(appState.sessions[sessionId]?.currentTool, "run_command")
        XCTAssertEqual(appState.sessions[sessionId]?.toolDescription, "npm test")

        // Approved in Antigravity → the tool ran → PostToolUse.
        appState.handleEvent(try makeAgyEvent([
            "hook_event_name": "PostToolUse",
            "_source": "google-antigravity",
            "session_id": sessionId,
        ]))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .processing)
        XCTAssertNil(appState.sessions[sessionId]?.currentTool)

        // A call denied in Antigravity never reaches PostToolUse; the turn's
        // Stop settles the session instead of leaving it on the tool.
        appState.handleEvent(try makeAgyEvent([
            "hook_event_name": "PreToolUse",
            "_source": "google-antigravity",
            "session_id": sessionId,
        ]))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .running)
        let stop: [String: Any] = [
            "hook_event_name": "Stop",
            "_source": "google-antigravity",
            "session_id": sessionId,
            "fullyIdle": true,
        ]
        appState.handleEvent(try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: stop))))
        XCTAssertEqual(appState.sessions[sessionId]?.status, .idle)
        XCTAssertNil(appState.sessions[sessionId]?.currentTool)
        XCTAssertTrue(appState.permissionQueue.isEmpty)
    }

    func testAntigravityInstallerStripsLegacyPreToolUseOnUpgrade() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let configPath = tempDir.appendingPathComponent("hooks.json").path
        let cmd = "\(NSHomeDirectory())/.codeisland/codeisland-bridge --source google-antigravity"
        let userPreToolEntry: [String: Any] = [
            "matcher": "run_command",
            "hooks": [["type": "command", "command": "./my-custom-guard.sh"]],
        ]
        let existingRoot: [String: Any] = [
            "codeisland": [
                "PreToolUse": [
                    ["matcher": "*", "hooks": [["type": "command", "command": "\(cmd) --event PreToolUse", "timeout": 30]]],
                    userPreToolEntry,
                ],
                "PostToolUse": [
                    ["matcher": "*", "hooks": [["type": "command", "command": "\(cmd) --event PostToolUse", "timeout": 5]]],
                ],
                "Stop": [
                    ["type": "command", "command": "\(cmd) --event Stop", "timeout": 5],
                ],
            ],
            "custom-hook": [
                "Stop": [["type": "command", "command": "./custom-stop.sh"]],
            ],
        ]
        let initialData = try JSONSerialization.data(withJSONObject: existingRoot, options: [.prettyPrinted, .sortedKeys])
        try initialData.write(to: URL(fileURLWithPath: configPath))

        let initialHooks = try XCTUnwrap(existingRoot["codeisland"] as? [String: Any])
        XCTAssertTrue(ConfigInstaller.hasManagedAntigravityPreToolUse(initialHooks))

        let cli = CLIConfig(
            name: "Google Antigravity",
            source: "google-antigravity",
            configPath: configPath,
            configKey: "codeisland",
            format: .antigravityNamed,
            events: ConfigInstaller.defaultEvents(for: .antigravityNamed)
        )
        XCTAssertTrue(ConfigInstaller.installExternalHooks(cli: cli, fm: fm))

        let updatedData = try XCTUnwrap(fm.contents(atPath: configPath))
        let updatedRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: updatedData) as? [String: Any])
        XCTAssertNotNil(updatedRoot["custom-hook"], "Unrelated top-level hooks must be preserved")

        let wrapper = try XCTUnwrap(updatedRoot["codeisland"] as? [String: Any])
        XCTAssertFalse(ConfigInstaller.hasManagedAntigravityPreToolUse(wrapper))
        XCTAssertNotNil(wrapper["PreInvocation"])
        XCTAssertNotNil(wrapper["PostToolUse"])
        XCTAssertNotNil(wrapper["Stop"])

        let remainingPreTool = try XCTUnwrap(wrapper["PreToolUse"] as? [[String: Any]])
        XCTAssertEqual(remainingPreTool.count, 1)
        XCTAssertEqual(remainingPreTool.first?["matcher"] as? String, "run_command")
    }

    // MARK: - Bridge stdout (the real binary, never the user's live socket)

    /// Antigravity denies the tool call when PreToolUse prints no decision, so
    /// the answer must be on stdout even when CodeIsland is not running.
    func testBridgeAnswersAskEvenWhenTheIslandIsNotRunning() throws {
        let bridge = try bridgeBinary()
        let socketPath = NSTemporaryDirectory() + "no-island-\(UUID().uuidString).sock"
        let result = try runBridge(bridge, args: ["--source", "google-antigravity", "--event", "PreToolUse"],
                                   env: ["CODEISLAND_SOCKET_PATH": socketPath])
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.stdout, #"{"decision":"ask"}"#)

        let skipped = try runBridge(bridge, args: ["--source", "google-antigravity", "--event", "PreToolUse"],
                                    env: ["CODEISLAND_SOCKET_PATH": socketPath, "CODEISLAND_SKIP": "1"])
        XCTAssertEqual(skipped.stdout, #"{"decision":"ask"}"#, "CODEISLAND_SKIP must not refuse tools")

        let post = try runBridge(bridge, args: ["--source", "google-antigravity", "--event", "PostToolUse"],
                                 env: ["CODEISLAND_SOCKET_PATH": socketPath])
        XCTAssertEqual(post.stdout, "", "only PreToolUse owes Antigravity a decision")
    }

    /// With the island up, the event is still forwarded (so the notch shows the
    /// tool) but the bridge neither waits for a decision nor relays one: an
    /// island `allow` would be ignored by Antigravity anyway.
    func testBridgeForwardsWithoutWaitingOrRelayingAnIslandDecision() throws {
        let bridge = try bridgeBinary()
        let allow = Data(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#.utf8)
        let server = try XCTUnwrap(OneShotUnixServer(reply: allow))

        let result = try runBridge(bridge, args: ["--source", "google-antigravity", "--event", "PreToolUse"],
                                   env: ["CODEISLAND_SOCKET_PATH": server.path])
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.stdout, #"{"decision":"ask"}"#)

        XCTAssertTrue(server.waitUntilServed(timeout: 5))
        let forwarded = try XCTUnwrap(
            JSONSerialization.jsonObject(with: server.received) as? [String: Any]
        )
        XCTAssertEqual(forwarded["hook_event_name"] as? String, "PreToolUse")
        XCTAssertEqual(forwarded["session_id"] as? String, "agy-conv-bridge")
        XCTAssertEqual(forwarded["_source"] as? String, "google-antigravity")
    }

    func testAgyToolCallParsing() throws {
        let payload: [String: Any] = [
            "hook_event_name": "PreToolUse",
            "conversationId": "3ff64dc8-11bd-4f7e-9a97-495badd58069",
            "_source": "gemini",
            "toolCall": [
                "name": "run_command",
                "args": [
                    "CommandLine": "ls -la"
                ]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let event = try XCTUnwrap(HookEvent(from: data))

        XCTAssertEqual(event.toolName, "run_command")
        XCTAssertEqual(event.toolInput?["CommandLine"] as? String, "ls -la")
        XCTAssertEqual(event.toolDescription, "ls -la")
    }

    // MARK: - Antigravity Sidebar Conversation Jump

    func testAntigravityConversationLinkMatching() {
        let targetId = "fd4eacbc-ff3f-4aef-9cbb-b292332c694d"
        XCTAssertTrue(
            TerminalActivator.antigravityConversationLinkMatches(
                urlString: "https://127.0.0.1:50756/c/\(targetId)",
                conversationId: targetId
            )
        )
        XCTAssertTrue(
            TerminalActivator.antigravityConversationLinkMatches(
                urlString: "https://127.0.0.1:50756/c/\(targetId.uppercased())?tab=chat",
                conversationId: targetId
            )
        )
        XCTAssertFalse(
            TerminalActivator.antigravityConversationLinkMatches(
                urlString: "https://127.0.0.1:50756/?project=\(targetId)",
                conversationId: targetId
            )
        )
        XCTAssertFalse(
            TerminalActivator.antigravityConversationLinkMatches(
                urlString: "https://127.0.0.1:50756/c/\(targetId)-extra",
                conversationId: targetId
            )
        )
        XCTAssertFalse(
            TerminalActivator.antigravityConversationLinkMatches(
                urlString: "https://127.0.0.1:50756/customizations",
                conversationId: targetId
            )
        )
        XCTAssertEqual(
            TerminalActivator.extractAntigravityConversationId(
                from: "https://127.0.0.1:50756/c/\(targetId)?project=abc"
            ),
            targetId
        )
        XCTAssertNil(
            TerminalActivator.extractAntigravityConversationId(
                from: "https://127.0.0.1:50756/?project=\(targetId)"
            )
        )
    }

    func testAntigravityCandidateConversationIDsPreferSelfThenParent() {
        var snapshot = SessionSnapshot()
        snapshot.cwd = "/tmp/project"
        snapshot.source = "google-antigravity"
        snapshot.providerSessionId = "child-uuid-1"
        snapshot.parentSessionId = "parent-uuid-0"

        let ids = TerminalActivator.antigravityCandidateConversationIDs(
            session: snapshot,
            sessionId: "antigravity:child-uuid-1"
        )
        XCTAssertEqual(ids, ["child-uuid-1", "parent-uuid-0"])
    }

    func testPrioritizedAntigravityCollapsedGroupNamesPutsPreferredFirstAndKeepsAutomationGroups() {
        let groups = ["Projects", "项目", "job", "pipeline_v2", "大厂简历", "JOB"]
        let ordered = TerminalActivator.prioritizedAntigravityCollapsedGroupNames(
            groups,
            preferredProjectName: "大厂简历"
        )
        XCTAssertEqual(ordered, ["大厂简历", "job", "pipeline_v2"])
    }

    @MainActor
    func testUtilityHelperSessionDetection() {
        var commitGen = SessionSnapshot()
        commitGen.source = "google-antigravity"
        commitGen.lastUserPrompt = """
        Generate a commit message for the following file changes, which are likely relevant to this conversation.
        Your tools are disabled. You cannot read files, write files, run commands.
        """
        XCTAssertTrue(AppState.isUtilityHelperSession(commitGen))

        var normalChat = SessionSnapshot()
        normalChat.source = "google-antigravity"
        normalChat.lastUserPrompt = "帮我写一个 commit message 顺便跑一下测试"
        XCTAssertFalse(AppState.isUtilityHelperSession(normalChat))
    }

    func testAntigravitySidebarToggleActionNeverTogglesAlreadyOpenSidebar() {
        XCTAssertEqual(
            TerminalActivator.antigravitySidebarToggleAction(isExpanded: true),
            .waitForHydration
        )
        XCTAssertEqual(
            TerminalActivator.antigravitySidebarToggleAction(isExpanded: false),
            .expandThenRestore
        )
        XCTAssertEqual(
            TerminalActivator.antigravitySidebarToggleAction(isExpanded: nil),
            .skip
        )
    }

    func testAntigravityQuickOpenQueryUsesSessionTitleThenAnnotationFallback() throws {
        let dir = NSTemporaryDirectory() + "agy-ann-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let convId = "conv-annotation-1"
        try #"title:"2027届校招全域情报巡检""#.write(
            toFile: (dir as NSString).appendingPathComponent("\(convId).pbtxt"),
            atomically: true,
            encoding: .utf8
        )

        var titled = SessionSnapshot()
        titled.source = "google-antigravity"
        titled.sessionTitle = "  Continue Optimization  "
        titled.providerSessionId = convId
        XCTAssertEqual(
            TerminalActivator.antigravityQuickOpenQuery(for: titled, sessionId: convId, annotationsDir: dir),
            "Continue Optimization"
        )

        var untitled = SessionSnapshot()
        untitled.source = "google-antigravity"
        untitled.providerSessionId = convId
        XCTAssertEqual(
            TerminalActivator.antigravityQuickOpenQuery(for: untitled, sessionId: convId, annotationsDir: dir),
            "2027届校招全域情报巡检"
        )

        var missing = SessionSnapshot()
        missing.source = "google-antigravity"
        missing.providerSessionId = "unknown-id"
        XCTAssertNil(
            TerminalActivator.antigravityQuickOpenQuery(for: missing, sessionId: "unknown-id", annotationsDir: dir)
        )
    }

    func testAntigravityWindowTitleMatchesExactAndTruncatedTitles() {
        XCTAssertTrue(
            TerminalActivator.antigravityWindowTitleMatches(
                windowTitle: "Continue Optimization - Orim Island - Antigravity",
                query: "Continue Optimization"
            )
        )
        XCTAssertTrue(
            TerminalActivator.antigravityWindowTitleMatches(
                windowTitle: "Mobile Interface Redesign...",
                query: "Mobile Interface Redesign Suggestion"
            )
        )
        XCTAssertFalse(
            TerminalActivator.antigravityWindowTitleMatches(
                windowTitle: "Antigravity",
                query: "Continue Optimization"
            )
        )
        XCTAssertFalse(
            TerminalActivator.antigravityWindowTitleMatches(
                windowTitle: "Continue Optimization - Orim Island",
                query: "Mobile Interface Redesign Suggestion"
            )
        )
    }

    func testAntigravitySearchResultScorePrefersExactTitleAndProject() {
        let exact = TerminalActivator.antigravitySearchResultScore(
            itemText: "Quant Commit Check 量化模型研究 /quant-commit-check",
            primaryTitle: "Quant Commit Check",
            query: "Quant Commit Check",
            preferredProjectName: "量化模型研究"
        )
        let longer = TerminalActivator.antigravitySearchResultScore(
            itemText: "Quant Commit Check Audit Meaning 量化模型研究",
            primaryTitle: "Quant Commit Check Audit Meaning",
            query: "Quant Commit Check",
            preferredProjectName: "量化模型研究"
        )
        let otherProject = TerminalActivator.antigravitySearchResultScore(
            itemText: "Quant Commit Check Other Project",
            primaryTitle: "Quant Commit Check",
            query: "Quant Commit Check",
            preferredProjectName: "量化模型研究"
        )
        let showMore = TerminalActivator.antigravitySearchResultScore(
            itemText: "Show 561 more...",
            primaryTitle: nil,
            query: "show",
            preferredProjectName: nil
        )
        XCTAssertGreaterThan(exact, longer)
        XCTAssertGreaterThan(exact, otherProject)
        XCTAssertEqual(showMore, 0)
    }

    func testAntigravitySearchResultScoreMatchesTruncatedTitles() {
        let truncatedAscii = TerminalActivator.antigravitySearchResultScore(
            itemText: "Mobile Interface Redesign... Other Project",
            primaryTitle: "Mobile Interface Redesign...",
            query: "Mobile Interface Redesign Suggestion",
            preferredProjectName: "Orim Island"
        )
        let truncatedUnicodeWithProject = TerminalActivator.antigravitySearchResultScore(
            itemText: "Mobile Interface Redesign… Orim Island",
            primaryTitle: "Mobile Interface Redesign…",
            query: "Mobile Interface Redesign Suggestion",
            preferredProjectName: "Orim Island"
        )
        let truncatedItemOnly = TerminalActivator.antigravitySearchResultScore(
            itemText: "Mobile Interface Redesign... Orim Island 2m",
            primaryTitle: nil,
            query: "Mobile Interface Redesign Suggestion",
            preferredProjectName: "Orim Island"
        )
        let tooShortPrefix = TerminalActivator.antigravitySearchResultScore(
            itemText: "Fix... Orim Island",
            primaryTitle: "Fix...",
            query: "Fix Antigravity jump reliability",
            preferredProjectName: "Orim Island"
        )
        let showMore = TerminalActivator.antigravitySearchResultScore(
            itemText: "Show 5 more...",
            primaryTitle: "Show 5 more...",
            query: "Show 5 more conversations",
            preferredProjectName: nil
        )
        XCTAssertEqual(truncatedAscii, 90)
        XCTAssertEqual(truncatedUnicodeWithProject, 110)
        XCTAssertEqual(truncatedItemOnly, 85)
        XCTAssertEqual(tooShortPrefix, 0)
        XCTAssertEqual(showMore, 0)
    }

    @MainActor
    func testAntigravityPreInvocationSetsProcessingCapturesMetadataAndSkipsSharedDaemonPid() throws {
        let state = AppState()
        let event = try makeAgyEvent([
            "hook_event_name": "PreInvocation",
            "_source": "google-antigravity",
            "session_id": "agy-conv-pre",
            "_term_bundle": "com.google.antigravity",
            "_ppid": 999_999,
            "invocationNum": 1,
            "lastUserInput": "项目密码查询",
            "modelName": "gemini-4-carbon-medium",
            "cwd": "/tmp/agy-project",
        ])

        state.handleEvent(event)

        let session = try XCTUnwrap(state.sessions["agy-conv-pre"])
        XCTAssertEqual(session.status, .processing)
        XCTAssertEqual(session.lastUserPrompt, "项目密码查询")
        XCTAssertEqual(session.model, "gemini-4-carbon-medium")
        XCTAssertTrue(AppState.usesNativeAppHostLifecycle(session: session))
        XCTAssertNil(session.cliPid, "Antigravity Desktop must not bind shared language_server pid")

        var cliSession = SessionSnapshot()
        cliSession.source = "google-antigravity"
        cliSession.termBundleId = "com.googlecode.iterm2"
        XCTAssertFalse(AppState.usesNativeAppHostLifecycle(session: cliSession))

        let autoModelEvent = try makeAgyEvent([
            "hook_event_name": "PreInvocation",
            "_source": "google-antigravity",
            "session_id": "agy-conv-pre",
            "_term_bundle": "com.google.antigravity",
            "modelName": "auto",
        ])
        state.handleEvent(autoModelEvent)
        XCTAssertEqual(state.sessions["agy-conv-pre"]?.model, "gemini-4-carbon-medium")
    }

    @MainActor
    func testEffectiveUnmonitoredActivityDateUsesTranscriptMtimeAfterSilenceThreshold() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let transcript = tempDir.appendingPathComponent("transcript_full.jsonl")
        try Data("{}".utf8).write(to: transcript)
        let now = Date()
        let recentMtime = now.addingTimeInterval(-30)
        try fm.setAttributes([.modificationDate: recentMtime], ofItemAtPath: transcript.path)

        var session = SessionSnapshot()
        session.source = "google-antigravity"
        session.transcriptPath = transcript.path
        session.lastActivity = now.addingTimeInterval(-320)

        let effective = AppState.effectiveUnmonitoredActivityDate(for: session, now: now, fileManager: fm)
        XCTAssertEqual(effective.timeIntervalSince1970, recentMtime.timeIntervalSince1970, accuracy: 0.5)
    }

    @MainActor
    func testAntigravityIdeUsesIDEWindowActivationAndNativeLifecycle() {
        var hubSession = SessionSnapshot()
        hubSession.source = "google-antigravity"
        hubSession.termBundleId = "com.google.antigravity"
        XCTAssertTrue(TerminalActivator.shouldUseAntigravityHubActivation(session: hubSession))

        var legacyHubSession = SessionSnapshot()
        legacyHubSession.source = "google-antigravity"
        legacyHubSession.termBundleId = nil
        XCTAssertTrue(TerminalActivator.shouldUseAntigravityHubActivation(session: legacyHubSession))

        var ideSession = SessionSnapshot()
        ideSession.source = "google-antigravity"
        ideSession.termBundleId = "com.google.antigravity-ide"
        XCTAssertFalse(TerminalActivator.shouldUseAntigravityHubActivation(session: ideSession))
        XCTAssertTrue(ideSession.isNativeAppMode)
        XCTAssertFalse(ideSession.isIDETerminal)
        XCTAssertEqual(ideSession.sourceLabel, "Antigravity IDE")
        XCTAssertTrue(AppState.usesNativeAppHostLifecycle(session: ideSession))

        var cliSession = SessionSnapshot()
        cliSession.source = "google-antigravity"
        cliSession.termBundleId = "com.mitchellh.ghostty"
        XCTAssertFalse(TerminalActivator.shouldUseAntigravityHubActivation(session: cliSession))
    }

    @MainActor
    func testAntigravityStopWithFullyIdleFalseKeepsRunningWithoutCompletion() throws {
        let appState = AppState()
        let sid = "agy-bg-task"

        appState.handleEvent(try makeAgyEvent([
            "hook_event_name": "PreInvocation",
            "_source": "google-antigravity",
            "session_id": sid,
            "invocationNum": 1,
            "lastUserInput": "Run background build",
        ]))
        XCTAssertEqual(appState.sessions[sid]?.status, .processing)

        // Model yields while a background task is still running -> stay running, no unread/completion.
        appState.handleEvent(try makeAgyEvent([
            "hook_event_name": "Stop",
            "_source": "google-antigravity",
            "session_id": sid,
            "fullyIdle": false,
            "terminationReason": "NO_TOOL_CALL",
        ]))
        XCTAssertEqual(appState.sessions[sid]?.status, .running)
        XCTAssertEqual(appState.sessions[sid]?.currentTool, "BackgroundTask")
        XCTAssertFalse(appState.isSessionUnread(sid))

        // Continuation still active even if fullyIdle is true -> stay running, no premature chime/unread.
        appState.handleEvent(try makeAgyEvent([
            "hook_event_name": "Stop",
            "_source": "google-antigravity",
            "session_id": sid,
            "fullyIdle": true,
            "continuationActive": true,
            "terminationReason": "NO_TOOL_CALL",
        ]))
        XCTAssertEqual(appState.sessions[sid]?.status, .running)
        XCTAssertEqual(appState.sessions[sid]?.currentTool, "BackgroundTask")
        XCTAssertFalse(appState.isSessionUnread(sid))

        // Final Stop with fullyIdle: true & continuationActive: false -> transitions to idle and marks unread completion.
        appState.handleEvent(try makeAgyEvent([
            "hook_event_name": "Stop",
            "_source": "google-antigravity",
            "session_id": sid,
            "fullyIdle": true,
            "continuationActive": false,
            "terminationReason": "NO_TOOL_CALL",
            "last_assistant_message": "Build complete",
        ]))
        XCTAssertEqual(appState.sessions[sid]?.status, .idle)
        XCTAssertNil(appState.sessions[sid]?.currentTool)
        XCTAssertTrue(appState.isSessionUnread(sid))

        // User-canceled turn with fullyIdle: false must still settle as idle + interrupted.
        let sidCanceled = "agy-bg-canceled"
        appState.handleEvent(try makeAgyEvent([
            "hook_event_name": "PreInvocation",
            "_source": "google-antigravity",
            "session_id": sidCanceled,
            "invocationNum": 1,
        ]))
        appState.handleEvent(try makeAgyEvent([
            "hook_event_name": "Stop",
            "_source": "google-antigravity",
            "session_id": sidCanceled,
            "fullyIdle": false,
            "terminationReason": "USER_CANCELED",
        ]))
        XCTAssertEqual(appState.sessions[sidCanceled]?.status, .idle)
        XCTAssertTrue(appState.sessions[sidCanceled]?.interrupted == true)
    }

    // MARK: - Helpers

    private func makeAgyEvent(_ overrides: [String: Any]) throws -> HookEvent {
        var payload: [String: Any] = [
            "conversationId": "agy-conv",
            "session_id": "agy-conv",
            "stepIdx": 4,
            "toolCall": ["name": "run_command", "args": ["CommandLine": "npm test"]],
        ]
        payload.merge(overrides) { _, new in new }
        return try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
    }

    private func bridgeBinary() throws -> URL {
        let url = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("codeisland-bridge")
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            throw XCTSkip("codeisland-bridge not built next to the test bundle")
        }
        return url
    }

    private func runBridge(
        _ bridge: URL,
        args: [String],
        env: [String: String]
    ) throws -> (status: Int32, stdout: String) {
        let process = Process()
        process.executableURL = bridge
        process.arguments = args
        // The bridge's debug log goes to a temp file, not the shared
        // /tmp/codeisland-bridge.log the user's real hooks write.
        let log = NSTemporaryDirectory() + "codeisland-bridge-test-\(getpid()).log"
        addTeardownBlock { try? FileManager.default.removeItem(atPath: log) }
        process.environment = env.merging([
            "PATH": "/usr/bin:/bin",
            "CODEISLAND_BRIDGE_LOG": log,
        ]) { current, _ in current }
        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        let payload: [String: Any] = [
            "conversationId": "agy-conv-bridge",
            "stepIdx": 1,
            "toolCall": ["name": "run_command", "args": ["CommandLine": "npm test"]],
        ]
        stdin.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: payload))
        try stdin.fileHandleForWriting.close()
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }
}

/// Minimal Unix-socket stand-in for HookServer: accepts one bridge connection,
/// reads the event to EOF, answers with `reply`, closes.
final class OneShotUnixServer {
    let path: String
    private let served = DispatchSemaphore(value: 0)
    private let request = ReceivedRequest()
    /// What the client sent; read it after `waitUntilServed`.
    var received: Data { request.data }

    /// Filled by the accept thread, which must not hold the server: a client
    /// that never connected kept it alive, and its socket file stayed in /tmp.
    private final class ReceivedRequest: @unchecked Sendable {
        var data = Data()
    }

    /// How long the accept thread waits for a client before giving up.
    private static let acceptTimeoutMilliseconds: Int32 = 15_000

    init?(reply: Data) {
        // sun_path is 104 bytes; NSTemporaryDirectory() can be too long for it.
        path = "/tmp/ci-bridge-\(UUID().uuidString.prefix(8)).sock"
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { return nil }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path.0) { ptr in
            path.withCString { _ = strcpy(ptr, $0) }
        }
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(listener, 1) == 0 else {
            close(listener)
            return nil
        }
        // The thread owns the listener and closes it: closing it from deinit
        // would not wake a blocked accept, and its number could be reused.
        DispatchQueue.global().async { [request, served] in
            defer { close(listener) }
            var pending = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            let client = poll(&pending, 1, Self.acceptTimeoutMilliseconds) > 0
                ? accept(listener, nil, nil)
                : -1
            if client >= 0 {
                var buffer = [UInt8](repeating: 0, count: 4096)
                var data = Data()
                while true {
                    let n = read(client, &buffer, buffer.count)
                    if n <= 0 { break }
                    data.append(contentsOf: buffer[..<n])
                }
                request.data = data
                _ = reply.withUnsafeBytes { write(client, $0.baseAddress, reply.count) }
                close(client)
            }
            served.signal()
        }
    }

    func waitUntilServed(timeout: TimeInterval) -> Bool {
        served.wait(timeout: .now() + timeout) == .success
    }

    deinit {
        unlink(path)
    }
}

