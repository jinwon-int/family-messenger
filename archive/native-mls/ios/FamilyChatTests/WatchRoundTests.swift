// 전면 반복(`runForeground`)과 `/v2/watch`: 릴레이가 알려 준 방을 실제로 다시 읽는지, 에이전트가 일하는 동안(typing)에도 즉시 전달을 쓰는지,
// 백그라운드로 가면 기다리던 요청을 끊고 복귀 뒤 곧바로 새로 기다리는지.
import XCTest
import FamilyMLSCore
@testable import FamilyChat

/// 첫 `/v2/watch` 들은 각본대로 답하고, 각본이 끝나면 취소될 때까지 매달린다(실제 전송처럼 취소를 `RelayError.network` 로 바꿔 던진다).
final class WatchRelay: InMemoryRelayWrapper {
    private let lock = NSLock()
    private var waits: [Int] = []
    private var cancels = 0
    private var script: [() async throws -> WatchResponse] = []

    var watchWaits: [Int] { lock.withLock { waits } }
    var cancelled: Int { lock.withLock { cancels } }
    func onWatch(_ step: @escaping () async throws -> WatchResponse) { lock.withLock { script.append(step) } }

    override func watch(device: DeviceID, rooms: [(room: RoomID, after: Int64)], waitMilliseconds: Int, since: String?) async throws -> WatchResponse? {
        let step = lock.withLock { () -> (() async throws -> WatchResponse)? in
            waits.append(waitMilliseconds)
            return script.isEmpty ? nil : script.removeFirst()
        }
        if let step { return try await step() }
        do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch {
            lock.withLock { cancels += 1 }
            throw RelayError.network("cancelled")
        }
        return WatchResponse()
    }
}

@MainActor
final class WatchRoundTests: XCTestCase {
    private var loop: Task<Void, Never>?

    override func tearDown() async throws {
        loop?.cancel()
        await loop?.value
        loop = nil
    }

    /// `family` 가 릴레이 목록에 있고 커서가 마지막 seq 에 맞은 기기 — 보이지 않으면 바퀴가 GET 을 건너뛴다.
    private func primedModel() async -> (AppModel, WatchRelay) {
        let relay = WatchRelay()
        relay.inner.reportsLastSeq = true
        let deps = AppModel.Dependencies(
            engineFactory: MemberFakeFactory(), stateStore: InMemoryStateStore(),
            messageStore: InMemoryMessageStore(seedRooms: [RoomRecord(room: "family", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)]),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "mom-iphone-a1b2c3" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in relay })
        let model = AppModel(dependencies: deps)
        await model.bootstrap(); model.login(.bearer("t")); await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        guard case .sent? = await model.send(room: "family", text: "hi") else { XCTFail("\(String(describing: model.lastError))"); return (model, relay) }
        await model.refresh()
        return (model, relay)
    }

    private func waitUntil(_ what: String, timeout: TimeInterval = 10, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return XCTFail("timed out waiting: \(what)") }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    /// 다른 기기의 읽음은 행이 없다(`last_seq` 그대로) — 릴레이가 바뀌었다고 알린 방은 보이지 않아도 GET 해서 「새 글」을 내린다.
    func testARoomTheRelayReportsAsChangedIsFetchedEvenWithoutNewEvents() async {
        let (model, relay) = await primedModel()
        XCTAssertEqual(model.relayReadSeq["family"] ?? 0, 0)
        relay.onWatch {
            _ = try await relay.inner.postRead(room: "family", device: "mom-pc-9", seq: 1)
            return WatchResponse(changed: ["family"], since: "b.1")
        }
        loop = Task { await model.runForeground() }
        await waitUntil("the other device's read position arrives") { model.relayReadSeq["family"] == 1 }
        // 한 번 읽은 뒤에는 다시 건너뛴다 — 알림 하나가 매 바퀴의 GET 이 되지 않는다.
        let skipped = model.skippedRoomSyncs
        await model.refresh()
        XCTAssertEqual(model.skippedRoomSyncs, skipped + 1)
    }

    /// 에이전트는 일하는 내내 typing 을 보낸다 — 그동안에도 고정 주기로 떨어지지 않고 짧은 watch 로 기다린다.
    func testSomeoneTypingKeepsTheWatchWithAShorterWait() async {
        let (model, relay) = await primedModel()
        model.roomShown("family")
        relay.inner.setTyping(room: "family", devices: ["bangtong-bot"])
        loop = Task { await model.runForeground() }
        await waitUntil("the watch starts") { !relay.watchWaits.isEmpty }
        XCTAssertEqual(model.typing["family"], ["bangtong-bot"])
        XCTAssertEqual(relay.watchWaits.first, WatchWaiter.typingWaitMilliseconds)
    }

    func testGoingToTheBackgroundCutsTheWatchAndComingBackStartsANewOne() async {
        let (model, relay) = await primedModel()
        loop = Task { await model.runForeground() }
        await waitUntil("the watch is parked") { relay.watchWaits.count == 1 }
        XCTAssertEqual(relay.watchWaits.first, WatchWaiter.waitMilliseconds)
        await model.backgrounded()
        await waitUntil("the parked request is cancelled") { relay.cancelled == 1 }
        XCTAssertEqual(relay.watchWaits.count, 1, "no new watch in the background")
        await model.foregrounded()
        await waitUntil("a new watch right after coming back", timeout: 3) { relay.watchWaits.count == 2 }
    }
}
