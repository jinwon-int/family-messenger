// 릴레이와 어긋남 판정 테스트 (#813 1단계·#942 S4) — host-core room.rs 의 `RelayDiverged` 규칙을 RoomSyncEngine 이 같게 따르는가.
// S1 epoch_regressed(릴레이 epoch < 이 기기 그룹 epoch) · S3 not_a_member(403 뒤 다음 페이지에서 내가 아직 멤버) ·
// S4 undecryptable_run(내 epoch 의 서로 다른 application 3건을 잇달아 못 풂). 알리기만 한다 — 정지·영속 없음.
// 「이 기기 그룹 epoch」는 엔진이 내준 실제 값이다(#1006, `MlsEngine.epoch`) — 방 기록이나 이벤트 행에서 짐작하지 않는다.
import XCTest
@testable import FamilyMLSCore

final class SyncRelayDivergedTests: XCTestCase {
    let alice = "alice-pc"
    let carol = "carol-ipad"

    /// 참여한 기기: 엔진 epoch = 릴레이 epoch = `epoch`, 지난 실행이 그 epoch 를 방 기록에 남긴 뒤 다시 시작했다.
    /// `recorded` 를 주면 방 기록만 그 값으로 둔다(방 기록 = 본 릴레이 epoch 의 최댓값이라 그룹 epoch 와 다를 수 있다).
    private func joinedHarness(epoch: Int64, pending: [String]? = nil, recorded: Int64? = nil) throws -> SyncHarness {
        let h = try SyncHarness()
        try h.store.seed(room: h.room, .joined([alice, h.me].sorted(), epoch: epoch, pending: pending))
        h.relay.epoch = epoch
        h.relay.members = [alice, h.me]
        try h.messages.upsertRoom(RoomRecord(room: h.room, epoch: recorded ?? epoch, revision: 0, haltedReason: nil, displayOrder: 0))
        try h.restart()
        return h
    }

    /// alice 의 application 행(`sha256`·`epoch` 지정 — 릴레이는 늘 sha256 을 준다). 릴레이 epoch 는 움직이지 않는다.
    @discardableResult
    private func appendApp(_ h: SyncHarness, bytes: Data, sha256: String, epoch: Int64? = nil) -> Int64 {
        let seq = (h.relay.rows.last?.seq ?? 0) + 1
        h.relay.rows.append(StoredEvent(seq: seq, device: alice, clientId: "\(alice)-\(seq)", kind: .application,
                                        epoch: epoch ?? h.relay.epoch, bytes: bytes, sha256: sha256, createdAt: 0))
        return seq
    }

    private func garbage(_ tag: String) -> Data { Data("garbage-\(tag)".utf8) }

    // MARK: - S1 epoch_regressed

    /// 릴레이가 commit 하나 전의 스냅샷으로 돌아갔다(epoch 3 → 2): 알리고, 정지하지 않고, 페이지는 그대로 읽는다.
    /// 영속하지 않는다(재시작 = 없음, 다음 페이지가 다시 판정) · 릴레이가 다시 같아지면 지운다.
    func testRelayBehindTheGroupIsFlaggedAndClearedWhenItCatchesUp() async throws {
        let h = try joinedHarness(epoch: 3)
        h.relay.epoch = 2
        let seq = h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "복원 뒤"))
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(h.sync.relayDiverged, RelayDiverged(reason: .epochRegressed, relayEpoch: 2, localEpoch: 3))
        XCTAssertEqual(RelayDiverged.Reason.epochRegressed.rawValue, "epoch_regressed")
        XCTAssertNil(pass.halted, "알리기만 한다")
        XCTAssertNil(h.sync.haltedReason)
        XCTAssertEqual(pass.inserted, [seq], "페이지는 그대로 읽는다")

        let restarted = try h.restart()
        XCTAssertNil(restarted.relayDiverged, "영속하지 않는다")
        try await restarted.syncOnce()
        XCTAssertEqual(restarted.relayDiverged?.reason, .epochRegressed, "다음 페이지가 다시 판정")

        h.relay.epoch = 3
        try await restarted.syncOnce()
        XCTAssertNil(restarted.relayDiverged, "릴레이가 그룹 epoch 에 다시 닿았다")
    }

    /// 이 실행에서 merge 한 commit 이 그룹 epoch 를 올린다(방 기록 없이 시작해도) — 그 뒤 릴레이가 뒤로 가면 S1.
    func testEpochMergedInThisProcessIsTracked() async throws {
        let h = try SyncHarness()
        try h.store.seed(room: h.room, .joined([alice, h.me].sorted(), epoch: 1))
        h.relay.epoch = 1
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, adds: [carol]).bytes)
        h.relay.members = [alice, carol, h.me]
        try await h.sync.syncOnce()
        XCTAssertEqual(h.engineState?.epoch, 2)
        XCTAssertNil(h.sync.relayDiverged)
        h.relay.epoch = 1   // 릴레이가 그 commit 을 잃었다
        try await h.sync.syncOnce()
        XCTAssertEqual(h.sync.relayDiverged, RelayDiverged(reason: .epochRegressed, relayEpoch: 1, localEpoch: 2))
    }

    // MARK: - 그룹 epoch 는 엔진 값 (#1006)

    /// 방 기록 epoch(본 릴레이 epoch 의 최댓값)가 그룹 epoch 보다 크게 남은 채 다시 시작했다 — 판정은 그룹 epoch(엔진)로 한다.
    /// 종전(방 기록에서 출발하던 근사)에는 릴레이 4 < 기록 5 라 S1 이 섰고, 기록과 같은 epoch 5 의 행을 S4 로 셌다.
    func testRoomRecordAheadOfTheGroupIsNotTheLocalEpoch() async throws {
        let h = try joinedHarness(epoch: 3, recorded: 5)
        h.relay.epoch = 4
        try await h.sync.syncOnce()
        XCTAssertNil(h.sync.relayDiverged, "릴레이 4 ≥ 그룹 3 — 방 기록 5 는 그룹 epoch 가 아니다")

        appendApp(h, bytes: garbage("1"), sha256: "a1", epoch: 5)
        appendApp(h, bytes: garbage("2"), sha256: "a2", epoch: 5)
        appendApp(h, bytes: garbage("3"), sha256: "a3", epoch: 5)
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.rejected.count, 3)
        XCTAssertNil(h.sync.relayDiverged, "내 그룹 epoch(3)의 행이 아니다 — S4 는 세지 않는다")

        h.relay.epoch = 2
        try await h.sync.syncOnce()
        XCTAssertEqual(h.sync.relayDiverged, RelayDiverged(reason: .epochRegressed, relayEpoch: 2, localEpoch: 3),
                       "localEpoch 는 그룹 epoch 3 이다(방 기록 5 가 아니다)")
    }

    /// 다른 프로세스(NSE)가 commit 을 먼저 처리해 저장된 그룹이 앞서 있다 — 이 프로세스는 그 commit 행을 보지 못했어도
    /// 다시 읽은 엔진의 epoch 로 판정한다. 종전에는 이 프로세스가 따라간 값(2)이 남아 릴레이 2 를 어긋남으로 보지 못했다.
    func testEpochMovedByAnotherProcessIsSeen() async throws {
        let h = try joinedHarness(epoch: 2)
        try await h.sync.syncOnce()
        XCTAssertNil(h.sync.relayDiverged)

        try h.store.seed(room: h.room, .joined([alice, carol, h.me].sorted(), epoch: 3))   // NSE 가 commit(2 → 3)을 merge·저장했다
        try await h.sync.syncOnce()
        XCTAssertEqual(h.sync.relayDiverged, RelayDiverged(reason: .epochRegressed, relayEpoch: 2, localEpoch: 3))

        h.relay.epoch = 3
        try await h.sync.syncOnce()
        XCTAssertNil(h.sync.relayDiverged, "릴레이가 그룹 epoch 에 닿았다")
        appendApp(h, bytes: garbage("1"), sha256: "a1")
        appendApp(h, bytes: garbage("2"), sha256: "a2")
        appendApp(h, bytes: garbage("3"), sha256: "a3")
        try await h.sync.syncOnce()
        XCTAssertEqual(h.sync.relayDiverged, RelayDiverged(reason: .undecryptableRun, relayEpoch: 3, localEpoch: 3),
                       "S4 도 그룹 epoch 3 의 행을 센다")
    }

    /// 참여하지 않은 기기(그룹 없음 = 엔진 epoch nil)는 방 기록이 있어도 S1 을 만들지 않는다.
    func testNoGroupMeansNoLocalEpoch() async throws {
        let h = try SyncHarness()
        try h.messages.upsertRoom(RoomRecord(room: h.room, epoch: 4, revision: 0, haltedReason: nil, displayOrder: 0))
        h.relay.epoch = 1
        try h.restart()
        try await h.sync.syncOnce()
        XCTAssertNil(h.sync.relayDiverged)
    }

    // MARK: - 어긋난 방의 송신 (#1006 2번 A)

    /// 릴레이가 뒤로 간 방(S1)에서도 송신은 릴레이가 준 방 epoch 로 나간다 — 웹 room.js · host-core 와 같다. 어긋남 안내는 그대로.
    /// 종전(본 릴레이 epoch 의 최댓값을 CAS 값으로 유지)에는 예전 값으로 계속 409 를 받아 `casRetryExhausted` 로 끝났고,
    /// 방 기록에 남은 그 값 때문에 재시작해도 같았다.
    func testSendInARegressedRoomUsesTheRelayEpoch() async throws {
        let h = try joinedHarness(epoch: 3)
        _ = try await h.sync.send(text: "복원 전")
        h.relay.epoch = 2
        let outcome = try await h.sync.send(text: "복원 뒤")
        guard case .sent = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(h.relay.posts.map(\.epoch), [3, 2], "한 번에 나간다 — 409 재시도 없음")
        XCTAssertEqual(h.sync.epoch, 2, "POST 의 CAS 값은 릴레이가 준 값")
        XCTAssertEqual(h.sync.relayDiverged, RelayDiverged(reason: .epochRegressed, relayEpoch: 2, localEpoch: 3), "알림은 그대로")

        let restarted = try h.restart()
        XCTAssertEqual(restarted.epoch, 2, "방 기록에도 릴레이 값이 남는다")
        _ = try await restarted.send(text: "재시작 뒤")
        XCTAssertEqual(h.relay.posts.map(\.epoch), [3, 2, 2])

        h.relay.epoch = 3   // 릴레이가 다시 따라왔다
        _ = try await restarted.send(text: "다시 맞은 뒤")
        XCTAssertEqual(h.relay.posts.last?.epoch, 3)
        XCTAssertNil(restarted.relayDiverged)
    }

    // MARK: - S3 not_a_member

    /// ack 가 403 not_a_member 로 거부됐다 → 다음 페이지에서 내 그룹이 아직 나를 멤버로 알면 어긋남.
    func testMemberRefusalOnAckIsConfirmedByTheNextPage() async throws {
        let h = try joinedHarness(epoch: 1)
        h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "1"))
        try await h.sync.syncOnce()
        h.relay.getErrors = [.refused(code: "not_a_member", status: 403)]
        let refused = try await h.sync.syncOnce()
        XCTAssertNil(refused.halted)
        XCTAssertNil(h.sync.relayDiverged, "다음 페이지가 가린다")
        try await h.sync.syncOnce()
        XCTAssertEqual(h.sync.relayDiverged, RelayDiverged(reason: .notAMember, relayEpoch: 1, localEpoch: 1))
        XCTAssertNil(h.sync.haltedReason, "알리기만 한다")
    }

    /// 403 뒤 페이지에서 나를 뺀 commit 을 읽었다 — 제거이지 어긋남이 아니다.
    func testMemberRefusalFollowedByMyRemovalIsNotDivergence() async throws {
        let h = try joinedHarness(epoch: 1)
        h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "1"))
        try await h.sync.syncOnce()
        h.relay.getErrors = [.refused(code: "not_a_member", status: 403)]
        try await h.sync.syncOnce()
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, removes: [h.me]).bytes)
        h.relay.members = nil
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.halted, SyncHaltReason.removedFromRoom)
        XCTAssertNil(h.sync.relayDiverged)
    }

    /// POST 의 403 not_a_member 도 같다(오류는 호출자에게 그대로) · 저장된 송신은 S3 판정을 지운다.
    func testMemberRefusalOnSendIsConfirmedAndAStoredSendClearsIt() async throws {
        let h = try joinedHarness(epoch: 1)
        h.relay.postErrors = [.refused(code: "not_a_member", status: 403)]
        do { _ = try await h.sync.send(text: "x"); XCTFail("거절이 호출자에게 가야 한다") } catch {
            guard case RelayError.refused("not_a_member", 403)? = error as? RelayError else { return XCTFail("\(error)") }
        }
        XCTAssertNil(h.sync.relayDiverged, "다음 페이지가 가린다")
        try await h.sync.syncOnce()
        XCTAssertEqual(h.sync.relayDiverged, RelayDiverged(reason: .notAMember, relayEpoch: 1, localEpoch: 1))
        XCTAssertEqual(RelayDiverged.Reason.notAMember.rawValue, "not_a_member")
        _ = try await h.sync.send(text: "y")
        XCTAssertNil(h.sync.relayDiverged, "릴레이가 이 기기를 다시 멤버로 받았다")
    }

    // MARK: - S4 undecryptable_run

    /// 내 epoch 의 서로 다른 application 3건을 잇달아 못 풀면 어긋남. 2건은 아니다. 알리기만 한다.
    func testThreeDistinctUndecryptableApplicationsAtMyEpochFlagTheRoom() async throws {
        let h = try joinedHarness(epoch: 3)
        appendApp(h, bytes: garbage("1"), sha256: "a1")
        appendApp(h, bytes: garbage("2"), sha256: "a2")
        try await h.sync.syncOnce()
        XCTAssertNil(h.sync.relayDiverged, "2건은 연속이 아니다")
        let third = appendApp(h, bytes: garbage("3"), sha256: "a3")
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(h.sync.relayDiverged, RelayDiverged(reason: .undecryptableRun, relayEpoch: 3, localEpoch: 3))
        XCTAssertEqual(RelayDiverged.Reason.undecryptableRun.rawValue, "undecryptable_run")
        XCTAssertEqual(RoomSyncEngine.undecryptableRunThreshold, 3)
        XCTAssertNil(pass.halted, "알리기만 한다")
        XCTAssertEqual(pass.rejected, [third])
        XCTAssertEqual(pass.cursor, third, "페이지는 지나간다")
    }

    /// 정상 운영에서 생기는 것은 세지 않는다 — 옛 epoch 의 행, 같은 암호문 재전송(같은 sha256). sha256 이 없으면 seq 로 가른다.
    func testOldEpochsAndRepeatedCiphertextsDoNotCount() async throws {
        let h = try joinedHarness(epoch: 3)
        appendApp(h, bytes: garbage("o1"), sha256: "o1", epoch: 2)
        appendApp(h, bytes: garbage("o2"), sha256: "o2", epoch: 2)
        appendApp(h, bytes: garbage("o3"), sha256: "o3", epoch: 1)
        appendApp(h, bytes: garbage("dup"), sha256: "dup")
        appendApp(h, bytes: garbage("dup"), sha256: "dup")
        appendApp(h, bytes: garbage("dup"), sha256: "dup")
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.rejected.count, 6)
        XCTAssertNil(h.sync.relayDiverged, "옛 epoch 3건 + 같은 암호문 3번 = 1건")
        appendApp(h, bytes: garbage("e1"), sha256: "e1")
        try await h.sync.syncOnce()
        XCTAssertNil(h.sync.relayDiverged, "dup·e1 = 2건")
        appendApp(h, bytes: garbage("e2"), sha256: "e2")
        try await h.sync.syncOnce()
        XCTAssertEqual(h.sync.relayDiverged?.reason, .undecryptableRun)

        let bare = try joinedHarness(epoch: 3)
        appendApp(bare, bytes: garbage("x"), sha256: "")
        appendApp(bare, bytes: garbage("x"), sha256: "")
        appendApp(bare, bytes: garbage("x"), sha256: "")
        try await bare.sync.syncOnce()
        XCTAssertEqual(bare.sync.relayDiverged?.reason, .undecryptableRun, "sha256 없는 행은 seq 로 서로 다르다")
    }

    /// 해독 성공 1건이 연속을 끊는다(실패·실패·성공·실패·실패 = 연속 아님) · 판정이 선 뒤의 성공은 S4 판정을 지운다.
    func testASuccessfulDecryptResetsTheRunAndClearsItsVerdict() async throws {
        let h = try joinedHarness(epoch: 3)
        appendApp(h, bytes: garbage("1"), sha256: "a1")
        appendApp(h, bytes: garbage("2"), sha256: "a2")
        appendApp(h, bytes: h.ciphertext(from: alice, clientId: alice, text: "ok"), sha256: "ok")
        appendApp(h, bytes: garbage("4"), sha256: "a4")
        appendApp(h, bytes: garbage("5"), sha256: "a5")
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.inserted.count, 1)
        XCTAssertNil(h.sync.relayDiverged)

        appendApp(h, bytes: garbage("6"), sha256: "a6")
        try await h.sync.syncOnce()
        XCTAssertEqual(h.sync.relayDiverged?.reason, .undecryptableRun, "a4·a5·a6")
        appendApp(h, bytes: h.ciphertext(from: alice, clientId: alice, text: "다시"), sha256: "back")
        try await h.sync.syncOnce()
        XCTAssertNil(h.sync.relayDiverged, "갈래가 나았다")
    }

    /// 적용된 commit 은 새 epoch — 새 연속을 시작한다.
    func testAnAppliedCommitStartsANewRun() async throws {
        let h = try joinedHarness(epoch: 3)
        appendApp(h, bytes: garbage("1"), sha256: "a1")
        appendApp(h, bytes: garbage("2"), sha256: "a2")
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, adds: [carol]).bytes)   // epoch 3 → 4
        h.relay.members = [alice, carol, h.me]
        appendApp(h, bytes: garbage("3"), sha256: "a3")   // epoch 4
        try await h.sync.syncOnce()
        XCTAssertEqual(h.engineState?.epoch, 4)
        XCTAssertNil(h.sync.relayDiverged, "commit 앞의 2건 + 뒤의 1건은 연속이 아니다")
    }

    /// 먼저 선 S1 판정이 원인이다 — 연속이 그것을 바꾸지 않는다.
    func testARunDoesNotReplaceAnEarlierVerdict() async throws {
        let h = try joinedHarness(epoch: 3)
        h.relay.epoch = 2
        appendApp(h, bytes: garbage("1"), sha256: "a1", epoch: 3)
        appendApp(h, bytes: garbage("2"), sha256: "a2", epoch: 3)
        appendApp(h, bytes: garbage("3"), sha256: "a3", epoch: 3)
        try await h.sync.syncOnce()
        XCTAssertEqual(h.sync.relayDiverged?.reason, .epochRegressed)
    }

    // MARK: - 정상 운영

    /// 정상 운영(복원 없음)은 어긋남을 만들지 않는다 — Welcome 참여·해독·내 송신·남의 commit·재시작·내 commit echo.
    func testNormalFlowsNeverFlag() async throws {
        let h = try SyncHarness()
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, adds: [h.me]).bytes)
        h.relay.inject(device: alice, kind: .welcome, bytes: FakeWelcome(members: [alice, h.me]).bytes)
        h.relay.members = [alice, h.me]
        h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "어서 와"))
        let joined = try await h.sync.syncOnce()
        XCTAssertTrue(joined.joined)
        XCTAssertNil(h.sync.relayDiverged)
        _ = try await h.sync.send(text: "안녕")
        XCTAssertNil(h.sync.relayDiverged)
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, adds: [carol]).bytes)
        h.relay.members = [alice, carol, h.me]
        h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "carol 왔다"))
        try await h.sync.syncOnce()
        XCTAssertNil(h.sync.relayDiverged)
        let restarted = try h.restart()
        try await restarted.syncAll()
        XCTAssertNil(restarted.relayDiverged)

        // 내 commit: echo 에서 merge_pending(epoch 1 → 2), 다시 연결.
        let own = try joinedHarness(epoch: 1, pending: [alice, carol, "me-iphone-aaaaaa"].sorted())
        own.relay.inject(device: own.me, kind: .commit, bytes: Data("own".utf8))
        own.relay.members = [alice, carol, own.me]
        try await own.sync.syncOnce()
        XCTAssertEqual(own.engineState?.epoch, 2)
        try await own.sync.syncOnce()
        XCTAssertNil(own.sync.relayDiverged)
    }
}
