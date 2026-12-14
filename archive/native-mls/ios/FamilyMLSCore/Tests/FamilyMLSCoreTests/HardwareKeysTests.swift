import XCTest
@testable import FamilyMLSCore

/// 웹 한데 keyboard.js(#478) 휴대폰 세로 규칙과의 동등성 — iOS 하드웨어 키보드 단축키.
final class HardwareKeysTests: XCTestCase {
    private typealias K = HardwareKeys

    func testRoomActionsMatchWebSinglePane() {
        // 작성창에 커서가 있을 때.
        XCTAssertEqual(K.roomAction(.init(.pageUp), mode: .composer), .previousRoom)   // 작성 중이어도 방을 넘긴다(웹 'switch')
        XCTAssertEqual(K.roomAction(.init(.pageDown), mode: .composer), .nextRoom)
        XCTAssertEqual(K.roomAction(.init(.home), mode: .composer), .backToList)       // 웹 viewKeyAction Home
        XCTAssertEqual(K.roomAction(.init(.escape), mode: .composer), .readTimeline)   // 웹 'focus-timeline'
        XCTAssertEqual(K.roomAction(.init(.end), mode: .composer), .readTimeline)
        XCTAssertEqual(K.roomAction(.init(.enter), mode: .composer), .send)            // 웹 composerKeyAction 'send'
        XCTAssertEqual(K.roomAction(.init(.enter, .shift), mode: .composer), .newline) // 'newline'
        XCTAssertNil(K.roomAction(.init(.upArrow), mode: .composer))                   // 작성창 안 커서 이동
        XCTAssertNil(K.roomAction(.init(.downArrow), mode: .composer))
        XCTAssertNil(K.roomAction(.init(.letterC), mode: .composer))                   // 글자 입력

        // 대화 읽기(작성창 밖).
        XCTAssertEqual(K.roomAction(.init(.pageUp), mode: .reading), .previousRoom)
        XCTAssertEqual(K.roomAction(.init(.pageDown), mode: .reading), .nextRoom)
        XCTAssertEqual(K.roomAction(.init(.home), mode: .reading), .backToList)
        XCTAssertEqual(K.roomAction(.init(.upArrow), mode: .reading), .scrollUp)       // 웹 'scroll-up'
        XCTAssertEqual(K.roomAction(.init(.downArrow), mode: .reading), .scrollDown)
        XCTAssertEqual(K.roomAction(.init(.enter), mode: .reading), .focusComposer)    // 웹 viewKeyAction Enter
        XCTAssertEqual(K.roomAction(.init(.end), mode: .reading), .startSelecting)     // End = Esc(2026-11-17, 「맨 아래로」 없앰)
        XCTAssertEqual(K.roomAction(.init(.escape), mode: .reading), .startSelecting)  // 웹 'enter-caret'
        XCTAssertNil(K.roomAction(.init(.letterC, .command), mode: .reading))          // 고른 말풍선이 없다

        // 선택 모드(웹 캐럿 모드).
        XCTAssertEqual(K.roomAction(.init(.upArrow), mode: .selecting), .selectUp)
        XCTAssertEqual(K.roomAction(.init(.downArrow), mode: .selecting), .selectDown)
        XCTAssertEqual(K.roomAction(.init(.enter), mode: .selecting), .openSelection)
        XCTAssertEqual(K.roomAction(.init(.letterC, .command), mode: .selecting), .copySelection)
        XCTAssertEqual(K.roomAction(.init(.escape), mode: .selecting), .readTimeline)  // 웹 'exit-caret'
        XCTAssertEqual(K.roomAction(.init(.end), mode: .selecting), .readTimeline)     // End = Esc
        // 웹 캐럿 모드처럼 방을 넘기거나 목록으로 가지 않는다.
        XCTAssertNil(K.roomAction(.init(.pageUp), mode: .selecting))
        XCTAssertNil(K.roomAction(.init(.pageDown), mode: .selecting))
        XCTAssertNil(K.roomAction(.init(.home), mode: .selecting))
        XCTAssertNil(K.roomAction(.init(.letterC), mode: .selecting))

        // ⌘V: 작성창 밖에서는 작성창으로 가서 붙여넣기, 작성창 안은 입력칸 기본 붙여넣기.
        XCTAssertEqual(K.roomAction(.init(.letterV, .command), mode: .reading), .pasteToComposer)
        XCTAssertEqual(K.roomAction(.init(.letterV, .command), mode: .selecting), .pasteToComposer)
        XCTAssertNil(K.roomAction(.init(.letterV, .command), mode: .composer))
        XCTAssertNil(K.roomAction(.init(.letterV), mode: .reading))
    }

    func testModifiedKeysAreLeftToEditing() {
        let modes: [K.RoomMode] = [.composer, .reading, .selecting]
        for modifiers: K.Modifiers in [.shift, .command, .option, .control, [.shift, .command]] {
            for key: K.Key in [.pageUp, .pageDown, .home, .end, .escape, .upArrow, .downArrow, .enter, .letterC, .letterV] {
                for mode in modes {
                    let allowed = (mode == .composer && key == .enter && modifiers == .shift)
                        || (mode == .selecting && key == .letterC && modifiers == .command)
                        || (mode != .composer && key == .letterV && modifiers == .command)
                    if allowed { continue }
                    XCTAssertNil(K.roomAction(.init(key, modifiers), mode: mode), "\(key) \(modifiers) \(mode)")
                }
                XCTAssertNil(K.listAction(.init(key, modifiers), count: 3, highlighted: 1, anchor: nil, orderEditing: false), "\(key) \(modifiers)")
            }
        }
        XCTAssertNil(K.roomAction(.init(.enter, .command), mode: .composer))   // ⌘↩ 는 SwiftUI 단축키가 보낸다(두 번 보내지 않게)
    }

    func testSelectTargetClampsAtEnds() {
        let rows: [Int64] = [10, 11, 15]
        XCTAssertEqual(K.selectTarget(rows: rows, cursor: nil, step: 0), 15)   // 시작 = 마지막 말풍선
        XCTAssertEqual(K.selectTarget(rows: rows, cursor: 99, step: 0), 15)    // 사라진 커서(맨 아래 뒤) = 위의 가장 가까운 말풍선
        XCTAssertEqual(K.selectTarget(rows: rows, cursor: 12, step: 0), 11)    // 첨부 행(12)에서 시작 = 바로 위 말풍선
        XCTAssertEqual(K.selectTarget(rows: rows, cursor: 12, step: 1), 15)
        XCTAssertEqual(K.selectTarget(rows: rows, cursor: 3, step: 0), 10)     // 첫 말풍선보다 위 = 첫 말풍선
        XCTAssertEqual(K.selectTarget(rows: rows, cursor: 15, step: -1), 11)
        XCTAssertEqual(K.selectTarget(rows: rows, cursor: 10, step: -1), 10)   // 맨 위 제자리
        XCTAssertEqual(K.selectTarget(rows: rows, cursor: 15, step: 1), 15)    // 맨 아래로 빠지지 않는다
        XCTAssertEqual(K.selectTarget(rows: rows, cursor: 11, step: 0), 11)    // 읽던 자리에서 시작
        XCTAssertNil(K.selectTarget(rows: [], cursor: nil, step: 0))
    }

    func testInsertedNewlineAndOutgoingText() {
        XCTAssertTrue(K.insertedNewline(old: "", new: "\n"))
        XCTAssertTrue(K.insertedNewline(old: "안녕", new: "안녕\n"))
        XCTAssertTrue(K.insertedNewline(old: "ab", new: "a\nb"))          // 가운데 커서
        XCTAssertFalse(K.insertedNewline(old: "ab", new: "abc"))
        XCTAssertFalse(K.insertedNewline(old: "ab", new: "ab\n\n"))
        XCTAssertFalse(K.insertedNewline(old: "안", new: "안녕"))          // 한글 조합 확정은 줄바꿈이 아니다
        XCTAssertEqual(K.outgoingText("안녕\n"), "안녕")
        XCTAssertEqual(K.outgoingText("첫 줄\n둘째 줄  \n"), "첫 줄\n둘째 줄")
        XCTAssertNil(K.outgoingText(" \n "))
        XCTAssertNil(K.outgoingText(""))
    }

    /// #1047: 보낼 글 정리 — 세 앱 공유 벡터(Android `HardwareKeysTest` · 웹 `outgoing-text.test.mjs` 와 같은 답).
    func testOutgoingTextSharedVectors() throws {
        let relative = "archive/native-mls/tests/fixtures/outgoing-text-vectors.json"
        var dir = URL(fileURLWithPath: #filePath)
        var cases: [[String: Any]] = []
        for _ in 0..<10 {
            dir.deleteLastPathComponent()
            let candidate = dir.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: candidate.path) {
                let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: candidate)) as? [String: Any])
                cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
                break
            }
        }
        XCTAssertGreaterThanOrEqual(cases.count, 10, "outgoing-text-vectors.json not found or too small")
        for raw in cases {
            let name = raw["name"] as? String ?? "?"
            let draft = try XCTUnwrap(raw["draft"] as? String, name)
            XCTAssertEqual(K.outgoingText(draft), raw["out"] as? String, name)
        }
    }

    func testPageMoveMatchesWebListPageMove() {
        // 웹 keyboard.test: 출발점 없음 → PageDown 첫 행 · PageUp 마지막 행, 끝에서는 제자리, 빈 목록은 nil.
        XCTAssertEqual(K.pageMove(down: true, count: 3, current: nil), 0)
        XCTAssertEqual(K.pageMove(down: false, count: 3, current: nil), 2)
        XCTAssertEqual(K.pageMove(down: true, count: 3, current: 0), 1)
        XCTAssertEqual(K.pageMove(down: false, count: 3, current: 1), 0)
        XCTAssertEqual(K.pageMove(down: true, count: 3, current: 2), 2)
        XCTAssertEqual(K.pageMove(down: false, count: 3, current: 0), 0)
        XCTAssertEqual(K.pageMove(down: true, count: 3, current: 7), 0)    // 범위 밖 = 출발점 없음
        XCTAssertEqual(K.pageMove(down: false, count: 3, current: -1), 2)
        XCTAssertNil(K.pageMove(down: true, count: 0, current: nil))
    }

    func testListActions() {
        // 표시가 없으면 방금 나온 방(anchor)에서 출발한다.
        XCTAssertEqual(K.listAction(.init(.pageDown), count: 4, highlighted: nil, anchor: 1, orderEditing: false), .highlight(2))
        XCTAssertEqual(K.listAction(.init(.pageUp), count: 4, highlighted: nil, anchor: 1, orderEditing: false), .highlight(0))
        XCTAssertEqual(K.listAction(.init(.pageDown), count: 4, highlighted: nil, anchor: nil, orderEditing: false), .highlight(0))
        // 표시가 있으면 표시에서 출발한다(anchor 보다 먼저).
        XCTAssertEqual(K.listAction(.init(.pageDown), count: 4, highlighted: 3, anchor: 0, orderEditing: false), .highlight(3))
        // Enter 는 표시된 행만 연다 — 보이지 않는 출발점(anchor)은 열지 않는다.
        XCTAssertEqual(K.listAction(.init(.enter), count: 4, highlighted: 2, anchor: nil, orderEditing: false), .open(2))
        XCTAssertNil(K.listAction(.init(.enter), count: 4, highlighted: nil, anchor: 2, orderEditing: false))
        XCTAssertNil(K.listAction(.init(.enter), count: 2, highlighted: 5, anchor: nil, orderEditing: false))
        // 순서 모드·빈 목록에서는 아무것도 하지 않는다(웹 #480 A).
        XCTAssertNil(K.listAction(.init(.pageDown), count: 4, highlighted: nil, anchor: nil, orderEditing: true))
        XCTAssertNil(K.listAction(.init(.enter), count: 4, highlighted: 1, anchor: nil, orderEditing: true))
        XCTAssertNil(K.listAction(.init(.pageDown), count: 0, highlighted: nil, anchor: nil, orderEditing: false))
        // 목록 화면의 다른 키는 쓰지 않는다.
        for key: K.Key in [.home, .end, .escape, .upArrow, .downArrow] {
            XCTAssertNil(K.listAction(.init(key), count: 4, highlighted: 1, anchor: nil, orderEditing: false), "\(key)")
        }
    }

    func testScrollTargetStepsOneBubble() {
        let rows: [Int64] = [10, 11, 15, 20]
        // 커서 없음(방금 읽기 시작) = 마지막 말풍선 기준.
        XCTAssertEqual(K.scrollTarget(rows: rows, cursor: nil, up: true), .row(15))
        XCTAssertEqual(K.scrollTarget(rows: rows, cursor: nil, up: false), .latest)
        XCTAssertEqual(K.scrollTarget(rows: rows, cursor: 15, up: true), .row(11))
        XCTAssertEqual(K.scrollTarget(rows: rows, cursor: 11, up: false), .row(15))
        XCTAssertEqual(K.scrollTarget(rows: rows, cursor: 15, up: false), .row(20))
        XCTAssertEqual(K.scrollTarget(rows: rows, cursor: 20, up: false), .latest)
        XCTAssertEqual(K.scrollTarget(rows: rows, cursor: 10, up: true), .row(10))   // 맨 위 제자리
        XCTAssertEqual(K.scrollTarget(rows: rows, cursor: 99, up: true), .row(15))   // 사라진 커서 = 마지막에서 다시
        XCTAssertNil(K.scrollTarget(rows: [], cursor: nil, up: true))
        XCTAssertEqual(K.scrollTarget(rows: [], cursor: nil, up: false), .latest)
    }

    func testArrowScrollStepDefaultsToThirdOfViewport() {
        XCTAssertEqual(K.ArrowScrollStep.from(nil), .medium)          // 저장값 없음 = 보통(1/3)
        XCTAssertEqual(K.ArrowScrollStep.from("bogus"), .medium)      // 모르는 값 = 보통
        XCTAssertEqual(K.ArrowScrollStep.from("bubble"), .bubble)     // 종전 말풍선 단위
        XCTAssertEqual(K.ArrowScrollStep.from("large"), .large)
        XCTAssertEqual(K.ArrowScrollStep.storageKey, "hande.arrowScrollStep")
        XCTAssertEqual(K.ArrowScrollStep.medium.viewportFraction, 1.0 / 3.0)
        XCTAssertNil(K.ArrowScrollStep.bubble.viewportFraction)
        // 작게 < 보통 < 크게 < 한 화면(겹침이 남는다).
        let fractions = [K.ArrowScrollStep.small, .medium, .large].compactMap(\.viewportFraction)
        XCTAssertEqual(fractions, fractions.sorted())
        XCTAssertLessThan(fractions.last!, 1)
    }

    func testPixelScrollTargetMovesFractionOfViewport() {
        // 보이는 칸 600, 위 inset 0, 맨 아래 offset 2000, 1/3 = 200.
        func t(_ offset: Double, up: Bool, fraction: Double = 1.0 / 3.0) -> K.PixelScrollTarget? {
            K.pixelScrollTarget(offset: offset, viewport: 600, minOffset: 0, maxOffset: 2000, fraction: fraction, up: up)
        }
        XCTAssertEqual(t(2000, up: true), .offset(1800))
        XCTAssertEqual(t(1000, up: false), .offset(1200))
        XCTAssertEqual(t(150, up: true), .offset(0))           // 맨 위에서 멈춘다(넘지 않는다)
        XCTAssertNil(t(0, up: true))                            // 맨 위 ↑ = 제자리
        XCTAssertEqual(t(1850, up: false), .latest)             // 맨 아래에 닿으면 따라가기 다시 켬
        XCTAssertEqual(t(2000, up: false), .latest)
        XCTAssertEqual(t(2000, up: true, fraction: 1.0 / 6.0), .offset(1900))
        XCTAssertEqual(t(2000, up: true, fraction: 2.0 / 3.0), .offset(1600))
        // 위 inset(안전 영역 등) 이 있으면 맨 위 offset 은 음수다.
        XCTAssertEqual(K.pixelScrollTarget(offset: 50, viewport: 600, minOffset: -20, maxOffset: 2000, fraction: 1.0 / 3.0, up: true),
                       .offset(-20))
        // 내용이 칸보다 짧다(맨 아래 offset < 맨 위) — ↓ 는 곧 맨 아래.
        XCTAssertEqual(K.pixelScrollTarget(offset: 0, viewport: 600, minOffset: 0, maxOffset: -100, fraction: 1.0 / 3.0, up: false),
                       .latest)
        // 칸 크기를 아직 모름 — 호출자가 말풍선 단위로 대신한다.
        XCTAssertNil(K.pixelScrollTarget(offset: 0, viewport: 0, minOffset: 0, maxOffset: 2000, fraction: 1.0 / 3.0, up: false))
        XCTAssertNil(K.pixelScrollTarget(offset: .nan, viewport: 600, minOffset: 0, maxOffset: 2000, fraction: 1.0 / 3.0, up: false))
    }

    func testDeduperKeyPressBeatsGameControllerForComposerReturn() {
        var dedupe = KeyDeduper(window: 0.5)
        XCTAssertTrue(dedupe.accept("key:enter", from: .keyPress, at: 10.000))         // onKeyPress 가 먼저(입력칸보다 앞)
        XCTAssertFalse(dedupe.accept("key:enter", from: .gameController, at: 10.040))  // 같은 누름의 GameController 도착
        XCTAssertTrue(dedupe.accept("key:enter", from: .keyPress, at: 10.200))         // 빠른 다음 Enter
    }

    func testDeduperDropsOtherPathDeliveryOfOnePress() {
        var dedupe = KeyDeduper(window: 0.5)
        XCTAssertTrue(dedupe.accept("nextRoom", from: .shortcut, at: 100.000))
        XCTAssertFalse(dedupe.accept("nextRoom", from: .gameController, at: 100.300))  // 같은 누름이 다른 길로 늦게 도착(메인 스레드 막힘)
        XCTAssertTrue(dedupe.accept("nextRoom", from: .shortcut, at: 100.120))         // 같은 길의 빠른 두 번째 누름은 살린다
        XCTAssertTrue(dedupe.accept("previousRoom", from: .gameController, at: 100.130)) // 다른 동작은 막지 않는다
        XCTAssertTrue(dedupe.accept("nextRoom", from: .gameController, at: 100.700))  // 창 밖 = 새 누름
        XCTAssertTrue(dedupe.accept("nextRoom", from: .gameController, at: 100.750))  // GameController 만 오는 경우(작성창) 빠른 연타
        XCTAssertTrue(dedupe.accept("nextRoom", from: .shortcut, at: 50.0))           // 시계가 뒤로 가면(재부팅 등) 막지 않는다
    }

    func testSendGuardAfterEnterFocus() {
        XCTAssertFalse(K.suppressSend(sinceKeyFocus: nil))    // 손으로 작성창을 누른 경우
        XCTAssertTrue(K.suppressSend(sinceKeyFocus: 0.0))
        XCTAssertTrue(K.suppressSend(sinceKeyFocus: 0.55))    // 키 반복으로 들어온 줄바꿈
        XCTAssertFalse(K.suppressSend(sinceKeyFocus: 0.8))
        XCTAssertFalse(K.suppressSend(sinceKeyFocus: 5))
        XCTAssertFalse(K.suppressSend(sinceKeyFocus: -1))     // 시계 역행은 막지 않는다
    }
}
