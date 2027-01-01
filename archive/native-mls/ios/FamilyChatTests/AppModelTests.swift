// 상태기계 테스트 — 가짜 엔진 + Core InMemory 스토어 + 메모리/거부 전송 (xcframework 불필요).
// 실 엔진·파일 저장소를 쓰는 통합 시나리오는 IntegrationTests.swift.
import XCTest
import FamilyMLSCore
@testable import FamilyChat

final class FakeEngine: MlsEngine {
    let identity: DeviceID
    var state: Data
    var rejectNext: String?
    init(identity: DeviceID, state: Data = Data("s0".utf8)) { self.identity = identity; self.state = state }
    func dispatch(_ method: EngineMethod, _ input: Data) throws -> Data {
        if let r = rejectNext { rejectNext = nil; throw EngineError.rejected(r) }
        if let policy = FakePolicyWire.respond(method, input) { return policy }   // #574 policy_fingerprint · sign_approval · sign_roles
        state.append(1)
        return Data("ct:".utf8) + input
    }
    func exportState() throws -> Data { state }
    func publicKey() throws -> Data { Data(repeating: 0xab, count: 32) }
    func fingerprint() throws -> String { String(repeating: "f", count: 64) }
    func hasPending() throws -> Bool { false }
    func epoch() throws -> UInt64? { nil }   // epoch 를 흉내 내지 않는다 — 어긋남 판정(#813 S1·#942 S4)에 관여하지 않음
}

struct FakeFactory: MlsEngineFactory {
    func create(identity: DeviceID) throws -> MlsEngine { FakeEngine(identity: identity) }
    func importState(identity: DeviceID, bytes: Data) throws -> MlsEngine { FakeEngine(identity: identity, state: bytes) }
}

/// listRooms 만 정해진 오류로 거부하는 전송(나머지는 메모리 릴레이).
/// #654: 방 목록 응답을 켜고 끌 수 있는 릴레이 — 오프라인으로 시작한 뒤 연결이 돌아왔을 때 실제 해제(403)를 흉내 낸다.
final class SwitchableListingRelay: InMemoryRelayWrapper {
    var listingRefusal: Error?
    override func listRooms(device: DeviceID) async throws -> RoomsResponse {
        if let listingRefusal { throw listingRefusal }
        return try await inner.listRooms(device: device)
    }
}

/// #836: 방 목록 응답(`GET /v2/rooms`)을 붙잡아 두는 릴레이 — 응답 전에 화면이 무엇인지 본다. `release()` 뒤로는 바로 답한다.
/// 요청은 메인 액터 밖(전송 호출)에서 들어오므로 상태는 잠금으로 지킨다.
final class HeldListingRelay: InMemoryRelayWrapper {
    private let lock = NSLock()
    private var held = true
    private var started = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// 지금까지 들어온 방 목록 요청 수(붙잡힌 것 포함).
    var listingsStarted: Int {
        lock.lock(); defer { lock.unlock() }
        return started
    }

    override func listRooms(device: DeviceID) async throws -> RoomsResponse {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            started += 1
            if held {
                waiters.append(continuation)
                lock.unlock()
            } else {
                lock.unlock()
                continuation.resume()
            }
        }
        return try await inner.listRooms(device: device)
    }

    func release() {
        lock.lock()
        held = false
        let pending = waiters
        waiters = []
        lock.unlock()
        for continuation in pending { continuation.resume() }
    }
}

final class RefusingRelay: InMemoryRelayWrapper {
    let error: Error
    init(_ error: Error) { self.error = error }
    override func listRooms(device: DeviceID) async throws -> RoomsResponse { throw error }
}

class InMemoryRelayWrapper: RelayTransport {
    let inner = InMemoryRelay()
    func postKeyPackages(room: RoomID, _ post: KeyPackagePost) async throws -> KeyPackagesResponse { try await inner.postKeyPackages(room: room, post) }
    func consumeKeyPackage(room: RoomID, device: DeviceID, target: DeviceID) async throws -> StoredKeyPackage? { try await inner.consumeKeyPackage(room: room, device: device, target: target) }
    func postEvent(room: RoomID, _ post: EventPost) async throws -> EventPostResponse { try await inner.postEvent(room: room, post) }
    func getEvents(room: RoomID, device: DeviceID, after: Int64, limit: Int, ack: Int64?) async throws -> EventsPage {
        try await inner.getEvents(room: room, device: device, after: after, limit: limit, ack: ack)
    }
    func closeRoom(room: RoomID, device: DeviceID) async throws { try await inner.closeRoom(room: room, device: device) }
    func listRooms(device: DeviceID) async throws -> RoomsResponse { try await inner.listRooms(device: device) }
    func registerPush(_ registration: PushRegistration) async throws { try await inner.registerPush(registration) }
    func unregisterPush(device: DeviceID) async throws { try await inner.unregisterPush(device: device) }
    func postLobbyKeyPackages(_ post: KeyPackagePost) async throws -> KeyPackagesResponse { try await inner.postLobbyKeyPackages(post) }
    func consumeLobbyKeyPackage(device: DeviceID, target: DeviceID, room: RoomID) async throws -> StoredKeyPackage? {
        try await inner.consumeLobbyKeyPackage(device: device, target: target, room: room)
    }
    func lobbyStatus(device: DeviceID) async throws -> LobbyStatus { try await inner.lobbyStatus(device: device) }
    func lobbyWelcomes(device: DeviceID) async throws -> [PendingWelcome] { try await inner.lobbyWelcomes(device: device) }
    func deleteLobbyKeyPackages(device: DeviceID) async throws -> Int { try await inner.deleteLobbyKeyPackages(device: device) }
    func postTyping(room: RoomID, device: DeviceID, clear: Bool) async throws { try await inner.postTyping(room: room, device: device, clear: clear) }
    func postRead(room: RoomID, device: DeviceID, seq: Int64) async throws -> Int64 { try await inner.postRead(room: room, device: device, seq: seq) }
    func postMute(room: RoomID, device: DeviceID, muted: Bool) async throws -> Bool { try await inner.postMute(room: room, device: device, muted: muted) }
    func postDeviceCandidate(_ post: DeviceCandidatePost) async throws -> DeviceCandidatePosted { try await inner.postDeviceCandidate(post) }
    func listDeviceCandidates(device: DeviceID) async throws -> DeviceCandidates { try await inner.listDeviceCandidates(device: device) }
    func postDeviceApproval(_ evidence: DeviceApprovalEvidence) async throws -> DevicePolicyCommit { try await inner.postDeviceApproval(evidence) }
    func postDeviceRoles(_ evidence: DeviceRolesEvidence) async throws -> DevicePolicyCommit { try await inner.postDeviceRoles(evidence) }
    func me() async throws -> MeResponse { try await inner.me() }
    /// 프로토콜 기본 구현과 같다(라우트 없는 릴레이). 여기 적어 두어야 하위 클래스가 덮을 수 있다.
    func watch(device: DeviceID, rooms: [(room: RoomID, after: Int64)], waitMilliseconds: Int, since: String?) async throws -> WatchResponse? { nil }
}

/// #690 계약 v2: 사이트 목록만 정해진 결과로 답하는 전송(나머지 라우트는 쓰지 않는다). 프로토콜 기본 구현(404)을 대신하려면
/// 이 클래스가 직접 채택해야 한다 — `InMemoryRelayWrapper` 하위 클래스의 메서드는 프로토콜 확장 기본 구현을 덮지 못한다.
final class PreviewSitesRelay: RelayTransport {
    var result: Result<PreviewSites, Error>
    private(set) var calls = 0
    init(_ result: Result<PreviewSites, Error>) { self.result = result }
    func previewSites() async throws -> PreviewSites { calls += 1; return try result.get() }
    func postKeyPackages(room: RoomID, _ post: KeyPackagePost) async throws -> KeyPackagesResponse { throw RelayError.network("n/a") }
    func consumeKeyPackage(room: RoomID, device: DeviceID, target: DeviceID) async throws -> StoredKeyPackage? { throw RelayError.network("n/a") }
    func postEvent(room: RoomID, _ post: EventPost) async throws -> EventPostResponse { throw RelayError.network("n/a") }
    func getEvents(room: RoomID, device: DeviceID, after: Int64, limit: Int, ack: Int64?) async throws -> EventsPage { throw RelayError.network("n/a") }
    func closeRoom(room: RoomID, device: DeviceID) async throws { throw RelayError.network("n/a") }
    func listRooms(device: DeviceID) async throws -> RoomsResponse { throw RelayError.network("n/a") }
    func registerPush(_ registration: PushRegistration) async throws {}
    func unregisterPush(device: DeviceID) async throws {}
}

/// #1036: 방별 GET 횟수를 센다(바퀴가 첫 페이지를 여러 작업에서 동시에 받으므로 잠근다).
final class GetCountingRelay: InMemoryRelayWrapper {
    private let lock = NSLock()
    private var counts: [RoomID: Int] = [:]
    func gets(room: RoomID) -> Int { lock.lock(); defer { lock.unlock() }; return counts[room] ?? 0 }
    override func getEvents(room: RoomID, device: DeviceID, after: Int64, limit: Int, ack: Int64?) async throws -> EventsPage {
        lock.lock(); counts[room, default: 0] += 1; lock.unlock()
        return try await inner.getEvents(room: room, device: device, after: after, limit: limit, ack: ack)
    }
}

@MainActor
final class AppModelTests: XCTestCase {
    func makeModel(rooms: [RoomRecord] = [], format: UInt32 = 2, transport: RelayTransport? = InMemoryRelay(),
                   typingInterval: TimeInterval = 3)
        -> (AppModel, InMemoryStateStore) {
        let state = InMemoryStateStore()
        var deps = AppModel.Dependencies(
            engineFactory: FakeFactory(), stateStore: state, messageStore: InMemoryMessageStore(seedRooms: rooms),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "owner-iphone-abc123" }, expectedDecryptFormat: { format },
            makeTransport: { _ in transport })
        deps.typingInterval = typingInterval
        return (AppModel(dependencies: deps), state)
    }

    func testBootstrapCreatesIdentityAndPersistsState() async throws {
        let (model, state) = makeModel()
        await model.bootstrap()
        XCTAssertEqual(model.phase, .needsLogin)
        XCTAssertEqual(model.deviceId, "owner-iphone-abc123")
        XCTAssertEqual(model.fingerprint.count, 64)
        XCTAssertEqual(try state.generation(room: Strings.identityRoom), 1, "fresh identity is persisted once")
        let json = model.registrationJSON()
        XCTAssertTrue(json.contains("\"signing_key\" : \"abab"), json)
        XCTAssertTrue(json.contains("\"actor\" : \"owner\""), json)
    }

    func testDecryptFormatMismatchIsFatal() async {
        let (model, _) = makeModel(format: 3)
        await model.bootstrap()
        XCTAssertEqual(model.phase, .fatal(Strings.decryptFormatMismatch))
    }

    func testStartupFailureIsFatalWithReason() async {
        var deps = AppModel.Dependencies(
            engineFactory: FakeFactory(), stateStore: InMemoryStateStore(), messageStore: InMemoryMessageStore(),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "owner-iphone-abc123" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in nil })
        deps.startupFailure = "keychain"
        let failing = AppModel(dependencies: deps)
        await failing.bootstrap()
        XCTAssertEqual(failing.phase, .fatal("keychain"))
    }

    func testLoginWithoutRelayURLStaysOnLogin() async {
        let (model, _) = makeModel(transport: nil)
        await model.bootstrap()
        model.login(.accessCookie("jwt"))
        XCTAssertEqual(model.phase, .needsLogin)
        XCTAssertEqual(model.lastError, Strings.relayNotConfigured)
    }

    func testRefreshReachesReadyAndHaltedRoomIsSurfaced() async {
        let halted = RoomRecord(room: "family", epoch: 1, revision: 1, haltedReason: "commit_refused", displayOrder: 0)
        let (model, _) = makeModel(rooms: [halted])
        await model.bootstrap()
        model.login(.accessCookie("jwt"))
        XCTAssertEqual(model.phase, .checking, "#654: before the first round the device is being checked, not waiting for enrollment")
        await model.refresh()
        XCTAssertEqual(model.phase, .halted("commit_refused"), "halt survives restart via MessageStore")
    }

    /// 오너 요청(build 29): 릴레이에 닿지 않으면 원문 오류 대신 「연결 중입니다…」, 다시 닿으면 사라진다.
    func testUnreachableRelayShowsConnectingNotRawError() async throws {
        let relay = InMemoryRelay()
        let (model, _) = makeModel(transport: relay)
        await model.bootstrap(); model.login(.bearer("t"))
        await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertFalse(model.reconnecting)
        try await relay.stop()
        await model.refresh()
        XCTAssertTrue(model.reconnecting)
        XCTAssertNil(model.lastError, "no raw network error on screen")
        try await relay.start()
        await model.refresh()
        XCTAssertFalse(model.reconnecting, "one successful round clears it")
        XCTAssertNil(model.lastError)
    }

    // MARK: - #654 첫 확인이 릴레이에 닿지 않아도 등록 화면으로 가지 않는다

    private var knownFamily: RoomRecord { RoomRecord(room: "family", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0) }

    /// 오너 보고 2026-11-02: 등록된 기기(저장된 방 있음)가 릴레이에 닿지 않는 채로 열리면 「이 기기 등록」이 떴다(해제된 것처럼).
    /// 이제 첫 확인 전은 `.checking`(오프닝), 닿지 않으면 방 목록 + 「연결 중」, 다시 닿으면 배너가 사라진다.
    func testOfflineStartOfEnrolledDeviceShowsRoomsWithConnecting() async throws {
        let relay = InMemoryRelay()
        let (model, _) = makeModel(rooms: [knownFamily], transport: relay)
        try await relay.stop()
        await model.bootstrap(); model.login(.bearer("t"))
        XCTAssertEqual(model.phase, .checking)
        await model.refresh()
        XCTAssertEqual(model.phase, .ready, "an unreachable first check must not look like a revoked device")
        XCTAssertTrue(model.reconnecting, "the room list shows the connecting banner")
        XCTAssertTrue(model.settled)
        XCTAssertNil(model.lastError, "no raw network error on screen")
        XCTAssertEqual(model.rooms.map(\.room), ["family"])
        try await relay.start()
        try await postMomMessage(relay, 1)
        await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertFalse(model.reconnecting, "one successful round clears the banner")
    }

    /// 오프라인으로 열려 방 목록에 있다가 연결이 돌아왔는데 정말 해제된 기기(403 device_subject_mismatch)면 그때 등록 화면.
    func testOfflineStartThenRevokedDeviceGoesToEnrollment() async throws {
        let relay = SwitchableListingRelay()
        let (model, _) = makeModel(rooms: [knownFamily], transport: relay)
        try await relay.inner.stop()
        await model.bootstrap(); model.login(.bearer("t"))
        await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        try await relay.inner.start()
        relay.listingRefusal = RelayError.refused(code: "device_subject_mismatch", status: 403)
        await model.refresh()
        XCTAssertEqual(model.phase, .needsEnrollment, "the relay's real answer still wins")
    }

    /// 저장된 방이 없는 새 기기는 종전처럼 등록 화면(보일 목록이 없고, 새 기기는 대개 아직 미등록이다).
    func testOfflineStartOfNewDeviceStaysOnEnrollment() async throws {
        let relay = InMemoryRelay()
        let (model, _) = makeModel(transport: relay)
        try await relay.stop()
        await model.bootstrap(); model.login(.bearer("t"))
        await model.refresh()
        XCTAssertEqual(model.phase, .needsEnrollment)
        XCTAssertTrue(model.settled)
    }

    /// 저장된 ⛔ 정지는 오프라인 시작에서도 그대로 보인다(재시작 뒤 유지 규칙).
    func testOfflineStartKeepsHaltedRoomSurfaced() async throws {
        let halted = RoomRecord(room: "family", epoch: 1, revision: 1, haltedReason: "commit_refused", displayOrder: 0)
        let relay = InMemoryRelay()
        let (model, _) = makeModel(rooms: [halted], transport: relay)
        try await relay.stop()
        await model.bootstrap(); model.login(.bearer("t"))
        await model.refresh()
        XCTAssertEqual(model.phase, .halted("commit_refused"))
        XCTAssertTrue(model.reconnecting)
    }

    /// RootView 8초 상한(`openingTimedOut`): 첫 확인이 아직 안 끝났으면(요청이 늦다) 같은 규칙. 확인이 끝난 뒤에는 아무것도 바꾸지 않는다.
    func testOpeningTimeoutWhileCheckingFollowsSameRule() async throws {
        let relay = InMemoryRelay()
        let (withRooms, _) = makeModel(rooms: [knownFamily], transport: relay)
        await withRooms.bootstrap(); withRooms.login(.bearer("t"))
        withRooms.openingTimedOut()
        XCTAssertEqual(withRooms.phase, .ready)
        XCTAssertTrue(withRooms.reconnecting)
        try await postMomMessage(relay, 1)   // 빈 방 로그는 404 no_such_room — 글 하나로 정상 바퀴를 만든다
        await withRooms.refresh()
        XCTAssertFalse(withRooms.reconnecting, "the late round decides — reachable now")

        let (fresh, _) = makeModel()
        await fresh.bootstrap(); fresh.login(.bearer("t"))
        fresh.openingTimedOut()
        XCTAssertEqual(fresh.phase, .needsEnrollment)

        let (enrolling, _) = makeModel(transport: RefusingRelay(RelayError.refused(code: "device_subject_mismatch", status: 403)))
        await enrolling.bootstrap(); enrolling.login(.bearer("t"))
        await enrolling.refresh()
        XCTAssertEqual(enrolling.phase, .needsEnrollment)
        enrolling.openingTimedOut()
        XCTAssertEqual(enrolling.phase, .needsEnrollment)
        XCTAssertFalse(enrolling.reconnecting, "after the check settled the timeout changes nothing")
    }

    // MARK: - #836 저장된 방·대화로 먼저 그리기 + 시작 계측

    /// 지난 실행의 세션(Keychain)이 남은 차가운 시작 — `bootstrap` 이 스스로 로그인한다(테스트가 `login` 을 부르지 않는다).
    private func coldStartModel(rooms: [RoomRecord], transport: RelayTransport) -> AppModel {
        var deps = AppModel.Dependencies(
            engineFactory: FakeFactory(), stateStore: InMemoryStateStore(), messageStore: InMemoryMessageStore(seedRooms: rooms),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "owner-iphone-abc123" }, expectedDecryptFormat: { 2 },
            makeTransport: { _ in transport })
        deps.credentials = InMemoryCredentialStore(.bearer("t"))
        return AppModel(dependencies: deps)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(nanoseconds: 2_000_000) }
    }

    private func startupLines(_ model: AppModel) -> [String] { model.diagnostics.filter { $0.contains("startup:") } }

    /// 수용 기준: 저장된 방이 있는 기기는 방 목록 응답 **전에** 방 목록을 보인다(「연결 중」과 함께). 첫 바퀴는 뒤에서 돌고,
    /// 답이 오면 같은 목록이 제자리에서 맞춰지고 「연결 중」이 내려간다. 진단 기록에 첫 화면(stored)·첫 동기화 줄이 남는다.
    func testColdStartWithStoredRoomsShowsTheListBeforeTheRoomListAnswer() async throws {
        let relay = HeldListingRelay()
        try await postMomMessage(relay.inner, 1)   // 빈 방 로그는 404 no_such_room — 글 하나로 정상 바퀴를 만든다
        let model = coldStartModel(rooms: [knownFamily], transport: relay)
        await model.bootstrap()
        XCTAssertEqual(model.phase, .ready, "stored rooms are shown without waiting for the relay")
        XCTAssertEqual(model.listedRooms.map(\.room), ["family"])
        XCTAssertTrue(model.reconnecting, "the list shows 「연결 중」 until the first round answers")
        XCTAssertTrue(model.awaitingFirstRound)
        XCTAssertFalse(model.settled)
        XCTAssertEqual(relay.listingsStarted, 0, "drawn before any relay request")

        let round = Task { await model.refresh() }
        try await waitUntil { relay.listingsStarted == 1 }
        XCTAssertEqual(relay.listingsStarted, 1, "the first round runs in the background")
        XCTAssertEqual(model.phase, .ready, "still the stored list while the room-list answer is held")
        XCTAssertTrue(model.reconnecting)
        relay.release()
        await round.value

        XCTAssertEqual(model.phase, .ready)
        XCTAssertFalse(model.reconnecting, "the first answer clears the connecting banner")
        XCTAssertFalse(model.awaitingFirstRound)
        XCTAssertTrue(model.settled)
        XCTAssertEqual(model.rooms.map(\.room), ["family"], "reconciled in place — no duplicate room")

        XCTAssertEqual(model.startup.firstScreen?.screen, "stored")
        let stages = model.startup.firstScreen?.stages.map(\.name) ?? []
        XCTAssertEqual(Array(stages.prefix(3)), ["launch", "identity", "rooms"])
        XCTAssertFalse(stages.contains("listing"), "no relay stage in a stored first screen: \(stages)")
        XCTAssertEqual(model.startup.firstSync?.screen, "ready")
        let lines = startupLines(model)
        XCTAssertEqual(lines.count, 2, "\(lines)")
        XCTAssertTrue(lines.first?.contains("startup: first screen ") == true, "\(lines)")
        XCTAssertTrue(lines.first?.contains(" ms (stored) — launch ") == true, "\(lines)")
        XCTAssertTrue(lines.last?.contains("startup: first sync ") == true, "\(lines)")
        XCTAssertTrue(lines.last?.hasSuffix(" ms (ready)") == true, "\(lines)")
        XCTAssertTrue(model.diagnosticsReport().contains("\nstartup: first screen "), "the copied report keeps it in the header")
        // #1029: 글 파싱 캐시 합계 한 줄도 머리에(글 내용 없음 — 숫자와 캐시 이름뿐).
        XCTAssertTrue(model.diagnosticsReport().contains("\ntext-cache: hit "), model.diagnosticsReport())

        await model.refresh()
        XCTAssertEqual(startupLines(model).count, 2, "later rounds record nothing more")
    }

    /// 등록이 해제된 기기(403 device_subject_mismatch): 저장된 목록이 먼저 보였다가 첫 바퀴의 답에서 등록 화면으로 — 종전과 같은 끝.
    func testColdStartWithStoredRoomsThenRevokedDeviceGoesToEnrollment() async throws {
        let relay = SwitchableListingRelay()
        relay.listingRefusal = RelayError.refused(code: "device_subject_mismatch", status: 403)
        let model = coldStartModel(rooms: [knownFamily], transport: relay)
        await model.bootstrap()
        XCTAssertEqual(model.phase, .ready)
        await model.refresh()
        XCTAssertEqual(model.phase, .needsEnrollment, "the relay's real answer still wins")
        XCTAssertFalse(model.reconnecting, "the relay answered")
        XCTAssertFalse(model.awaitingFirstRound)
        XCTAssertEqual(model.startup.firstSync?.screen, "enroll")
    }

    /// 세션이 만료됐으면(401) 저장된 목록 뒤 로그인 화면 — 종전(오프닝 → 로그인)과 같은 끝.
    func testColdStartWithStoredRoomsThenExpiredSessionGoesToLogin() async throws {
        let relay = SwitchableListingRelay()
        relay.listingRefusal = RelayError.unauthorized
        let model = coldStartModel(rooms: [knownFamily], transport: relay)
        await model.bootstrap()
        XCTAssertEqual(model.phase, .ready)
        await model.refresh()
        XCTAssertEqual(model.phase, .needsLogin)
        XCTAssertEqual(model.lastError, Strings.sessionExpired)
        XCTAssertEqual(model.startup.firstSync?.screen, "login")
    }

    /// 오프라인 시작(저장된 방 있음): 응답 없이 바로 목록 + 「연결 중」, 첫 바퀴가 닿지 않아도 그대로(원문 오류 없음), 닿으면 내려간다 — #654 와 같은 끝.
    func testColdStartWithStoredRoomsWhileOfflineKeepsTheListWithConnecting() async throws {
        let relay = InMemoryRelay()
        try await relay.stop()
        let model = coldStartModel(rooms: [knownFamily], transport: relay)
        await model.bootstrap()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertTrue(model.reconnecting)
        await model.refresh()
        XCTAssertEqual(model.phase, .ready, "an unreachable first round must not look like a revoked device")
        XCTAssertTrue(model.reconnecting)
        XCTAssertNil(model.lastError, "no raw network error on screen")
        XCTAssertTrue(model.settled)
        XCTAssertEqual(model.startup.firstSync?.screen, "offline")
        try await relay.start()
        try await postMomMessage(relay, 1)
        await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertFalse(model.reconnecting, "one successful round clears the banner")
    }

    /// 저장된 ⛔ 정지도 응답 전에 바로 보인다(재시작 뒤 유지 규칙).
    func testColdStartWithAStoredHaltShowsItBeforeTheAnswer() async {
        let halted = RoomRecord(room: "family", epoch: 1, revision: 1, haltedReason: "commit_refused", displayOrder: 0)
        let relay = HeldListingRelay()
        let model = coldStartModel(rooms: [halted], transport: relay)
        await model.bootstrap()
        XCTAssertEqual(model.phase, .halted("commit_refused"))
        XCTAssertEqual(model.startup.firstScreen?.screen, "stored")
        XCTAssertEqual(relay.listingsStarted, 0)
    }

    /// 새 기기(저장된 방 없음)는 종전처럼 응답을 기다린다: 방 목록 응답 전에는 오프닝(`.checking`), 응답 뒤에 그린다(network).
    func testColdStartWithoutStoredRoomsWaitsForTheRelayAsBefore() async throws {
        let relay = HeldListingRelay()
        let model = coldStartModel(rooms: [], transport: relay)
        await model.bootstrap()
        XCTAssertEqual(model.phase, .checking)
        XCTAssertFalse(model.awaitingFirstRound)
        XCTAssertNil(model.startup.firstScreen, "still on the opening")

        let round = Task { await model.refresh() }
        try await waitUntil { relay.listingsStarted == 1 }
        XCTAssertEqual(model.phase, .checking, "nothing to show until the relay answers")
        relay.release()
        await round.value

        XCTAssertEqual(model.phase, .ready)
        XCTAssertFalse(model.reconnecting)
        XCTAssertEqual(model.startup.firstScreen?.screen, "network")
        let stages = model.startup.firstScreen?.stages.map(\.name) ?? []
        XCTAssertEqual(Array(stages.prefix(5)), ["launch", "identity", "rooms", "listing", "sync"])
        XCTAssertNil(model.startup.firstSync, "drawn after the answer — no separate first-sync line")
        let lines = startupLines(model)
        XCTAssertEqual(lines.count, 1, "\(lines)")
        XCTAssertTrue(lines.first?.contains(" ms (network) — launch ") == true, "\(lines)")
    }

    /// 로그인 화면을 거친 시작(첫 실행·세션 만료 뒤)은 종전처럼 첫 확인까지 오프닝 — 저장분 먼저는 저장된 세션의 차가운 시작에만.
    /// 첫 화면 줄은 그 로그인 화면에서 끝난다.
    func testLoginFromTheLoginScreenStillChecksFirst() async {
        let (model, _) = makeModel(rooms: [knownFamily])
        await model.bootstrap()
        XCTAssertEqual(model.phase, .needsLogin)
        XCTAssertEqual(model.startup.firstScreen?.screen, "login")
        model.login(.bearer("t"))
        XCTAssertEqual(model.phase, .checking)
        XCTAssertFalse(model.awaitingFirstRound)
        XCTAssertFalse(model.reconnecting)
    }

    // MARK: - 타이핑 (#562)

    /// 릴레이에 이 방의 로그가 있어야 GET /events 가 페이지(와 `typing`)를 준다 — 빈 방은 404 no_such_room. 다른 기기의 글 하나를
    /// 올려 두고(참여 전이라 읽지 않는다), 방 기록은 아는 방으로 시드한다(목록에 없어도 동기화한다).
    private func readyModel(relay: InMemoryRelay, typingInterval: TimeInterval = 3) async throws -> AppModel {
        let known = RoomRecord(room: "family", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)
        let (model, _) = makeModel(rooms: [known], transport: relay, typingInterval: typingInterval)
        await model.bootstrap(); model.login(.bearer("t"))
        _ = try await relay.postEvent(room: "family", EventPost(device: "mom-iphone-1", clientId: "mom-iphone-1-c1", kind: .application,
                                                                epoch: 0, bytes: Data("hi".utf8)))
        await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        return model
    }

    // MARK: #1036 첫 동기화 방별 시간

    /// 앱을 켠 뒤 첫 성공 바퀴에만 방별 줄과 요약이 진단 기록에 남는다(다음 바퀴는 다시 재지 않는다).
    func testFirstSyncTimingIsRecordedOnceForTheFirstRound() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay)
        var report = model.diagnosticsReport()
        XCTAssertTrue(report.contains("\nfirst-sync rooms: 1 (skipped 0) · total "), report)
        XCTAssertTrue(report.contains(" first-sync family: "), "the room line is in the log: \(report)")
        XCTAssertTrue(report.contains(" ms — prep ") && report.contains(" · get ") && report.contains(" · apply "), report)
        await model.refresh()
        report = model.diagnosticsReport()
        XCTAssertEqual(report.components(separatedBy: " first-sync family: ").count - 1, 1, "later rounds are not timed")
    }

    /// 닿지 않은 첫 바퀴는 재지 않는다 — 다시 닿은 첫 성공 바퀴가 잰다.
    func testFirstSyncTimingWaitsForASuccessfulRound() async throws {
        let relay = InMemoryRelay()
        let known = RoomRecord(room: "family", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)
        let (model, _) = makeModel(rooms: [known], transport: relay)
        try await relay.stop()
        await model.bootstrap(); model.login(.bearer("t"))
        await model.refresh()
        XCTAssertTrue(model.reconnecting)
        XCTAssertFalse(model.diagnosticsReport().contains("first-sync"), "an unreachable round records nothing")
        try await relay.start()
        await model.refresh()
        XCTAssertTrue(model.diagnosticsReport().contains("\nfirst-sync rooms: 1 "), model.diagnosticsReport())
    }

    // MARK: #1036 첫 페이지 동시 받기

    /// 바퀴는 GET 할 방의 첫 페이지를 먼저 동시에 받고 방 순서대로 처리한다 — 한 바퀴에 방마다 GET 은 한 번(다시 받지 않는다),
    /// 받은 페이지는 처리되고(이벤트 수), 계측 요약에 동시 받기의 실제 경과 시간(fetch-wall)이 붙는다.
    func testRoundFetchesEachRoomOnceAndKeepsTheMessages() async throws {
        let relay = GetCountingRelay()
        let known = RoomRecord(room: "family", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)
        let (model, _) = makeModel(rooms: [known], transport: relay)
        await model.bootstrap(); model.login(.bearer("t"))
        _ = try await relay.inner.postEvent(room: "family", EventPost(device: "mom-iphone-1", clientId: "mom-iphone-1-c1", kind: .application,
                                                                      epoch: 0, bytes: Data("hi".utf8)))
        await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(relay.gets(room: "family"), 1, "one GET for the room in the round — the prefetched page is used")
        // 이 구성에서 기기는 그 방 그룹의 멤버가 아니어서 받은 글이 저장 글이 되지는 않는다 — 받은 이벤트 수(계측 줄)로 본다.
        let report = model.diagnosticsReport()
        XCTAssertTrue(report.contains(" · fetch-wall "), report)
        XCTAssertTrue(report.contains(" first-sync family: ") && report.contains(" · events 1 · pages 1"), report)

        _ = try await relay.inner.postEvent(room: "family", EventPost(device: "mom-iphone-1", clientId: "mom-iphone-1-c2", kind: .application,
                                                                      epoch: 0, bytes: Data("again".utf8)))
        await model.refresh()
        XCTAssertEqual(relay.gets(room: "family"), 2, "the next round fetches the room once again")
    }

    // MARK: status-v1 (#560)

    /// 작업 상태 임시 말풍선: 보낸이별 최신 1개, 그 보낸이의 다음 **저장된** 글(답)이 오면 사라지고, 5분 뒤 사라진다. 저장소에는 아무것도 쓰지 않는다.
    func testAgentStatusIsTransientPerSenderAndClearedByTheReply() async throws {
        let store = InMemoryMessageStore()
        let deps = AppModel.Dependencies(
            engineFactory: FakeFactory(), stateStore: InMemoryStateStore(), messageStore: store,
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "owner-iphone-abc123" }, expectedDecryptFormat: { 2 },
            makeTransport: { _ in InMemoryRelay() })
        let model = AppModel(dependencies: deps)
        let now = Date()
        let bot = "dungae-bot"
        try model.updateAgentStatuses("family", [AgentStatusLine(sender: bot, text: "⏳ Working — 5s", seq: 10, sentAt: now),
                                                 AgentStatusLine(sender: bot, text: "⏳ Working — 10s | Bash: ls", seq: 11, sentAt: now)], now: now)
        XCTAssertEqual(model.agentStatuses["family"]?.map(\.text), ["⏳ Working — 10s | Bash: ls"], "one bubble per sender, newest text")
        XCTAssertEqual(try store.messages(room: "family", after: 0, limit: 10), [], "a status is never stored")
        // 사람의 글은 에이전트 말풍선을 지우지 않는다.
        try store.insert(MessageRecord(room: "family", seq: 12, senderDevice: "owner-iphone-abc123", clientId: "c1", kind: .text,
                                       body: "또?", attachment: nil, receivedAt: now, decryptedBy: .app))
        try model.updateAgentStatuses("family", [], now: now)
        XCTAssertEqual(model.agentStatuses["family"]?.count, 1)
        // 같은 보낸이의 답(더 큰 seq)이 저장되면 사라진다 — NSE 가 저장했어도 같다(저장소를 본다).
        try store.insert(MessageRecord(room: "family", seq: 13, senderDevice: bot, clientId: "\(bot)-echo-1", kind: .text,
                                       body: "답", attachment: nil, receivedAt: now, decryptedBy: .nse))
        try model.updateAgentStatuses("family", [], now: now)
        XCTAssertNil(model.agentStatuses["family"])
        // 답이 없으면 5분 뒤 사라진다.
        try model.updateAgentStatuses("family", [AgentStatusLine(sender: bot, text: "⏳ Working — 5s", seq: 14, sentAt: now)], now: now)
        XCTAssertEqual(model.agentStatuses["family"]?.count, 1)
        try model.updateAgentStatuses("family", [], now: now.addingTimeInterval(AgentStatusBoard.ttl + 1))
        XCTAssertNil(model.agentStatuses["family"])
    }

    func testTypingFromRelayIsSurfacedPerRoomAndCleared() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay)
        XCTAssertEqual(model.typing["family"], [], "a page without anyone typing yields an empty list, not nil")
        relay.setTyping(room: "family", devices: ["mom-iphone-1", model.deviceId])
        await model.refresh()
        XCTAssertEqual(model.typing["family"], ["mom-iphone-1"], "the relay never echoes the reader itself")
        relay.setTyping(room: "family", devices: [])
        await model.refresh()
        XCTAssertEqual(model.typing["family"], [])
    }

    func testTypingExpiresOnTheRelay() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay)
        let start = Date()
        relay.now = { start }
        relay.setTyping(room: "family", devices: ["mom-iphone-1"])
        await model.refresh()
        XCTAssertEqual(model.typing["family"], ["mom-iphone-1"])
        relay.now = { start.addingTimeInterval(7) }   // TTL 6s 지남
        await model.refresh()
        XCTAssertEqual(model.typing["family"], [])
    }

    func testNoteTypingIsThrottledPerRoomAndClearResetsTheWindow() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay)
        model.noteTyping(room: "family")
        model.noteTyping(room: "family")
        await model.typingInFlight?.value
        XCTAssertEqual(relay.typingPosts.count, 1, "interval 3s: the second change within the window does not post")
        XCTAssertEqual(relay.typingPosts.first?.room, "family")
        XCTAssertEqual(relay.typingPosts.first?.device, model.deviceId)
        XCTAssertEqual(relay.typingPosts.first?.clear, false)
        model.noteTyping(room: "family", clear: true)
        await model.typingInFlight?.value
        XCTAssertEqual(relay.typingPosts.count, 2)
        XCTAssertEqual(relay.typingPosts.last?.clear, true)
        model.noteTyping(room: "family", clear: true)
        await model.typingInFlight?.value
        XCTAssertEqual(relay.typingPosts.count, 2, "nothing to clear after a clear — no round trip")
        model.noteTyping(room: "family")
        await model.typingInFlight?.value
        XCTAssertEqual(relay.typingPosts.count, 3, "a clear resets the window")
    }

    func testNoteTypingWithZeroIntervalPostsEveryChange() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay, typingInterval: 0)
        model.noteTyping(room: "family")
        await model.typingInFlight?.value
        model.noteTyping(room: "family")
        await model.typingInFlight?.value
        XCTAssertEqual(relay.typingPosts.count, 2)
    }

    func testNoteTypingNeedsReadyPhaseAndReachableRelay() async throws {
        let relay = InMemoryRelay()
        let (model, _) = makeModel(transport: relay, typingInterval: 0)
        await model.bootstrap(); model.login(.bearer("t"))
        XCTAssertEqual(model.phase, .checking, "#654: before the first round the device is being checked, not waiting for enrollment")
        model.noteTyping(room: "family")
        await model.typingInFlight?.value
        XCTAssertTrue(relay.typingPosts.isEmpty, "not before the first successful round")
        await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        try await relay.stop()
        await model.refresh()
        XCTAssertTrue(model.reconnecting)
        model.noteTyping(room: "family")
        await model.typingInFlight?.value
        XCTAssertTrue(relay.typingPosts.isEmpty, "not while reconnecting")
        try await relay.start()
        await model.refresh()
        XCTAssertFalse(model.reconnecting)
        model.noteTyping(room: "family")
        await model.typingInFlight?.value
        XCTAssertEqual(relay.typingPosts.count, 1)
    }

    func testTypingIsDroppedWhenTheRelayBecomesUnreachable() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay)
        relay.setTyping(room: "family", devices: ["mom-iphone-1"])
        await model.refresh()
        XCTAssertEqual(model.typing["family"], ["mom-iphone-1"])
        try await relay.stop()
        await model.refresh()
        XCTAssertTrue(model.reconnecting)
        XCTAssertTrue(model.typing.isEmpty, "a stale 「입력중…」 must not survive a lost connection")
    }

    func testTypingRouteMissingOnOldRelayStopsFurtherPosts() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay, typingInterval: 0)
        relay.failNextTypingPosts([.refused(code: "http_404", status: 404)])
        model.noteTyping(room: "family")
        await model.typingInFlight?.value
        model.noteTyping(room: "family")
        await model.typingInFlight?.value
        model.noteTyping(room: "family", clear: true)
        await model.typingInFlight?.value
        XCTAssertEqual(relay.typingPosts.count, 1, "404 on the route = old relay; off for the session")
        // 다시 로그인하면(새 전송) 다시 묻는다.
        model.login(.bearer("t2"))
        await model.refresh()
        model.noteTyping(room: "family")
        await model.typingInFlight?.value
        XCTAssertEqual(relay.typingPosts.count, 2)
    }

    func testTypingNoSuchRoomIsNotTreatedAsMissingRoute() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay, typingInterval: 0)
        relay.failNextTypingPosts([.refused(code: "no_such_room", status: 404)])
        model.noteTyping(room: "family")
        await model.typingInFlight?.value
        model.noteTyping(room: "family")
        await model.typingInFlight?.value
        XCTAssertEqual(relay.typingPosts.count, 2, "a room that is not on the relay yet does not switch typing off")
    }

    // MARK: - 방별 알림 설정 (server/mute.go)

    /// 릴레이 `GET /events` 의 `muted` 는 같은 사람(actor)의 값이다 — 다른 사람이 끈 것은 내 것이 아니고, 로그아웃하면 버린다.
    func testRelayMutedIsSurfacedPerActorAndDroppedOnLogout() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay)
        XCTAssertEqual(model.relayMuted["family"], false, "a relay that sends the key yields a known value (button shown)")
        _ = try await relay.postMute(room: "family", device: "mom-iphone-1", muted: true)
        await model.refresh()
        XCTAssertEqual(model.relayMuted["family"], false, "another actor's setting is not mine")
        _ = try await relay.postMute(room: "family", device: "owner-pc", muted: true)
        await model.refresh()
        XCTAssertEqual(model.relayMuted["family"], true, "my other device muted the room")
        model.logout()
        XCTAssertTrue(model.relayMuted.isEmpty)
    }

    func testSetMutedPostsAndRollsBackOnFailure() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay)
        let ok = await model.setMuted(room: "family", muted: true)
        XCTAssertTrue(ok)
        XCTAssertEqual(relay.mutePosts.count, 1)
        XCTAssertEqual(relay.mutePosts.first?.device, model.deviceId)
        XCTAssertEqual(relay.mutePosts.first?.muted, true)
        XCTAssertEqual(model.relayMuted["family"], true)
        await model.refresh()
        XCTAssertEqual(model.relayMuted["family"], true, "the relay keeps it across a sync")
        relay.failNextMutePosts([.refused(code: "not_a_member", status: 403)])
        let refused = await model.setMuted(room: "family", muted: false)
        XCTAssertFalse(refused)
        XCTAssertEqual(model.relayMuted["family"], true, "a refused change is rolled back")
        let unknown = await model.setMuted(room: "other", muted: true)
        XCTAssertFalse(unknown, "a room whose setting is unknown is left alone")
        XCTAssertEqual(relay.mutePosts.count, 2, "no round trip for the unknown room")
    }

    // MARK: - 읽음 위치 공유 (#571 B)

    /// 다른 기기의 글 하나를 더 올린다(seq = 지금까지의 수 + 1) — 읽음 위치를 그만큼 올릴 수 있게.
    private func postMomMessage(_ relay: InMemoryRelay, _ n: Int) async throws {
        _ = try await relay.postEvent(room: "family", EventPost(device: "mom-iphone-1", clientId: "mom-iphone-1-c\(n)", kind: .application,
                                                                epoch: 0, bytes: Data("hi\(n)".utf8)))
    }

    /// 릴레이 `GET /events` 의 `read_seq`(같은 사람의 어느 기기든 본 위치)는 방별로 오르기만 한다; 다른 사람의 값은 내 것이 아니다.
    func testRelayReadSeqIsSurfacedPerRoomAndNeverShrinks() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay)
        XCTAssertEqual(model.relayReadSeq["family"] ?? 0, 0, "nothing read yet")
        relay.setRead(room: "family", device: "mom-iphone-1", seq: 1)   // 다른 사람(mom) — 이 기기(owner)의 값이 아니다
        await model.refresh()
        XCTAssertEqual(model.relayReadSeq["family"] ?? 0, 0, "another actor's read position is not mine")
        relay.setRead(room: "family", device: "owner-pc", seq: 1)   // 같은 사람(owner)의 다른 기기
        await model.refresh()
        XCTAssertEqual(model.relayReadSeq["family"], 1)
        model.logout()
        XCTAssertTrue(model.relayReadSeq.isEmpty, "logout drops the relay value (prefs keep the merged max)")
    }

    func testNoteReadPostsOncePerSeqAndTakesTheRelaysHigherAnswer() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay)
        model.noteRead(room: "family", seq: 0)
        await model.readInFlight?.value
        XCTAssertTrue(relay.readPosts.isEmpty, "seq 0 = nothing seen; no round trip")
        model.noteRead(room: "family", seq: 1)
        model.noteRead(room: "family", seq: 1)
        await model.readInFlight?.value
        XCTAssertEqual(relay.readPosts.count, 1, "the same seq is posted once")
        XCTAssertEqual(relay.readPosts.first?.room, "family")
        XCTAssertEqual(relay.readPosts.first?.device, model.deviceId)
        XCTAssertEqual(relay.readPosts.first?.seq, 1)
        XCTAssertEqual(model.relayReadSeq["family"], 1, "the 200 read_seq is applied")
        // 같은 사람의 다른 기기가 더 멀리 봤다: 응답 read_seq 가 올린 값보다 크다 → 그 값. 그 이하의 seq 는 다시 보내지 않는다.
        try await postMomMessage(relay, 2)
        try await postMomMessage(relay, 3)
        relay.setRead(room: "family", device: "owner-pc", seq: 3)
        model.noteRead(room: "family", seq: 2)
        await model.readInFlight?.value
        XCTAssertEqual(relay.readPosts.count, 2)
        XCTAssertEqual(relay.readPosts.last?.seq, 2)
        XCTAssertEqual(model.relayReadSeq["family"], 3, "another device of mine got further — the relay's answer wins")
        model.noteRead(room: "family", seq: 3)
        await model.readInFlight?.value
        XCTAssertEqual(relay.readPosts.count, 2, "the relay already knows 3 — no round trip")
    }

    func testNoteReadNeedsReadyPhaseAndReachableRelay() async throws {
        let relay = InMemoryRelay()
        let known = RoomRecord(room: "family", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)
        let (model, _) = makeModel(rooms: [known], transport: relay)
        await model.bootstrap(); model.login(.bearer("t"))
        try await postMomMessage(relay, 1)
        XCTAssertEqual(model.phase, .checking, "#654: before the first round the device is being checked, not waiting for enrollment")
        model.noteRead(room: "family", seq: 1)
        await model.readInFlight?.value
        XCTAssertTrue(relay.readPosts.isEmpty, "not before the first successful round")
        await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        try await relay.stop()
        await model.refresh()
        XCTAssertTrue(model.reconnecting)
        model.noteRead(room: "family", seq: 1)
        await model.readInFlight?.value
        XCTAssertTrue(relay.readPosts.isEmpty, "not while reconnecting")
        try await relay.start()
        await model.refresh()
        XCTAssertFalse(model.reconnecting)
        model.noteRead(room: "family", seq: 1)
        await model.readInFlight?.value
        XCTAssertEqual(relay.readPosts.count, 1)
    }

    func testReadRouteMissingOnOldRelayStopsFurtherPosts() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay)
        relay.failNextReadPosts([.refused(code: "http_404", status: 404)])
        model.noteRead(room: "family", seq: 1)
        await model.readInFlight?.value
        try await postMomMessage(relay, 2)
        model.noteRead(room: "family", seq: 2)
        await model.readInFlight?.value
        XCTAssertEqual(relay.readPosts.count, 1, "404 on the route = old relay; off for the session")
        XCTAssertEqual(model.relayReadSeq["family"] ?? 0, 0, "a failed post applies nothing")
        // 다시 로그인하면(새 전송) 다시 묻는다.
        model.login(.bearer("t2"))
        await model.refresh()
        model.noteRead(room: "family", seq: 2)
        await model.readInFlight?.value
        XCTAssertEqual(relay.readPosts.count, 2)
        XCTAssertEqual(model.relayReadSeq["family"], 2)
    }

    func testReadNoSuchRoomIsNotTreatedAsMissingRoute() async throws {
        let relay = InMemoryRelay()
        let model = try await readyModel(relay: relay)
        relay.failNextReadPosts([.refused(code: "no_such_room", status: 404)])
        model.noteRead(room: "family", seq: 1)
        await model.readInFlight?.value
        try await postMomMessage(relay, 2)
        model.noteRead(room: "family", seq: 2)
        await model.readInFlight?.value
        XCTAssertEqual(relay.readPosts.count, 2, "a room that is not on the relay yet does not switch read sharing off")
    }

    func testConnectionIssueClassification() async {
        let cancelled = RelayError.network(#"Error Domain=NSURLErrorDomain Code=-999 "취소됨" UserInfo={…}"#)
        XCTAssertEqual(ConnectionIssue.classify(cancelled, taskCancelled: false), .cancelled, "build 29 screenshot")
        XCTAssertEqual(ConnectionIssue.classify(CancellationError(), taskCancelled: false), .cancelled)
        XCTAssertEqual(ConnectionIssue.classify(URLError(.cancelled), taskCancelled: false), .cancelled)
        XCTAssertEqual(ConnectionIssue.classify(RelayError.network("relay down"), taskCancelled: true), .cancelled, "the screen task was cancelled")
        XCTAssertEqual(ConnectionIssue.classify(URLError(.notConnectedToInternet), taskCancelled: false), .unreachable)
        XCTAssertEqual(ConnectionIssue.classify(RelayError.network("Error Domain=NSURLErrorDomain Code=-1005"), taskCancelled: false), .unreachable)
        XCTAssertEqual(ConnectionIssue.classify(RelayError.refused(code: "bad_gateway", status: 502), taskCancelled: false), .unreachable)
        XCTAssertEqual(ConnectionIssue.classify(RelayError.network("bad relay url: x /v2"), taskCancelled: false), .other)
        XCTAssertEqual(ConnectionIssue.classify(RelayError.refused(code: "not_a_member", status: 403), taskCancelled: false), .other)
        XCTAssertEqual(ConnectionIssue.classify(RelayError.decoding("x"), taskCancelled: false), .other)
    }

    func testRefreshWithNoRoomsIsReady() async {
        let (model, _) = makeModel()
        await model.bootstrap(); model.login(.bearer("t"))
        XCTAssertFalse(model.settled, "#414: before the first refresh the screen shows the opening, not enrollment")
        await model.refresh()
        XCTAssertTrue(model.settled)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNil(model.lastError)
    }

    func testUnregisteredDeviceWaitsForOperator() async {
        let (model, _) = makeModel(transport: RefusingRelay(RelayError.refused(code: "device_subject_mismatch", status: 403)))
        await model.bootstrap(); model.login(.bearer("t"))
        await model.refresh()
        XCTAssertEqual(model.phase, .needsEnrollment)
        XCTAssertTrue(model.settled, "#414: a real 'not enrolled' answer is shown, not hidden behind the opening")
        XCTAssertFalse(model.registrationJSON().isEmpty)
    }

    func testExpiredSessionReturnsToLogin() async {
        let (model, _) = makeModel(transport: RefusingRelay(RelayError.unauthorized))
        await model.bootstrap(); model.login(.bearer("t"))
        await model.refresh()
        XCTAssertEqual(model.phase, .needsLogin)
        XCTAssertNil(model.credential)
        XCTAssertEqual(model.lastError, Strings.sessionExpired)
    }

    func testRelayWithoutRoomListingStillSyncsKnownRooms() async {
        let known = RoomRecord(room: "family", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)
        let (model, _) = makeModel(rooms: [known], transport: RefusingRelay(RelayError.refused(code: "http_404", status: 404)))
        await model.bootstrap(); model.login(.bearer("t"))
        await model.refresh()
        XCTAssertEqual(model.phase, .ready, "404 on /v2/rooms = old relay; known rooms still sync (\(model.lastError ?? "-"))")
    }

    func testSendBeforeReadyDoesNothing() async {
        let (model, _) = makeModel()
        await model.bootstrap(); model.login(.bearer("t"))
        let outcome = await model.send(room: "family", text: "x")
        XCTAssertNil(outcome)
    }

    func testSeededFactoryStartsRoomsFromTheIdentitySlot() async throws {
        let seed = Data("identity-slot".utf8)
        let factory = SeededEngineFactory(base: FakeFactory()) { seed }
        let room = try factory.create(identity: "owner-iphone-abc123") as? FakeEngine
        XCTAssertEqual(room?.state, seed, "a new room state is the identity slot, not a fresh identity")
    }

    /// `header.payload.sig` 꼴의 가짜 CF Access JWT(서명 없음 — 앱은 검증하지 않고 `sub` 만 읽는다).
    static func accessJWT(sub: String) -> String {
        func b64url(_ s: String) -> String {
            Data(s.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        return b64url("{\"alg\":\"RS256\"}") + "." + b64url("{\"sub\":\"\(sub)\",\"email\":\"o@example.com\"}") + ".c2ln"
    }

    func testLoginFillsEnrollmentSubjectFromAccessJWT() async {
        let (model, _) = makeModel()
        await model.bootstrap()
        XCTAssertEqual(model.registration?.subject, "", "before login the app does not know the subject")
        model.login(.accessCookie(Self.accessJWT(sub: "cf-sub-7c1f")))
        XCTAssertEqual(model.registration?.subject, "cf-sub-7c1f")
        XCTAssertTrue(model.registrationJSON().contains("\"subject\" : \"cf-sub-7c1f\""), model.registrationJSON())
        XCTAssertEqual(model.fingerprint, model.registration?.fingerprint, "only the subject changes; the key material does not")
        model.login(.bearer(Self.accessJWT(sub: "")))
        XCTAssertEqual(model.registration?.subject, "", "a service token (empty sub) leaves the subject for the operator")
    }

    func testRequestJoinPublishesKeyPackageAndListsRoom() async throws {
        let relay = InMemoryRelay()
        let (model, _) = makeModel(transport: relay)
        await model.bootstrap(); model.login(.bearer("t"))
        XCTAssertFalse(model.canRequestJoin, "no join request while enrollment is still unconfirmed")
        await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertTrue(model.canRequestJoin)
        try await model.requestJoin(room: "family")
        XCTAssertEqual(model.rooms.map(\.room), ["family"], "the requested room shows up at once")
        let listing = try await relay.listRooms(device: model.deviceId)
        XCTAssertEqual(listing.rooms.map(\.room), ["family"])
        XCTAssertEqual(listing.rooms.first?.keypackagesOutstanding, 1, "exactly one key package was published")
        XCTAssertEqual(listing.rooms.first?.member, false, "publishing is not joining — the inviter's commit does that")
    }

    func testLogoutKeepsIdentity() async {
        let (model, _) = makeModel()
        await model.bootstrap(); model.login(.bearer("t"))
        let fp = model.fingerprint
        model.logout()
        XCTAssertEqual(model.phase, .needsLogin)
        XCTAssertEqual(model.fingerprint, fp)
    }

    // MARK: 서버 선택·전환 (#584 PR 2)

    private static let found = ServerInfo(baseURL: URL(string: "https://relay.example.com")!, name: "집", discoveredVia: .wellKnown)

    private func serverModel(server: ServerSelection?, store: InMemoryServerStore = InMemoryServerStore(), actor: String? = "owner",
                             discover: @escaping (String) async -> Result<ServerInfo, ServerDiscoveryFailure> = { _ in .success(AppModelTests.found) })
        -> (AppModel, InMemoryCredentialStore, InMemoryServerStore) {
        let credentials = InMemoryCredentialStore()
        var deps = AppModel.Dependencies(
            engineFactory: FakeFactory(), stateStore: InMemoryStateStore(), messageStore: InMemoryMessageStore(),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "owner-iphone-abc123" }, expectedDecryptFormat: { 2 },
            makeTransport: { _ in InMemoryRelay() })
        deps.credentials = credentials
        deps.actorStore = InMemoryActorStore(actor)
        deps.server = server
        deps.serverStore = store
        deps.discoverServer = discover
        return (AppModel(dependencies: deps), credentials, store)
    }

    func testBootstrapNeedsServerWhenNothingIsSelectedAndNoDefault() async {
        let (model, _, _) = serverModel(server: nil, actor: nil)
        await model.bootstrap()
        XCTAssertEqual(model.phase, .needsServer, "App Store build, first run: pick a server before anything else")
        XCTAssertEqual(model.deviceId, "", "no identity is created without a server scope")
        XCTAssertNil(model.server)
        // 서버 전에는 이름도 로그인도 받지 않는다
        let chosen = await model.chooseActor("mom")
        XCTAssertFalse(chosen)
        XCTAssertEqual(model.phase, .needsServer)
    }

    func testBuildDefaultOrSavedSelectionSkipsTheServerScreen() async {
        let (fromDefault, _, _) = serverModel(server: ServerSelection(defaultURL: URL(string: "https://family.example.com")!))
        await fromDefault.bootstrap()
        XCTAssertEqual(fromDefault.phase, .needsLogin, "family TestFlight: FC_RELAY_URL default is adopted silently")
        XCTAssertEqual(fromDefault.server?.discoveredVia, .buildDefault)

        let saved = ServerSelection(info: Self.found, at: Date(timeIntervalSince1970: 5))
        let (fromStore, _, _) = serverModel(server: saved, store: InMemoryServerStore(.selected(saved)), actor: nil)
        await fromStore.bootstrap()
        XCTAssertEqual(fromStore.phase, .needsActor, "selected server, fresh scope → actor name next")
    }

    private final class Calls { var raw: [String] = [] }

    func testDiscoverThenSelectServerContinuesTheExistingFlow() async {
        let asked = Calls()
        let (model, _, store) = serverModel(server: nil, actor: nil, discover: { raw in asked.raw.append(raw); return .success(AppModelTests.found) })
        await model.bootstrap()
        await model.discoverServer("hande://server?url=example.com")
        XCTAssertEqual(asked.raw, ["example.com"], "a pasted hande://server link is unwrapped before discovery")
        XCTAssertEqual(model.serverCandidate, Self.found)
        XCTAssertNil(model.lastError)
        XCTAssertFalse(model.discovering)

        await model.selectServer(Self.found)
        XCTAssertEqual(model.phase, .needsActor, "new scope is empty → actor name → login → enrollment")
        XCTAssertEqual(model.server?.baseURL, Self.found.baseURL)
        XCTAssertEqual(model.server?.name, "집")
        XCTAssertEqual(model.relayURL, Self.found.baseURL, "login sheet opens the chosen relay")
        if case .selected(let selection) = store.load() { XCTAssertEqual(selection.baseURL, Self.found.baseURL) } else { XCTFail("selection persisted") }
        XCTAssertNil(model.serverCandidate)
        let chosen = await model.chooseActor("mom")
        XCTAssertTrue(chosen)
        XCTAssertEqual(model.phase, .needsLogin)
    }

    func testDiscoverFailureIsShownAndNothingIsSelected() async {
        let (model, _, store) = serverModel(server: nil, actor: nil, discover: { _ in .failure(.notFound(host: "nowhere.example")) })
        await model.bootstrap()
        await model.discoverServer("nowhere.example")
        XCTAssertNil(model.serverCandidate)
        XCTAssertEqual(model.lastError, Strings.serverDiscoveryFailure(.notFound(host: "nowhere.example")))
        XCTAssertEqual(model.phase, .needsServer)
        XCTAssertEqual(store.load(), .unset)
        // 선택 화면이 아니면 탐색하지 않는다
        let (ready, _, _) = serverModel(server: .testing)
        await ready.bootstrap()
        await ready.discoverServer("example.com")
        XCTAssertNil(ready.serverCandidate)
    }

    func testChangeServerLogsOutClearsTheSelectionAndStartsTheNextScopeEmpty() async {
        let (model, credentials, store) = serverModel(server: .testing, store: InMemoryServerStore(.selected(.testing)))
        await model.bootstrap(); model.login(.bearer("jwt")); await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNotNil(credentials.load())
        let oldDevice = model.deviceId

        await model.changeServer()
        XCTAssertEqual(model.phase, .needsServer)
        XCTAssertNil(credentials.load(), "logged out: this scope's credential is deleted")
        XCTAssertEqual(store.load(), .cleared, "next launch must not fall back to the build default")
        XCTAssertNil(model.server); XCTAssertNil(model.relayURL)
        XCTAssertEqual(model.deviceId, ""); XCTAssertEqual(model.fingerprint, "")
        XCTAssertTrue(model.rooms.isEmpty)
        XCTAssertEqual(model.pushStatus, .off)
        XCTAssertFalse(oldDevice.isEmpty)

        // 다시 고르면 그 서버로 시작을 이어 간다(테스트 의존성은 그 자리에서 바뀐다 — live 는 reopen 으로 새 스코프 저장소를 연다)
        await model.selectServer(Self.found)
        XCTAssertEqual(model.phase, .needsLogin)
        XCTAssertEqual(model.server?.baseURL, Self.found.baseURL)
    }

    func testReopenHookRebuildsDependenciesForTheNewScope() async {
        // reopen = live() 의 자리: 새 스코프의 저장소·identity·actor 를 다시 조립한다
        let reopened = Calls()
        var template = AppModel.Dependencies(
            engineFactory: FakeFactory(), stateStore: InMemoryStateStore(), messageStore: InMemoryMessageStore(),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "mom-iphone-000001" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in InMemoryRelay() })
        template.server = nil
        template.actorStore = InMemoryActorStore(nil)
        let base = template
        var deps = template
        deps.reopen = { selection in
            reopened.raw.append(selection?.baseURL.absoluteString ?? "nil")
            var next = base
            next.server = selection
            next.actorStore = InMemoryActorStore("mom")
            next.relayURL = selection?.baseURL
            return next
        }
        let reopening = AppModel(dependencies: deps)
        await reopening.bootstrap()
        XCTAssertEqual(reopening.phase, .needsServer)
        await reopening.selectServer(Self.found)
        XCTAssertEqual(reopened.raw, [Self.found.baseURL.absoluteString])
        XCTAssertEqual(reopening.phase, .needsLogin, "the reopened scope already has an actor")
        XCTAssertEqual(reopening.deviceId, "mom-iphone-000001")
        XCTAssertEqual(reopening.relayURL, Self.found.baseURL)
    }

    // MARK: - #690 미리보기 사이트 목록 (세션당 한 번, 실패는 폴백)

    func testPreviewSitesLoadOncePerLoginAndFallBackOnFailure() async {
        let sites = PreviewSites(sites: [
            PreviewSite(id: "youtube", name: "YouTube", hosts: ["youtube.com", "youtu.be"], preview: true),
            PreviewSite(id: "threads", name: "Threads", hosts: ["threads.net"], preview: false),
        ])
        let relay = PreviewSitesRelay(.success(sites))
        let (model, _) = makeModel(transport: relay)
        await model.bootstrap()
        XCTAssertEqual(model.previewSites, .fallback, "로그인 전 = 내장 폴백")
        XCTAssertEqual(relay.calls, 0)

        model.login(.bearer("t"))
        XCTAssertEqual(model.previewSites, .fallback, "받기 전 = 폴백")
        await model.previewSitesLoad?.value
        XCTAssertEqual(model.previewSites, sites)
        XCTAssertEqual(relay.calls, 1)
        await Task.yield()
        XCTAssertEqual(relay.calls, 1, "세션 동안 다시 묻지 않는다")

        // 새 세션(다시 로그인) = 다시 묻는다. 404(옛 릴레이·플래그 꺼짐)·디코드 실패·네트워크 → 폴백.
        for failure in [RelayError.refused(code: "http_404", status: 404), .decoding("PreviewSites"), .network("offline")] {
            relay.result = .success(sites)
            model.login(.bearer("t"))
            await model.previewSitesLoad?.value
            XCTAssertEqual(model.previewSites, sites)
            relay.result = .failure(failure)
            model.login(.bearer("t"))
            await model.previewSitesLoad?.value
            XCTAssertEqual(model.previewSites, .fallback, "\(failure) → 폴백")
        }
        XCTAssertEqual(relay.calls, 7)
    }

    func testPreviewSitesFromAnOldTransportAreIgnored() async {
        let sites = PreviewSites(sites: [PreviewSite(id: "github", name: "GitHub", hosts: ["github.com"], preview: true)])
        let relay = PreviewSitesRelay(.success(sites))
        let (model, _) = makeModel(transport: relay)
        await model.bootstrap()
        model.login(.bearer("t"))
        let load = model.previewSitesLoad
        model.logout()
        await load?.value
        XCTAssertEqual(model.previewSites, .fallback, "로그아웃 뒤 도착한 목록은 버린다")
    }
}
