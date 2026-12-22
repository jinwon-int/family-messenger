import XCTest

/// #927: 0x8BADF00D 강제 종료 3건(빌드 142)의 주 스레드는 앱 밖 보조 기술의 접근성 순회에 답하느라 SwiftUI 접근성 트리를 끝까지 훑고 있었다
/// (`_accessibilityScannerElementsGrouped` → `AccessibilityNode.linkRotor` → `textResolvedToAttributedText`). 대화방은 진입 때 최근 120행을
/// lazy 가 아닌 `VStack` 으로 모두 만든다(#497 A6).
///
/// 이 테스트는 **측정만** 한다(시간으로 실패하지 않는다): 밀어서 답장 재현 화면(`-swipeReplyHarness`)을 표 · 목록 · 링크가 든 에이전트 카드
/// N행으로 띄우고, XCUITest 스냅숏(앱 전체 접근성 트리)을 3회 떠서 걸린 시간과 요소 수를 `[a11y]` 줄로 남긴다. CI 요약에 그 줄이 모인다.
/// 수정안(#927 A: 문단 블록 합치기 · C: 글마다 평문 라벨 · E2: 최근 30행 · E3: 화면에 걸친 행만)은 같은 조건의 이 숫자로 비교한다. XCUITest 스냅숏은 보조 기술의 「스캐너 요소」
/// 요청과 같은 경로는 아니므로 절대값이 아니라 수정 전후의 상대 비교에 쓴다.
final class A11yTraversalUITests: XCTestCase {
    /// #1121: 120행 하네스의 첫 UI 질의가 느린 러너에서 30초를 넘겨 시작 대기에서 거짓 실패가 났다(PR #1117) — 60초.
    static let launchWait: TimeInterval = 60

    override func setUp() {
        continueAfterFailure = true
    }

    /// `window`: 재현 화면의 접근성 창(`-swipeReplyA11y`) — nil = 모든 행(종전), `recent` = E2(최근 30행), `onscreen` = E3(화면에 걸친 행만).
    private func traverse(rows: Int, window: String? = nil) {
        let app = XCUIApplication()
        app.launchArguments = ["-swipeReplyHarness", "-swipeReplyRows", String(rows), "-swipeReplyAgent", "-swipeReplyLinks"]
            + (window.map { ["-swipeReplyA11y", $0] } ?? [])
        app.launch()
        XCTAssertTrue(app.staticTexts["harness-replied"].waitForExistence(timeout: Self.launchWait), "harness did not appear")
        // 화면 보고(`onScrollVisibilityChange`)는 첫 배치 뒤에 온다 — 자리를 잡은 뒤에 잰다(세 방식 모두 같은 대기).
        Thread.sleep(forTimeInterval: 2)
        let tag = window ?? "all"
        for run in 1...3 {
            let start = Date()
            do {
                let snapshot = try app.snapshot()
                let seconds = Date().timeIntervalSince(start)
                let elements = Self.count(snapshot)
                print("[a11y] rows=\(rows) window=\(tag) run=\(run) elements=\(elements) seconds=\(String(format: "%.3f", seconds))")
            } catch {
                let seconds = Date().timeIntervalSince(start)
                print("[a11y] rows=\(rows) window=\(tag) run=\(run) error=\(String(describing: error).prefix(160)) seconds=\(String(format: "%.3f", seconds))")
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

    /// 종전 방식(모든 행이 트리에) — 비교 기준으로 **기록만** 한다(#1121, 오너 결정 2026-12-22). 운영 화면은 이 경로를 쓰지 않는다.
    /// 3,496개 요소라 느린 러너에서는 첫 질의가 XCUITest 의 질의 시간 상한에 걸려 숫자를 재기도 전에 끊긴다. 그 경우만 예상된 실패로
    /// 받고 `not-recorded` 줄을 남긴다. 앱 충돌 같은 다른 실패는 그대로 실패다. 재현 화면 자체가 깨지면 아래 두 창과 8행 시험이 잡는다.
    func testTraversalTimeOneTwentyAgentRows() {
        XCTExpectFailure("full 120-row traversal is record-only (#1121)", strict: false, issueMatcher: { issue in
            guard Self.isTimeLimit(issue.compactDescription) else { return false }
            print("[a11y] rows=120 window=all not-recorded reason=\(issue.compactDescription.prefix(160))")
            return true
        })
        traverse(rows: 120)
    }

    /// 시간 상한에 걸린 실패인가: XCUITest 질의 시간 초과, 또는 `launchWait` 안에 재현 화면이 보이지 않음.
    private static func isTimeLimit(_ description: String) -> Bool {
        description.contains("Timed out while evaluating UI query") || description.contains("harness did not appear")
    }

    /// E2(#937): 최근 30행만 트리에 — 같은 실행 안의 비교 기준.
    func testTraversalTimeOneTwentyAgentRowsRecentWindow() {
        traverse(rows: 120, window: "recent")
    }

    /// E3: 화면에 걸친 행만 트리에(방 화면이 쓰는 `onScreenAccessibility`).
    func testTraversalTimeOneTwentyAgentRowsOnScreenWindow() {
        traverse(rows: 120, window: "onscreen")
    }

    private func row(_ app: XCUIApplication, _ n: Int) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "메시지 \(n) ")).firstMatch
    }

    /// E3 의 동작: 진입 때 최신 행은 트리에 있고 화면 한참 위의 행은 없다. 위로 읽으러 올라가면 오래된 행이 트리에 들어오고
    /// 화면을 벗어난 최신 행은 빠진다 — E2 와 달리 오래된 글도 화면에 오면 보조 기술이 읽을 수 있다.
    func testOnScreenWindowFollowsTheScrollPosition() {
        let rows = 60
        let app = XCUIApplication()
        app.launchArguments = ["-swipeReplyHarness", "-swipeReplyRows", String(rows), "-swipeReplyA11y", "onscreen"]
        app.launch()
        XCTAssertTrue(app.staticTexts["harness-replied"].waitForExistence(timeout: Self.launchWait), "harness did not appear")
        XCTAssertTrue(row(app, rows).waitForExistence(timeout: 5), "the newest row must be in the tree on entry")
        Thread.sleep(forTimeInterval: 2)
        // 기록: 진입 때 트리에 있는 행(화면 보고가 처음 보이는 행에도 오는지 — 기본값 8행 밖의 행이 섞여 있으면 온다).
        let entry = (1...rows).filter { row(app, $0).exists }
        print("[a11y] onscreen-entry rows=\(rows) present=\(entry)")
        XCTAssertFalse(row(app, 5).exists, "a row far above the screen must be out of the tree")
        XCTAssertLessThan(entry.count, 30, "only the rows on screen (and the few newest) are in the tree")

        var reached = false
        for _ in 0..<15 {
            app.swipeDown(velocity: .fast)
            if row(app, 5).waitForExistence(timeout: 1) { reached = true; break }
        }
        XCTAssertTrue(reached, "an old row must enter the tree once it is scrolled on screen")
        Thread.sleep(forTimeInterval: 1)
        let top = (1...rows).filter { row(app, $0).exists }
        print("[a11y] onscreen-top rows=\(rows) present=\(top)")
        XCTAssertFalse(row(app, rows).exists, "the newest row must leave the tree once it is off screen")
        XCTAssertLessThan(top.count, 30)
    }
}
