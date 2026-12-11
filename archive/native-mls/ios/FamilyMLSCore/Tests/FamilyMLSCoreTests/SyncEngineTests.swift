// RoomSyncEngine 테스트 (#276 L3, CONTRACTS.md §2.2·§2.4) — 가짜 엔진·InMemory 스토어·메모리 릴레이(SyncFakes.swift).
// 수용 기준: 수신 순서 · 커서/ack(영속 후 전진) · history_gap 정지 · commit 정책 거부 → discard + 영속 ⛔ ·
// 409 → 새 client_id 재암호화(옛 항목 reconciled) · 정확 바이트 재시도(200 duplicate) · 네트워크는 트랜잭션 밖.
import XCTest
@testable import FamilyMLSCore

final class SyncEngineTests: XCTestCase {
    let alice = "alice-pc"
    let carol = "carol-ipad"

    /// alice 가 방을 만들고(seq1 commit) me 를 Welcome(seq2) 으로 초대한 상태.
    private func invitedHarness() throws -> SyncHarness {
        let h = try SyncHarness()
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, adds: [h.me]).bytes)
        h.relay.inject(device: alice, kind: .welcome, bytes: FakeWelcome(members: [alice, h.me]).bytes)
        h.relay.members = [alice, h.me]
        return h
    }

    /// 이미 참여한(엔진 상태 시드) 기기. relay epoch = 엔진 epoch.
    private func joinedHarness(pending: [String]? = nil) throws -> SyncHarness {
        let h = try SyncHarness()
        try h.store.seed(room: h.room, .joined([alice, h.me].sorted(), epoch: 1, pending: pending))
        h.relay.epoch = 1
        h.relay.members = [alice, h.me]
        return h
    }

    /// 다른 스레드의 신호를 async 문맥에서 기다린다(블로킹 wait 대신 폴링).
    private func waitFor(_ semaphore: DispatchSemaphore, timeout: TimeInterval = 2) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while semaphore.wait(timeout: .now()) == .timedOut {
            guard Date() < deadline else { return XCTFail("신호 대기 시간 초과") }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    // MARK: - 수신 순서

    func testWelcomeJoinsThenDecryptsAndSkipsPreWelcomeEvents() async throws {
        let h = try invitedHarness()
        let appSeq = h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "안녕"))

        let pass = try await h.sync.syncOnce()

        XCTAssertTrue(pass.joined)
        XCTAssertEqual(pass.inserted, [appSeq])
        XCTAssertEqual(pass.cursor, appSeq)
        // seq1(Welcome 이전 commit)은 stage 하지 않는다 — 내 것이 아니다.
        XCTAssertEqual(h.factory.log.count(.stageCommit), 0)
        XCTAssertEqual(h.factory.log.count(.join), 1)
        let stored = try h.messages.messages(room: h.room, after: 0, limit: 10)
        XCTAssertEqual(stored.map(\.body), ["안녕"])
        XCTAssertEqual(stored.first?.senderDevice, alice)
        XCTAssertEqual(stored.first?.senderActor, "alice")
        XCTAssertEqual(stored.first?.kind, .text)
        // 해독(수신 ratchet)이 상태에 저장됐다.
        XCTAssertEqual(h.engineState?.receiveGeneration, 1)
        XCTAssertEqual(try h.cursors.cursor(room: h.room), appSeq)
    }

    /// #405 시간 표시: 메시지 시각은 릴레이 기록 시각(created_at) — 늦게 동기화해도 보낸 때로 보인다. 0 이면 지금.
    func testMessageTimeIsTheRelaysCreatedAt() async throws {
        let h = try invitedHarness()
        let sent: Int64 = 1_792_306_680
        h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "예전 글"), createdAt: sent)
        let before = Date()
        h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "시각 없음"))
        _ = try await h.sync.syncOnce()
        let stored = try h.messages.messages(room: h.room, after: 0, limit: 10)
        XCTAssertEqual(stored.map(\.body), ["예전 글", "시각 없음"])
        XCTAssertEqual(stored[0].receivedAt, Date(timeIntervalSince1970: TimeInterval(sent)))
        XCTAssertGreaterThanOrEqual(stored[1].receivedAt.timeIntervalSince1970, before.timeIntervalSince1970 - 1)
    }

    /// #562: 페이지의 `typing`(지금 글을 쓰는 다른 기기)은 그대로 패스에 실린다. 옛 릴레이(필드 없음)는 빈 배열.
    func testTypingFromPageIsCarriedOnThePass() async throws {
        let h = try joinedHarness()
        h.relay.typing = [alice, carol]
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.typing, [alice, carol])
        h.relay.typing = nil
        let legacy = try await h.sync.syncOnce()
        XCTAssertEqual(legacy.typing, [], "a relay from before #562 omits typing")
    }

    /// #1036: 패스는 이 페이지의 `GET` 왕복 초와 페이지 처리 초를 싣는다(진단 계측) — 왕복이 느리면 get 이 그만큼 크다.
    func testPassCarriesGetAndApplySeconds() async throws {
        let h = try joinedHarness()
        h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "hi"))
        h.relay.getDelayNanos = 40_000_000
        let pass = try await h.sync.syncOnce()
        XCTAssertGreaterThanOrEqual(pass.getSeconds, 0.035, "the GET wait is counted as get")
        XCTAssertLessThan(pass.getSeconds, 5)
        XCTAssertGreaterThanOrEqual(pass.applySeconds, 0)
        XCTAssertLessThan(pass.applySeconds, pass.getSeconds, "processing one fake event is faster than the 40 ms wait")
        // 정지된 방은 GET 을 하지 않는다 — 계측도 0.
        h.relay.getDelayNanos = 0
        let refused = try SyncHarness()
        refused.relay.getErrors = [RelayError.refused(code: RelayErrorCode.roomClosed.rawValue, status: 410)]
        let closed = try await refused.sync.syncOnce()
        XCTAssertEqual(closed.getSeconds, 0)
        XCTAssertEqual(closed.applySeconds, 0)
    }

    // MARK: - #1036 첫 페이지 미리 받기

    /// 여러 방의 첫 페이지를 동시에 받는다 — 최대 `width` 개까지만 겹치고, 모든 방을 받는다.
    func testFetchPagesOverlapsUpToTheWidth() async throws {
        let h = try joinedHarness()
        h.relay.getDelayNanos = 60_000_000
        let request = try XCTUnwrap(try h.sync.nextPageRequest())
        let rooms = (1...8).map { "room-\($0)" }
        let started = Date()
        let pages = await RoomSyncEngine.fetchPages(rooms.map { ($0, request) }, device: h.me, transport: h.relay, width: 4)
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertEqual(Set(pages.keys), Set(rooms))
        XCTAssertEqual(h.relay.maxInFlightGets, 4, "never more than the width at once")
        XCTAssertLessThan(elapsed, 0.40, "8 × 60 ms in batches of 4 ≈ 120 ms, not 480 ms (got \(elapsed))")
        XCTAssertTrue(pages.values.allSatisfy { $0.seconds >= 0.05 }, "each page keeps its own round-trip time")
        // 폭 1 = 종전처럼 하나씩.
        let serial = try SyncHarness()
        serial.relay.getDelayNanos = 1_000_000
        _ = await RoomSyncEngine.fetchPages(rooms.prefix(3).map { ($0, request) }, device: serial.me, transport: serial.relay, width: 1)
        XCTAssertEqual(serial.relay.maxInFlightGets, 1)
        let none = await RoomSyncEngine.fetchPages([], device: h.me, transport: h.relay, width: 4)
        XCTAssertTrue(none.isEmpty)
    }

    /// #599 송신 우선: `shouldStop` 이 참이면 새 요청을 더 시작하지 않는다 — 진행 중인 첫 묶음만 끝내고, 받지 못한 방은 결과에 없다.
    func testFetchPagesStopsStartingWhenToldTo() async throws {
        let h = try joinedHarness()
        h.relay.getDelayNanos = 10_000_000
        let request = try XCTUnwrap(try h.sync.nextPageRequest())
        let rooms = (1...6).map { "room-\($0)" }
        let pages = await RoomSyncEngine.fetchPages(rooms.map { ($0, request) }, device: h.me, transport: h.relay, width: 2,
                                                    shouldStop: { true })
        XCTAssertEqual(Set(pages.keys), ["room-1", "room-2"], "only the first batch (already in flight) completes")
        XCTAssertEqual(h.relay.getRooms.sorted(), ["room-1", "room-2"], "nothing new starts once told to stop")
    }

    /// 미리 받은 첫 페이지로 처리한 결과는 그 자리에서 GET 한 것과 같다 — 다시 GET 하지 않고, 커서 · 저장 · ack 가 같다.
    func testSyncAllWithAPrefetchedPageMatchesAPlainSync() async throws {
        let plain = try joinedHarness()
        let prefetched = try joinedHarness()
        for h in [plain, prefetched] {
            for text in ["하나", "둘", "셋"] {
                h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: text))
            }
        }
        let a = try await plain.sync.syncAll()

        let request = try XCTUnwrap(try prefetched.sync.nextPageRequest())
        let page = await RoomSyncEngine.fetch(request, room: prefetched.room, device: prefetched.me, transport: prefetched.relay)
        let gets = prefetched.relay.getCalls.count
        let b = try await prefetched.sync.syncAll(firstPage: page)

        XCTAssertEqual(prefetched.relay.getCalls.count, gets, "the prefetched page is not fetched again")
        XCTAssertEqual(a.map(\.inserted), b.map(\.inserted))
        XCTAssertEqual(a.map(\.cursor), b.map(\.cursor))
        XCTAssertEqual(a.map(\.joined), b.map(\.joined))
        XCTAssertEqual(try plain.cursors.cursor(room: plain.room), try prefetched.cursors.cursor(room: prefetched.room))
        XCTAssertEqual(try plain.messages.messages(room: plain.room, after: 0, limit: 50).map(\.body),
                       try prefetched.messages.messages(room: prefetched.room, after: 0, limit: 50).map(\.body))
        // 다음 GET 의 ack 도 같다(받아 둔 요청의 ack 는 엔진이 보낸 것으로 친다).
        _ = try await plain.sync.syncOnce(); _ = try await prefetched.sync.syncOnce()
        XCTAssertEqual(plain.relay.getCalls.last?.ack, prefetched.relay.getCalls.last?.ack)
    }

    /// 미리 받다 난 거절 · 망 오류는 그 방을 처리할 때 종전과 같이 다룬다 — 닫힌 방은 ⛔, 망 오류는 던진다. 정지한 방은 받지 않는다.
    func testPrefetchedRefusalsAndErrorsBehaveLikeAPlainGet() async throws {
        let closed = try joinedHarness()
        closed.relay.getErrors = [RelayError.refused(code: RelayErrorCode.roomClosed.rawValue, status: 410)]
        let request = try XCTUnwrap(try closed.sync.nextPageRequest())
        let refused = await RoomSyncEngine.fetch(request, room: closed.room, device: closed.me, transport: closed.relay)
        let passes = try await closed.sync.syncAll(firstPage: refused)
        XCTAssertEqual(passes.last?.halted, SyncHaltReason.roomClosed)
        XCTAssertNil(try closed.sync.nextPageRequest(), "a halted room is not fetched")

        let offline = try joinedHarness()
        offline.relay.getErrors = [RelayError.network("offline")]
        let lost = await RoomSyncEngine.fetch(try XCTUnwrap(try offline.sync.nextPageRequest()), room: offline.room,
                                              device: offline.me, transport: offline.relay)
        do { _ = try await offline.sync.syncAll(firstPage: lost); XCTFail("a network error is thrown") }
        catch { XCTAssertEqual(error as? RelayError, RelayError.network("offline")) }
    }

    /// #571 B: 페이지의 `read_seq`(같은 사람의 어느 기기든 본 위치)는 그대로 패스에 실린다. 옛 릴레이(필드 없음)는 0.
    func testReadSeqFromPageIsCarriedOnThePass() async throws {
        let h = try joinedHarness()
        h.relay.readSeq = 7
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.readSeq, 7)
        h.relay.readSeq = nil
        let legacy = try await h.sync.syncOnce()
        XCTAssertEqual(legacy.readSeq, 0, "a relay from before #571 omits read_seq")
    }

    func testWelcomeAfterJoinIsIgnored() async throws {
        let h = try joinedHarness()
        h.relay.inject(device: alice, kind: .welcome, bytes: FakeWelcome(members: [alice, h.me]).bytes)
        let pass = try await h.sync.syncOnce()
        XCTAssertNil(pass.halted)
        XCTAssertEqual(pass.cursor, 1)
        XCTAssertEqual(h.factory.log.count(.join), 0)
    }

    func testOwnCommitEchoMergesPending() async throws {
        let h = try joinedHarness(pending: [alice, carol, "me-iphone-aaaaaa"].sorted())
        h.relay.inject(device: h.me, kind: .commit, bytes: Data("own".utf8))
        let pass = try await h.sync.syncOnce()
        XCTAssertNil(pass.halted)
        XCTAssertEqual(h.factory.log.count(.mergePending), 1)
        XCTAssertEqual(h.factory.log.count(.stageCommit), 0, "내 echo 는 stage 하지 않는다")
        XCTAssertNil(h.engineState?.pending)
        XCTAssertEqual(h.engineState?.members, [alice, carol, h.me].sorted())
    }

    func testOwnApplicationEchoIsSkipped() async throws {
        let h = try joinedHarness()
        h.relay.inject(device: h.me, kind: .application, bytes: Data("mine".utf8))
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.cursor, 1)
        XCTAssertEqual(h.factory.log.count(.decrypt), 0)
        XCTAssertTrue(h.messages.records.isEmpty)
    }

    func testForeignCommitMergedAfterPolicyPassesWithOuterRoster() async throws {
        let h = try joinedHarness()
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, adds: [carol]).bytes)
        h.relay.members = [alice, carol, h.me]   // 릴레이 추적 roster = 기대 roster
        let pass = try await h.sync.syncOnce()
        XCTAssertNil(pass.halted)
        XCTAssertEqual(h.factory.log.calls.filter { ["stage_commit", "merge_staged", "discard_staged"].contains($0) },
                       ["stage_commit", "merge_staged"])
        XCTAssertEqual(h.engineState?.members, [alice, carol, h.me].sorted())
        XCTAssertEqual(h.engineState?.epoch, 2)
        XCTAssertEqual(try h.messages.rooms().first?.epoch, 2, "RoomRecord 가 릴레이 epoch 로 갱신")
    }

    func testPoisonCommitIsSkippedNotHalted() async throws {
        let h = try joinedHarness()
        let bad = h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, poison: true).bytes)
        let pass = try await h.sync.syncOnce()
        XCTAssertNil(pass.halted)
        XCTAssertEqual(pass.rejected, [bad])
        XCTAssertEqual(pass.cursor, bad, "엔진 거부(poison)는 보고 후 지나간다(봇 rejected 와 같음)")
    }

    // MARK: - commit 정책 거부 → discard + ⛔ (영속)

    func testPolicyRefusalDiscardsStagedAndHaltsDurably() async throws {
        let h = try joinedHarness()
        let appBefore = h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "전"))
        // 릴레이 row 는 alice 인데 MLS path leaf 는 carol → committer_mismatch
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, adds: [carol], path: [carol]).bytes)
        h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "후"))

        let pass = try await h.sync.syncOnce()

        XCTAssertEqual(pass.halted, CommitRefusalReason.committerMismatch.rawValue)
        XCTAssertEqual(h.factory.log.count(.discardStaged), 1)
        XCTAssertEqual(h.factory.log.count(.mergeStaged), 0)
        XCTAssertEqual(h.engineState?.members, [alice, h.me].sorted(), "epoch·roster 유지")
        XCTAssertNil(h.engineState?.staged)
        XCTAssertEqual(pass.cursor, appBefore, "거부된 commit 을 지나가지 않는다")
        XCTAssertEqual(try h.cursors.cursor(room: h.room), appBefore)
        XCTAssertEqual(h.messages.records.map(\.body), ["전"], "정지 뒤 application 은 처리하지 않는다")
        XCTAssertEqual(try h.messages.rooms().first?.haltedReason, "committer_mismatch")

        // 재시작 뒤에도 정지 유지: GET 도, 송신도 하지 않는다.
        let restarted = try h.restart()
        XCTAssertEqual(restarted.haltedReason, "committer_mismatch")
        let gets = h.relay.getCalls.count
        let again = try await restarted.syncOnce()
        XCTAssertEqual(again.halted, "committer_mismatch")
        XCTAssertEqual(h.relay.getCalls.count, gets)
        do { _ = try await restarted.send(text: "x"); XCTFail("정지된 방에서 송신") }
        catch { XCTAssertEqual(error as? SyncError, .halted("committer_mismatch")) }
    }

    func testOuterInnerMismatchHalts() async throws {
        let h = try joinedHarness()
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, adds: [carol]).bytes)
        h.relay.members = [alice, h.me]   // 릴레이는 carol 을 모른다
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.halted, CommitRefusalReason.outerInnerMismatch.rawValue)
        XCTAssertEqual(h.factory.log.count(.discardStaged), 1)
    }

    func testOlderEpochCommitChecksInnerOnly() async throws {
        let h = try joinedHarness()
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, adds: [carol]).bytes)
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, removes: [carol]).bytes)
        // 페이지 epoch = 3: 첫 commit(epoch 1)은 최신이 아니라 outer 를 비교하지 않는다. 두 번째(epoch 2)만 outer 비교.
        h.relay.members = [alice, h.me]
        let pass = try await h.sync.syncOnce()
        XCTAssertNil(pass.halted)
        XCTAssertEqual(h.factory.log.count(.mergeStaged), 2)
        XCTAssertEqual(h.engineState?.members, [alice, h.me].sorted())
    }

    func testUnparseableStageReportHaltsReportFormat() async throws {
        let h = try joinedHarness()
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, badReport: true).bytes)
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.halted, SyncHaltReason.reportFormat)
        XCTAssertEqual(h.factory.log.count(.discardStaged), 1)
    }

    func testCommitRemovingMeHaltsRemovedFromRoom() async throws {
        let h = try joinedHarness()
        let seq = h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, removes: [h.me]).bytes)
        h.relay.members = nil   // 제거된 기기에게 릴레이는 roster 를 주지 않는다(#289)
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.halted, SyncHaltReason.removedFromRoom)
        XCTAssertEqual(h.factory.log.count(.mergeStaged), 1, "검증된 제거는 merge 한다")
        XCTAssertEqual(pass.cursor, seq)
    }

    // MARK: - 해독 불가

    func testUndecryptableApplicationIsRecordedAndSkipped() async throws {
        let h = try joinedHarness()
        let bad = h.relay.inject(device: alice, kind: .application, bytes: Data("garbage".utf8))
        let good = h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "ok"))
        let spoof = h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: carol, clientId: carol, text: "가짜"))
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.rejected, [bad, spoof])
        XCTAssertEqual(pass.inserted, [good])
        XCTAssertEqual(pass.cursor, spoof)
        let kinds = h.messages.records.map { "\($0.seq):\($0.kind.rawValue):\($0.body)" }
        XCTAssertEqual(kinds, ["\(bad):undecryptable:undecryptable", "\(good):text:ok", "\(spoof):undecryptable:sender_mismatch"])
    }

    // MARK: - 커서 / ack

    func testCursorAckedOnNextGetOnlyAfterPersistAndNotResent() async throws {
        let h = try invitedHarness()
        let seq3 = h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "1"))
        try await h.sync.syncOnce()
        try await h.sync.syncOnce()
        try await h.sync.syncOnce()
        XCTAssertEqual(h.relay.getCalls.map(\.after), [0, seq3, seq3])
        XCTAssertEqual(h.relay.getCalls.map(\.ack), [nil, seq3, nil], "참여 전 ack 없음 → 영속 커서 ack → 같은 값 재전송 안 함")
    }

    func testCursorNotAdvancedWhenStateSaveFails() async throws {
        let h = try joinedHarness()
        h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "x"))
        // 다른 프로세스가 잠금을 쥔 상태 → lockTimeout: 아무것도 영속되지 않았으니 커서도 그대로.
        h.configuration.lockTimeout = 0.05
        let sync = try h.restart()
        let acquired = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        Thread {
            try? h.store.inner.withExclusive(room: h.room, timeout: 1) { _ in acquired.signal(); release.wait() }
            done.signal()
        }.start()
        try await waitFor(acquired)
        do { try await sync.syncOnce(); XCTFail("잠금 타임아웃이어야 한다") }
        catch { XCTAssertEqual(error as? StateStoreError, .lockTimeout(h.room)) }
        XCTAssertEqual(try h.cursors.cursor(room: h.room), 0)
        XCTAssertTrue(h.messages.records.isEmpty)
        release.signal()
        try await waitFor(done)
        let pass = try await sync.syncOnce()
        XCTAssertEqual(pass.inserted, [1], "잠금이 풀리면 같은 seq 를 처음부터 처리")
    }

    func testAckRefusalDisablesAckButKeepsSyncing() async throws {
        let h = try invitedHarness()
        try await h.sync.syncOnce()
        h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "1"))
        h.relay.getErrors = [.refused(code: "bad_ack", status: 400)]
        let refused = try await h.sync.syncOnce()
        XCTAssertNil(refused.halted)
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.inserted.count, 1)
        XCTAssertEqual(h.relay.getCalls.last?.ack, nil, "ack 를 끈 뒤로는 보내지 않는다")
    }

    func testMissingRoomIsNotAnError() async throws {
        let h = try SyncHarness()
        h.relay.getErrors = [.refused(code: "no_such_room", status: 404)]
        let pass = try await h.sync.syncOnce()
        XCTAssertNil(pass.halted)
        XCTAssertFalse(pass.joined)
    }

    func testRoomClosedHalts() async throws {
        let h = try joinedHarness()
        h.relay.getErrors = [.refused(code: "room_closed", status: 410)]
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.halted, SyncHaltReason.roomClosed)
        XCTAssertEqual(try h.messages.rooms().first?.haltedReason, "room_closed")
    }

    func testPagingFollowsUntilShortPage() async throws {
        let h = try joinedHarness()
        h.configuration.pageLimit = 2
        let sync = try h.restart()
        for i in 1...5 { h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "\(i)")) }
        let passes = try await sync.syncAll()
        XCTAssertEqual(passes.map(\.fetched), [2, 2, 1])
        XCTAssertEqual(h.messages.records.map(\.body), ["1", "2", "3", "4", "5"])
        XCTAssertEqual(try h.cursors.cursor(room: h.room), 5)
    }

    // MARK: - history_gap

    func testHistoryGapHaltsBeforeProcessingAnything() async throws {
        let h = try joinedHarness()
        try h.cursors.setCursor(room: h.room, seq: 3)
        for i in 1...6 { h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "\(i)")) }
        h.relay.firstSeq = 6   // 4·5 는 지워졌다
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.halted, SyncHaltReason.historyGap)
        XCTAssertEqual(h.factory.log.count(.decrypt), 0)
        XCTAssertEqual(try h.cursors.cursor(room: h.room), 3)
        XCTAssertEqual(try h.messages.rooms().first?.haltedReason, "history_gap")
    }

    func testNoHistoryGapBeforeJoin() async throws {
        let h = try invitedHarness()
        h.relay.firstSeq = 2   // 참여 전 기기에겐 이전 이력이 원래 없다
        let pass = try await h.sync.syncOnce()
        XCTAssertNil(pass.halted)
        XCTAssertTrue(pass.joined)
    }

    // MARK: - 송신

    func testSendPersistsStateBeforePostAndPostsExactOutboxBytes() async throws {
        let h = try joinedHarness()
        var generationAtPost: Int?
        h.relay.onPost = { [unowned h] _ in generationAtPost = h.engineState?.sendGeneration }

        let outcome = try await h.sync.send(text: "hello")

        guard case .sent(let clientId, let seq, false) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(generationAtPost, 1, "송신 ratchet 이 POST 전에 저장됐다")
        XCTAssertEqual(h.relay.posts.count, 1)
        XCTAssertEqual(h.relay.posts[0].clientId, clientId)
        XCTAssertEqual(h.relay.posts[0].epoch, 1)
        XCTAssertEqual(h.relay.rows.first { $0.seq == seq }?.bytes, h.relay.posts[0].bytes)
        XCTAssertTrue(try h.outbox.pending(room: h.room).isEmpty)
    }

    // MARK: - #659 송신 직전 동기화 생략(릴레이 `last_seq` 힌트)

    func testSendSkipsPreSyncWhenRelayLastSeqMatchesCursor() async throws {
        let h = try joinedHarness()
        try await h.sync.syncAll()                                   // 참여 확인 · 커서 = 릴레이 마지막 seq
        let gets = h.relay.getCalls.count
        h.sync.noteRelayLastSeq(try h.cursors.cursor(room: h.room))
        XCTAssertTrue(h.sync.relayHasNothingNew())

        let outcome = try await h.sync.send(text: "hello")

        guard case .sent = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(h.relay.getCalls.count, gets, "GET 없이 바로 POST — 왕복 1회")
        XCTAssertEqual(h.relay.posts.count, 1)
        XCTAssertEqual(h.sync.lastSendTiming?.preSyncSkipped, true)
        XCTAssertEqual(h.sync.lastSendTiming?.casRetried, false)
        XCTAssertEqual(h.sync.lastSendTiming?.syncSeconds, 0)
        XCTAssertTrue(try h.outbox.pending(room: h.room).isEmpty)
    }

    func testSendSyncsFirstWithoutAFreshMatchingHint() async throws {
        let h = try joinedHarness()
        try await h.sync.syncAll()
        // 힌트 없음(옛 릴레이 · 목록 실패) → 종전대로 먼저 동기화.
        var gets = h.relay.getCalls.count
        _ = try await h.sync.send(text: "a")
        XCTAssertGreaterThan(h.relay.getCalls.count, gets)
        XCTAssertEqual(h.sync.lastSendTiming?.preSyncSkipped, false)
        // 힌트 > 커서(릴레이에 새 이벤트) → 동기화.
        try await h.sync.syncAll()
        h.sync.noteRelayLastSeq(try h.cursors.cursor(room: h.room) + 1)
        XCTAssertFalse(h.sync.relayHasNothingNew())
        gets = h.relay.getCalls.count
        _ = try await h.sync.send(text: "b")
        XCTAssertGreaterThan(h.relay.getCalls.count, gets)
        // 힌트 만료(`preSendSyncSkipMaxAge` 지남) → 동기화. nil 힌트는 지운다.
        try await h.sync.syncAll()
        h.sync.noteRelayLastSeq(try h.cursors.cursor(room: h.room), at: Date(timeIntervalSinceNow: -60))
        XCTAssertFalse(h.sync.relayHasNothingNew())
        h.sync.noteRelayLastSeq(try h.cursors.cursor(room: h.room))
        XCTAssertTrue(h.sync.relayHasNothingNew())
        h.sync.noteRelayLastSeq(nil)
        XCTAssertFalse(h.sync.relayHasNothingNew())
    }

    func testPreSendSkipCanBeTurnedOffByConfiguration() async throws {
        let h = try joinedHarness()
        h.configuration.preSendSyncSkipMaxAge = 0
        try h.restart()
        try await h.sync.syncAll()
        h.sync.noteRelayLastSeq(try h.cursors.cursor(room: h.room))
        XCTAssertFalse(h.sync.relayHasNothingNew(), "0 = 생략하지 않음")
        let gets = h.relay.getCalls.count
        _ = try await h.sync.send(text: "x")
        XCTAssertGreaterThan(h.relay.getCalls.count, gets)
    }

    func testSkippedPreSyncFallsBackToSyncOnCasMismatch() async throws {
        let h = try joinedHarness(pending: [alice, carol, "me-iphone-aaaaaa"].sorted())
        try await h.sync.syncAll()
        h.sync.noteRelayLastSeq(try h.cursors.cursor(room: h.room))
        // 힌트를 받은 뒤 alice 가 carol 을 추가했다 — 앱은 모른 채(GET 생략) epoch 1 로 POST → 409 → 동기화 → epoch 2 로 재암호화.
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, adds: [carol]).bytes)
        h.relay.members = [alice, carol, h.me]
        let gets = h.relay.getCalls.count

        let outcome = try await h.sync.send(text: "hi")

        XCTAssertEqual(h.relay.posts.count, 2)
        XCTAssertEqual(h.relay.posts[0].epoch, 1)
        XCTAssertEqual(h.relay.posts[1].epoch, 2)
        XCTAssertEqual(h.relay.getCalls.count, gets + 1, "409 뒤에만 동기화")
        guard case .sent(_, let seq, false) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(seq, 2)
        XCTAssertEqual(h.sync.lastSendTiming?.preSyncSkipped, true)
        XCTAssertEqual(h.sync.lastSendTiming?.casRetried, true)
        XCTAssertTrue(try h.outbox.pending(room: h.room).isEmpty, "옛 항목 reconciled · 새 항목 sent")
    }

    func testSendBeforeJoinNeverSkipsPreSync() async throws {
        let h = try SyncHarness()
        h.sync.noteRelayLastSeq(0)
        XCTAssertFalse(h.sync.relayHasNothingNew(), "참여 전에는 힌트가 맞아도 동기화한다")
    }

    /// #1036: 앱을 켠 뒤 첫 바퀴 — 엔진의 `joined` 는 아직 없지만(방을 한 번도 동기화하지 않음) 방 목록이 멤버로 알렸고 힌트 = 영속 커서면
    /// 바퀴는 GET 을 건너뛸 수 있다. 송신 직전 생략은 여전히 `joined` 를 요구한다(참여 전 송신은 먼저 동기화).
    func testListedMemberLetsTheFirstRoundSkipButNotTheSend() async throws {
        let h = try joinedHarness()
        try await h.sync.syncAll()                                   // 지난 실행: 커서 = 릴레이 마지막 seq
        let cursor = try h.cursors.cursor(room: h.room)
        try h.restart()                                              // 새 실행 — 엔진 `joined` 없음
        XCTAssertFalse(h.sync.joined)
        h.sync.noteRelayLastSeq(cursor)
        XCTAssertFalse(h.sync.relayHasNothingNew(), "without the listing's member flag a fresh engine still syncs (unchanged)")
        h.sync.noteRelayLastSeq(cursor, listedMember: true)
        XCTAssertTrue(h.sync.relayHasNothingNew(), "listed member + hint == cursor → the round may skip the GET")
        h.sync.noteRelayLastSeq(cursor + 1, listedMember: true)
        XCTAssertFalse(h.sync.relayHasNothingNew(), "new events on the relay → sync")
        h.sync.noteRelayLastSeq(nil, listedMember: true)
        XCTAssertFalse(h.sync.relayListedMember, "no hint → no member flag either")
        XCTAssertFalse(h.sync.relayHasNothingNew())

        // 같은 상태에서 송신: 목록의 멤버 표시만으로는 생략하지 않는다 — 먼저 동기화(참여 확인)한 뒤 보낸다.
        h.sync.noteRelayLastSeq(cursor, listedMember: true)
        let gets = h.relay.getCalls.count
        let outcome = try await h.sync.send(text: "first after launch")
        guard case .sent = outcome else { return XCTFail("\(outcome)") }
        XCTAssertGreaterThan(h.relay.getCalls.count, gets, "the send synced first")
        XCTAssertEqual(h.sync.lastSendTiming?.preSyncSkipped, false)
        XCTAssertTrue(h.sync.joined)
    }

    /// #1036: 정지된 방 · 등록 대기는 목록의 멤버 표시가 있어도 건너뛰지 않는다(종전 조건 그대로).
    func testListedMemberDoesNotSkipAHaltedRoom() async throws {
        let h = try joinedHarness()
        try await h.sync.syncAll()
        let cursor = try h.cursors.cursor(room: h.room)
        h.relay.getErrors = [RelayError.refused(code: RelayErrorCode.roomClosed.rawValue, status: 410)]
        _ = try await h.sync.syncOnce()
        XCTAssertNotNil(h.sync.haltedReason)
        h.sync.noteRelayLastSeq(cursor, listedMember: true)
        XCTAssertFalse(h.sync.relayHasNothingNew())
    }

    func testSendBeforeJoinThrowsNotJoinedAndLeavesNothing() async throws {
        let h = try SyncHarness()
        do { _ = try await h.sync.send(text: "x"); XCTFail("참여 전 송신") }
        catch { XCTAssertEqual(error as? SyncError, .notJoined) }
        XCTAssertTrue(h.relay.posts.isEmpty)
        XCTAssertTrue(try h.outbox.pending(room: h.room).isEmpty)
    }

    func testCasMismatchReconcilesOldEntryAndReencryptsWithNewClientId() async throws {
        let h = try joinedHarness(pending: [alice, carol, "me-iphone-aaaaaa"].sorted())
        // 송신 전 동기화와 내 POST 사이에 alice 가 carol 을 추가 → 릴레이 epoch 2. 내 POST(epoch 1)는 409.
        h.relay.onPost = { [unowned h, alice, carol] _ in
            guard h.relay.posts.count == 1 else { return }
            h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, adds: [carol]).bytes)
            h.relay.members = [alice, carol, h.me]
        }

        let outcome = try await h.sync.send(text: "hi")

        XCTAssertEqual(h.relay.posts.count, 2)
        let (first, second) = (h.relay.posts[0], h.relay.posts[1])
        XCTAssertNotEqual(first.clientId, second.clientId, "새 client_id")
        XCTAssertNotEqual(first.bytes, second.bytes, "재암호화(같은 바이트 재사용 아님)")
        XCTAssertEqual(first.epoch, 1)
        XCTAssertEqual(second.epoch, 2)
        XCTAssertEqual(outcome, .sent(clientId: second.clientId, seq: 2, duplicate: false))
        XCTAssertEqual(h.factory.log.count(.clearPending), 1, "대기 commit 은 409 에서 버린다")
        XCTAssertEqual(h.factory.log.count(.mergeStaged), 1, "재암호화 전에 동기화로 새 epoch 를 적용")
        let clear = h.factory.log.calls.firstIndex(of: "clear_pending")!
        let stage = h.factory.log.calls.firstIndex(of: "stage_commit")!
        let encrypts = h.factory.log.calls.indices.filter { h.factory.log.calls[$0] == "encrypt" }
        XCTAssertTrue(encrypts[0] < clear && clear < stage && stage < encrypts[1], "\(h.factory.log.calls)")
        XCTAssertTrue(try h.outbox.pending(room: h.room).isEmpty, "옛 항목 reconciled · 새 항목 sent")
    }

    func testSecondCasMismatchGivesUp() async throws {
        let h = try joinedHarness()
        h.relay.postErrors = [.cas(epoch: 1, revision: 0), .cas(epoch: 1, revision: 0)]
        do { _ = try await h.sync.send(text: "x"); XCTFail() }
        catch { XCTAssertEqual(error as? SyncError, .casRetryExhausted) }
        XCTAssertEqual(h.relay.posts.count, 2)
        XCTAssertTrue(try h.outbox.pending(room: h.room).isEmpty, "두 항목 모두 reconciled")
    }

    func testLostResponseRetriesExactBytesAndGetsDuplicate() async throws {
        let h = try joinedHarness()
        h.relay.dropNextPostResponse = true

        let first = try await h.sync.send(text: "once")
        guard case .queued(let clientId) = first else { return XCTFail("\(first)") }
        XCTAssertEqual(try h.outbox.pending(room: h.room).map(\.clientId), [clientId])

        // 재시작 뒤에도 outbox 는 같은 바이트를 들고 있다.
        let restarted = try h.restart()
        let outcomes = try await restarted.flushOutbox()

        XCTAssertEqual(outcomes, [.sent(clientId: clientId, seq: 1, duplicate: true)])
        XCTAssertEqual(h.relay.posts.count, 2)
        XCTAssertEqual(h.relay.posts[0].bytes, h.relay.posts[1].bytes, "정확 바이트 재시도")
        XCTAssertEqual(h.relay.posts[0].clientId, h.relay.posts[1].clientId)
        XCTAssertEqual(h.relay.rows.count, 1, "릴레이에 한 번만 저장")
        XCTAssertEqual(h.factory.log.count(.encrypt), 1, "재시도는 재암호화하지 않는다")
        XCTAssertTrue(try h.outbox.pending(room: h.room).isEmpty)
    }

    func testFlushOutboxReconcilesStaleEntryWithoutPlaintext() async throws {
        let h = try joinedHarness()
        h.relay.postErrors = [.network("offline")]
        guard case .queued(let clientId) = try await h.sync.send(text: "stale") else { return XCTFail() }
        h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, adds: [carol]).bytes)
        let outcomes = try await h.sync.flushOutbox()
        XCTAssertEqual(outcomes, [.reconciled(clientId: clientId)])
        XCTAssertTrue(try h.outbox.pending(room: h.room).isEmpty)
    }

    // MARK: - #497 B 거절 분류

    /// 게이트웨이 502 는 네트워크 실패와 같다 — queued(같은 client_id), 다시 보낼 때 **같은 바이트**, 재암호화 없음.
    /// 종전에는 거절이 밖으로 던져져 앱이 재암호화해 한 번 더 보냈다(사진 이중 전송).
    func testGatewayRefusalOnSendIsQueuedAndRetriedWithExactBytes() async throws {
        let h = try joinedHarness()
        h.relay.postErrors = [.refused(code: "bad_gateway", status: 502)]
        let first = try await h.sync.send(text: "photo")
        guard case .queued(let clientId) = first else { return XCTFail("\(first)") }
        XCTAssertEqual(try h.outbox.pending(room: h.room).map(\.clientId), [clientId])

        let outcomes = try await h.sync.flushOutbox()
        XCTAssertEqual(outcomes, [.sent(clientId: clientId, seq: 1, duplicate: false)])
        XCTAssertEqual(h.relay.posts.count, 2)
        XCTAssertEqual(h.relay.posts[0].bytes, h.relay.posts[1].bytes, "정확 바이트 재시도")
        XCTAssertEqual(h.relay.rows.count, 1)
        XCTAssertEqual(h.factory.log.count(.encrypt), 1, "재암호화하지 않는다")
    }

    /// 429 도 다시 보낼 거절.
    func testRateLimitOnSendIsQueued() async throws {
        let h = try joinedHarness()
        h.relay.postErrors = [.refused(code: "rate_limited", status: 429)]
        guard case .queued = try await h.sync.send(text: "x") else { return XCTFail() }
        XCTAssertEqual(try h.outbox.pending(room: h.room).count, 1)
    }

    /// 영구 거절(413 등)은 그 항목을 닫고 그대로 던진다 — 폴링마다 같은 바이트를 다시 올리지 않는다.
    func testPermanentRefusalOnSendClosesTheEntryAndThrows() async throws {
        let h = try joinedHarness()
        h.relay.postErrors = [.refused(code: "room_bytes_cap", status: 413)]
        do { _ = try await h.sync.send(text: "too big"); XCTFail("거절이 호출자에게 가야 한다") } catch {
            guard case RelayError.refused(let code, 413)? = error as? RelayError else { return XCTFail("\(error)") }
            XCTAssertEqual(code, "room_bytes_cap")
        }
        XCTAssertTrue(try h.outbox.pending(room: h.room).isEmpty, "닫혀서 flushOutbox 가 다시 올리지 않는다")
        let flushed = try await h.sync.flushOutbox()
        XCTAssertTrue(flushed.isEmpty)
        XCTAssertEqual(h.relay.posts.count, 1)
    }

    /// flushOutbox: 영구 거절은 그 항목만 reconciled 로 닫고 **던지지 않고** 다음 항목을 보낸다(종전: 던져서 앱의 동기화 바퀴 전체가 멈췄다).
    func testFlushOutboxClosesPermanentRefusalAndContinues() async throws {
        let h = try joinedHarness()
        h.relay.postErrors = [.network("offline"), .network("offline")]
        guard case .queued(let first) = try await h.sync.send(text: "a"),
              case .queued(let second) = try await h.sync.send(text: "b") else { return XCTFail() }
        h.relay.postErrors = [.refused(code: "bad_request", status: 400)]
        let outcomes = try await h.sync.flushOutbox()
        XCTAssertEqual(outcomes, [.reconciled(clientId: first), .sent(clientId: second, seq: 1, duplicate: false)])
        XCTAssertTrue(try h.outbox.pending(room: h.room).isEmpty)
    }

    /// flushOutbox: 게이트웨이 거절이면 거기서 멈추고 남은 항목은 pending 그대로(네트워크 실패와 같다).
    func testFlushOutboxStopsOnGatewayRefusalAndKeepsPending() async throws {
        let h = try joinedHarness()
        h.relay.postErrors = [.network("offline"), .network("offline")]
        guard case .queued(let first) = try await h.sync.send(text: "a"),
              case .queued(let second) = try await h.sync.send(text: "b") else { return XCTFail() }
        h.relay.postErrors = [.refused(code: "service_unavailable", status: 503)]
        let outcomes = try await h.sync.flushOutbox()
        XCTAssertEqual(outcomes, [.queued(clientId: first)])
        XCTAssertEqual(try h.outbox.pending(room: h.room).map(\.clientId).sorted(), [first, second].sorted())
    }

    // MARK: - 네트워크는 트랜잭션 밖

    func testRelayGuardDetectsCallsInsideTransaction() throws {
        // 음성 대조: 가드가 실제로 잡는다는 것.
        let h = try SyncHarness()
        try h.store.withExclusive(room: h.room, timeout: 1) { _ in h.relay.check("probe") }
        XCTAssertEqual(h.relay.violations, ["probe"])
    }

    func testNoRelayCallHappensInsideATransaction() async throws {
        let h = try invitedHarness()
        h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: alice, text: "1"))
        try await h.sync.syncAll()
        _ = try await h.sync.send(text: "a")
        var raced = false
        h.relay.onPost = { [unowned h, alice, carol] _ in
            guard !raced else { return }
            raced = true
            h.relay.inject(device: alice, kind: .commit, bytes: FakeCommit(committer: alice, adds: [carol]).bytes)
            h.relay.members = [alice, carol, h.me]
        }
        _ = try await h.sync.send(text: "b")          // 409 → 동기화 → 재암호화 경로
        XCTAssertTrue(raced)
        h.relay.dropNextPostResponse = true
        _ = try await h.sync.send(text: "c")
        try await h.sync.flushOutbox()
        try await h.sync.syncAll()

        XCTAssertGreaterThan(h.store.transactions, 5)
        XCTAssertGreaterThan(h.relay.getCalls.count + h.relay.posts.count, 5)
        XCTAssertEqual(h.relay.violations, [], "릴레이 호출이 withExclusive 안에서 일어났다")
    }

    // MARK: - 엔진 캐시 / 다른 작성자

    func testOtherWriterBetweenPassesForcesReimport() async throws {
        let h = try joinedHarness()
        try await h.sync.syncOnce()
        let imports = h.factory.log.imports
        try await h.sync.syncOnce()
        XCTAssertEqual(h.factory.log.imports, imports, "generation 이 같으면 캐시 엔진 재사용")
        // NSE 가 사이에 저장(같은 방, 다른 프로세스 대역) → generation 변경 → 다시 import.
        var state = try XCTUnwrap(h.engineState)
        state.receiveGeneration += 10
        try h.store.seed(room: h.room, state)
        try await h.sync.syncOnce()
        XCTAssertEqual(h.factory.log.imports, imports + 1)
    }

    // MARK: - 전면 폴링

    func testForegroundLoopSyncsFlushesAndStopsWhenHalted() async throws {
        let h = try joinedHarness()
        h.relay.postErrors = [.network("offline")]
        _ = try await h.sync.send(text: "later")
        var sleeps: [TimeInterval] = []
        await h.sync.runForeground(sleep: { [unowned h] interval in
            sleeps.append(interval)
            if sleeps.count == 2 {
                h.relay.inject(device: self.alice, kind: .commit, bytes: FakeCommit(committer: self.alice, path: []).bytes)
            }
        })
        XCTAssertEqual(sleeps, [4, 4], "4초 주기")
        XCTAssertEqual(h.sync.haltedReason, CommitRefusalReason.committerPath.rawValue)
        XCTAssertTrue(try h.outbox.pending(room: h.room).isEmpty, "첫 주기에 outbox 를 비웠다")
    }
}

// 실 엔진 결합에서 드러난 결함(파이널라이저 통합, #271): AAD client_id 와 릴레이 client_id 는 다른 값이다.
extension SyncEngineTests {
    func testSendFramesDeviceIdAsAADClientIdAndUniqueRelayClientId() async throws {
        let h = try joinedHarness()
        let outcome = try await h.sync.send(text: "hello")
        guard case .sent(let relayClientId, _, false) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertNotEqual(relayClientId, h.me, "릴레이 dedup 키는 기기 ID 와 달라야 한다(메시지마다 고유)")
        // 가짜 암호문 = magic ‖ (sender ‖ AAD client_id ‖ plaintext) ‖ generation
        let framed = h.relay.posts[0].bytes.dropFirst(FakeMlsEngine.ciphertextMagic.count)
        var at = 0
        XCTAssertEqual(try Framing.readString(Data(framed), &at), h.me)
        XCTAssertEqual(try Framing.readString(Data(framed), &at), h.me, "AAD client_id = 기기 ID(파사드 H1)")
    }

    func testForeignAADClientIdIsUndecryptable() async throws {
        let h = try joinedHarness()
        let seq = h.relay.inject(device: alice, kind: .application, bytes: h.ciphertext(from: alice, clientId: "\(alice)-relay-1", text: "x"))
        let pass = try await h.sync.syncOnce()
        XCTAssertEqual(pass.rejected, [seq])
        XCTAssertEqual(try h.messages.messages(room: h.room, after: 0, limit: 10).first?.body, "sender attribution rejected")
    }
}
