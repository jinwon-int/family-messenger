import XCTest
import Combine
import FamilyMLSCore
@testable import FamilyChat

/// #1029 제안 2: `@Published` 는 같은 값을 넣어도 `objectWillChange` 를 보내 이 모델을 보는 화면(방 · 목록 · 설정)이 모두 다시 계산된다.
/// 빌드 166 실기기 진단 기록에서 앱을 켜고 21초 동안 같은 글을 평균 12번 다시 그렸다(`text-cache: hit 19237 · miss 1555`) — 대부분 첫
/// 동기화(24방) 중. 동기화 바퀴는 이제 값이 바뀔 때만 게시한다(`AppModel.publish`).
///
/// iOS 전용 파일이다: Linux 스모크(`scripts/linux-smoke.sh`)의 Combine 대역에는 `objectWillChange` 가 없고, 그 스크립트는 `AppModelTests` 를
/// 복사해 컴파일하므로 이 테스트를 거기에 두지 않는다.
@MainActor
final class RepublishTests: XCTestCase {
    private var subscriptions: Set<AnyCancellable> = []

    override func tearDown() {
        subscriptions = []
        super.tearDown()
    }

    private func makeModel(relay: InMemoryRelay) -> AppModel {
        let known = RoomRecord(room: "family", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)
        let deps = AppModel.Dependencies(
            engineFactory: FakeFactory(), stateStore: InMemoryStateStore(), messageStore: InMemoryMessageStore(seedRooms: [known]),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "owner-iphone-abc123" }, expectedDecryptFormat: { 2 },
            makeTransport: { _ in relay })
        return AppModel(dependencies: deps)
    }

    /// 모델의 `objectWillChange` 를 센다.
    private func counter(_ model: AppModel) -> () -> Int {
        var count = 0
        model.objectWillChange.sink { _ in count += 1 }.store(in: &subscriptions)
        return { count }
    }

    private func postMom(_ relay: InMemoryRelay, _ n: Int) async throws {
        _ = try await relay.postEvent(room: "family", EventPost(device: "mom-iphone-1", clientId: "mom-iphone-1-c\(n)", kind: .application,
                                                                epoch: 0, bytes: Data("hi\(n)".utf8)))
    }

    /// 아무것도 바뀌지 않은 바퀴는 화면에 「바뀌었다」를 알리지 않는다(종전: 매 바퀴 `settled` · `rooms` ×2 · `phase` ×2 · `reconnecting` ·
    /// `lastError` · `pushStatus` …).
    func testQuietRoundPublishesNothing() async throws {
        let relay = InMemoryRelay()
        let model = makeModel(relay: relay)
        await model.bootstrap(); model.login(.bearer("t"))
        try await postMom(relay, 1)
        await model.refresh()
        await model.refresh()   // 첫 바퀴 뒤의 일(커서 기록 등)이 한 번 더 자리 잡게
        XCTAssertEqual(model.phase, .ready)
        let published = counter(model)
        for _ in 0..<3 { await model.refresh() }
        XCTAssertEqual(published(), 0, "a round with nothing new must not redraw the screens")
    }

    /// 실제로 바뀐 것은 그대로 알린다 — 새 글(방 신호), 닿지 않음(「연결 중」), 다시 닿음.
    func testRealChangesStillPublish() async throws {
        let relay = InMemoryRelay()
        let model = makeModel(relay: relay)
        await model.bootstrap(); model.login(.bearer("t"))
        try await postMom(relay, 1)
        await model.refresh(); await model.refresh()
        let published = counter(model)

        let revision = model.roomRevision("family")
        try await postMom(relay, 2)
        await model.refresh()
        XCTAssertGreaterThan(model.roomRevision("family"), revision, "a new message bumps the room signal")
        XCTAssertGreaterThan(published(), 0)

        let beforeOffline = published()
        try await relay.stop()
        await model.refresh()
        XCTAssertTrue(model.reconnecting)
        XCTAssertGreaterThan(published(), beforeOffline, "going unreachable shows the connecting banner")

        let whileOffline = published()
        await model.refresh()
        XCTAssertTrue(model.reconnecting)
        XCTAssertEqual(published(), whileOffline, "staying unreachable does not redraw again")

        try await relay.start()
        await model.refresh()
        XCTAssertFalse(model.reconnecting, "one successful round clears the banner")
        XCTAssertGreaterThan(published(), whileOffline)
    }
}
