// §12-D 수용 ① — 실패·타임아웃·lock 경합 경로에서 대체 알림 100% (결정 D5, NOTES-FINALIZER.md).
// 가짜 엔진·메모리 릴레이로 NSE 처리(`NotificationProcessor`)의 모든 실패 갈래를 표로 돌리고, 결과가 하나도 빠짐없이
// "새 메시지가 도착했습니다"(빈 본문·loc-key 원문 없음)인지 센다. 실 엔진 복호화 성공 경로는 CrossProcessTests.
import XCTest
import CryptoKit
import FamilyMLSCore
@testable import FamilyChat

/// 고정된 events 페이지 하나를 돌려주는 전송(서버 JSON 을 디코드 — 와이어 타입에 public init 이 없다).
final class PageTransport: InMemoryRelayWrapper {
    var page: [String: Any]
    var getError: Error?
    var getDelay: TimeInterval = 0
    init(events: [[String: Any]]) {
        page = ["epoch": 1, "revision": 1, "events": events, "next_after": (events.last?["seq"] as? Int) ?? 0, "members": []]
    }
    override func getEvents(room: RoomID, device: DeviceID, after: Int64, limit: Int, ack: Int64?) async throws -> EventsPage {
        if getDelay > 0 { try await Task.sleep(nanoseconds: UInt64(getDelay * 1_000_000_000)) }
        if let getError { throw getError }
        return try JSONDecoder().decode(EventsPage.self, from: JSONSerialization.data(withJSONObject: page))
    }
    static func application(seq: Int, from device: DeviceID, bytes: Data = Data("ct".utf8)) -> [String: Any] {
        ["seq": seq, "device": device, "client_id": "\(device)-\(seq)", "kind": "application", "epoch": 1,
         "bytes": bytes.base64EncodedString(), "sha256": "", "created_at": 0]
    }
}

struct ThrowingImportFactory: MlsEngineFactory {
    func create(identity: DeviceID) throws -> MlsEngine { throw EngineError.rejected("corrupt") }
    func importState(identity: DeviceID, bytes: Data) throws -> MlsEngine { throw EngineError.rejected("corrupt state") }
}

final class NotificationProcessorTests: XCTestCase {
    private let room: RoomID = "family"
    private let me: DeviceID = "owner-iphone-abc123"
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-nse-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private static let sealKey = SymmetricKey(size: .bits256)

    /// 무서명 시뮬레이터는 Keychain 이 막혀 있어 정적 키 봉인(앱 통합 테스트와 같은 방식). Linux 하네스는 Core 기본(Passthrough).
    private func fileStore() throws -> FileStateStore {
        #if os(iOS)
        return try FileStateStore(directory: dir.appendingPathComponent("mls"), sealer: ChaChaPolySealer(key: Self.sealKey))
        #else
        return try FileStateStore(directory: dir.appendingPathComponent("mls"), sealer: nil)
        #endif
    }

    private func environment(transport: RelayTransport? = PageTransport(events: [PageTransport.application(seq: 7, from: "alice-pc")]),
                             identity: DeviceID? = "owner-iphone-abc123",
                             credential: RelayCredential? = .bearer("jwt"),
                             rooms: [RoomRecord]? = nil,
                             stateStore: MlsStateStore = NotificationProcessorTests.seededStore(),
                             factory: MlsEngineFactory = FakeFactory(),
                             lockTimeout: TimeInterval = 3) -> NotificationProcessor.Environment {
        let messages = InMemoryMessageStore(seedRooms: rooms ?? [RoomRecord(room: room, epoch: 1, revision: 1, haltedReason: nil, displayOrder: 0)])
        var configuration = NotificationProcessor.defaultConfiguration
        configuration.lockTimeout = lockTimeout
        return NotificationProcessor.Environment(
            identity: { identity }, credential: { credential }, makeTransport: { _ in transport },
            engineFactory: factory, stateStore: stateStore, messages: messages,
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(), configuration: configuration)
    }

    /// identity 슬롯(D2 시드)이 있는 상태 저장소 — 앱이 bootstrap 에서 만들어 두는 것과 같다.
    static func seededStore() -> InMemoryStateStore {
        let store = InMemoryStateStore()
        try? store.withExclusive(room: Strings.identityRoom, timeout: 1) { try $0.save(Data("s0".utf8)) }
        return store
    }

    private func push(_ seq: Int64 = 7) -> [AnyHashable: Any] { ["aps": ["mutable-content": 1], "room": room, "seq": seq] }

    private func assertFallback(_ result: ProcessedNotification, _ reason: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result.body, Strings.pushFallbackBody, "빈손/원문 키 금지", file: file, line: line)
        XCTAssertFalse(result.body.isEmpty, file: file, line: line)
        guard case .fallback(let actual) = result.outcome else {
            return XCTFail("expected fallback(\(reason)), got \(result.outcome)", file: file, line: line)
        }
        XCTAssertTrue(actual.hasPrefix(reason), "reason \(actual) ≠ \(reason)", file: file, line: line)
    }

    /// 알림의 글 뒤에 온 작업 상태 줄은 풀지 않는다 — 커서가 그 앞에 남아 앱이 풀고 화면에 보인다.
    func testTheStatusAfterTheNotifiedMessageIsLeftForTheApp() async throws {
        var status = PageTransport.application(seq: 8, from: "bangtong-bot")
        status["client_id"] = "status-1f3c2a9b-1d2e-4f5a-8b6c-7d8e9fa0b1c2"
        let env = environment(transport: PageTransport(events: [PageTransport.application(seq: 7, from: "bangtong-bot"), status]),
                              factory: MemberFakeFactory())
        _ = await NotificationProcessor(env).process(push(7))
        XCTAssertEqual(try env.cursors.cursor(room: room), 7)
    }

    /// 대체 문구는 앱 번들 NEW_MESSAGE(시스템이 NSE 없이 푸는 문구)와 같다.
    func testFallbackTextMatchesTheSystemLocKeyText() throws {
        XCTAssertEqual(Strings.pushFallbackBody, "새 메시지가 도착했습니다")
        #if os(iOS)
        let resolved = Bundle(for: AppModel.self).localizedString(forKey: "NEW_MESSAGE", value: "<missing>", table: nil)
        XCTAssertEqual(resolved, Strings.pushFallbackBody, "ko.lproj/Localizable.strings 의 NEW_MESSAGE")
        #endif
    }

    func testPayloadParsing() {
        XCTAssertEqual(NotificationPayload(userInfo: ["room": "family", "seq": 42]), NotificationPayload(userInfo: ["room": "family", "seq": NSNumber(value: 42)]))
        XCTAssertEqual(NotificationPayload(userInfo: ["room": "family", "seq": Int64(9)])?.seq, 9)
        XCTAssertNil(NotificationPayload(userInfo: [:]))
    }

    /// 배너 탭은 **그 알림의 방**만 연다(build 30: family 알림 → family-acc 로 가던 결함). 모르는 방·준비 전이면 열지 않는다.
    func testBannerTapOpensTheNotifiedRoomOnly() {
        XCTAssertEqual(NotificationPayload.room(in: ["room": "family", "seq": 42]), "family")
        XCTAssertEqual(NotificationPayload.room(in: ["room": "family"]), "family", "seq is not needed to route")
        XCTAssertNil(NotificationPayload.room(in: ["room": ""]))
        let known = ["family-acc", "family"]
        XCTAssertEqual(NotificationRoute.target(requested: "family", knownRooms: known, ready: true), "family")
        XCTAssertNil(NotificationRoute.target(requested: "family", knownRooms: known, ready: false), "wait for the room list")
        XCTAssertNil(NotificationRoute.target(requested: "other", knownRooms: known, ready: true), "never a room this device does not know")
        XCTAssertNil(NotificationRoute.target(requested: nil, knownRooms: known, ready: true))
        XCTAssertNil(NotificationPayload(userInfo: ["room": "family"]))
        XCTAssertNil(NotificationPayload(userInfo: ["room": "", "seq": 1]))
        XCTAssertNil(NotificationPayload(userInfo: ["room": "family", "seq": "1"]))
        XCTAssertNil(NotificationPayload(userInfo: ["room": "family", "seq": 0]))
    }

    /// 수용 ①: 모든 실패 갈래 → 대체 알림. 표의 결과를 세어 100% 를 단정한다.
    func testEveryFailurePathFallsBack() async throws {
        let halted = [RoomRecord(room: room, epoch: 1, revision: 1, haltedReason: "committer_mismatch", displayOrder: 0)]
        let network = PageTransport(events: []); network.getError = RelayError.network("offline")
        let expired = PageTransport(events: []); expired.getError = RelayError.unauthorized
        let pending = PageTransport(events: []); pending.getError = RelayError.refused(code: RelayErrorCode.deviceSubjectMismatch.rawValue, status: 403)
        let closed = PageTransport(events: []); closed.getError = RelayError.refused(code: RelayErrorCode.roomClosed.rawValue, status: 410)
        let server = PageTransport(events: []); server.getError = RelayError.refused(code: "internal", status: 500)
        let stateWithGarbage = InMemoryStateStore()
        try stateWithGarbage.withExclusive(room: room, timeout: 1) { try $0.save(Data("garbage".utf8)) }

        let cases: [(String, [AnyHashable: Any], NotificationProcessor.Environment)] = [
            ("payload", [:], environment()),
            ("payload", ["room": room], environment()),
            ("payload", ["room": room, "seq": "7"], environment()),
            ("no_identity", push(), environment(identity: nil)),
            ("no_credential", push(), environment(credential: nil)),
            ("no_relay", push(), environment(transport: nil)),
            ("unknown_room", push(), environment(rooms: [])),
            ("halted", push(), environment(rooms: halted)),
            ("network", push(), environment(transport: network)),
            ("unauthorized", push(), environment(transport: expired)),
            ("registration_pending", push(), environment(transport: pending)),
            ("halted", push(), environment(transport: closed)),
            ("error", push(), environment(transport: server)),
            ("error", push(), environment(stateStore: stateWithGarbage, factory: ThrowingImportFactory())),
            // 가짜 엔진은 그룹이 없어(members 프레임 아님) application 을 읽지 않는다 → 그 seq 의 행 없음
            ("no_message_at_seq", push(), environment()),
            ("no_message_at_seq", push(99), environment()),
        ]
        var fallbacks = 0
        for (reason, payload, env) in cases {
            let result = await NotificationProcessor(env).process(payload)
            assertFallback(result, reason)
            if result.isFallback && result.body == Strings.pushFallbackBody { fallbacks += 1 }
        }
        XCTAssertEqual(fallbacks, cases.count, "대체 알림 \(fallbacks)/\(cases.count)")
        print("[nse] fallback paths: \(fallbacks)/\(cases.count)")
    }

    /// lock 경합: 다른 프로세스(같은 디렉터리의 두 번째 FileStateStore)가 방 락을 쥔 동안 → 대기 상한 뒤 대체 알림.
    func testLockHeldByOtherProcessFallsBackAfterTimeout() async throws {
        let mine = try fileStore()
        let other = try fileStore()
        let holding = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let room = self.room
        Thread.detachNewThread {
            try? other.withExclusive(room: room, timeout: 1) { _ in
                holding.signal()
                _ = release.wait(timeout: .now() + 10)
            }
        }
        XCTAssertEqual(holding.wait(timeout: .now() + 5), .success)
        let started = Date()
        let result = await NotificationProcessor(environment(stateStore: mine, lockTimeout: 0.3)).process(push())
        release.signal()
        assertFallback(result, "lock_timeout")
        XCTAssertLessThan(Date().timeIntervalSince(started), 3, "락 상한(0.3 s) 근처에서 포기")
    }

    /// 기한: 릴레이가 응답하지 않아도 기한에 대체 알림(작업은 뒤에서 계속 — 취소하지 않는다).
    func testDeadlineDeliversFallbackWhileWorkIsStuck() async {
        let slow = PageTransport(events: [PageTransport.application(seq: 7, from: "alice-pc")])
        slow.getDelay = 5
        let processor = NotificationProcessor(environment(transport: slow))
        let started = Date()
        let result = await NotificationDeadline.race(budget: 0.3) { await processor.process(self.push()) }
        assertFallback(result, "timeout")
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testDeadlinePassesThroughAFastResult() async {
        let fast = ProcessedNotification(title: "alice", body: "안녕", outcome: .decrypted(seq: 3))
        let result = await NotificationDeadline.race(budget: 5) { fast }
        XCTAssertEqual(result, fast)
    }

    /// 전달은 한 번만(처리 결과·기한·serviceExtensionTimeWillExpire 중 처음 것).
    func testOnceFlagLetsExactlyOneDeliveryThrough() {
        let once = OnceFlag()
        let results = (0..<100).map { _ in once.claim() }
        XCTAssertEqual(results.filter { $0 }.count, 1)
        XCTAssertTrue(results[0])
    }

    /// #364: NSE 캡(1 MiB)을 넘는 application 은 복호화하지 않고 대체 알림 — 커서는 그 앞에 머물러 앱이 처리한다.
    func testLargeAttachmentIsDeferredToTheAppWithAFallbackNotification() async throws {
        let big = PageTransport.application(seq: 7, from: "alice-pc", bytes: Data(repeating: 1, count: (1 << 20) + 1))
        // 참여한 기기여야 application 이 "내 것" 이다 — roster 에 이 기기를 넣는 MemberFakeFactory(AttachmentTests.swift).
        let env = environment(transport: PageTransport(events: [big]), factory: MemberFakeFactory())
        let result = await NotificationProcessor(env).process(push(7))
        assertFallback(result, "deferred_large_attachment")
        XCTAssertEqual(try env.cursors.cursor(room: room), 0, "nothing past the big event is acked by the NSE")
        XCTAssertEqual(try env.messages.messages(room: room, after: 0, limit: 10), [], "not decrypted here")
    }

    /// 저장된 행 → 알림 문구: 제목 = actor(봇은 노드 닉네임, 🤖 없음), 본문 = 텍스트/「사진」/「파일」, 해독 불가 = 대체.
    func testContentMapping() {
        var env = environment()
        env.agentActors = NotificationProcessor.agentActors(from: " claude , ,hermes")
        XCTAssertEqual(env.agentActors, ["claude", "hermes"])
        let processor = NotificationProcessor(env)
        func record(_ device: DeviceID, _ kind: MessageRecord.Kind, _ body: String) -> MessageRecord {
            MessageRecord(room: room, seq: 5, senderDevice: device, clientId: "c", kind: kind, body: body, attachment: nil,
                          receivedAt: Date(), decryptedBy: .nse)
        }
        XCTAssertEqual(processor.content(for: record("alice-iphone-1a2b3c", .text, "저녁 먹자")),
                       ProcessedNotification(title: "alice", body: "저녁 먹자", outcome: .decrypted(seq: 5)))
        XCTAssertEqual(processor.content(for: record("claude-bot-01", .text, "요약입니다"))?.title, "claude")
        // 표에 있는 이름은 Matrix 닉네임으로(Strings+Names).
        var named = environment()
        named.agentActors = NotificationProcessor.agentActors(from: "bot,dungae")
        let namedProcessor = NotificationProcessor(named)
        XCTAssertEqual(namedProcessor.content(for: record("dungae-bot", .text, "답"))?.title, "등애🎭")
        XCTAssertEqual(namedProcessor.content(for: record("bot-gongmyoung", .text, "답"))?.title, "공명✴️")
        XCTAssertEqual(namedProcessor.content(for: record("owner-iphone-27a879", .text, "응"))?.title, "진원")
        XCTAssertEqual(processor.content(for: record("alice-pc", .attachment, "image/jpeg"))?.body, Strings.pushPhoto)
        XCTAssertEqual(processor.content(for: record("alice-pc", .attachment, "IMG_0001.HEIC"))?.body, Strings.pushPhoto)
        XCTAssertEqual(processor.content(for: record("alice-pc", .attachment, "계약서.pdf"))?.body, Strings.pushFile)
        XCTAssertNil(processor.content(for: record("alice-pc", .undecryptable, "no key")))
        // file-v2(#499): body = mime 힌트 → 「사진」/「파일」 문구만(설명자·키는 알림에 오르지 않는다)
        XCTAssertEqual(processor.content(for: record("alice-pc", .fileV2, "image/jpeg"))?.body, Strings.pushPhoto)
        XCTAssertEqual(processor.content(for: record("alice-pc", .fileV2, ""))?.body, Strings.pushFile)
        XCTAssertEqual(processor.content(for: record("alice-pc", .fileV2, "application/pdf"))?.body, Strings.pushFile)
        XCTAssertEqual(processor.content(for: record("alice-pc", .fileV2, "video/mp4"))?.body, Strings.pushVideo)
    }

    /// #1184: 에이전트 글의 알림에는 서식 기호와 「대체」 줄이 없다. 버튼 판정은 원문으로 하므로 그대로고, 사람 글은 바꾸지 않는다.
    func testAgentTextIsShownWithoutMarkup() {
        var env = environment()
        env.agentActors = NotificationProcessor.agentActors(from: "bot")
        let processor = NotificationProcessor(env)
        func content(_ device: DeviceID, _ body: String) -> ProcessedNotification? {
            processor.content(for: MessageRecord(room: room, seq: 7, senderDevice: device, clientId: "c", kind: .text, body: body,
                                                 attachment: nil, receivedAt: Date(), decryptedBy: .nse))
        }
        let question = "`main` 확인이 끝났습니다.\n\n대체: Q12\n\n**[답변 필요]** 하나만 선택\n1. (권장) 계속\n2. 보류"
        XCTAssertEqual(content("bot-gongmyoung", question),
                       ProcessedNotification(title: "공명✴️", body: "main 확인이 끝났습니다.\n[답변 필요] 하나만 선택\n1. (권장) 계속\n2. 보류",
                                             outcome: .decrypted(seq: 7), category: "fc.choice2"))
        XCTAssertEqual(content("bot-gongmyoung", "대체: 직전")?.body, Strings.pushFallbackBody, "nothing left to show")
        XCTAssertEqual(content("owner-iphone-27a879", "**별표**와 `백틱`")?.body, "**별표**와 `백틱`", "a person's text stays as typed")
    }

    /// #1143 A: 에이전트의 승인 요청 · 작은 「하나만 선택」 질문만 결정 카테고리를 단다. 사람 글 · 큰 질문 · 여러 개 선택 · 첨부는 일반(nil).
    func testDecisionCategoryOnlyForAgentQuestions() {
        var env = environment()
        env.agentActors = NotificationProcessor.agentActors(from: "bot")
        let processor = NotificationProcessor(env)
        func record(_ device: DeviceID, _ kind: MessageRecord.Kind, _ body: String) -> MessageRecord {
            MessageRecord(room: room, seq: 6, senderDevice: device, clientId: "c", kind: kind, body: body, attachment: nil,
                          receivedAt: Date(), decryptedBy: .nse)
        }
        let one2 = "**[답변 필요]** 하나만 선택\n1. 계속\n2. 보류"
        let one3 = "**[답변 필요]** 하나만 선택\n1. 가\n2. 나\n3. 다"
        let approval = "⚠️ 승인 필요 #3: 방 만들기\n답장: 「승인 3」 또는 「거절 3」 (owner 만)"
        XCTAssertEqual(processor.content(for: record("bot-gongmyoung", .text, approval))?.category, "fc.approval")
        XCTAssertEqual(processor.content(for: record("bot-gongmyoung", .text, one2))?.category, "fc.choice2")
        XCTAssertEqual(processor.content(for: record("bot-gongmyoung", .text, one3))?.category, "fc.choice3")
        XCTAssertNil(processor.content(for: record("bot-gongmyoung", .text, "**[답변 필요]** 여러 개 선택 가능\n1. 가\n2. 나"))?.category)
        XCTAssertNil(processor.content(for: record("bot-gongmyoung", .text, "보고입니다."))?.category)
        XCTAssertNil(processor.content(for: record("owner-iphone-27a879", .text, one2))?.category, "a person's text never gets buttons")
        XCTAssertNil(processor.content(for: record("bot-gongmyoung", .attachment, "image/jpeg"))?.category)
    }
}
