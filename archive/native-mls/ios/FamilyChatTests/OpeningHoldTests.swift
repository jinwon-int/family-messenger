// 디자인 4차 후속 — 오프닝 최소 표시(`OpeningHold`). 2026-12-05 오너: 「오프닝 화면은 너무 빨리 전환돼서 안 보여」.
import XCTest
@testable import FamilyChat

final class OpeningHoldTests: XCTestCase {
    func testHoldsUntilMinimumElapsedOnPlainColdStart() {
        XCTAssertTrue(OpeningHold.shouldHold(minimumElapsed: false, roomRequested: false, fatal: false),
                      "fast registration check must not skip the opening art")
        XCTAssertFalse(OpeningHold.shouldHold(minimumElapsed: true, roomRequested: false, fatal: false),
                       "after the minimum the next screen shows")
    }

    func testNotificationOpenAndFatalAreNeverHeld() {
        XCTAssertFalse(OpeningHold.shouldHold(minimumElapsed: false, roomRequested: true, fatal: false),
                       "a tapped notification goes straight to its room")
        XCTAssertFalse(OpeningHold.shouldHold(minimumElapsed: false, roomRequested: false, fatal: true),
                       "a fatal error screen is never covered")
    }

    func testMinimumIsLongEnoughToSeeButShort() {
        // 그림·워드마크·부제를 볼 만큼(≥1.5초), 시작을 막는 느낌은 없게(≤3초).
        XCTAssertGreaterThanOrEqual(OpeningHold.minimumNanoseconds, 1_500_000_000)
        XCTAssertLessThanOrEqual(OpeningHold.minimumNanoseconds, 3_000_000_000)
    }
}
