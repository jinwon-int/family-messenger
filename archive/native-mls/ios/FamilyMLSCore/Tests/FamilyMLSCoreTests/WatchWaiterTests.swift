// #755 3단계: 바퀴 사이 `/v2/watch` 대기(`WatchWaiter`) — 모드 전환·최소 간격·미지원 재확인·오류·취소·방 상한.
import XCTest
@testable import FamilyMLSCore

final class WatchWaiterTests: XCTestCase {
    /// `watch` 만 각본대로 답하는 전송 대역(나머지 라우트는 쓰지 않는다).
    private final class Scripted: RelayTransport {
        enum Step { case answer(WatchResponse?, spend: TimeInterval), fail(Error) }
        var steps: [Step]
        var calls: [(device: DeviceID, rooms: [(room: RoomID, after: Int64)], wait: Int, since: String?)] = []
        let clock: FakeClock
        init(_ steps: [Step], clock: FakeClock) { self.steps = steps; self.clock = clock }

        func watch(device: DeviceID, rooms: [(room: RoomID, after: Int64)], waitMilliseconds: Int, since: String?) async throws -> WatchResponse? {
            calls.append((device: device, rooms: rooms, wait: waitMilliseconds, since: since))
            switch steps.removeFirst() {
            case .answer(let response, let spend): clock.t += spend; return response
            case .fail(let error): throw error
            }
        }
        func postKeyPackages(room: RoomID, _ post: KeyPackagePost) async throws -> KeyPackagesResponse { KeyPackagesResponse(stored: 0, duplicates: 0) }
        func consumeKeyPackage(room: RoomID, device: DeviceID, target: DeviceID) async throws -> StoredKeyPackage? { nil }
        func postEvent(room: RoomID, _ post: EventPost) async throws -> EventPostResponse { throw RelayError.network("n/a") }
        func getEvents(room: RoomID, device: DeviceID, after: Int64, limit: Int, ack: Int64?) async throws -> EventsPage { throw RelayError.network("n/a") }
        func closeRoom(room: RoomID, device: DeviceID) async throws {}
        func listRooms(device: DeviceID) async throws -> RoomsResponse { RoomsResponse(rooms: []) }
        func registerPush(_ registration: PushRegistration) async throws {}
        func unregisterPush(device: DeviceID) async throws {}
    }

    private final class FakeClock {
        var t: TimeInterval = 1_000_000
        var sleeps: [TimeInterval] = []
        var now: Date { Date(timeIntervalSince1970: t) }
    }

    private func waiter(_ clock: FakeClock) -> WatchWaiter {
        WatchWaiter(now: { clock.now }, sleep: { clock.sleeps.append($0); clock.t += $0 })
    }

    private let rooms: [(room: RoomID, after: Int64)] = [(room: "family", after: 7), (room: "sogyo", after: 3)]

    func testChangedRoomsReturnAndWatchingTurnsOn() async throws {
        let clock = FakeClock()
        let relay = Scripted([.answer(WatchResponse(changed: ["family"]), spend: 3)], clock: clock)
        let w = waiter(clock)
        let changed = try await w.wait(transport: relay, device: "owner-iphone", rooms: rooms, pollInterval: 4)
        XCTAssertEqual(changed, ["family"])
        XCTAssertTrue(w.watching)
        XCTAssertEqual(relay.calls.count, 1)
        XCTAssertEqual(relay.calls[0].device, "owner-iphone")
        XCTAssertEqual(relay.calls[0].wait, WatchWaiter.waitMilliseconds)
        XCTAssertEqual(relay.calls[0].rooms.map { $0.room }, ["family", "sogyo"])
        XCTAssertEqual(relay.calls[0].rooms.map { $0.after }, [7, 3])
        XCTAssertEqual(clock.sleeps, [], "3 s 걸렸으면 추가 대기 없음")
    }

    func testMinimumGapBetweenRounds() async throws {
        let clock = FakeClock()
        let relay = Scripted([.answer(WatchResponse(changed: ["family"]), spend: 0.2)], clock: clock)
        _ = try await waiter(clock).wait(transport: relay, device: "d", rooms: rooms, pollInterval: 4)
        XCTAssertEqual(clock.sleeps.count, 1)
        XCTAssertEqual(clock.sleeps[0], WatchWaiter.minGap - 0.2, accuracy: 0.0001)
    }

    func testOldRelayFallsBackAndReprobesLater() async throws {
        let clock = FakeClock()
        let relay = Scripted([.answer(nil, spend: 0), .answer(WatchResponse(), spend: 25)], clock: clock)
        let w = waiter(clock)
        _ = try await w.wait(transport: relay, device: "d", rooms: rooms, pollInterval: 4)
        XCTAssertFalse(w.watching)
        XCTAssertEqual(clock.sleeps, [4])
        _ = try await w.wait(transport: relay, device: "d", rooms: rooms, pollInterval: 4)
        XCTAssertEqual(relay.calls.count, 1, "재확인 전에는 다시 묻지 않는다")
        clock.t += WatchWaiter.reprobeInterval
        _ = try await w.wait(transport: relay, device: "d", rooms: rooms, pollInterval: 4)
        XCTAssertEqual(relay.calls.count, 2)
        XCTAssertTrue(w.watching)
    }

    func testErrorFallsBackThisRoundOnly() async throws {
        let clock = FakeClock()
        let relay = Scripted([.fail(RelayError.network("reset")), .answer(WatchResponse(), spend: 25)], clock: clock)
        let w = waiter(clock)
        let first = try await w.wait(transport: relay, device: "d", rooms: rooms, pollInterval: 4)
        XCTAssertEqual(first, [])
        XCTAssertFalse(w.watching)
        XCTAssertEqual(clock.sleeps, [4])
        _ = try await w.wait(transport: relay, device: "d", rooms: rooms, pollInterval: 4)
        XCTAssertTrue(w.watching, "다음 바퀴는 다시 시도")
    }

    /// #755: 받은 since 를 다음 요청에 돌려준다 — 오류가 끼어도 잃지 않고, 주지 않는 릴레이면 보내지 않는다.
    func testSinceIsSentBack() async throws {
        let clock = FakeClock()
        let relay = Scripted([.answer(WatchResponse(since: "b.1"), spend: 25), .fail(RelayError.network("reset")),
                              .answer(WatchResponse(), spend: 25), .answer(WatchResponse(), spend: 25)], clock: clock)
        let w = waiter(clock)
        for _ in 0..<4 { _ = try await w.wait(transport: relay, device: "d", rooms: rooms, pollInterval: 4) }
        XCTAssertEqual(relay.calls.map { $0.since }, [nil, "b.1", "b.1", nil])
    }

    func testCancellationPropagates() async {
        let clock = FakeClock()
        let relay = Scripted([.fail(CancellationError())], clock: clock)
        do {
            _ = try await waiter(clock).wait(transport: relay, device: "d", rooms: rooms, pollInterval: 4)
            XCTFail("취소는 던져야 한다")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(clock.sleeps, [], "취소면 대기하지 않는다")
    }

    /// 실제 전송은 취소도 `RelayError.network` 로 바꿔 던진다 — 그래도 망 오류로 세지 않는다(폴백 대기 · 모드 변경 없음).
    func testACancelledRequestReportedAsANetworkErrorIsStillACancellation() async {
        let clock = FakeClock()
        let relay = Scripted([.answer(WatchResponse(), spend: 25), .fail(RelayError.network("cancelled"))], clock: clock)
        let w = waiter(clock), rooms = self.rooms
        _ = try? await w.wait(transport: relay, device: "d", rooms: rooms, pollInterval: 4)
        XCTAssertTrue(w.watching)
        let task = Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try await w.wait(transport: relay, device: "d", rooms: rooms, pollInterval: 4); return false }
            catch { return error is CancellationError }
        }
        let cancelled = await task.value
        XCTAssertTrue(cancelled)
        XCTAssertTrue(w.watching, "the mode does not flip on a cancel")
        XCTAssertEqual(clock.sleeps, [])
    }

    /// 답을 받은 뒤 최소 간격을 기다리다 취소돼도 바뀐 방을 돌려준다 — `since` 가 이미 앞으로 가서 릴레이는 다시 알려 주지 않는다.
    func testChangedRoomsSurviveACancelDuringTheMinimumGap() async throws {
        let clock = FakeClock()
        let relay = Scripted([.answer(WatchResponse(changed: ["family"], since: "b.1"), spend: 0)], clock: clock)
        let w = WatchWaiter(now: { clock.now }, sleep: { _ in throw CancellationError() })
        let changed = try await w.wait(transport: relay, device: "d", rooms: rooms, pollInterval: 4)
        XCTAssertEqual(changed, ["family"])
    }

    func testTheCallerCanAskForAShorterWait() async throws {
        let clock = FakeClock()
        let relay = Scripted([.answer(WatchResponse(), spend: 7)], clock: clock)
        _ = try await waiter(clock).wait(transport: relay, device: "d", rooms: rooms, pollInterval: 4,
                                         waitMilliseconds: WatchWaiter.typingWaitMilliseconds)
        XCTAssertEqual(relay.calls.map { $0.wait }, [7_000])
    }

    func testNoRoomsSleepsWithoutAskingAndRoomListIsCapped() async throws {
        let clock = FakeClock()
        let none = Scripted([], clock: clock)
        _ = try await waiter(clock).wait(transport: none, device: "d", rooms: [], pollInterval: 4)
        XCTAssertEqual(none.calls.count, 0)
        XCTAssertEqual(clock.sleeps, [4])
        let many = (0..<70).map { (room: "r\($0)", after: Int64(0)) }
        let relay = Scripted([.answer(WatchResponse(), spend: 25)], clock: clock)
        _ = try await waiter(clock).wait(transport: relay, device: "d", rooms: many, pollInterval: 4)
        XCTAssertEqual(relay.calls[0].rooms.count, WatchWaiter.maxRooms)
    }
}
