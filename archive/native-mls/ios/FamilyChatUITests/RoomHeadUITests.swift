// 방 머리(#1257): 시스템 바 없이 스스로 그린 머리의 높이와, 바를 숨기면 꺼지는 「밀어서 뒤로」를 실제 터치로 지킨다.
// 미는 자리는 **머리 위**다 — 대화 칸에는 앱의 넓은 뒤로가기(`BackSwipe`)가 따로 있어, 거기서 밀면 시스템 밀기가 꺼져 있어도 목록으로 간다.
import XCTest

final class RoomHeadUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-roomHeadHarness"]
        app.launch()
    }

    private var list: XCUIElement { app.buttons["harness-open"] }
    private var back: XCUIElement { app.buttons["room-back"] }

    private func openRoom() {
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        list.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(back.isHittable)
    }

    /// 머리 높이의 한 줄에서 오른쪽으로 민다. 바쁜 시뮬레이터는 끌기를 잃을 때가 있어(#810) 세 번까지 보낸다. 반환: 목록으로 갔는가.
    private func swipeBack(fromX x: CGFloat, by dx: CGFloat, label: String) -> Bool {
        let y = back.frame.midY
        for send in 1...3 {
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)),
                        withVelocity: XCUIGestureVelocity(rawValue: 600), thenHoldForDuration: 0)
            let went = list.waitForExistence(timeout: 2) && back.waitForNonExistence(timeout: 2)
            print("[room-head] \(label) send=\(send) went=\(went)")
            if went { return true }
        }
        return false
    }

    func testHeadIsLowAndBackButtonReturns() {
        openRoom()
        let title = app.buttons["room-title"].frame, screen = app.frame
        print("[room-head] back=\(back.frame) title=\(title) screen=\(screen)")
        XCTAssertEqual(back.frame.height, 44, accuracy: 0.5)
        XCTAssertEqual(back.frame.width, 44, accuracy: 0.5)
        XCTAssertEqual(title.midX, screen.midX, accuracy: 1, "이름은 화면 가운데")
        XCTAssertFalse(app.navigationBars.firstMatch.exists, "시스템 바가 자리를 차지하지 않는다")
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 3))
        XCTAssertTrue(list.isHittable)
    }

    /// 화면 가장자리를 밀어 목록으로. 목록에서 한 번 더 밀어도 멈추지 않고, 다시 열어도 된다.
    func testEdgeSwipeStillGoesBack() {
        openRoom()
        XCTAssertTrue(swipeBack(fromX: 1, by: 300, label: "edge"), "가장자리를 밀었는데 목록으로 가지 않았다")
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.3)).withOffset(CGVector(dx: 1, dy: 0))
        edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 250, dy: 0)))
        openRoom()
        XCTAssertTrue(swipeBack(fromX: 1, by: 300, label: "edge-again"), "두 번째로 연 방에서 목록으로 가지 않았다")
        XCTAssertTrue(list.isHittable)
    }

    /// iOS 26 은 화면 안쪽에서 밀어도 뒤로 간다. 그것도 바와 함께 꺼지지 않는다.
    func testContentSwipeStillGoesBack() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("iOS 26 부터 있는 동작") }
        openRoom()
        XCTAssertTrue(swipeBack(fromX: 110, by: 260, label: "content"), "화면 안쪽을 밀었는데 목록으로 가지 않았다")
    }
}
