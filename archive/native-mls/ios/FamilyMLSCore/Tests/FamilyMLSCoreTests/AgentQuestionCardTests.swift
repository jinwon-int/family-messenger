import XCTest
@testable import FamilyMLSCore

/// 질문 카드에 담을 글(규격 §3 · §10.6, 「A 둘레」) — 웹 `choiceLayout` · `questionAnswer` 와 같은 답(공유 벡터 `agent-question-card-vectors.json`).
final class AgentQuestionCardTests: XCTestCase {
    private func loadVectors(_ key: String) throws -> [[String: Any]] {
        let relative = "archive/native-mls/tests/fixtures/agent-question-card-vectors.json"
        var dir = URL(fileURLWithPath: #filePath)
        for _ in 0..<10 {
            dir.deleteLastPathComponent()
            let candidate = dir.appendingPathComponent(relative)
            guard FileManager.default.fileExists(atPath: candidate.path) else { continue }
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: candidate)) as? [String: Any], "root")
            return try XCTUnwrap(root[key] as? [[String: Any]], "\(key) array")
        }
        throw NSError(domain: "AgentQuestionCardTests.fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(relative) not found"])
    }

    /// 글은 스칼라로 견준다 — Swift 의 `==` 는 정규화가 다른 글을 같다고 본다.
    private func shape(_ text: String) -> [UInt32] { text.unicodeScalars.map(\.value) }

    func testLayoutVectors() throws {
        let vectors = try loadVectors("layout")
        XCTAssertGreaterThanOrEqual(vectors.count, 32)
        for raw in vectors {
            let name = raw["name"] as? String ?? "?"
            let layout = AgentChoices.layout(try XCTUnwrap(raw["text"] as? String, "[\(name)] text"))
            guard let expected = raw["expected"] as? [String: Any] else {
                XCTAssertNil(layout, "[\(name)]")
                continue
            }
            let found = try XCTUnwrap(layout, "[\(name)] expected a card")
            XCTAssertEqual(found.question, expected["question"] as? String, "[\(name)] question")
            let parts = try XCTUnwrap(expected["parts"] as? [[String: Any]], "[\(name)] parts")
            XCTAssertEqual(found.parts.map(\.text), parts.map { $0["text"] as? String ?? "?" }, "[\(name)] parts")
            XCTAssertEqual(found.parts.map(\.main), parts.map { $0["main"] as? Bool ?? false }, "[\(name)] main")
            let more = try XCTUnwrap(expected["more"] as? [String: String], "[\(name)] more")
            XCTAssertEqual(Dictionary(uniqueKeysWithValues: found.more.map { (String($0.key), $0.value) }), more, "[\(name)] more")
            for (key, text) in [("above", found.above), ("below", found.below), ("rest", found.rest), ("plain", found.plain)] {
                XCTAssertEqual(shape(text), shape(try XCTUnwrap(expected[key] as? String, "[\(name)] \(key)")), "[\(name)] \(key)")
            }
        }
    }

    func testAnswerVectors() throws {
        let vectors = try loadVectors("answer")
        XCTAssertGreaterThanOrEqual(vectors.count, 21)
        for raw in vectors {
            let name = raw["name"] as? String ?? "?"
            let answer = AgentChoices.questionAnswer(try XCTUnwrap(raw["text"] as? String, "[\(name)] text"))
            let expected = (raw["expected"] as? [String: Any]).map {
                AgentChoices.QuestionAnswer(seq: ($0["seq"] as? NSNumber)?.int64Value ?? -1, body: $0["body"] as? String ?? "?", picks: $0["picks"] as? [String])
            }
            XCTAssertEqual(answer, expected, "[\(name)]")
        }
    }

    /// 카드 머리가 대신하는 머리줄 말고는 글을 버리지 않는다: 카드에 담은 조각과 답한 뒤의 글에 원문의 모든 줄이 있다.
    func testNothingIsLostBesidesTheHeader() throws {
        let body = "먼저 알릴 것이 있습니다.\n\n어느 것으로 할까요? 나머지는 지웁니다.\n\n**[답변 필요]** 하나만 선택 · 오늘까지\n1. (권장) 둥근 로고\n   배경은 투명합니다.\n2. 네모난 로고\n\n내일 바꿉니다."
        let layout = try XCTUnwrap(AgentChoices.layout(body))
        let card = [layout.above, layout.below] + layout.parts.map(\.text) + Array(layout.more.values)
        for kept in ["먼저 알릴 것이 있습니다.", "어느 것으로 할까요?", "나머지는 지웁니다.", "오늘까지", "배경은 투명합니다.", "내일 바꿉니다."] {
            XCTAssertEqual(card.filter { $0.contains(kept) }.count, 1, "카드: \(kept)")
            XCTAssertTrue(layout.plain.contains(kept), "답한 뒤: \(kept)")
        }
        XCTAssertFalse(layout.plain.contains("답변 필요"))
        XCTAssertTrue(layout.plain.contains("1. (권장) 둥근 로고"), "답한 뒤에는 에이전트가 쓴 목록 그대로다")
    }

    /// 카드의 판정 · 보내는 글과 따로다: 나누기는 카드가 있는 글에만 있고, 보내는 글은 「(권장)」이 든 라벨 그대로다.
    func testLayoutFollowsTheCardAndDoesNotTouchTheReply() throws {
        let body = "어느 쪽으로 할까요?\n\n**[답변 필요]** 하나만 선택\n1. 앱 먼저\n2. (권장) 웹부터 구현"
        let choices = try XCTUnwrap(AgentChoices.parse(body))
        XCTAssertNotNil(AgentChoices.layout(body))
        XCTAssertEqual(choices.composeReply([2]), "2. (권장) 웹부터 구현")
        let sent = AgentChoices.composeQuoted(name: "하람", seq: 41, question: .choice(mode: .one, count: 2), body: choices.composeReply([2]))
        XCTAssertEqual(AgentChoices.questionAnswer(sent), AgentChoices.QuestionAnswer(seq: 41, body: "2. (권장) 웹부터 구현", picks: ["웹부터 구현"]))
        let dismissed = AgentChoices.composeQuoted(name: "하람", seq: 41, question: .choice(mode: .one, count: 2), body: AgentChoices.dismissText)
        XCTAssertEqual(AgentChoices.questionAnswer(dismissed)?.picks, [AgentChoices.dismissText])
    }
}
