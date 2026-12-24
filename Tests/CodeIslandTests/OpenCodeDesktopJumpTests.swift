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
}
