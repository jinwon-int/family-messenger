import XCTest
@testable import FamilyMLSCore

/// 보고서 카드(리디자인 4차-3 결정 1 · #954): 공유 벡터 tests/fixtures/agent-markdown-vectors.json `report`(웹 `isReport` 와 같은 답)
/// + 접힌 카드의 한 줄(웹 tests/report-card.test.mjs 「reportSummary」와 같은 표).
final class AgentMarkdownReportTests: XCTestCase {
    // MARK: - fixture loading (#filePath walk-up — AgentChoicesTests 와 같은 방식)

    private func fixtureError(_ message: String) -> NSError {
        NSError(domain: "AgentMarkdownReportTests.fixture", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func fixtureURL() throws -> URL {
        let relative = "archive/native-mls/tests/fixtures/agent-markdown-vectors.json"
        var dir = URL(fileURLWithPath: #filePath)
        var searched: [String] = []
        for _ in 0..<10 {
            dir.deleteLastPathComponent()
            let candidate = dir.appendingPathComponent(relative)
            searched.append(candidate.path)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        XCTFail("agent-markdown-vectors.json not found — searched:\n\(searched.joined(separator: "\n"))")
        throw fixtureError("fixture not found")
    }

    private func loadRoot() throws -> [String: Any] {
        let data = try Data(contentsOf: try fixtureURL())
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any], "fixture root must be an object")
    }

    // MARK: - shared vectors

    func testReportVectors() throws {
        let root = try loadRoot()
        let report = try XCTUnwrap(root["report"] as? [String: Any], "fixture must have a report object")
        XCTAssertEqual((report["min_lines"] as? NSNumber)?.intValue, AgentMarkdown.reportMinLines, "min_lines")
        let cases = try XCTUnwrap(report["cases"] as? [[String: Any]], "report.cases")
        XCTAssertGreaterThanOrEqual(cases.count, 13, "report vectors loaded")
        for (idx, raw) in cases.enumerated() {
            let name = (raw["name"] as? String) ?? "report[\(idx)]"
            let text = try XCTUnwrap(raw["text"] as? String, "[\(name)] text")
            let expected = try XCTUnwrap(raw["expected"] as? Bool, "[\(name)] expected")
            XCTAssertEqual(AgentMarkdown.isReport(text), expected, "[\(name)]")
        }
    }

    /// 접는 방(오너 2026-12-21): `report.fold_rooms` 와 Core `ReportFold.foldedRooms` 가 같은 목록(웹 `REPORT_FOLD_ROOMS` · Android 도 같은 벡터).
    func testReportFoldRoomsVector() throws {
        let root = try loadRoot()
        let report = try XCTUnwrap(root["report"] as? [String: Any], "fixture must have a report object")
        let rooms = try XCTUnwrap(report["fold_rooms"] as? [String], "report.fold_rooms")
        XCTAssertFalse(rooms.isEmpty, "fold_rooms loaded")
        XCTAssertEqual(rooms.count, Set(rooms).count, "fold_rooms has no duplicates")
        XCTAssertEqual(ReportFold.foldedRooms, Set(rooms))
    }

    /// 웹 tests/agent-markdown.test.mjs 「isReport: 상한을 넘는 글은 줄 수로만」.
    func testReportOverTheSourceCapCountsLinesOnly() {
        XCTAssertFalse(AgentMarkdown.isReport("# 제목\n" + String(repeating: "a", count: AgentMarkdown.maxSource)))
        let long = Array(repeating: String(repeating: "x", count: AgentMarkdown.maxSource / 10), count: 13).joined(separator: "\n")
        XCTAssertTrue(AgentMarkdown.isReport(long))
    }

    // MARK: - 접힌 카드의 한 줄

    func testReportSummary() {
        XCTAssertEqual(AgentMarkdown.reportSummary("리뷰를 마쳤습니다.\n\n## #947 카메라 촬영 — 리뷰 결과\n본문"), "#947 카메라 촬영 — 리뷰 결과")
        XCTAssertEqual(AgentMarkdown.reportSummary("\n\n**확정 사실**\n- a"), "확정 사실")
        XCTAssertEqual(AgentMarkdown.reportSummary("- 첫 항목\n- 둘째"), "첫 항목")
        XCTAssertEqual(AgentMarkdown.reportSummary("> 인용으로 시작\n본문"), "인용으로 시작")
        XCTAssertEqual(AgentMarkdown.reportSummary("12) 번호   항목\n둘째"), "번호 항목")
        XCTAssertEqual(AgentMarkdown.reportSummary(String(repeating: "x", count: 200)).count, 120)
        XCTAssertEqual(AgentMarkdown.reportSummary(""), "")
    }
}
