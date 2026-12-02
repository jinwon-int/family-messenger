import XCTest

/// #927: 0x8BADF00D 강제 종료 3건(빌드 142)의 주 스레드는 앱 밖 보조 기술의 접근성 순회에 답하느라 SwiftUI 접근성 트리를 끝까지 훑고 있었다
/// (`_accessibilityScannerElementsGrouped` → `AccessibilityNode.linkRotor` → `textResolvedToAttributedText`). 대화방은 진입 때 최근 120행을
/// lazy 가 아닌 `VStack` 으로 모두 만든다(#497 A6).
///
/// 이 테스트는 **측정만** 한다(시간으로 실패하지 않는다): 밀어서 답장 재현 화면(`-swipeReplyHarness`)을 표 · 목록 · 링크가 든 에이전트 카드
/// N행으로 띄우고, XCUITest 스냅숏(앱 전체 접근성 트리)을 3회 떠서 걸린 시간과 요소 수를 `[a11y]` 줄로 남긴다. CI 요약에 그 줄이 모인다.
/// 수정안(#927 A: 문단 블록 합치기 · C: 글마다 평문 라벨)은 같은 조건의 이 숫자로 비교한다. XCUITest 스냅숏은 보조 기술의 「스캐너 요소」
/// 요청과 같은 경로는 아니므로 절대값이 아니라 수정 전후의 상대 비교에 쓴다.
final class A11yTraversalUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    private func traverse(rows: Int, extra: [String] = [], tag: String = "") {
        let app = XCUIApplication()
        app.launchArguments = ["-swipeReplyHarness", "-swipeReplyRows", String(rows), "-swipeReplyAgent", "-swipeReplyLinks"] + extra
        app.launch()
        XCTAssertTrue(app.staticTexts["harness-replied"].waitForExistence(timeout: 30), "harness did not appear")
        for run in 1...3 {
            let start = Date()
            do {
                let snapshot = try app.snapshot()
                let seconds = Date().timeIntervalSince(start)
                let elements = Self.count(snapshot)
                print("[a11y] rows=\(rows)\(tag) run=\(run) elements=\(elements) seconds=\(String(format: "%.3f", seconds))")
            } catch {
                let seconds = Date().timeIntervalSince(start)
                print("[a11y] rows=\(rows)\(tag) run=\(run) error=\(String(describing: error).prefix(160)) seconds=\(String(format: "%.3f", seconds))")
            }
        }
        app.terminate()
    }

    private static func count(_ snapshot: XCUIElementSnapshot) -> Int {
        1 + snapshot.children.reduce(0) { $0 + count($1) }
    }

    func testTraversalTimeEightAgentRows() {
        traverse(rows: 8)
    }

    func testTraversalTimeOneTwentyAgentRows() {
        traverse(rows: 120)
    }

    /// #927 E2안: 같은 120행에서 최근 30행보다 오래된 행을 `accessibilityHidden` 으로(배치는 그대로, 트리에서만 뺀다).
    func testTraversalTimeOneTwentyAgentRowsA11yWindow() {
        traverse(rows: 120, extra: ["-swipeReplyA11yWindow"], tag: " a11y-window30")
    }
}
