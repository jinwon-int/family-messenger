import XCTest
@testable import FamilyMLSCore

/// 사진 선택 창의 선택 규칙(오너 요청 2026-12-14) — `PickerSelection`.
final class PickerSelectionTests: XCTestCase {
    func testTapTogglesAndRenumbersInPickOrder() {
        var s = PickerSelection<Int>(limit: 20)
        XCTAssertTrue(s.toggle(5))
        XCTAssertTrue(s.toggle(2))
        XCTAssertTrue(s.toggle(9))
        XCTAssertEqual(s.order, [5, 2, 9], "numbers follow the pick order, not the grid order")
        XCTAssertEqual(s.number(of: 2), 2)
        XCTAssertTrue(s.toggle(5))
        XCTAssertEqual(s.order, [2, 9])
        XCTAssertEqual(s.number(of: 9), 2, "later numbers move up when one is removed")
        XCTAssertNil(s.number(of: 5))
    }

    func testTheLimitStopsTaps() {
        var s = PickerSelection<Int>(limit: 3, order: [1, 2, 3])
        XCTAssertTrue(s.isFull)
        XCTAssertFalse(s.toggle(4))
        XCTAssertEqual(s.order, [1, 2, 3])
        XCTAssertTrue(s.toggle(2), "removing still works at the limit")
        XCTAssertTrue(s.toggle(4))
        XCTAssertEqual(s.order, [1, 3, 4])
        XCTAssertEqual(PickerSelection<Int>(limit: 2, order: [7, 8, 9]).order, [7, 8], "an initial order is cut at the limit")
    }

    /// 끌기(고르기): 시작 칸부터 지금 칸까지 — 앞으로 끌면 오름차순, 뒤로 끌면 시작 칸에서 가까운 순서로 번호.
    func testDragSelectsTheSpanFromTheStartCell() {
        var s = PickerSelection<Int>(limit: 20, order: [40])
        let drag = s.beginDrag(on: 10)
        XCTAssertTrue(drag.selecting)
        s.applyDrag(drag, over: [10, 11, 12, 13])
        XCTAssertEqual(s.order, [40, 10, 11, 12, 13])
        // 손가락이 되돌아오면 범위가 준 만큼 끌기 전 상태로.
        s.applyDrag(drag, over: [10, 11])
        XCTAssertEqual(s.order, [40, 10, 11])
        // 시작 칸보다 앞쪽으로 넘어가면 시작 칸에서 가까운 칸부터.
        s.applyDrag(drag, over: [10, 9, 8])
        XCTAssertEqual(s.order, [40, 10, 9, 8])
        // 이미 고른 칸이 범위에 있어도 번호는 그대로.
        var t = PickerSelection<Int>(limit: 20, order: [12])
        t.applyDrag(t.beginDrag(on: 10), over: [10, 11, 12, 13])
        XCTAssertEqual(t.order, [12, 10, 11, 13])
    }

    /// 끌기(빼기): 고른 칸에서 시작하면 범위의 고른 칸을 뺀다 — 되돌아오면 다시 살아난다.
    func testDragFromASelectedCellDeselectsTheSpan() {
        var s = PickerSelection<Int>(limit: 20, order: [3, 4, 5, 6, 20])
        let drag = s.beginDrag(on: 4)
        XCTAssertFalse(drag.selecting)
        s.applyDrag(drag, over: [4, 5, 6, 7])
        XCTAssertEqual(s.order, [3, 20])
        s.applyDrag(drag, over: [4])
        XCTAssertEqual(s.order, [3, 5, 6, 20], "shrinking the span restores the rest in their old order")
    }

    func testDragStopsAtTheLimitAndReportsIt() {
        var s = PickerSelection<Int>(limit: 4, order: [100])
        let drag = s.beginDrag(on: 1)
        XCTAssertTrue(s.applyDrag(drag, over: Array(1...10)), "the span had more than the limit allows")
        XCTAssertEqual(s.order, [100, 1, 2, 3])
        XCTAssertFalse(s.applyDrag(drag, over: [1, 2]), "within the limit")
        XCTAssertEqual(s.order, [100, 1, 2])
        // 상한에서 범위의 나머지가 이미 고른 칸뿐이면 알리지 않는다.
        var full = PickerSelection<Int>(limit: 2, order: [1, 2])
        XCTAssertFalse(full.applyDrag(full.beginDrag(on: 1), over: [1, 2]))
    }

    /// 뷰는 지연 시퀀스(보관함에서 칸마다 식별자를 꺼낸다)를 넘긴다 — 고르기는 상한에서 더 읽지 않는다.
    func testDragReadsALazySpanOnlyUpToTheLimit() {
        var s = PickerSelection<Int>(limit: 3)
        var read = 0
        let span = (0..<1000).lazy.map { (index: Int) -> Int in read += 1; return index }
        s.applyDrag(s.beginDrag(on: 0), over: span)
        XCTAssertEqual(s.order, [0, 1, 2])
        XCTAssertEqual(read, 4, "stops at the first cell past the limit")
    }

    func testKeepOnlyDropsVanishedPhotos() {
        var s = PickerSelection<String>(limit: 20, order: ["a", "b", "c"])
        s.keepOnly { $0 != "b" }
        XCTAssertEqual(s.order, ["a", "c"])
        XCTAssertEqual(s.number(of: "c"), 2)
    }
}
