// 그룹방 호출어 지목 판정 고정(#940 · #790) — 봇 `mention.rs` · 웹 `mention.test.mjs` · 안드로이드 `MentionTest` 와 같은 공용 벡터.
import XCTest
@testable import FamilyMLSCore

final class MentionTests: XCTestCase {
    private func loadVectors() throws -> [String: Any] {
        let relative = "archive/native-mls/tests/fixtures/mention-vectors.json"
        var dir = URL(fileURLWithPath: #filePath)
        var root: [String: Any]?
        for _ in 0..<10 where root == nil {
            dir.deleteLastPathComponent()
            let candidate = dir.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: candidate.path) {
                root = try JSONSerialization.jsonObject(with: Data(contentsOf: candidate)) as? [String: Any]
            }
        }
        return try XCTUnwrap(root, "mention-vectors.json not found")
    }

    func testSharedMentionVectors() throws {
        let vectors = try loadVectors()
        let words = try XCTUnwrap(vectors["wake_words"] as? [String])
        XCTAssertEqual(words, ["대교", "daegyo"])
        let cases = try XCTUnwrap(vectors["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 16)
        for c in cases {
            let text = try XCTUnwrap(c["text"] as? String)
            let expected = try XCTUnwrap(c["mentioned"] as? Bool)
            XCTAssertEqual(Mention.isMentioned(text, wakeWords: words), expected, "\(text) — \(c["why"] as? String ?? "")")
        }
    }

    func testNoWakeWordNamesNobody() {
        XCTAssertFalse(Mention.isMentioned("대교야 이거 봐줘", wakeWords: []))
        XCTAssertFalse(Mention.isMentioned("대교야 이거 봐줘", wakeWords: [""]))
        XCTAssertFalse(Mention.isMentioned("", wakeWords: ["대교"]))
    }

    /// 웹 `mention.test.mjs` 의 경계 경우와 같은 표.
    func testBoundaries() {
        let words = ["대교"]
        XCTAssertTrue(Mention.isMentioned("(대교)", wakeWords: words), "괄호")
        XCTAssertTrue(Mention.isMentioned("대교\n다음 줄", wakeWords: words), "줄바꿈")
        XCTAssertFalse(Mention.isMentioned("3대교", wakeWords: words), "앞에 숫자")
        XCTAssertFalse(Mention.isMentioned("대교2", wakeWords: words), "뒤에 숫자")
        XCTAssertTrue(Mention.isMentioned("대교한테도 물어봐", wakeWords: words), "조사 2개(한테 + 도)")
        XCTAssertFalse(Mention.isMentioned("대교한테도요 물어봐", wakeWords: words), "조사 3개")
        XCTAssertTrue(Mention.isMentioned("대교\u{1F600}", wakeWords: words), "BMP 밖 이모지는 비문자")
        XCTAssertTrue(Mention.isMentioned("\u{1F600}대교", wakeWords: words), "앞의 이모지도 비문자")
        XCTAssertTrue(Mention.isMentioned("인대교 말고 대교야", wakeWords: words), "뒤쪽의 다른 자리에서 지목")
        XCTAssertTrue(Mention.isMentioned("DAEGYO, check", wakeWords: ["daegyo"]), "ASCII 대문자")
        XCTAssertTrue(Mention.isMentioned("daegyo", wakeWords: ["DAEGYO"]), "호출어 쪽 대문자도 접는다")
    }
}
