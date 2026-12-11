import XCTest
@testable import FamilyChat

/// #711: 에이전트 말풍선 줄 안 서식을 구간마다 직접 건다(굵게만 보이고 기울임·코드는 일반 글씨이던 결함).
final class InlineMarkdownTests: XCTestCase {
    typealias S = InlineMarkdown.Segment

    func testPlainTextIsOneUnstyledSegment() {
        XCTAssertEqual(InlineMarkdown.segments("그냥 글자"), [S(text: "그냥 글자")])
    }

    func testBoldItalicCodeStrikeAreSeparateSegments() {
        XCTAssertEqual(
            InlineMarkdown.segments("**굵게** 가 *italic* 나 `code iIl1` 다 ~~취소~~"),
            [
                S(text: "굵게", bold: true),
                S(text: " 가 "),
                S(text: "italic", italic: true),
                S(text: " 나 "),
                S(text: "code iIl1", code: true),
                S(text: " 다 "),
                S(text: "취소", strike: true),
            ]
        )
    }

    func testBoldAndItalicTogether() {
        XCTAssertEqual(InlineMarkdown.segments("***둘 다***"), [S(text: "둘 다", bold: true, italic: true)])
    }

    func testMarkersInsideCodeStayLiteral() {
        XCTAssertEqual(InlineMarkdown.segments("`a*b*c`"), [S(text: "a*b*c", code: true)])
    }

    /// 오너 2026-11-16: 에이전트가 준 주소는 어떤 호스트든 누를 수 있게 — `[글자](주소)` 는 글자에 링크.
    func testMarkdownLinkKeepsHttpURL() {
        XCTAssertEqual(InlineMarkdown.segments("[링크 글자](https://example.com) 끝"),
                       [S(text: "링크 글자", link: URL(string: "https://example.com")), S(text: " 끝")])
    }

    func testMarkdownLinkWithOtherSchemeKeepsOnlyItsText() {
        XCTAssertEqual(InlineMarkdown.segments("[눌러](javascript:alert(1)) 끝").compactMap(\.link), [])
        XCTAssertEqual(InlineMarkdown.segments("[상대](/x) 끝"), [S(text: "상대 끝")])
    }

    func testBareURLBecomesLinkInPlainAndStyledText() {
        XCTAssertEqual(InlineMarkdown.segments("대시보드 http://100.64.0.1:8080/status 확인"), [
            S(text: "대시보드 "),
            S(text: "http://100.64.0.1:8080/status", link: URL(string: "http://100.64.0.1:8080/status")),
            S(text: " 확인"),
        ])
        let bold = InlineMarkdown.segments("**굵게** https://example.org/a.")
        XCTAssertEqual(bold.compactMap(\.link), [URL(string: "https://example.org/a")!])
        XCTAssertEqual(bold.map(\.text).joined(), "굵게 https://example.org/a.")
    }

    func testURLInsideCodeStaysText() {
        XCTAssertEqual(InlineMarkdown.segments("`https://example.org` 코드"), [S(text: "https://example.org", code: true), S(text: " 코드")])
    }

    func testLoneAsteriskIsText() {
        XCTAssertEqual(InlineMarkdown.segments("3 * 4"), [S(text: "3 * 4")])
    }

    func testSegmentsJoinBackToTheVisibleText() {
        let source = "**굵게** 일반 *기울임* `코드`"
        XCTAssertEqual(InlineMarkdown.segments(source).map(\.text).joined(), "굵게 일반 기울임 코드")
    }

    // MARK: 사람 말풍선의 서식 글(전달·붙여넣은 에이전트 보고서) — 에이전트 글과 같은 링크 규칙(#1033)

    /// #1033: 사람 말풍선도 에이전트 규칙 — `[글자](주소)` · 글 속 주소는 호스트와 상관없이 http·https 면 링크, 다른 스킴은 글자만.
    func testPersonMarkdownUsesTheAgentLinkRule() {
        XCTAssertEqual(InlineMarkdown.segments("[PR](https://github.com/o/r/pull/1) 끝"),
                       [S(text: "PR", link: URL(string: "https://github.com/o/r/pull/1")), S(text: " 끝")])
        let bare = InlineMarkdown.segments("**봐** https://github.com/x 와 http://192.168.0.10:8123/a")
        XCTAssertEqual(bare.compactMap(\.link), [URL(string: "https://github.com/x")!, URL(string: "http://192.168.0.10:8123/a")!])
        XCTAssertEqual(bare.map(\.text).joined(), "봐 https://github.com/x 와 http://192.168.0.10:8123/a")
        XCTAssertTrue(InlineMarkdown.segments("[누르지 마](javascript:alert(1))").allSatisfy { $0.link == nil })
    }

    /// #1029: 구간은 한 번만 해석해 기억한다 — 기억해 둔 결과가 종전 계산과 같다(에이전트 · 사람 서식 글 공용, #1033).
    func testSegmentsAreMemoizedAndMatchTheUncachedOnes() {
        let sources = ["그냥 글자", "**굵게** 가 *italic* 나 `code iIl1` 다 ~~취소~~", "[링크 글자](https://example.com) 끝",
                       "대시보드 http://100.64.0.1:8080/status 확인", "`https://example.org` 코드", "3 * 4"]
        for round in 0..<2 {   // 두 번째 바퀴는 캐시에서 온다
            for source in sources {
                XCTAssertEqual(InlineMarkdown.segments(source), InlineMarkdown.segmentsUncached(source), "round \(round): \(source)")
            }
        }
    }
}
