import XCTest
@testable import CodeIsland

final class SessionTitleStoreTests: XCTestCase {
    func testCodexThreadNameLookupReturnsLatestMatchingTitle() throws {
        let lines = [
            #"{"id":"019d6330-beed-7a13-b61e-cacf03d3cefe","thread_name":"Old title","updated_at":"2026-04-06T14:20:00Z"}"#,
            #"{"id":"019d6330-beed-7a13-b61e-cacf03d3cefe","thread_name":"充分探索项目找到通用问题","updated_at":"2026-04-06T14:28:21Z"}"#
        ].joined(separator: "\n")

        let title = try SessionTitleStore.codexThreadName(
            sessionId: "019d6330-beed-7a13-b61e-cacf03d3cefe",
            indexContents: lines
        )

        XCTAssertEqual(title, "充分探索项目找到通用问题")
    }

    func testCodexThreadNameLookupIgnoresBlankTitlesAndBadLines() throws {
        let lines = [
            #"{"id":"019d6331-3593-7b53-9513-c1dd25d708b0","thread_name":"","updated_at":"2026-04-06T14:28:38Z"}"#,
            "not-json"
        ].joined(separator: "\n")

        let title = try SessionTitleStore.codexThreadName(
            sessionId: "019d6331-3593-7b53-9513-c1dd25d708b0",
            indexContents: lines
        )

        XCTAssertNil(title)
    }

    func testAntigravityAnnotationTitleDecodesRawUTF8OctalEscapesAndQuotes() throws {
        let rawUTF8 = #"title:"Project \"Audit\" 对话"  last_user_view_time:{seconds:1796367493}"#
        XCTAssertEqual(
            SessionTitleStore.parseAntigravityAnnotationTitle(in: rawUTF8),
            #"Project "Audit" 对话"#
        )

        let octalUTF8 = #"title:"\351\241\271\347\233\256\345\257\206\347\240\201\346\237\245\350\257\242"  plan_execute:true"#
        XCTAssertEqual(
            SessionTitleStore.parseAntigravityAnnotationTitle(in: octalUTF8),
            "项目密码查询"
        )

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let file = dir.appendingPathComponent("conv-123.pbtxt")
        try #"title:"优化界面显示逻辑"  plan_execute:true"#.write(to: file, atomically: true, encoding: .utf8)

        let resolved = SessionTitleStore.antigravityTitle(
            sessionId: "conv-123",
            annotationsDir: dir.path
        )
        XCTAssertEqual(resolved?.title, "优化界面显示逻辑")
        XCTAssertEqual(resolved?.source, .antigravityAnnotation)
    }
}
