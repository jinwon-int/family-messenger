// 사진 보기 좌우로 밀어 이전·다음 사진(오너 2026-12-05, #960) — 가로 최소 거리 · 가로 우세 · 방향 · 후보 순서.
import XCTest
@testable import FamilyMLSCore

final class PhotoSwipePageTests: XCTestCase {
    func testLeftSwipeGoesToNext() {
        XCTAssertEqual(PhotoSwipePage.step(dx: -60, dy: 0), 1, "exactly the minimum distance")
        XCTAssertEqual(PhotoSwipePage.step(dx: -200, dy: 30), 1)
    }

    func testRightSwipeGoesToPrevious() {
        XCTAssertEqual(PhotoSwipePage.step(dx: 60, dy: 0), -1, "exactly the minimum distance")
        XCTAssertEqual(PhotoSwipePage.step(dx: 200, dy: -30), -1)
    }

    func testShortSwipeDoesNotPage() {
        XCTAssertEqual(PhotoSwipePage.step(dx: -59.9, dy: 0), 0, "below the minimum distance, left")
        XCTAssertEqual(PhotoSwipePage.step(dx: 59.9, dy: 0), 0, "below the minimum distance, right")
        XCTAssertEqual(PhotoSwipePage.step(dx: 0, dy: 0), 0)
    }

    func testDiagonalOrVerticalSwipeDoesNotPage() {
        XCTAssertEqual(PhotoSwipePage.step(dx: -90, dy: 200), 0, "vertical — that is swipe-to-dismiss")
        XCTAssertEqual(PhotoSwipePage.step(dx: 90, dy: -60), 0, "90 is not > 60 × 1.5")
        XCTAssertEqual(PhotoSwipePage.step(dx: -90, dy: 60), 0, "90 is not > 60 × 1.5, left")
        XCTAssertEqual(PhotoSwipePage.step(dx: 91, dy: -60), -1, "just past the dominance ratio")
        XCTAssertEqual(PhotoSwipePage.step(dx: -91, dy: 60), 1, "just past the dominance ratio, left")
    }

    /// 닫기와 넘기기는 같은 끌기에서 동시에 참일 수 없다 — 둘 다 상대 축의 1.5배를 요구한다.
    func testNeverBothDismissAndPage() {
        for dx in stride(from: -300.0, through: 300, by: 7.5) {
            for dy in stride(from: -300.0, through: 300, by: 7.5) {
                XCTAssertFalse(PhotoSwipeDismiss.shouldDismiss(dx: dx, dy: dy) && PhotoSwipePage.step(dx: dx, dy: dy) != 0, "dx=\(dx) dy=\(dy)")
            }
        }
    }

    func testCandidatesNextAreNewerAscending() {
        XCTAssertEqual(PhotoSwipePage.candidates([3, 9, 5, 12, 1], from: 5, step: 1), [9, 12])
    }

    func testCandidatesPreviousAreOlderDescending() {
        XCTAssertEqual(PhotoSwipePage.candidates([3, 9, 5, 12, 1], from: 5, step: -1), [3, 1])
    }

    func testCandidatesAtEdgesAreEmpty() {
        XCTAssertEqual(PhotoSwipePage.candidates([3, 5, 9], from: 9, step: 1), [], "newest photo — nothing after")
        XCTAssertEqual(PhotoSwipePage.candidates([3, 5, 9], from: 3, step: -1), [], "oldest photo — nothing before")
        XCTAssertEqual(PhotoSwipePage.candidates([], from: 3, step: 1), [])
    }

    func testCandidatesWhenCurrentIsNotListedOrDuplicated() {
        XCTAssertEqual(PhotoSwipePage.candidates([2, 8, 8, 4], from: 5, step: 1), [8], "from not in the list; duplicates collapse")
        XCTAssertEqual(PhotoSwipePage.candidates([2, 8, 8, 4], from: 5, step: -1), [4, 2])
    }

    /// 끝에서 끌기(오너 2026-12-05 2차): 고무줄 — 같은 방향, 손가락보다 덜, 멀리 끌수록 더 무겁게, 화면 너비를 넘지 않게.
    func testEdgeOffsetFollowsLessThanFinger() {
        let width = 390.0
        XCTAssertEqual(PhotoSwipePage.edgeOffset(dx: 0, width: width), 0)
        XCTAssertEqual(PhotoSwipePage.edgeOffset(dx: 100, width: 0), 0, "no width yet — do not move")
        XCTAssertEqual(PhotoSwipePage.edgeOffset(dx: width, width: width), width * 0.55 / 1.55, accuracy: 1e-9, "a full screen of drag ≈ 0.35 screen")
        XCTAssertEqual(PhotoSwipePage.edgeOffset(dx: -width, width: width), -width * 0.55 / 1.55, accuracy: 1e-9, "mirrored to the left")
        var previous = 0.0
        for dx in stride(from: 1.0, through: 5000, by: 1) {
            let pulled = PhotoSwipePage.edgeOffset(dx: dx, width: width)
            XCTAssertGreaterThan(pulled, previous, "keeps moving the same way, dx=\(dx)")
            XCTAssertLessThan(pulled, dx * PhotoSwipePage.edgeResistance + 1e-9, "never more than resistance × finger, dx=\(dx)")
            XCTAssertLessThan(pulled, width, "never past one screen, dx=\(dx)")
            XCTAssertEqual(PhotoSwipePage.edgeOffset(dx: -dx, width: width), -pulled, accuracy: 1e-9)
            previous = pulled
        }
    }

    func testCandidatesForNoStepAreEmpty() {
        XCTAssertEqual(PhotoSwipePage.candidates([1, 2, 3], from: 2, step: 0), [])
        XCTAssertEqual(PhotoSwipePage.candidates([1, 2, 3], from: 2, step: 2), [])
    }
}
