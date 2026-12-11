// #1036: 첫 동기화 방별 시간(진단 기록) — 줄 모양 · 요약 · 건너뛴 방 · 상한.
import XCTest
@testable import FamilyMLSCore

final class FirstSyncTimingTests: XCTestCase {
    func testRoomLineShowsEachStageInMilliseconds() {
        let room = FirstSyncTiming.Room(name: "family-acc", prep: 0.04, get: 0.64, apply: 0.42, after: 0.08, events: 12, pages: 1)
        XCTAssertEqual(FirstSyncTiming.line(room),
                       "first-sync family-acc: 1180 ms — prep 40 · get 640 · apply 420 · after 80 · events 12 · pages 1")
        XCTAssertEqual(FirstSyncTiming.line(FirstSyncTiming.Room(name: "fleet-alerts", skipped: true)),
                       "first-sync fleet-alerts: skipped (nothing new)")
    }

    func testSummaryAddsUpTheRoomsAndNamesTheSlowest() {
        var timing = FirstSyncTiming()
        timing.listing = 0.41
        timing.total = 3.0
        timing.add(.init(name: "dungae", prep: 0.1, get: 1.0, apply: 0.9, after: 0.1, events: 689, pages: 2))
        timing.add(.init(name: "family", prep: 0.05, get: 0.3, apply: 0.1, after: 0.05, events: 3, pages: 1))
        timing.add(.init(name: "agents", skipped: true))
        XCTAssertEqual(timing.summary,
                       "first-sync rooms: 3 (skipped 1) · total 3000 ms — listing 410 · prep 150 · get 1300 · apply 1000 · after 150 · events 692 · slowest dungae 2100")
        XCTAssertEqual(timing.roomLines.count, 3)
    }

    /// #1036: 첫 페이지를 동시에 받았으면 실제 경과 시간(fetch-wall)을 함께 — 방별 get 합은 겹쳐 있어 이보다 크다.
    func testSummaryShowsTheFetchWallWhenPagesWereFetchedTogether() {
        var timing = FirstSyncTiming()
        timing.listing = 0.6; timing.total = 3.0; timing.fetchWall = 1.0
        timing.add(.init(name: "a", get: 0.9, apply: 0.03, events: 5, pages: 1))
        timing.add(.init(name: "b", get: 0.8, apply: 0.02, events: 2, pages: 1))
        XCTAssertEqual(timing.summary,
                       "first-sync rooms: 2 (skipped 0) · total 3000 ms — listing 600 · fetch-wall 1000 · prep 0 · get 1700 · apply 50 · after 0 · events 7 · slowest a 930")
    }

    func testEmptyTimingHasNoSummaryAndNegativeValuesClampToZero() {
        XCTAssertNil(FirstSyncTiming().summary)
        let odd = FirstSyncTiming.Room(name: "x", prep: -1, get: -0.5, apply: 0, after: 0, events: -3, pages: -1)
        XCTAssertEqual(FirstSyncTiming.line(odd), "first-sync x: 0 ms — prep 0 · get 0 · apply 0 · after 0 · events 0 · pages 0")
    }

    func testRoomLinesAreCapped() {
        var timing = FirstSyncTiming()
        for i in 0..<(FirstSyncTiming.maxRooms + 5) { timing.add(.init(name: "r\(i)")) }
        XCTAssertEqual(timing.rooms.count, FirstSyncTiming.maxRooms)
    }
}
