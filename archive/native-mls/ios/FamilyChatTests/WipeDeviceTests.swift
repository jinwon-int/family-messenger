// "이 기기 지우기"(`AppModel.wipeDevice`, §9-5) — 가짜 엔진 + 메모리 저장소(RemovableInMemoryStateStore, HaltRecoveryTests.swift) + 기록 릴레이.
// 파일 저장소·DB 의 실제 삭제는 Core `FileWipeTests`, Keychain·App Group 은 실기기 몫(증명하지 않음).
import XCTest
import FamilyMLSCore
@testable import FamilyChat

@MainActor
final class WipeDeviceTests: XCTestCase {
    private final class Fixture {
        let state = RemovableInMemoryStateStore()
        let messages = InMemoryMessageStore(seedRooms: [RoomRecord(room: "family", epoch: 2, revision: 1, haltedReason: nil, displayOrder: 0)])
        let credentials = InMemoryCredentialStore()
        let actors = InMemoryActorStore("mom")
        let relay = RecordingPushRelay()
        let pushRecords = InMemoryPushRecordStore()
        var identityCounter = 0
        var identityCleared = false
        var storageWiped = false

        @MainActor func makeModel() -> AppModel {
            var push = PushRegistrar.Dependencies(topic: "com.seoyoon-family.hande")
            push.records = pushRecords
            var deps = AppModel.Dependencies(
                engineFactory: FakeFactory(), stateStore: state, messageStore: messages,
                outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
                identityProvider: { [self] in "mom-iphone-\(String(format: "%06x", identityCounter))" },
                expectedDecryptFormat: { 2 }, makeTransport: { [relay] _ in relay }, push: push)
            deps.credentials = credentials
            deps.actorStore = actors
            deps.wipe.storage = { [self] in
                storageWiped = true
                try state.removeAllState(timeout: 1)
                messages.wipe()
            }
            deps.wipe.identity = { [self] in identityCleared = true; identityCounter += 1 }
            return AppModel(dependencies: deps)
        }
    }

    func testWipeDeviceDiscardsEverythingAndBecomesANewDevice() async throws {
        let f = Fixture()
        // 방 상태를 미리 심는다 — 가짜 릴레이는 이벤트가 없는 방에 404 를 주므로 동기화만으로는 방 상태 파일이 생기지 않는다.
        try f.state.withExclusive(room: "family", timeout: 1) { try $0.save(Data("old-group".utf8)) }
        let model = f.makeModel()
        await model.bootstrap(); model.login(.bearer("jwt")); await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.deviceId, "mom-iphone-000000")
        XCTAssertEqual(model.rooms.map(\.room), ["family"])
        XCTAssertNotNil(f.credentials.load(), "logged in: credential persisted")
        await model.pushTokenReceived(Data(repeating: 1, count: 32))
        XCTAssertEqual(f.relay.registrations.count, 1)
        XCTAssertEqual(try f.state.generation(room: Strings.identityRoom), 1)

        try await model.wipeDevice()

        XCTAssertEqual(f.relay.unregistrations, ["mom-iphone-000000"], "push DELETE for the old device, best effort")
        XCTAssertNil(f.pushRecords.load())
        XCTAssertTrue(f.storageWiped); XCTAssertTrue(f.identityCleared)
        XCTAssertTrue(f.state.removed.contains(Strings.identityRoom), "the identity slot (signing key) is gone")
        XCTAssertTrue(f.state.removed.contains("family"))
        XCTAssertNil(f.credentials.load(), "session gone")
        XCTAssertEqual(model.phase, .needsLogin, "a new device: login first, then enrolment")
        XCTAssertEqual(model.deviceId, "mom-iphone-000001", "fresh device id")
        XCTAssertEqual(model.rooms, [], "no rooms, no history")
        XCTAssertEqual(f.actors.actor, "mom", "the user name survives — same person, new device")
        XCTAssertEqual(try f.state.generation(room: Strings.identityRoom), 1, "a new identity was created and persisted once")
        XCTAssertEqual(model.fingerprint.count, 64)
        XCTAssertFalse(model.registrationJSON().isEmpty, "registration JSON for the operator is ready again")
        XCTAssertEqual(model.pushStatus, .off)
    }

    func testWipeDeviceBeforeLoginStillResetsIdentity() async throws {
        let f = Fixture()
        let model = f.makeModel()
        await model.bootstrap()
        XCTAssertEqual(model.phase, .needsLogin)
        try await model.wipeDevice()
        XCTAssertEqual(f.relay.unregistrations, [], "no transport: nothing to DELETE")
        XCTAssertEqual(model.deviceId, "mom-iphone-000001")
        XCTAssertEqual(model.phase, .needsLogin)
    }

    func testWipeDeviceIsIgnoredBeforeBootstrapAndOnFatal() async throws {
        let f = Fixture()
        let model = f.makeModel()
        try await model.wipeDevice()
        XCTAssertFalse(f.storageWiped, "nothing to wipe before bootstrap")
        XCTAssertEqual(model.phase, .starting)
    }

    func testWipeStorageFailureIsReportedToTheCaller() async {
        let f = Fixture()
        // 저장소 삭제가 실패하면 throw 한다 — 화면이 사유를 보이고 사용자가 다시 시도한다.
        var deps = AppModel.Dependencies(
            engineFactory: FakeFactory(), stateStore: f.state, messageStore: f.messages,
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "mom-iphone-000000" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in nil })
        deps.actorStore = f.actors
        deps.wipe.storage = { throw StateStoreError.lockTimeout("family") }
        let failing = AppModel(dependencies: deps)
        await failing.bootstrap()
        do { try await failing.wipeDevice(); XCTFail("expected the storage error") }
        catch { XCTAssertEqual(error as? StateStoreError, .lockTimeout("family")) }
    }

    // MARK: 등록 전 「이름 다시 입력」(#1031 B, 웹 #1021·#1023)

    /// 등록 대기(403) 기기. 기기 ID 는 지금 이름에서 만든다(live `existingOrNew` 처럼) — 이름을 바꾸면 새 ID 의 앞부분이 바뀐다.
    private final class EnrollFixture {
        let relay = RefusingRelay(RelayError.refused(code: "device_subject_mismatch", status: 403))
        let state = RemovableInMemoryStateStore()
        let messages = InMemoryMessageStore(seedRooms: [])
        let credentials = InMemoryCredentialStore()
        let actors = InMemoryActorStore("mother")   // 운영자가 정해 준 이름은 mom 인데 잘못 넣었다
        var identityCounter = 0
        var storageWiped = false

        @MainActor func makeModel() -> AppModel {
            var deps = AppModel.Dependencies(
                engineFactory: FakeFactory(), stateStore: state, messageStore: messages,
                outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
                identityProvider: { [self] in "\(actors.actor ?? "owner")-iphone-\(String(format: "%06x", identityCounter))" },
                expectedDecryptFormat: { 2 }, makeTransport: { [relay] _ in relay })
            deps.credentials = credentials
            deps.actorStore = actors
            deps.wipe.storage = { [self] in
                storageWiped = true
                try state.removeAllState(timeout: 1)
                messages.wipe()
            }
            deps.wipe.identity = { [self] in identityCounter += 1 }
            return AppModel(dependencies: deps)
        }
    }

    func testRechooseActorBeforeEnrollmentForgetsTheNameAndKeepsTheLogin() async throws {
        let f = EnrollFixture()
        f.relay.inner.seedDevice("mom-web-a")   // 같은 계정의 다른 기기(이름 mom) — 이 기기(mother)는 체인에 없다
        let model = f.makeModel()
        await model.bootstrap(); model.login(.bearer("jwt")); await model.refresh()
        XCTAssertEqual(model.phase, .needsEnrollment)
        XCTAssertEqual(model.enrollment.mode, .sibling)
        XCTAssertEqual(model.deviceId, "mother-iphone-000000")
        XCTAssertTrue(model.canRechooseActor, "never on the chain: the enrol screen offers 「이름 다시 입력」")
        let posts = f.relay.inner.candidatePosts

        try await model.rechooseActor()

        XCTAssertEqual(model.phase, .needsActor, "back to the name screen")
        XCTAssertNil(f.actors.actor, "the wrong name is gone")
        XCTAssertTrue(f.storageWiped)
        XCTAssertTrue(f.state.removed.contains(Strings.identityRoom), "the identity slot (signing key) is gone too")
        XCTAssertEqual(model.deviceId, "")
        XCTAssertFalse(model.canRechooseActor)
        XCTAssertNotNil(f.credentials.load(), "same person, same account: the session survives (web keeps its login cookie too)")
        XCTAssertEqual(f.relay.inner.candidatePosts, posts, "nothing new is posted — the old candidate expires by TTL")

        let chosen = await model.chooseActor("mom")
        XCTAssertTrue(chosen)
        XCTAssertEqual(model.deviceId, "mom-iphone-000001", "a fresh device id under the new name")
        XCTAssertEqual(model.phase, .checking, "the stored session logs in again — no login screen")
        await model.refresh()
        XCTAssertEqual(model.phase, .needsEnrollment)
        XCTAssertTrue(f.relay.inner.candidateIds().contains("mom-iphone-000001"), "the new device asks the sibling for approval")
        XCTAssertEqual(f.actors.actor, "mom")
    }

    func testRechooseActorIsRefusedWhenTheRelayCannotConfirmOrTheDeviceGotOnTheChain() async throws {
        let f = EnrollFixture()
        f.relay.inner.seedDevice("mom-web-a")
        let model = f.makeModel()
        await model.bootstrap(); model.login(.bearer("jwt")); await model.refresh()
        XCTAssertTrue(model.canRechooseActor)

        // 누르는 순간 /v2/me 를 받지 못하면 하지 않는다.
        try await f.relay.inner.stop()
        do { try await model.rechooseActor(); XCTFail("expected unavailable") }
        catch { XCTAssertEqual(error as? AppModel.RechooseError, .unavailable) }
        XCTAssertEqual(f.actors.actor, "mother"); XCTAssertFalse(f.storageWiped)
        XCTAssertEqual(model.phase, .needsEnrollment)
        try await f.relay.inner.start()

        // 화면이 본 /v2/me 뒤에 이 기기가 체인에 올랐다 — 다시 받아 보고 하지 않는다(#290 ID 재사용 금지 쪽은 「이 기기 지우기」).
        f.relay.inner.seedDevice("mother-iphone-000000")
        do { try await model.rechooseActor(); XCTFail("expected unavailable") }
        catch { XCTAssertEqual(error as? AppModel.RechooseError, .unavailable) }
        XCTAssertEqual(f.actors.actor, "mother"); XCTAssertFalse(f.storageWiped)
        XCTAssertEqual(model.deviceId, "mother-iphone-000000")
        XCTAssertFalse(model.canRechooseActor, "the fresh /v2/me hides the link")
        XCTAssertNotNil(f.credentials.load())
    }

    func testRechooseActorIsNotOfferedOnAnOldRelayForATakenIdOrOutsideEnrolment() async throws {
        // 옛 릴레이(/v2/me 가 subject 만) — 체인에 없는지 확인할 수 없다.
        let old = EnrollFixture()
        old.relay.inner.deviceStore = false
        let m1 = old.makeModel()
        await m1.bootstrap()
        do { try await m1.rechooseActor(); XCTFail("expected unavailable before login") }
        catch { XCTAssertEqual(error as? AppModel.RechooseError, .unavailable) }
        m1.login(.bearer("jwt")); await m1.refresh()
        XCTAssertEqual(m1.phase, .needsEnrollment)
        XCTAssertEqual(m1.enrollment.mode, .operatorFlow)
        XCTAssertFalse(m1.canRechooseActor, "devices missing: cannot tell")
        do { try await m1.rechooseActor(); XCTFail("expected unavailable") }
        catch { XCTAssertEqual(error as? AppModel.RechooseError, .unavailable) }
        XCTAssertEqual(old.actors.actor, "mother"); XCTAssertFalse(old.storageWiped)

        // 409 device_exists(지운 기기의 옛 ID) — 이 ID 는 「이 기기 지우기」만.
        let taken = EnrollFixture()
        taken.relay.inner.seedDevice("mother-iphone-000000", status: "revoked")
        taken.relay.inner.seedDevice("mom-web-a")
        let m2 = taken.makeModel()
        await m2.bootstrap(); m2.login(.bearer("jwt")); await m2.refresh()
        XCTAssertEqual(m2.enrollment.mode, .idTaken)
        XCTAssertFalse(m2.canRechooseActor)
        do { try await m2.rechooseActor(); XCTFail("expected unavailable") }
        catch { XCTAssertEqual(error as? AppModel.RechooseError, .unavailable) }
        XCTAssertEqual(taken.actors.actor, "mother"); XCTAssertFalse(taken.storageWiped)
    }

    // MARK: 기기 ID 저장소

    func testDefaultsActorStoreClearForgetsTheNameAndTheLegacyCopy() throws {
        let suite = "hande.tests.actor.\(UUID().uuidString)"
        let base = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { base.removePersistentDomain(forName: suite) }
        let scoped = ServerScope(baseURL: try XCTUnwrap(URL(string: "https://relay.example.com"))).defaults(base)
        let store = DefaultsActorStore(defaults: scoped)
        store.save("mother")
        base.set("mother", forKey: DefaultsActorStore.key)   // 옛 스코프 없는 사본(이관 전 설치)
        XCTAssertEqual(store.actor, "mother")
        store.clear()
        XCTAssertNil(store.actor)
        XCTAssertNil(base.object(forKey: DefaultsActorStore.key), "the legacy copy cannot come back through migration")
        // 기기 ID 가 남아 있으면 거기서 읽는다 — 「이름 다시 입력」은 `wipe.identity` 로 그 길도 끊는다.
        scoped.set("mother-iphone-abcdef", forKey: DeviceIdentity.defaultsKey)
        XCTAssertEqual(store.actor, "mother")
        scoped.removeObject(forKey: DeviceIdentity.defaultsKey)
        XCTAssertNil(store.actor)
    }

    func testDeviceIdentityResetClearsSuiteAndLegacyStandardCopy() throws {
        let suite = "hande.tests.wipe.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = DeviceIdentity.existingOrNew(actor: "mom", defaults: defaults)
        UserDefaults.standard.set(old, forKey: DeviceIdentity.defaultsKey)   // 옛 설치가 standard 에 두던 사본
        defer { UserDefaults.standard.removeObject(forKey: DeviceIdentity.defaultsKey) }

        DeviceIdentity.reset(defaults: defaults)
        XCTAssertNil(defaults.string(forKey: DeviceIdentity.defaultsKey))
        XCTAssertNil(UserDefaults.standard.string(forKey: DeviceIdentity.defaultsKey), "the legacy copy cannot resurrect the old id")
        let fresh = DeviceIdentity.existingOrNew(actor: "mom", defaults: defaults)
        XCTAssertNotEqual(fresh, old)
        XCTAssertTrue(fresh.hasPrefix("mom-iphone-"))
    }
}
