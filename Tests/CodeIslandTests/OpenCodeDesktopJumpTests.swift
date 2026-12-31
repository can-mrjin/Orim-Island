import XCTest
@testable import CodeIsland
@testable import CodeIslandCore

final class OpenCodeDesktopJumpTests: XCTestCase {
    private func desktopSession(
        source: String = "opencode",
        bundleId: String? = "ai.opencode.desktop"
    ) -> SessionSnapshot {
        var session = SessionSnapshot()
        session.source = source
        session.termBundleId = bundleId
        return session
    }

    /// A Desktop card at `opencode://session/<id>` opens its own tab instead
    /// of only raising OpenCode's window on whichever session was showing.
    func testDesktopCardLinksToItsOwnSession() {
        XCTAssertEqual(
            TerminalActivator.openCodeDesktopSessionLink(
                for: desktopSession(),
                sessionId: "opencode-ses_d58d00854ffdgpUmt0HMhUnbvt"
            )?.absoluteString,
            "opencode://session/ses_d58d00854ffdgpUmt0HMhUnbvt"
        )
    }

    func testProviderSessionIdAndUnprefixedIdAreAccepted() {
        var session = desktopSession()
        session.providerSessionId = "ses_abc123"
        XCTAssertEqual(
            TerminalActivator.openCodeDesktopSessionLink(for: session)?.absoluteString,
            "opencode://session/ses_abc123"
        )
        XCTAssertEqual(
            TerminalActivator.openCodeDesktopSessionLink(
                for: session, sessionId: "ses_xyz-789.a"
            )?.absoluteString,
            "opencode://session/ses_xyz-789.a"
        )
    }

    func testMaxLengthSessionIdIsAccepted() {
        let rawId = "ses_" + String(repeating: "a", count: 252)
        XCTAssertEqual(rawId.utf8.count, 256)
        XCTAssertEqual(
            TerminalActivator.openCodeDesktopSessionLink(
                for: desktopSession(), sessionId: "opencode-\(rawId)"
            )?.absoluteString,
            "opencode://session/\(rawId)"
        )
    }

    func testNonDesktopSessionsGetNoDeepLink() {
        // OpenCode CLI run inside a terminal keeps its tab-level jump.
        XCTAssertNil(
            TerminalActivator.openCodeDesktopSessionLink(
                for: desktopSession(bundleId: "com.mitchellh.ghostty"),
                sessionId: "opencode-ses_abc123"
            )
        )
        // Missing terminal metadata is not evidence of a Desktop run.
        XCTAssertNil(
            TerminalActivator.openCodeDesktopSessionLink(
                for: desktopSession(bundleId: nil),
                sessionId: "opencode-ses_abc123"
            )
        )
        // Another agent's Desktop app must not receive OpenCode's link.
        var codex = desktopSession(source: "codex", bundleId: "com.openai.codex")
        codex.providerSessionId = "ses_abc123"
        XCTAssertNil(TerminalActivator.openCodeDesktopSessionLink(for: codex))
        // OpenCode's bundle id under a different source is not a Desktop card.
        var mismatch = desktopSession(source: "claude", bundleId: "ai.opencode.desktop")
        mismatch.providerSessionId = "ses_abc123"
        XCTAssertNil(TerminalActivator.openCodeDesktopSessionLink(for: mismatch))
    }

    func testMalformedSessionIdsGetNoDeepLink() {
        let tooLong = "ses_" + String(repeating: "a", count: 253)
        for id in [
            "opencode-",
            "opencode-ses",
            "opencode-not-a-session",
            "opencode-ses_abc/def",
            "opencode-ses_abc?x=1",
            "opencode-ses_abc#frag",
            "opencode-ses_abc..def",
            "opencode-ses_abc def",
            "opencode-ses_abc\u{00E9}",
            "opencode-\(tooLong)",
        ] {
            XCTAssertNil(
                TerminalActivator.openCodeDesktopSessionLink(
                    for: desktopSession(),
                    sessionId: id
                ),
                "should reject \(id)"
            )
        }
    }

    func testInvalidSessionIdFallsBackToValidProviderSessionId() {
        var session = desktopSession()
        session.providerSessionId = "ses_fallback_123"
        XCTAssertEqual(
            TerminalActivator.openCodeDesktopSessionLink(
                for: session,
                sessionId: "opencode-invalid-key"
            )?.absoluteString,
            "opencode://session/ses_fallback_123"
        )
    }

    func testDiscoveryDesktopBundleIdMatchesOnlyNativeDesktopBinary() {
        XCTAssertEqual(
            OpenCodeDiscovery.desktopBundleId(
                forExecutablePath: "/Applications/OpenCode.app/Contents/MacOS/OpenCode",
                source: "opencode"
            ),
            TerminalActivator.openCodeAppBundleId
        )
        XCTAssertNil(
            OpenCodeDiscovery.desktopBundleId(
                forExecutablePath: "/Applications/OpenCode.app/Contents/MacOS/opencode-cli",
                source: "opencode"
            )
        )
        XCTAssertNil(
            OpenCodeDiscovery.desktopBundleId(
                forExecutablePath: "/Users/me/.opencode/bin/opencode",
                source: "opencode"
            )
        )
        XCTAssertNil(
            OpenCodeDiscovery.desktopBundleId(
                forExecutablePath: "/Applications/OpenCode.app/Contents/MacOS/OpenCode",
                source: "mimo"
            )
        )
    }

    func testOpenInDesktopAppDeliversLinkAndSkipsFallbackOnSuccess() {
        let link = URL(string: "opencode://session/ses_ok")!
        let appURL = URL(fileURLWithPath: "/Applications/OpenCode.app")
        var opened: [(URL, URL)] = []
        var unhiddenBundleIds: [String] = []
        var fallbackCalls = 0

        TerminalActivator.openInDesktopApp(
            link,
            bundleId: TerminalActivator.openCodeAppBundleId,
            fallbackCwd: "/tmp/proj",
            generation: 7,
            appURLProvider: { _ in appURL },
            unhideRunningApp: { unhiddenBundleIds.append($0) },
            urlOpener: { url, target, completion in
                opened.append((url, target))
                completion(nil)
            },
            fallbackActivator: { _, _ in fallbackCalls += 1 },
            generationValidator: { $0 == 7 }
        )

        XCTAssertEqual(unhiddenBundleIds, [TerminalActivator.openCodeAppBundleId])
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(opened.first?.0, link)
        XCTAssertEqual(opened.first?.1, appURL)
        XCTAssertEqual(fallbackCalls, 0)
    }

    func testOpenInDesktopAppFallbackRespectsActivationGeneration() {
        let link = URL(string: "opencode://session/ses_err")!
        let appURL = URL(fileURLWithPath: "/Applications/OpenCode.app")
        let error = NSError(domain: "test", code: 1)

        // Current generation: fallback runs.
        let currentFallback = expectation(description: "current generation fallback")
        var fallbackArgs: [(String, String?)] = []
        TerminalActivator.openInDesktopApp(
            link,
            bundleId: TerminalActivator.openCodeAppBundleId,
            fallbackCwd: "/tmp/proj",
            generation: 10,
            appURLProvider: { _ in appURL },
            unhideRunningApp: { _ in },
            urlOpener: { _, _, completion in completion(error) },
            fallbackActivator: { bundleId, cwd in
                fallbackArgs.append((bundleId, cwd))
                currentFallback.fulfill()
            },
            generationValidator: { $0 == 10 }
        )
        wait(for: [currentFallback], timeout: 1.0)
        XCTAssertEqual(fallbackArgs.count, 1)
        XCTAssertEqual(fallbackArgs.first?.0, TerminalActivator.openCodeAppBundleId)
        XCTAssertEqual(fallbackArgs.first?.1, "/tmp/proj")

        // Stale generation: fallback must NOT steal focus back.
        let staleDone = expectation(description: "stale main queue drain")
        var staleFallbackCalls = 0
        TerminalActivator.openInDesktopApp(
            link,
            bundleId: TerminalActivator.openCodeAppBundleId,
            fallbackCwd: "/tmp/proj",
            generation: 10,
            appURLProvider: { _ in appURL },
            unhideRunningApp: { _ in },
            urlOpener: { _, _, completion in completion(error) },
            fallbackActivator: { _, _ in staleFallbackCalls += 1 },
            generationValidator: { $0 == 11 }
        )
        DispatchQueue.main.async { staleDone.fulfill() }
        wait(for: [staleDone], timeout: 1.0)
        XCTAssertEqual(staleFallbackCalls, 0)
    }

    func testOpenInDesktopAppMissingAppURIFallsBackOnlyIfCurrent() {
        let link = URL(string: "opencode://session/ses_missing")!
        var calls = 0

        TerminalActivator.openInDesktopApp(
            link,
            bundleId: TerminalActivator.openCodeAppBundleId,
            fallbackCwd: nil,
            generation: 1,
            appURLProvider: { _ in nil },
            unhideRunningApp: { _ in },
            urlOpener: { _, _, _ in XCTFail("should not open without app URL") },
            fallbackActivator: { _, _ in calls += 1 },
            generationValidator: { $0 == 2 }
        )
        XCTAssertEqual(calls, 0)

        TerminalActivator.openInDesktopApp(
            link,
            bundleId: TerminalActivator.openCodeAppBundleId,
            fallbackCwd: nil,
            generation: 2,
            appURLProvider: { _ in nil },
            unhideRunningApp: { _ in },
            urlOpener: { _, _, _ in XCTFail("should not open without app URL") },
            fallbackActivator: { _, _ in calls += 1 },
            generationValidator: { $0 == 2 }
        )
        XCTAssertEqual(calls, 1)
    }

    func testUnmonitoredOpenCodeDesktopSessionSettlesAfterTimeout() {
        var processing = desktopSession()
        processing.status = .processing
        XCTAssertTrue(
            AppState.shouldSettleUnmonitoredNativeAppSession(
                processing, isWatchedByProcessMonitor: false, elapsed: 121
            )
        )
        XCTAssertFalse(
            AppState.shouldSettleUnmonitoredNativeAppSession(
                processing, isWatchedByProcessMonitor: false, elapsed: 120
            )
        )
        XCTAssertFalse(
            AppState.shouldSettleUnmonitoredNativeAppSession(
                processing, isWatchedByProcessMonitor: true, elapsed: 300
            )
        )

        var running = desktopSession()
        running.status = .running
        XCTAssertTrue(
            AppState.shouldSettleUnmonitoredNativeAppSession(
                running, isWatchedByProcessMonitor: false, elapsed: 125
            )
        )

        var antigravity = SessionSnapshot()
        antigravity.source = "google-antigravity"
        antigravity.termBundleId = "com.google.antigravity"
        antigravity.status = .processing
        XCTAssertFalse(
            AppState.shouldSettleUnmonitoredNativeAppSession(
                antigravity, isWatchedByProcessMonitor: false, elapsed: 300
            )
        )

        var idle = desktopSession()
        idle.status = .idle
        XCTAssertFalse(
            AppState.shouldSettleUnmonitoredNativeAppSession(
                idle, isWatchedByProcessMonitor: false, elapsed: 300
            )
        )
    }
}
