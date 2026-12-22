import XCTest
@testable import FamilyMLSCore

/// 에이전트 글 → 알림 본문(#1184): 공유 벡터 tests/fixtures/agent-notice-vectors.json(Android `AgentNoticeTest` 와 같은 답).
final class AgentNoticeTests: XCTestCase {
    /// #filePath 위로 올라가며 찾는다(AgentChoicesTests 와 같은 방식).
    private func loadCases() throws -> [[String: Any]] {
        var dir = URL(fileURLWithPath: #filePath)
        for _ in 0..<10 {
            dir.deleteLastPathComponent()
            let file = dir.appendingPathComponent("archive/native-mls/tests/fixtures/agent-notice-vectors.json")
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            return try XCTUnwrap(root["cases"] as? [[String: Any]])
        }
        throw NSError(domain: "AgentNoticeTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "agent-notice-vectors.json not found"])
    }

    func testSharedVectors() throws {
        let cases = try loadCases()
        XCTAssertGreaterThanOrEqual(cases.count, 19, "vectors loaded")
        for item in cases {
            let name = try XCTUnwrap(item["name"] as? String)
            XCTAssertEqual(AgentNotice.text(try XCTUnwrap(item["text"] as? String)), item["notice"] as? String, name)
        }
    }

    func testVeryLongTextIsLeftAlone() {
        let long = "**가**" + String(repeating: "나", count: AgentMarkdown.maxSource)
        XCTAssertEqual(AgentNotice.text(long), long)
    }
}
