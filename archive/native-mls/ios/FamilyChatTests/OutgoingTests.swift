// 보내는 글(오너 요청 build 31): 누르는 즉시 목록에 오르고, 릴레이가 받으면 실제 기록이 잇고, 보관·실패는 말풍선 아래 상태로.
import XCTest
import FamilyMLSCore
@testable import FamilyChat

@MainActor
final class OutgoingTests: XCTestCase {
    private func readyModel(joined: Bool = true) async -> (AppModel, InMemoryRelay) {
        let relay = InMemoryRelay()
        let deps = AppModel.Dependencies(
            engineFactory: joined ? AnyFactory(MemberFakeFactory()) : AnyFactory(FakeFactory()),
            stateStore: InMemoryStateStore(),
            messageStore: InMemoryMessageStore(seedRooms: joined ? [] : [RoomRecord(room: "family", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)]),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "mom-iphone-a1b2c3" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in relay })
        let model = AppModel(dependencies: deps)
        await model.bootstrap(); model.login(.bearer("t")); await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        return (model, relay)
    }

    func testDeliveredSendLeavesOnlyTheRecord() async {
        let (model, _) = await readyModel()
        guard case .sent? = await model.send(room: "family", text: "hi") else { return XCTFail("\(String(describing: model.lastError))") }
        XCTAssertNil(model.outgoing["family"], "delivered: nothing left to show as outgoing")
        let items = model.messages(room: "family")
        XCTAssertEqual(items.map(\.record.body), ["hi"])
        XCTAssertNil(items[0].outgoing)
        XCTAssertGreaterThan(items[0].id, 0)
    }

    /// 릴레이가 끊긴 채 보낸 글(outbox 에 들어가기 전 실패): 「연결되면 보냅니다」로 보이다가, 연결이 돌아온 동기화 뒤 자동으로 나간다.
    func testUnreachableSendIsShownAsQueuedAndResentWhenBack() async throws {
        let (model, relay) = await readyModel()
        try await relay.stop()
        let outcome = await model.send(room: "family", text: "later")
        XCTAssertNil(outcome, "the sync before the POST fails — nothing reached the outbox")
        let shown = model.messages(room: "family")
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(shown[0].record.body, "later")
        XCTAssertEqual(shown[0].outgoing, .queued)
        XCTAssertLessThan(shown[0].id, -2, "outgoing ids never collide with the view's sentinel ids")
        XCTAssertEqual(shown[0].record.senderDevice, model.deviceId)
        XCTAssertNil(model.lastError, "the bubble carries the state; no banner text")
        XCTAssertTrue(model.reconnecting)

        await model.refresh()
        XCTAssertEqual(model.messages(room: "family")[0].outgoing, .queued, "still down: nothing resent")

        try await relay.start()
        await model.refresh()
        XCTAssertFalse(model.reconnecting)
        XCTAssertNil(model.outgoing["family"], "resent after the first successful sync")
        let after = model.messages(room: "family")
        XCTAssertEqual(after.map(\.record.body), ["later"], "the record replaces the outgoing item, no duplicate")
        XCTAssertNil(after[0].outgoing)
        XCTAssertGreaterThan(after[0].id, 0)
    }

    /// #1047 A-2: 「이 기기 지우기」는 「연결되면 보냅니다」로 남은 글도 버린다. 남겨 두면 다시 로그인한 뒤 첫 동기화의
    /// `resendUnsent` 가 지우기 전에 쓴 평문을 새로 암호화해 보낸다(대화 기록·초안·outbox 는 이미 지웠는데 말풍선만 메모리에 남았다).
    func testWipeDeviceDropsQueuedMessagesSoTheyAreNotSentAfterLoggingInAgain() async throws {
        let (model, relay) = await readyModel()
        try await relay.stop()
        _ = await model.send(room: "family", text: "before wipe")
        XCTAssertEqual(model.messages(room: "family").map(\.outgoing), [.queued])
        try await relay.start()

        try await model.wipeDevice()
        XCTAssertTrue(model.outgoing.isEmpty, "wiped: no bubble from before the wipe stays in memory")

        model.login(.bearer("t")); await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(relay.applicationEvents(room: "family"), 0, "the message written before the wipe is not sent afterwards")
        XCTAssertTrue(model.outgoing.isEmpty)
    }

    /// #836: 저장된 방으로 먼저 연 화면(첫 바퀴 전, 세션 확인 전)에서 보낸 글 — 막지 않고 기존 대기열 동작 그대로다. 닿지 않으면
    /// 「연결되면 보냅니다」, 연결이 돌아온 첫 바퀴 뒤 한 번 나가고 말풍선이 겹치지 않는다(웹·Android 는 확인 전 보내기를 막았다 — iOS 는 대기열이 있다).
    func testSendBeforeTheFirstRoundOfAStoredFirstStartUsesTheUsualQueue() async throws {
        let relay = InMemoryRelay()
        var deps = AppModel.Dependencies(
            engineFactory: AnyFactory(MemberFakeFactory()), stateStore: InMemoryStateStore(),
            messageStore: InMemoryMessageStore(seedRooms: [RoomRecord(room: "family", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)]),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "mom-iphone-a1b2c3" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in relay })
        deps.credentials = InMemoryCredentialStore(.bearer("t"))   // 지난 실행의 세션 — 차가운 시작
        let model = AppModel(dependencies: deps)
        try await relay.stop()
        await model.bootstrap()
        XCTAssertEqual(model.phase, .ready, "stored-first: the room is open before any relay answer")
        XCTAssertTrue(model.awaitingFirstRound)

        let outcome = await model.send(room: "family", text: "먼저 쓴 글")
        XCTAssertNil(outcome, "the sync before the POST fails — nothing reached the outbox")
        XCTAssertEqual(model.messages(room: "family").map(\.record.body), ["먼저 쓴 글"])
        XCTAssertEqual(model.messages(room: "family").first?.outgoing, .queued)
        XCTAssertNil(model.lastError, "the bubble carries the state; no banner text")

        try await relay.start()
        await model.refresh()
        XCTAssertFalse(model.awaitingFirstRound)
        XCTAssertFalse(model.reconnecting)
        XCTAssertNil(model.outgoing["family"], "resent after the first successful round")
        XCTAssertEqual(model.messages(room: "family").map(\.record.body), ["먼저 쓴 글"], "sent once — no duplicate bubble")
        XCTAssertEqual(relay.applicationEvents(room: "family"), 1, "stored once at the relay")
    }

    // MARK: - #497 B 송신 신뢰성

    /// 504: 릴레이는 저장했는데 응답을 잃었다. 같은 바이트로 다시 보내 `200 duplicate` — 릴레이에 **한 번만** 저장되고 말풍선은 실제 기록이 잇는다.
    /// 종전에는 거절이 엔진 밖으로 던져져 「연결되면 보냅니다」(clientId 없음)가 됐고, outbox 재전송 + 재암호화 재전송으로 두 번 저장됐다.
    func testGatewayTimeoutAfterStoringSendsOnce() async {
        let (model, relay) = await readyModel()
        relay.failNextPosts([.refused(code: "gateway_timeout", status: 504)], afterStoring: true)
        guard case .queued? = await model.send(room: "family", text: "photo") else { return XCTFail("\(String(describing: model.lastError))") }
        XCTAssertEqual(model.messages(room: "family").last?.outgoing, .queued)

        await model.refresh()
        XCTAssertEqual(relay.applicationEvents(room: "family"), 1, "stored once: the same bytes came back as a duplicate, no re-encryption")
        XCTAssertNil(model.outgoing["family"])
        XCTAssertEqual(model.messages(room: "family").map(\.record.body), ["photo"], "the record replaces the bubble, no duplicate")
    }

    /// 영구 거절(413): 말풍선에 사람이 읽는 사유 · 화면 위 오류 없음 · 다음 동기화가 같은 바이트를 다시 올리거나 멈추지 않는다.
    func testPermanentRefusalFailsTheBubbleAndDoesNotBlockSync() async {
        let (model, relay) = await readyModel()
        relay.failNextPosts([.refused(code: "room_bytes_cap", status: 413)])
        let outcome = await model.send(room: "family", text: "too big")
        XCTAssertNil(outcome)
        guard case .failed(let reason)? = model.messages(room: "family").last?.outgoing else { return XCTFail() }
        XCTAssertTrue(reason.contains("413"), reason)
        XCTAssertNil(model.lastError, "the bubble carries the reason")

        await model.refresh()
        XCTAssertEqual(relay.applicationEvents(room: "family"), 0, "the closed entry is not posted again on the next poll")
        XCTAssertNil(model.lastError, "the sync round was not aborted")
        XCTAssertEqual(model.phase, .ready)
    }

    /// #1006: 재동기화 뒤에도 409 `cas_mismatch` — 말풍선에 오류 이름이 아니라 웹과 같은 글 · 화면 위 오류 없음.
    func testCasRetryExhaustedShowsAReadableReason() async {
        let (model, relay) = await readyModel()
        relay.failNextPosts([.cas(epoch: 9, revision: 0), .cas(epoch: 9, revision: 0)])
        let outcome = await model.send(room: "family", text: "raced")
        XCTAssertNil(outcome)
        XCTAssertEqual(model.messages(room: "family").last?.outgoing, .failed(Strings.sendCasExhausted(diverged: false)))
        XCTAssertEqual(Strings.sendCasExhausted(diverged: false), Strings.sendRejected("409 cas_mismatch"), "웹 sendFailed 와 같은 글")
        XCTAssertNil(model.lastError, "the bubble carries the reason")
        XCTAssertEqual(relay.applicationEvents(room: "family"), 0)
    }

    /// #1006: 어긋난 방(여기서는 S3 — 403 `not_a_member` 뒤에도 내 그룹은 나를 멤버로 안다)에서 같은 실패는 방 위 안내와 같은 원인을 말한다.
    func testCasRetryExhaustedInADivergedRoomSaysSo() async {
        let (model, relay) = await readyModel()
        await sendFirstSoTheRoomIsListed(model)
        relay.failNextPosts([.refused(code: "not_a_member", status: 403)])
        _ = await model.send(room: "family", text: "refused")
        // 다음 송신이 먼저 하는 동기화가 그 거절을 가린다(아직 멤버 = 어긋남) — 그 뒤의 409 두 번.
        relay.failNextPosts([.cas(epoch: 9, revision: 0), .cas(epoch: 9, revision: 0)])
        let outcome = await model.send(room: "family", text: "raced")
        XCTAssertNil(outcome)
        XCTAssertEqual(model.messages(room: "family").last?.outgoing, .failed(Strings.relayDiverged))
        XCTAssertEqual(Strings.sendCasExhausted(diverged: true), Strings.relayDiverged)
    }

    /// 보관됐던 글의 outbox 항목이 닫혔다(reconciled): 평문으로 한 번 새로 암호화해 보낸다 — 「연결되면 보냅니다」에 영원히 남지 않는다.
    func testQueuedMessageWhoseEntryIsReconciledIsResentOnce() async {
        let (model, relay) = await readyModel()
        await sendFirstSoTheRoomIsListed(model)
        relay.failNextPosts([.network("lost")])
        guard case .queued? = await model.send(room: "family", text: "later") else { return XCTFail() }
        relay.failNextPosts([.refused(code: "bad_request", status: 400)])

        await model.refresh()
        XCTAssertNil(model.outgoing["family"], "not stuck on 「연결되면 보냅니다」")
        XCTAssertEqual(relay.applicationEvents(room: "family"), 2, "hi + later, each once")
        XCTAssertEqual(model.messages(room: "family").map(\.record.body), ["hi", "later"])
    }

    /// 다시 보낸 것도 거절되면 「보내지 못함」으로 끝난다(되풀이 없음).
    func testReconciledResendThatIsRefusedAgainEndsAsFailed() async {
        let (model, relay) = await readyModel()
        await sendFirstSoTheRoomIsListed(model)
        relay.failNextPosts([.network("lost")])
        guard case .queued? = await model.send(room: "family", text: "later") else { return XCTFail() }
        relay.failNextPosts([.refused(code: "bad_request", status: 400), .refused(code: "bad_request", status: 400)])

        await model.refresh()
        guard case .failed? = model.messages(room: "family").last?.outgoing else { return XCTFail("\(String(describing: model.outgoing))") }
        await model.refresh()
        guard case .failed? = model.messages(room: "family").last?.outgoing else { return XCTFail("stays failed, no loop") }
        XCTAssertEqual(relay.applicationEvents(room: "family"), 1, "only the first hi")
    }

    /// 메모리 릴레이는 이 기기의 이벤트가 있는 방만 목록에 올린다(실 릴레이는 참여한 방) — 먼저 한 글을 보내 동기화 바퀴가
    /// 그 방의 outbox 를 돌게 한다.
    private func sendFirstSoTheRoomIsListed(_ model: AppModel) async {
        guard case .sent? = await model.send(room: "family", text: "hi") else { return XCTFail("\(String(describing: model.lastError))") }
        await model.refresh()
    }

    /// #497: 보내는 글의 신호는 그 방에만 — 다른 방 화면은 다시 읽거나 스크롤하지 않는다(방 목록용 전역 신호는 그대로 오른다).
    func testSendBumpsOnlyThatRoomsRevision() async {
        let (model, _) = await readyModel()
        let family = model.roomRevision("family"), other = model.roomRevision("family-acc"), global = model.messagesRevision
        _ = await model.send(room: "family", text: "hi")
        XCTAssertGreaterThan(model.roomRevision("family"), family)
        XCTAssertEqual(model.roomRevision("family-acc"), other)
        XCTAssertGreaterThan(model.messagesRevision, global, "the room list still hears it")
    }

    func testFailedSendShowsTheReasonAndCanBeRetried() async {
        let (model, _) = await readyModel(joined: false)
        let outcome = await model.send(room: "family", text: "too early")
        XCTAssertNil(outcome)
        var items = model.messages(room: "family")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].outgoing, .failed(Strings.notJoined))
        XCTAssertNil(model.lastError, "the reason lives under the bubble")

        await model.retry(outgoingId: items[0].id, room: "family")
        items = model.messages(room: "family")
        XCTAssertEqual(items.count, 1, "a retry replaces the failed item, it does not pile up")
        XCTAssertEqual(items[0].outgoing, .failed(Strings.notJoined))
    }

    func testTwoOutgoingMessagesKeepOrderAndDistinctIds() async throws {
        let (model, relay) = await readyModel()
        try await relay.stop()
        _ = await model.send(room: "family", text: "one")
        _ = await model.send(room: "family", text: "two")
        let items = model.messages(room: "family")
        XCTAssertEqual(items.map(\.record.body), ["one", "two"])
        XCTAssertNotEqual(items[0].id, items[1].id)
        XCTAssertTrue(items.allSatisfy { $0.outgoing == .queued }, "\(items.map(\.outgoing))")
        try await relay.start()
        await model.refresh()
        XCTAssertEqual(model.messages(room: "family").map(\.record.body), ["one", "two"], "resent in order")
        XCTAssertNil(model.outgoing["family"])
    }

    // MARK: - 단축어 「에이전트에게 보내기」(sendFromShortcut, 화면 위임 1단계)

    /// 참여한 에이전트 방(`jingun`)이 기록에 있는 준비된 모델. `login` 은 선택(준비 전 경로 시험).
    private func shortcutModel(login: Bool = true) async -> (AppModel, InMemoryRelay) {
        let relay = InMemoryRelay()
        let deps = AppModel.Dependencies(
            engineFactory: AnyFactory(MemberFakeFactory()), stateStore: InMemoryStateStore(),
            messageStore: InMemoryMessageStore(seedRooms: [RoomRecord(room: "jingun", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)]),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "owner-iphone-a1b2c3" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in relay })
        let model = AppModel(dependencies: deps)
        if login { await model.bootstrap(); model.login(.bearer("t")); await model.refresh() }
        return (model, relay)
    }

    func testShortcutSendTrimsSendsAndAsksToOpenTheRoom() async {
        let (model, _) = await shortcutModel()
        XCTAssertEqual(model.phase, .ready)
        let result = await model.sendFromShortcut(room: "jingun", text: "  화면 내용\n클립보드  ")
        XCTAssertEqual(result, .sent)
        XCTAssertEqual(model.messages(room: "jingun").map(\.record.body), ["화면 내용\n클립보드"], "same record as the composer path, trimmed")
        XCTAssertNil(model.outgoing["jingun"])
        XCTAssertEqual(model.requestedRoom, "jingun", "the reply arrives in that room — open it")
    }

    func testShortcutEmptyTextIsRefusedBeforeAnything() async {
        let (model, _) = await shortcutModel()
        let result = await model.sendFromShortcut(room: "jingun", text: " \n ")
        XCTAssertEqual(result, .failed(Strings.shortcutEmpty))
        XCTAssertNil(model.outgoing["jingun"], "nothing enqueued")
        XCTAssertNil(model.requestedRoom)
    }

    func testShortcutUnknownRoomIsRefused() async {
        let (model, _) = await shortcutModel()
        let result = await model.sendFromShortcut(room: "sogyo", text: "hi")
        XCTAssertEqual(result, .failed(Strings.shortcutUnknownRoom("sogyo")))
        XCTAssertNil(model.outgoing["sogyo"])
    }

    func testShortcutBeforeLoginReportsNotReady() async {
        let (model, _) = await shortcutModel(login: false)
        let result = await model.sendFromShortcut(room: "jingun", text: "hi")
        XCTAssertEqual(result, .failed(Strings.notReady))
        XCTAssertEqual(model.phase, .needsLogin, "bootstrapped by the shortcut, still waiting for login")
    }

    func testShortcutWhileRelayIsDownIsQueued() async throws {
        let (model, relay) = await shortcutModel()
        try await relay.stop()
        let result = await model.sendFromShortcut(room: "jingun", text: "later")
        XCTAssertEqual(result, .queued)
        XCTAssertEqual(model.messages(room: "jingun").first?.outgoing, .queued)
    }

    // MARK: - #934 Siri·단축어 「말로 입력」(dictateIntoComposer) — 넣기만, 보내지 않음. 규칙은 ComposerDictationTests.

    /// 참여한 방(`jingun`)이 있는 준비된 모델. 표시 설정(초안·마지막 방)은 테스트마다 따로 둔 저장소에 쓴다.
    private func dictateModel(login: Bool = true) async -> AppModel {
        let relay = InMemoryRelay()
        var deps = AppModel.Dependencies(
            engineFactory: AnyFactory(MemberFakeFactory()), stateStore: InMemoryStateStore(),
            messageStore: InMemoryMessageStore(seedRooms: [RoomRecord(room: "jingun", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)]),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "owner-iphone-a1b2c3" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in relay })
        let suite = "hande.tests.dictate.\(UUID().uuidString)"
        deps.localDefaults = ScopedDefaults(UserDefaults(suiteName: suite)!)
        let model = AppModel(dependencies: deps)
        if login { await model.bootstrap(); model.login(.bearer("t")); await model.refresh() }
        return model
    }

    func testDictateIntoTheVisibleRoomAsksThatComposerAndSendsNothing() async {
        let model = await dictateModel()
        model.roomShown("jingun")
        let result = await model.dictateIntoComposer(text: "  반가워  ")
        XCTAssertEqual(result, .inserted("jingun"))
        XCTAssertEqual(model.composerInsert?.room, "jingun")
        XCTAssertEqual(model.composerInsert?.text, "반가워", "trimmed; the room screen puts it at the cursor")
        XCTAssertEqual(model.localPrefs.draft(for: "jingun"), "", "the open composer owns the text — no draft write")
        XCTAssertNil(model.requestedRoom, "already on screen")
        XCTAssertTrue(model.messages(room: "jingun").isEmpty, "never sends")
        XCTAssertNil(model.outgoing["jingun"])
        let id = model.composerInsert!.id
        model.consumeComposerInsert(id)
        XCTAssertNil(model.composerInsert)
    }

    func testDictateWithNoVisibleRoomAppendsToTheLastRoomDraftAndOpensIt() async {
        let model = await dictateModel()
        model.roomShown("jingun")
        model.roomHidden("jingun")   // 목록으로 돌아갔다 — 마지막으로 연 방은 남는다
        model.localPrefs.setDraft("안녕", for: "jingun")
        let result = await model.dictateIntoComposer(text: "반가워")
        XCTAssertEqual(result, .inserted("jingun"))
        XCTAssertEqual(model.localPrefs.draft(for: "jingun"), "안녕 반가워", "kept the old draft, one space between")
        XCTAssertEqual(model.requestedRoom, "jingun", "open it — the room fills its composer from the draft")
        XCTAssertNil(model.composerInsert)
        XCTAssertTrue(model.messages(room: "jingun").isEmpty, "never sends")
        XCTAssertNil(model.outgoing["jingun"])
    }

    func testDictateWithoutAnyRoomToTargetIsRefused() async {
        let model = await dictateModel()
        let result = await model.dictateIntoComposer(text: "반가워")
        XCTAssertEqual(result, .failed(Strings.dictateNoRoom))
        XCTAssertNil(model.requestedRoom)
        XCTAssertNil(model.composerInsert)
    }

    func testDictateEmptyTextIsRefusedBeforeAnything() async {
        let model = await dictateModel()
        model.roomShown("jingun")
        let result = await model.dictateIntoComposer(text: " \n ")
        XCTAssertEqual(result, .failed(Strings.dictateEmpty))
        XCTAssertNil(model.composerInsert)
        XCTAssertEqual(model.localPrefs.draft(for: "jingun"), "")
    }

    func testDictateBeforeLoginReportsNotReady() async {
        let model = await dictateModel(login: false)
        let result = await model.dictateIntoComposer(text: "반가워")
        XCTAssertEqual(result, .failed(Strings.notReady))
    }

    // MARK: - Siri·단축어 「공명에게 묻기」 — 내 글 seq · 에이전트 답 찾기 · 기다리기(AskAgentIntent, 규칙은 AskAgentTests)

    /// 공명 방(`family-acc`)에 참여한 준비된 모델과 그 저장소(에이전트 답을 직접 넣는다). 에이전트 = 기본 roster `bot`.
    private func askModel() async -> (AppModel, InMemoryMessageStore, InMemoryRelay) {
        let relay = InMemoryRelay()
        let store = InMemoryMessageStore(seedRooms: [RoomRecord(room: "family-acc", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)])
        let deps = AppModel.Dependencies(
            engineFactory: AnyFactory(MemberFakeFactory()), stateStore: InMemoryStateStore(), messageStore: store,
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "owner-iphone-a1b2c3" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in relay })
        let model = AppModel(dependencies: deps)
        await model.bootstrap(); model.login(.bearer("t")); await model.refresh()
        return (model, store, relay)
    }

    private func record(_ seq: Int64, from device: String, _ body: String, kind: MessageRecord.Kind = .text) -> MessageRecord {
        MessageRecord(room: "family-acc", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: kind, body: body,
                      attachment: nil, receivedAt: Date(), decryptedBy: .app)
    }

    func testShortcutSendReportsTheRelaySeqOfMyMessage() async throws {
        let (model, _, _) = await askModel()
        XCTAssertEqual(model.phase, .ready)
        let receipt = await model.shortcutSend(room: "family-acc", text: "[Siri·질문] 오늘 할 일")
        XCTAssertEqual(receipt.result, .sent)
        let seq = try XCTUnwrap(receipt.seq, "the anchor for waiting on the reply")
        XCTAssertEqual(model.messages(room: "family-acc").last?.record.seq, seq)
        XCTAssertEqual(model.messages(room: "family-acc").last?.record.body, "[Siri·질문] 오늘 할 일")
    }

    func testShortcutSendWhileRelayIsDownHasNoSeq() async throws {
        let (model, _, relay) = await askModel()
        try await relay.stop()
        let receipt = await model.shortcutSend(room: "family-acc", text: "later")
        XCTAssertEqual(receipt, AppModel.ShortcutReceipt(result: .queued))
    }

    func testAgentReplyIsTheFirstAgentTextAfterMyMessage() async throws {
        let (model, store, _) = await askModel()
        try store.insert(record(100, from: "bot-gongmyoung", "앞선 답(내 글 전)"))
        try store.insert(record(101, from: "owner-ipad-d4e5f6", "다른 기기에서 쓴 내 글"))
        try store.insert(record(102, from: "bot-gongmyoung", "", kind: .text))
        try store.insert(record(103, from: "bot-gongmyoung", "사진", kind: .attachment))
        try store.insert(record(104, from: "bot-gongmyoung", "오늘은 세 가지예요."))
        XCTAssertEqual(model.agentReply(room: "family-acc", after: 100), "오늘은 세 가지예요.", "skips people, empty text and files")
        XCTAssertNil(model.agentReply(room: "family-acc", after: 104), "nothing after the last agent message")
    }

    /// #1142: 부르는 쪽이 받지 않는 글(중간 안내)은 답이 아니다 — 시간이 다 되도록 그런 글만 있으면 nil.
    func testAwaitAgentReplyPassesOverTextsTheCallerDoesNotAccept() async throws {
        let (model, store, _) = await askModel()
        let voice: (String) -> Bool = { $0.hasPrefix("[음성]") }
        try store.insert(record(10, from: "bot-gongmyoung", "먼저 찾아보겠습니다."))
        let early = await model.awaitAgentReply(room: "family-acc", after: 9, timeout: 0.2, accept: voice)
        XCTAssertNil(early, "progress text only")
        try store.insert(record(11, from: "bot-gongmyoung", "[음성] 정상이에요."))
        let reply = await model.awaitAgentReply(room: "family-acc", after: 9, timeout: 5, accept: voice)
        XCTAssertEqual(reply, "[음성] 정상이에요.")
    }

    func testAwaitAgentReplyReturnsAnAnswerAlreadyStored() async throws {
        let (model, store, _) = await askModel()
        try store.insert(record(10, from: "bot-gongmyoung", "답"))
        let reply = await model.awaitAgentReply(room: "family-acc", after: 9, timeout: 5)
        XCTAssertEqual(reply, "답")
    }

    func testAwaitAgentReplyTimesOut() async {
        let (model, _, _) = await askModel()
        let reply = await model.awaitAgentReply(room: "family-acc", after: 0, timeout: 0.2)
        XCTAssertNil(reply, "no agent answer within the timeout")
    }

    /// 가짜 시계: 잠자기가 시간을 앞으로 돌린다.
    private final class FakeClock {
        var now: TimeInterval = 0
        var sleeps = 0
        var polls = 0
    }

    func testWaitForReplyTimeoutOnAFakeClock() async {
        let clock = FakeClock()
        let reply = await AppModel.waitForReply(timeout: 20, step: 0.5, now: { clock.now },
                                                sleep: { clock.now += $0; clock.sleeps += 1 },
                                                poll: { clock.polls += 1; return nil })
        XCTAssertNil(reply)
        XCTAssertEqual(clock.now, 20, "stops at the deadline")
        XCTAssertEqual(clock.sleeps, 40)
        XCTAssertEqual(clock.polls, 41, "checks once more at the deadline, then gives up")
    }

    func testWaitForReplyReturnsAsSoonAsTheAnswerArrives() async {
        let clock = FakeClock()
        let reply = await AppModel.waitForReply(timeout: 20, step: 0.5, now: { clock.now },
                                                sleep: { clock.now += $0; clock.sleeps += 1 },
                                                poll: { clock.polls += 1; return clock.polls == 3 ? "답" : nil })
        XCTAssertEqual(reply, "답")
        XCTAssertEqual(clock.sleeps, 2)
        XCTAssertEqual(clock.now, 1)
    }

    // MARK: - #643 공유 확장 맡김 → 앱이 보낸다(deliverPendingShares)

    private static let jpegHead = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00])
    /// 테스트 서버(`ServerSelection.testing`)의 스코프 — 앱이 지금 스코프의 맡김만 보낸다.
    private static var scope: String { ServerScope(baseURL: ServerSelection.testing.baseURL).id }

    private func shareContainer() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share-app-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func shareFile(_ name: String, _ bytes: Data, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent("picked-\(UUID().uuidString)-\(name)")
        try bytes.write(to: url)
        return url
    }

    /// `family`·`jingun` 이 기록에 있는 모델 + 맡김 저장소(+ 공유 대상 defaults). v1 첨부 경로(가짜 엔진, AttachmentTests 와 같다).
    private func shareModel(store: ShareHandoffStore, targets: ScopedDefaults? = nil, login: Bool = true,
                            whenReady: Bool = false, delivered: @escaping (String) -> Void = { _ in }) async -> AppModel {
        let relay = InMemoryRelay()
        var deps = AppModel.Dependencies(
            engineFactory: AnyFactory(MemberFakeFactory()), stateStore: InMemoryStateStore(),
            messageStore: InMemoryMessageStore(seedRooms: [
                RoomRecord(room: "family", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0),
                RoomRecord(room: "jingun", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 1),
            ]),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "owner-iphone-a1b2c3" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in relay })
        deps.sendFileV2 = false
        deps.shareStore = store
        deps.shareTargets = targets
        deps.deliverSharesWhenReady = whenReady
        deps.shareDelivered = delivered
        // 방 순서(`LocalPrefs`)가 테스트 호스트의 standard 에 남지 않게 일회용 suite 로.
        let suite = "share-prefs-\(UUID().uuidString)"
        if let prefs = UserDefaults(suiteName: suite) {
            deps.localDefaults = ScopedDefaults(prefs)
            addTeardownBlock { prefs.removePersistentDomain(forName: suite) }
        }
        let model = AppModel(dependencies: deps)
        await model.bootstrap()
        if login { model.login(.bearer("t")); await model.refresh() }
        return model
    }

    func testShareDeliverySendsTextThenFilesThroughTheSendPathAndOpensTheRoom() async throws {
        let container = try shareContainer()
        let store = ShareHandoffStore(container: container)
        let photo = Self.jpegHead + Data(repeating: 7, count: 200)
        let item = try store.commit(scope: Self.scope, room: "family", text: "이거 봐 https://example.com/a",
                                    files: [try shareFile("IMG.JPG", photo, in: container)])
        var removedNotifications: [String] = []
        let model = await shareModel(store: store, delivered: { removedNotifications.append($0) })
        XCTAssertEqual(model.phase, .ready)
        let delivered = await model.deliverPendingShares()
        XCTAssertEqual(delivered, 1)
        let mine = model.messages(room: "family")
        XCTAssertEqual(mine.map(\.record.kind), [.text, .attachment], "text first, then files in order")
        XCTAssertEqual(mine.first?.record.body, "이거 봐 https://example.com/a")
        XCTAssertEqual(mine.last?.record.body, "image/jpeg", "same sniffed row as the composer's attachment send")
        XCTAssertEqual(mine.last?.attachmentBytes, photo.count)
        XCTAssertEqual(model.requestedRoom, "family", "open the room it went to")
        XCTAssertNil(model.lastError)
        XCTAssertEqual(store.pending(scope: Self.scope), [], "delivered handoffs are gone")
        XCTAssertEqual(store.discardStaleClaims(), 0, "nothing left claimed")
        XCTAssertEqual(removedNotifications, [item.id], "its 「누르면 보냅니다」 notification is cleared")
    }

    func testShareIsDeliveredWhenTheAppBecomesReadyLater() async throws {
        let store = ShareHandoffStore(container: try shareContainer())
        try store.commit(scope: Self.scope, room: "family", text: "오프라인에서 열었다", files: [])
        let model = await shareModel(store: store, login: false, whenReady: true)
        XCTAssertNotEqual(model.phase, .ready)
        XCTAssertEqual(store.pending(scope: Self.scope).count, 1, "kept while not ready")
        model.login(.bearer("t"))
        await model.refresh()   // → .ready: the phase change starts a delivery
        for _ in 0..<200 where !model.messages(room: "family").contains(where: { $0.record.body == "오프라인에서 열었다" }) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(model.messages(room: "family").map(\.record.body), ["오프라인에서 열었다"])
        XCTAssertEqual(store.pending(scope: Self.scope), [])
    }

    func testShareDeliveryBeforeLoginKeepsTheHandoff() async throws {
        let store = ShareHandoffStore(container: try shareContainer())
        let item = try store.commit(scope: Self.scope, room: "family", text: "나중에", files: [])
        let model = await shareModel(store: store, login: false)
        let delivered = await model.deliverPendingShares()
        XCTAssertEqual(delivered, 0)
        XCTAssertEqual(store.pending(scope: Self.scope), [item], "kept for the next chance (foreground · notification tap)")
        XCTAssertNil(model.requestedRoom)
    }

    func testShareToARoomThisDeviceDoesNotHaveIsDroppedWithANotice() async throws {
        let store = ShareHandoffStore(container: try shareContainer())
        try store.commit(scope: Self.scope, room: "gone", text: "hi", files: [])
        let model = await shareModel(store: store)
        let delivered = await model.deliverPendingShares()
        XCTAssertEqual(delivered, 0)
        XCTAssertEqual(model.lastError, Strings.shareRoomGone("gone"))
        XCTAssertNil(model.outgoing["gone"], "nothing sent")
        XCTAssertEqual(store.pending(scope: Self.scope), [], "not retried forever")
    }

    func testOverlappingDeliveriesSendOnce() async throws {
        let store = ShareHandoffStore(container: try shareContainer())
        try store.commit(scope: Self.scope, room: "family", text: "한 번만", files: [])
        let model = await shareModel(store: store)
        async let first = model.deliverPendingShares()
        async let second = model.deliverPendingShares()
        let total = await first + second
        // 시작·전면 복귀·알림 탭이 겹쳐도 한 번만 보낸다(재진입 가드 + claim 1회성 중 먼저 걸리는 쪽).
        XCTAssertEqual(total, 1, "start · foreground · tap may overlap — one send")
        XCTAssertEqual(model.messages(room: "family").map(\.record.body), ["한 번만"])
    }

    func testShareFromAnotherServerScopeIsNotSent() async throws {
        let store = ShareHandoffStore(container: try shareContainer())
        let other = try store.commit(scope: "other-server", room: "family", text: "다른 서버", files: [])
        let model = await shareModel(store: store)
        let delivered = await model.deliverPendingShares()
        XCTAssertEqual(delivered, 0)
        XCTAssertTrue(model.messages(room: "family").isEmpty)
        XCTAssertEqual(store.pending(scope: "other-server"), [other], "kept until it expires")
    }

    func testShareTargetsArePublishedInListOrderForTheExtension() async throws {
        let suite = "share-targets-\(UUID().uuidString)"
        let base = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { base.removePersistentDomain(forName: suite) }
        let scoped = ScopedDefaults(base, scope: ServerScope(baseURL: ServerSelection.testing.baseURL))
        let model = await shareModel(store: ShareHandoffStore(container: try shareContainer()), targets: scoped)
        let expected = ShareHandoff.targets(model.listedRooms, saved: model.localPrefs.roomOrder)
        XCTAssertEqual(scoped.stringArray(forKey: ShareHandoff.targetsKey), expected)
        XCTAssertTrue(expected.contains("family"), "\(expected)")
        // 순서를 바꾸면 다음 바퀴(방 목록 다시 읽기)에 반영된다.
        model.localPrefs.setOrder(Array(expected.reversed()))
        await model.refresh()
        XCTAssertEqual(scoped.stringArray(forKey: ShareHandoff.targetsKey), Array(expected.reversed()))
    }
}

/// 두 팩토리를 한 타입으로(테스트 편의).
private struct AnyFactory: MlsEngineFactory {
    let create: (DeviceID) throws -> MlsEngine
    let importState: (DeviceID, Data) throws -> MlsEngine
    init<F: MlsEngineFactory>(_ inner: F) {
        create = { try inner.create(identity: $0) }
        importState = { try inner.importState(identity: $0, bytes: $1) }
    }
    func create(identity: DeviceID) throws -> MlsEngine { try create(identity) }
    func importState(identity: DeviceID, bytes: Data) throws -> MlsEngine { try importState(identity, bytes) }
}

// MARK: - #665 내 글 평문 영속(재시작 뒤에도 내 말풍선이 기록으로 이어진다)

extension OutgoingTests {
    /// 재시작을 흉내 내는 공유 저장소 — 새 `AppModel` 은 메모리 평문(`unconfirmed`)이 없고 저장소만 같다.
    private final class RestartableStores {
        let relay = InMemoryRelay()
        let stateStore = InMemoryStateStore()
        let messageStore = InMemoryMessageStore()
        let outbox = InMemoryOutboxStore()
        let cursors = InMemoryCursorStore()
        let ownPending = InMemoryOwnPendingStore()
    }

    private func model(over stores: RestartableStores) -> AppModel {
        var deps = AppModel.Dependencies(
            engineFactory: AnyFactory(MemberFakeFactory()), stateStore: stores.stateStore, messageStore: stores.messageStore,
            outbox: stores.outbox, cursors: stores.cursors,
            identityProvider: { "mom-iphone-a1b2c3" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in stores.relay })
        deps.ownPending = stores.ownPending
        return AppModel(dependencies: deps)
    }

    private func readyModel(over stores: RestartableStores) async -> AppModel {
        let restarted = model(over: stores)
        await restarted.bootstrap(); restarted.login(.bearer("t")); await restarted.refresh()
        XCTAssertEqual(restarted.phase, .ready)
        return restarted
    }

    /// 보관된 글(outbox pending) → 앱 종료 → 다시 열면 같은 바이트가 나가고 **내 화면에도** 기록으로 잇는다(종전: 상대에게만 도착).
    func testQueuedMessageSurvivesARestartAndIsRecordedOnceWhenFlushed() async throws {
        let stores = RestartableStores()
        let first = await readyModel(over: stores)
        await sendFirstSoTheRoomIsListed(first)
        stores.relay.failNextPosts([.network("lost")])
        guard case .queued? = await first.send(room: "family", text: "later") else { return XCTFail() }
        XCTAssertEqual(try stores.ownPending.ownPending(room: "family").map(\.body), ["later"])

        let second = await readyModel(over: stores)   // 재시작: refresh 가 복원 → flush → 기록

        XCTAssertNil(second.outgoing["family"], "the restored bubble is replaced by the record")
        XCTAssertEqual(second.messages(room: "family").map(\.record.body), ["hi", "later"])
        XCTAssertEqual(second.messages(room: "family").map(\.record.senderDevice), [second.deviceId, second.deviceId])
        XCTAssertEqual(stores.relay.applicationEvents(room: "family"), 2, "same bytes once, no re-encryption")
        XCTAssertTrue(try stores.ownPending.ownPending(room: "family").isEmpty)
    }

    /// 오프라인으로 다시 열어도 보관된 글은 「연결되면 보냅니다」로 **보인다**(동기화 전에 복원) — 연결되면 그대로 나간다.
    func testRestoredBubbleIsShownWhileStillOfflineAndSentWhenBack() async throws {
        let stores = RestartableStores()
        let first = await readyModel(over: stores)
        await sendFirstSoTheRoomIsListed(first)
        stores.relay.failNextPosts([.network("lost")])
        guard case .queued? = await first.send(room: "family", text: "later") else { return XCTFail() }

        let second = model(over: stores)
        await second.bootstrap(); second.login(.bearer("t"))
        try await stores.relay.stop()
        await second.refresh()

        let shown = second.messages(room: "family")
        XCTAssertEqual(shown.map(\.record.body), ["hi", "later"])
        XCTAssertEqual(shown.last?.outgoing, .queued, "restored from the stored material, before any sync")
        XCTAssertLessThan(shown.last!.id, -2)

        try await stores.relay.start()
        await second.refresh()
        XCTAssertNil(second.outgoing["family"])
        XCTAssertEqual(second.messages(room: "family").map(\.record.body), ["hi", "later"])
        XCTAssertEqual(stores.relay.applicationEvents(room: "family"), 2)
    }

    /// 재시작 뒤 보관된 항목이 닫히면(reconciled) 재료로 새로 암호화해 **한 번** 보낸다 — 종전에는 평문이 없어 사라졌다.
    func testReconciledAfterRestartIsReencryptedOnceFromTheStoredMaterial() async throws {
        let stores = RestartableStores()
        let first = await readyModel(over: stores)
        await sendFirstSoTheRoomIsListed(first)
        stores.relay.failNextPosts([.network("lost")])
        guard case .queued? = await first.send(room: "family", text: "later") else { return XCTFail() }

        let second = model(over: stores)
        await second.bootstrap(); second.login(.bearer("t"))
        stores.relay.failNextPosts([.refused(code: "bad_request", status: 400)])   // 보관된 바이트는 닫힌다
        await second.refresh()

        XCTAssertNil(second.outgoing["family"], "not stuck on 「연결되면 보냅니다」")
        XCTAssertEqual(second.messages(room: "family").map(\.record.body), ["hi", "later"])
        XCTAssertEqual(stores.relay.applicationEvents(room: "family"), 2, "hi + later(re-encrypted), each once")
        XCTAssertTrue(try stores.ownPending.ownPending(room: "family").isEmpty)
    }

    // MARK: - 「삭제」(오너 요청 2026-12-07): 아직 나가지 않은 글을 버리면 연결 뒤에도·재시작 뒤에도 나가지 않는다

    /// outbox 에 보관된 글(clientId 있음)을 지우면 말풍선이 빠지고, 연결이 돌아온 동기화가 같은 바이트를 보내지 않는다.
    func testDiscardingAStoredQueuedMessageNeverSendsIt() async throws {
        let stores = RestartableStores()
        let model = await readyModel(over: stores)
        await sendFirstSoTheRoomIsListed(model)
        stores.relay.failNextPosts([.network("lost")])
        guard case .queued? = await model.send(room: "family", text: "later") else { return XCTFail() }
        let id = try XCTUnwrap(model.messages(room: "family").last?.id)

        await model.discard(outgoingId: id, room: "family")

        XCTAssertNil(model.outgoing["family"], "the bubble is gone at once")
        XCTAssertEqual(model.messages(room: "family").map(\.record.body), ["hi"])
        XCTAssertTrue(try stores.ownPending.ownPending(room: "family").isEmpty, "no material left to restore")
        await model.refresh()
        XCTAssertEqual(stores.relay.applicationEvents(room: "family"), 1, "only hi — the stored bytes were not flushed")
        XCTAssertNil(model.outgoing["family"], "not reopened as a reconciled resend")
        XCTAssertEqual(model.messages(room: "family").map(\.record.body), ["hi"])
    }

    /// 지운 글은 앱을 다시 열어도 「연결되면 보냅니다」로 되살아나지 않고 나가지도 않는다.
    func testDiscardedMessageStaysGoneAfterARestart() async throws {
        let stores = RestartableStores()
        let first = await readyModel(over: stores)
        await sendFirstSoTheRoomIsListed(first)
        stores.relay.failNextPosts([.network("lost")])
        guard case .queued? = await first.send(room: "family", text: "later") else { return XCTFail() }
        await first.discard(outgoingId: try XCTUnwrap(first.messages(room: "family").last?.id), room: "family")

        let second = await readyModel(over: stores)

        XCTAssertNil(second.outgoing["family"])
        XCTAssertEqual(second.messages(room: "family").map(\.record.body), ["hi"])
        XCTAssertEqual(stores.relay.applicationEvents(room: "family"), 1)
    }

    /// outbox 에 들어가기 전에 막힌 글(clientId 없음 — 평문만)을 지우면 연결이 돌아와도 새로 암호화해 보내지 않는다.
    func testDiscardingAnUnsentQueuedMessageSkipsTheResend() async throws {
        let (model, relay) = await readyModel()
        try await relay.stop()
        _ = await model.send(room: "family", text: "later")
        let item = try XCTUnwrap(model.messages(room: "family").last)
        XCTAssertEqual(item.outgoing, .queued)

        await model.discard(outgoingId: item.id, room: "family")
        XCTAssertNil(model.outgoing["family"])

        try await relay.start()
        await model.refresh()
        XCTAssertNil(model.outgoing["family"])
        XCTAssertTrue(model.messages(room: "family").isEmpty, "nothing was resent")
        XCTAssertEqual(relay.applicationEvents(room: "family"), 0)
    }

    /// 「보내지 못함」 글도 지울 수 있다. 다른 글은 그대로 남는다.
    func testDiscardingAFailedMessageRemovesOnlyThatBubble() async throws {
        let (model, _) = await readyModel(joined: false)
        _ = await model.send(room: "family", text: "one")
        _ = await model.send(room: "family", text: "two")
        let items = model.messages(room: "family")
        XCTAssertEqual(items.map(\.record.body), ["one", "two"])
        guard case .failed? = items[0].outgoing else { return XCTFail("\(items.map(\.outgoing))") }

        await model.discard(outgoingId: items[0].id, room: "family")

        let left = model.messages(room: "family")
        XCTAssertEqual(left.map(\.record.body), ["two"])
        XCTAssertEqual(left.map(\.id), [items[1].id])
    }

    /// 재료는 있는데 outbox 항목이 이미 `sent`(기록 전에 죽음)거나 없다 — 포기하고 치운다(종전과 같다, 되풀이 없음).
    func testOrphanedMaterialIsDroppedQuietly() async throws {
        let stores = RestartableStores()
        let first = await readyModel(over: stores)
        await sendFirstSoTheRoomIsListed(first)
        try stores.ownPending.putOwnPending(OwnPendingRecord(room: "family", clientId: "ghost", kind: .text, body: "lost",
                                                             attachment: nil, createdAt: Date()))

        let second = await readyModel(over: stores)

        XCTAssertNil(second.outgoing["family"])
        XCTAssertEqual(second.messages(room: "family").map(\.record.body), ["hi"])
        XCTAssertTrue(try stores.ownPending.ownPending(room: "family").isEmpty)
    }

    // MARK: - #1036 첫 바퀴에도 바뀐 것 없는 방 건너뛰기

    /// 앱을 다시 켠 첫 바퀴: 방 목록이 멤버로 알렸고 새 이벤트가 없는 방은 GET 을 건너뛴다(종전: 엔진 `joined` 가 없어 모든 방을 GET).
    /// 진단 기록의 `joined=` 는 이 실행에서 아직 확인하지 않아 `unchecked`. (새 이벤트가 있으면 건너뛰지 않는 것은 Core `SyncEngineTests` 가 고정 —
    /// 여기서 첫 모델로 다시 보내면 두 모델이 같은 커서 저장소를 나눠 써 판정이 흐려진다.)
    func testFirstRoundAfterRestartSkipsAnUnchangedListedRoom() async throws {
        let stores = RestartableStores()
        stores.relay.reportsLastSeq = true
        let first = await readyModel(over: stores)
        await sendFirstSoTheRoomIsListed(first)

        let second = await readyModel(over: stores)   // 재시작 — 첫 바퀴
        XCTAssertTrue(second.listedMembers.contains("family"))
        XCTAssertGreaterThanOrEqual(second.skippedRoomSyncs, 1, "the unchanged room is not fetched on the first round after a restart")
        XCTAssertTrue(second.diagnosticsReport().contains("\nfamily: joined=unchecked "), "not fetched yet in this run: \(second.diagnosticsReport())")
        XCTAssertEqual(second.messages(room: "family").map(\.record.body), ["hi"], "the stored timeline is still there")
    }

    /// 위의 예외: 마지막 글이 「새 글」로 보이는 방은 첫 바퀴에 한 번 GET 한다 — NSE 가 커서를 맞춰 두었어도, 다른 기기에서 이미 읽었는지는
    /// GET 응답(`read_seq`)에만 있다. 한 번 받은 뒤에는 안 읽었어도 다시 건너뛴다.
    func testFirstRoundAfterRestartFetchesARoomThatLooksUnread() async throws {
        let stores = RestartableStores()
        stores.relay.reportsLastSeq = true
        let first = await readyModel(over: stores)
        await sendFirstSoTheRoomIsListed(first)
        let cursor = try stores.cursors.cursor(room: "family")
        try stores.messageStore.insert(MessageRecord(room: "family", seq: cursor + 1_000, senderDevice: "dad-iphone-d4e5f6", clientId: "d1", kind: .text,
                                                     body: "저녁?", attachment: nil, receivedAt: Date(), decryptedBy: .nse))
        _ = try await stores.relay.postRead(room: "family", device: "mom-pc-9", seq: 1)   // 같은 사람의 PC 가 읽음

        let second = await readyModel(over: stores)
        XCTAssertEqual(second.relayReadSeq["family"], 1, "the read position of the same person's other device arrives on the first round")
        let skipped = second.skippedRoomSyncs
        await second.refresh()
        XCTAssertEqual(second.skippedRoomSyncs, skipped + 1, "once fetched in this run, an unchanged room is skipped again even while unread")
    }
}
