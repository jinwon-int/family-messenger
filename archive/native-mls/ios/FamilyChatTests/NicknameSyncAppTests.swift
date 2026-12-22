// #1077 nickname v1 — AppModel 배선: 첫 바퀴 GET 채택 + App Group 캐시 · 캐시로 오프라인 시작 · 60초 간격 · 다른 기기의 변경/지움 채택 ·
// 404 세션 끄기 · 저장(응답 actor 즉시 반영)·되돌리기 · 보내기 전 규칙·겹침 검사 · 실패 보고 · GET·PUT 한 줄(늦은 GET 이 방금 저장한 이름을
// 덮지 않음) · 이름 우선순위(`PersonNames`)와 NSE 알림 제목(앱이 쓴 캐시를 읽기만). 판정 자체는 Core `NicknameSyncTests`(Linux).
// v1.1(봇 닉네임은 봇 주인이): 봇 주인 표 채택·캐시(주인 표만 바뀌어도) · 「내 에이전트」 · 주인 경로 저장·되돌리기·실패(not-owner·unsupported 는
// 사람 동기화를 끄지 않음) · 주인 있는 봇만 릴레이 이름(말풍선·방 이름·NSE 알림 제목).
// Linux 스모크 복사 목록에 있다 — 화면 전용 소스(Strings+Agent·Strings+Nickname)는 쓰지 않는다. 보이지 않는 문자는 `\u{…}` 로만.
import XCTest
import FamilyMLSCore
@testable import FamilyChat

@MainActor
final class NicknameSyncAppTests: XCTestCase {
    private final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }

    /// 늦게 끝나는 GET 을 흉내 내는 문 — `open()` 까지 `wait()` 가 돌아오지 않는다.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var opened = false
        private var waiter: CheckedContinuation<Void, Never>?
        func wait() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let now: Bool = lock.withLock {
                    if opened { return true }
                    waiter = continuation
                    return false
                }
                if now { continuation.resume() }
            }
        }
        func open() {
            let waiting: CheckedContinuation<Void, Never>? = lock.withLock {
                opened = true
                defer { waiter = nil }
                return waiter
            }
            waiting?.resume()
        }
    }

    private let apple = "\u{1F34E}"

    /// 이 기기(owner)의 닉네임 캐시 — 운영에서는 App Group 서버 스코프 defaults(일회용 suite).
    private func makeCache() throws -> ScopedDefaults {
        let suite = "nickname-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return ScopedDefaults(defaults, scope: ServerScope(baseURL: URL(string: "https://relay.example.com")!))
    }

    /// 릴레이에 있는 방 하나(family)와 이 기기(owner-iphone-abc123). 아직 시작하지 않은 모델.
    private func makeModel(relay: InMemoryRelay, clock: Clock, cache: ScopedDefaults?) async throws -> AppModel {
        let rooms = [RoomRecord(room: "family", epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)]
        var deps = AppModel.Dependencies(
            engineFactory: FakeFactory(), stateStore: InMemoryStateStore(), messageStore: InMemoryMessageStore(seedRooms: rooms),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "owner-iphone-abc123" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in relay })
        deps.clock = { clock.now }
        deps.nicknameCache = cache
        _ = try await relay.postEvent(room: "family", EventPost(device: "mom-iphone-1", clientId: "mom-iphone-1-c0", kind: .application,
                                                                epoch: 0, bytes: Data("hi".utf8)))
        return AppModel(dependencies: deps)
    }

    /// 시작 → 로그인 → 첫 바퀴(준비) → 닉네임 왕복이 끝날 때까지.
    private func ready(_ model: AppModel) async {
        await model.bootstrap()
        model.login(.bearer("t"))
        await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        await model.nicknamesSettled()
    }

    private func readyModel(relay: InMemoryRelay, clock: Clock = Clock(), cache: ScopedDefaults? = nil) async throws -> AppModel {
        let model = try await makeModel(relay: relay, clock: clock, cache: cache)
        await ready(model)
        return model
    }

    // MARK: - 받기

    /// 첫 준비된 바퀴가 묻고, 받은 표를 화면(`personNames`)과 캐시(NSE 알림 제목·다음 시작)에 쓴다.
    func testFirstRoundAdoptsTheRelayTableAndCachesIt() async throws {
        let relay = InMemoryRelay(); relay.nicknameRoute = true
        relay.setNickname(actor: "mom", "엄마")
        let cache = try makeCache()
        let model = try await readyModel(relay: relay, cache: cache)
        XCTAssertEqual(relay.nicknameGets, 1)
        XCTAssertEqual(model.nicknames, ["mom": "엄마"])
        XCTAssertEqual(SharedStorage.readNicknames(cache), ["mom": "엄마"])
        XCTAssertEqual(model.personNames.participant(device: "mom-iphone-1"), "엄마")
        XCTAssertFalse(model.nicknamesUnsupported)
        XCTAssertNil(model.lastError)
    }

    /// 오프라인 시작: 첫 GET 전에도 지난번 캐시로 그린다. 옛 릴레이(404)여도 캐시는 지우지 않는다(이 세션만 기본 표로 돌아가지 않음).
    func testCachedTableIsUsedBeforeTheFirstGet() async throws {
        let relay = InMemoryRelay()   // nicknameRoute = false → 404
        let cache = try makeCache()
        SharedStorage.writeNicknames(["mom": "엄마", "bad actor": "x"], to: cache)
        let model = try await makeModel(relay: relay, clock: Clock(), cache: cache)
        XCTAssertEqual(model.nicknames, ["mom": "엄마"], "read from the cache at once — bad entries dropped")
        await ready(model)
        XCTAssertTrue(model.nicknamesUnsupported)
        XCTAssertEqual(model.nicknames, ["mom": "엄마"])
        XCTAssertEqual(SharedStorage.readNicknames(cache), ["mom": "엄마"])
    }

    /// 목록을 다시 불러와도 마지막 GET 뒤 60초가 지나야 묻는다. 다른 기기의 변경·지움은 그때 표째로 채택된다.
    func testFetchIsAtLeast60SecondsApartAndAdoptsOtherDevicesChanges() async throws {
        let relay = InMemoryRelay(); relay.nicknameRoute = true
        relay.setNickname(actor: "mom", "엄마")
        let clock = Clock()
        let cache = try makeCache()
        let model = try await readyModel(relay: relay, clock: clock, cache: cache)
        XCTAssertEqual(relay.nicknameGets, 1)
        relay.setNickname(actor: "mom", "엄마\u{1F337}")
        relay.setNickname(actor: "dad", "아빠")
        clock.now += 30
        await model.refresh()
        await model.nicknamesSettled()
        XCTAssertEqual(relay.nicknameGets, 1, "within 60 s — not asked")
        XCTAssertEqual(model.nicknames, ["mom": "엄마"])
        clock.now += 30
        await model.refresh()
        await model.nicknamesSettled()
        XCTAssertEqual(relay.nicknameGets, 2)
        XCTAssertEqual(model.nicknames, ["mom": "엄마\u{1F337}", "dad": "아빠"])
        XCTAssertEqual(SharedStorage.readNicknames(cache), model.nicknames)
        relay.setNickname(actor: "mom", nil)   // 엄마가 웹에서 기본 이름으로 되돌렸다
        clock.now += 60
        await model.foregrounded()
        await model.nicknamesSettled()
        XCTAssertEqual(relay.nicknameGets, 3)
        XCTAssertEqual(model.nicknames, ["dad": "아빠"])
        XCTAssertEqual(model.personNames.participant(device: "mom-iphone-1"), "mom", "not in the built-in table → actor")
    }

    /// GET 네트워크 오류: 표는 그대로, 화면에 오류 없음, 60초 뒤의 바퀴가 다시 묻는다.
    func testGetFailureKeepsTheTableAndRetriesNextCycle() async throws {
        let relay = InMemoryRelay(); relay.nicknameRoute = true
        relay.setNickname(actor: "mom", "엄마")
        relay.failNextNicknameCalls([.network("offline")])
        let clock = Clock()
        let model = try await readyModel(relay: relay, clock: clock)
        XCTAssertEqual(relay.nicknameGets, 1)
        XCTAssertEqual(model.nicknames, [:])
        XCTAssertNil(model.lastError, "nickname failures never reach the screen")
        XCTAssertFalse(model.nicknamesUnsupported)
        await model.refresh()
        await model.nicknamesSettled()
        XCTAssertEqual(relay.nicknameGets, 1)
        clock.now += 60
        await model.refresh()
        await model.nicknamesSettled()
        XCTAssertEqual(relay.nicknameGets, 2)
        XCTAssertEqual(model.nicknames, ["mom": "엄마"])
    }

    /// 옛 릴레이(404): 이 세션은 기본 표만 — 다시 묻지 않고, 저장은 보내지 않는다. 다시 로그인하면 새 세션으로 묻는다.
    func testOldRelayKeepsBuiltInNamesForTheSession() async throws {
        let relay = InMemoryRelay()
        let clock = Clock()
        let model = try await readyModel(relay: relay, clock: clock)
        XCTAssertEqual(relay.nicknameGets, 1)
        XCTAssertTrue(model.nicknamesUnsupported)
        XCTAssertEqual(model.myName, "진원")
        clock.now += 3600
        await model.refresh()
        await model.nicknamesSettled()
        XCTAssertEqual(relay.nicknameGets, 1, "404 is not asked again this session")
        let result = await model.saveNickname("엄마")
        XCTAssertEqual(result, .failed(.unsupported))
        XCTAssertTrue(relay.nicknamePuts.isEmpty)
        XCTAssertNil(model.lastError)
        await model.logout().value
        relay.nicknameRoute = true
        model.login(.bearer("t"))
        await model.refresh()
        await model.nicknamesSettled()
        XCTAssertEqual(relay.nicknameGets, 2)
        XCTAssertFalse(model.nicknamesUnsupported)
    }

    // MARK: - 내 닉네임 저장

    /// 저장: 앞뒤 공백을 걷어 PUT, 응답 actor 의 칸을 바로 바꾸고 캐시에 쓴다(GET 을 더 하지 않는다). 되돌리기는 "" → 기본 이름.
    func testSaveAppliesTheResponseImmediatelyAndResetRestoresTheBuiltInName() async throws {
        let relay = InMemoryRelay(); relay.nicknameRoute = true
        let cache = try makeCache()
        let model = try await readyModel(relay: relay, cache: cache)
        XCTAssertEqual(model.nicknameActor, "owner")
        XCTAssertEqual(model.myName, "진원")
        XCTAssertFalse(model.hasCustomNickname)

        let saved = await model.saveNickname("  엄마\(apple) \n")
        XCTAssertEqual(saved, .saved("엄마\(apple)"))
        XCTAssertEqual(relay.nicknamePuts, [NicknamePut(device: "owner-iphone-abc123", nickname: "엄마\(apple)")])
        XCTAssertEqual(relay.nicknameState(), ["owner": "엄마\(apple)"])
        XCTAssertEqual(model.nicknames, ["owner": "엄마\(apple)"])
        XCTAssertEqual(model.myName, "엄마\(apple)")
        XCTAssertTrue(model.hasCustomNickname)
        XCTAssertEqual(model.personNames.participant(device: "owner-pc"), "엄마\(apple)", "my other devices show it too")
        XCTAssertEqual(SharedStorage.readNicknames(cache), ["owner": "엄마\(apple)"])
        XCTAssertEqual(relay.nicknameGets, 1, "the PUT answer is applied without another GET")

        let reset = await model.resetNickname()
        XCTAssertEqual(reset, .reset("진원"))
        XCTAssertEqual(relay.nicknamePuts.last, NicknamePut(device: "owner-iphone-abc123", nickname: ""))
        XCTAssertEqual(model.nicknames, [:])
        XCTAssertEqual(model.myName, "진원")
        XCTAssertFalse(model.hasCustomNickname)
        XCTAssertEqual(SharedStorage.readNicknames(cache), [:])
    }

    /// 보내기 전에 막는다: 이름 규칙(릴레이와 같은 규칙) · 에이전트/알림 봇/다른 사람 이름과 겹침(변형 선택자·대소문자 무시). 내 기본 이름은 된다.
    func testRulesAndCollisionsAreCheckedBeforeSending() async throws {
        let relay = InMemoryRelay(); relay.nicknameRoute = true
        relay.setNickname(actor: "mom", "Mom")
        let model = try await readyModel(relay: relay)
        let jingun = try XCTUnwrap(Strings.agentNames["jingun"])
        var bare = String.UnicodeScalarView()
        bare.append(contentsOf: jingun.unicodeScalars.filter { $0.value != 0xFE0F })
        let jungin = try XCTUnwrap(Strings.peopleNames["jungin"])
        let card = try XCTUnwrap(Strings.serviceNames["card"])
        let cases: [(String, AppModel.NicknameSaveResult)] = [
            ("   ", .problem(.empty)),
            (String(repeating: "가", count: Nickname.maxScalars + 1), .problem(.long)),
            ("엄\u{202E}마", .problem(.char)),
            ("\u{FE0F}", .problem(.invisible)),
            (String(bare), .taken(jingun)),
            (jungin, .taken(jungin)),
            (card, .taken(card)),
            ("MOM", .taken("Mom")),
        ]
        for (input, want) in cases {
            let got = await model.saveNickname(input)
            XCTAssertEqual(got, want, input.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " "))
        }
        XCTAssertTrue(relay.nicknamePuts.isEmpty, "nothing was sent")
        let mine = await model.saveNickname("진원")
        XCTAssertEqual(mine, .saved("진원"), "my own built-in name is not a collision")
    }

    /// 릴레이에 닿지 않음·거부: 결과로 알리고(시트가 문구로), 표·화면 오류는 그대로. 다음 저장은 된다.
    func testSaveFailuresAreReportedAndKeepTheTable() async throws {
        let relay = InMemoryRelay(); relay.nicknameRoute = true
        let model = try await readyModel(relay: relay)
        relay.failNextNicknameCalls([.network("offline"), .refused(code: "device_subject_mismatch", status: 403)])
        let offline = await model.saveNickname("엄마")
        XCTAssertEqual(offline, .failed(.network("offline")))
        let refused = await model.saveNickname("엄마")
        XCTAssertEqual(refused, .failed(.rejected("403 device_subject_mismatch")))
        XCTAssertEqual(model.nicknames, [:])
        XCTAssertEqual(relay.nicknameState(), [:])
        XCTAssertNil(model.lastError)
        let saved = await model.saveNickname("엄마")
        XCTAssertEqual(saved, .saved("엄마"))
        XCTAssertEqual(relay.nicknamePuts.count, 3)
    }

    /// GET 과 PUT 은 한 줄: 늦게 끝나는 GET 이 앞에 있으면 PUT 은 그 뒤에 나가고, GET 의 (저장 전) 표가 방금 저장한 내 이름을 덮지 않는다.
    func testLateGetDoesNotOverwriteTheJustSavedNickname() async throws {
        let relay = InMemoryRelay(); relay.nicknameRoute = true
        relay.setNickname(actor: "mom", "엄마")
        let clock = Clock()
        let model = try await readyModel(relay: relay, clock: clock)
        let gate = Gate()
        relay.holdNextNicknameGet { await gate.wait() }
        clock.now += 60
        await model.refresh()   // GET 이 표를 읽고 문 앞에서 기다린다(바퀴는 기다리지 않는다)
        let save = Task { await model.saveNickname("진원\(apple)") }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertTrue(relay.nicknamePuts.isEmpty, "the PUT waits for the GET in front of it")
        gate.open()
        let result = await save.value
        await model.nicknamesSettled()
        XCTAssertEqual(result, .saved("진원\(apple)"))
        XCTAssertEqual(relay.nicknameLog, ["get", "get", "put"])
        XCTAssertEqual(model.nicknames, ["mom": "엄마", "owner": "진원\(apple)"])
    }

    // MARK: - 이름 우선순위 · 알림 제목

    /// 사람만 닉네임을 쓴다: 에이전트(표 · FC_AGENT_ACTORS · 옛 봇 기기)·알림 봇은 그 actor 의 닉네임이 있어도 고정 이름.
    func testPersonNamesPrecedence() async throws {
        let gongmyoung = try XCTUnwrap(Strings.agentNames["gongmyoung"])
        let card = try XCTUnwrap(Strings.serviceNames["card"])
        let names = PersonNames(nicknames: ["owner": "엄마", "gongmyoung": "가짜", "card": "가짜", "claude": "가짜", "bot": "가짜"],
                                agentActors: ["claude"])
        XCTAssertEqual(names.person("owner"), "엄마")
        XCTAssertEqual(names.person("jungin"), Strings.peopleNames["jungin"], "no nickname → built-in table")
        XCTAssertEqual(names.person("dad"), "dad", "neither → actor")
        XCTAssertEqual(names.person("gongmyoung"), gongmyoung)
        XCTAssertEqual(names.person("card"), card)
        XCTAssertEqual(names.person("claude"), "claude", "FC_AGENT_ACTORS agent without a table name keeps its actor")
        XCTAssertEqual(names.person("bot"), "bot")
        XCTAssertEqual(names.participant(device: "owner-iphone-27a879"), "엄마")
        XCTAssertEqual(names.participant(device: "gongmyoung-bot"), gongmyoung)
        XCTAssertEqual(names.participant(device: "bot-gongmyoung"), gongmyoung)
        XCTAssertEqual(names.participant(device: "card-bot"), card)
        XCTAssertEqual(names.participant(device: "claude-bot-01"), "claude")
        XCTAssertEqual(names.participant(device: "dad"), "dad")
        XCTAssertEqual(PersonNames.builtIn.participant(device: "owner-pc"), Strings.peopleNames["owner"])
        // 겹침 검사는 지금 표 기준(내 이름은 겹침이 아니다).
        XCTAssertEqual(names.takenBy("엄마", selfActor: "dad"), "엄마")
        XCTAssertNil(names.takenBy("엄마", selfActor: "owner"))
        XCTAssertEqual(PersonNames.fixedNames.count, Strings.agentNames.count + Strings.serviceNames.count)
    }

    /// NSE 알림 제목: 앱이 캐시에 쓴 표를 읽어 사람은 닉네임, 에이전트·알림 봇은 고정 이름(릴레이에 값이 있어도).
    func testNotificationTitleReadsTheCacheTheAppWrote() async throws {
        let relay = InMemoryRelay(); relay.nicknameRoute = true
        relay.setNickname(actor: "mom", "엄마")
        relay.setNickname(actor: "gongmyoung", "가짜 이름")
        relay.setNickname(actor: "card", "가짜 카드")
        let cache = try makeCache()
        _ = try await readyModel(relay: relay, cache: cache)
        let environment = NotificationProcessor.Environment(
            identity: { "owner-iphone-abc123" }, credential: { nil }, makeTransport: { _ in nil },
            engineFactory: FakeFactory(), stateStore: InMemoryStateStore(), messages: InMemoryMessageStore(),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            agentActors: ["bot", "gongmyoung"], nicknames: { SharedStorage.readNicknames(cache) })
        let processor = NotificationProcessor(environment)
        func title(_ device: DeviceID) -> String? {
            processor.content(for: MessageRecord(room: "family", seq: 5, senderDevice: device, clientId: "c", kind: .text, body: "응",
                                                 attachment: nil, receivedAt: Date(), decryptedBy: .nse))?.title
        }
        XCTAssertEqual(title("mom-iphone-1"), "엄마")
        XCTAssertEqual(title("jungin-iphone-1b89e3"), Strings.peopleNames["jungin"])
        XCTAssertEqual(title("gongmyoung-bot"), Strings.agentNames["gongmyoung"])
        XCTAssertEqual(title("card-bot"), Strings.serviceNames["card"])
        XCTAssertEqual(title("dad-pc"), "dad")
    }

    // MARK: - v1.1 봇 닉네임은 봇 주인이

    private let wave = "\u{1F30A}"

    /// GET 의 `owners` 를 채택해 화면(`personNames`)·캐시(NSE·다음 시작)에 쓴다. 주인 표에 있는 봇만 릴레이 이름 — 주인 없는 봇의 값은 무시.
    /// 닉네임 표가 그대로여도 주인 표만 바뀌면 다시 채택하고, `owners` 없는 응답(v1 릴레이)은 빈 표(봇은 모두 고정 이름 · 「내 에이전트」 없음).
    func testOwnersAreAdoptedAndCachedAndOnlyOwnedBotsUseRelayNames() async throws {
        let relay = InMemoryRelay(); relay.nicknameRoute = true
        relay.nicknameOwners = ["dungae": "owner", "card": "owner", "sanghyang": "jungin"]
        relay.setNickname(actor: "dungae", "파도\(wave)", by: "owner")
        relay.setNickname(actor: "jingun", "가짜", by: "jingun")   // 주인 없는 봇이 스스로 넣은 값
        let clock = Clock()
        let cache = try makeCache()
        let model = try await readyModel(relay: relay, clock: clock, cache: cache)
        let dungae = try XCTUnwrap(Strings.agentNames["dungae"])
        let jingun = try XCTUnwrap(Strings.agentNames["jingun"])
        XCTAssertEqual(model.nicknameOwners, ["dungae": "owner", "card": "owner", "sanghyang": "jungin"])
        XCTAssertEqual(SharedStorage.readNicknameOwners(cache), model.nicknameOwners)
        XCTAssertEqual(model.nicknames, ["dungae": "파도\(wave)", "jingun": "가짜"])
        XCTAssertEqual(model.personNames.participant(device: "dungae-bot"), "파도\(wave)")
        XCTAssertEqual(model.personNames.participant(device: "bot-dungae"), "파도\(wave)", "old bot device id")
        XCTAssertEqual(model.personNames.roomLabel("dungae"), "파도\(wave)", "the bot's personal room")
        XCTAssertEqual(model.personNames.participant(device: "jingun-bot"), jingun, "not owned → fixed name")
        XCTAssertEqual(model.personNames.roomLabel("jingun"), jingun)
        XCTAssertEqual(model.personNames.person("card"), Strings.serviceNames["card"], "owned but not renamed yet")
        XCTAssertEqual(model.myBots, ["card", "dungae"], "only bots I (owner) own, actor order")
        XCTAssertEqual(model.botName("dungae"), "파도\(wave)")
        XCTAssertTrue(model.hasCustomBotNickname("dungae"))
        XCTAssertFalse(model.hasCustomBotNickname("card"))

        // 주인 표만 바뀌었다(닉네임 표는 그대로) — 그래도 채택한다: dungae 는 이제 주인 없는 봇이라 값이 남아도 고정 이름.
        relay.nicknameOwners = ["card": "owner"]
        clock.now += 60
        await model.refresh()
        await model.nicknamesSettled()
        XCTAssertEqual(relay.nicknameGets, 2)
        XCTAssertEqual(model.nicknames, ["dungae": "파도\(wave)", "jingun": "가짜"], "the nickname table itself did not change")
        XCTAssertEqual(model.nicknameOwners, ["card": "owner"])
        XCTAssertEqual(SharedStorage.readNicknameOwners(cache), ["card": "owner"])
        XCTAssertEqual(model.personNames.participant(device: "dungae-bot"), dungae)
        XCTAssertEqual(model.myBots, ["card"])

        // v1 릴레이(owners 없음): 빈 표 — 캐시 키도 지운다.
        relay.nicknameOwners = nil
        clock.now += 60
        await model.refresh()
        await model.nicknamesSettled()
        XCTAssertEqual(model.nicknameOwners, [:])
        XCTAssertEqual(SharedStorage.readNicknameOwners(cache), [:])
        XCTAssertEqual(model.myBots, [])
        XCTAssertNil(model.lastError)
    }

    /// 캐시된 봇 주인 표로 오프라인 시작 — 첫 GET 전에도 주인이 정한 봇 이름(깨진 항목·자기 소유는 버린다).
    func testCachedOwnersAreUsedBeforeTheFirstGet() async throws {
        let relay = InMemoryRelay()   // 404
        let cache = try makeCache()
        SharedStorage.writeNicknames(["dungae": "파도\(wave)"], to: cache)
        SharedStorage.writeNicknameOwners(["dungae": "owner", "bad id": "owner", "x": "x"], to: cache)
        let model = try await makeModel(relay: relay, clock: Clock(), cache: cache)
        XCTAssertEqual(model.nicknameOwners, ["dungae": "owner"])
        XCTAssertEqual(model.personNames.participant(device: "dungae-bot"), "파도\(wave)")
        await ready(model)
        XCTAssertTrue(model.nicknamesUnsupported)
        XCTAssertEqual(model.myBots, [], "no 「내 에이전트」 while the relay has no nickname route")
        XCTAssertEqual(SharedStorage.readNicknameOwners(cache), ["dungae": "owner"], "404 does not wipe the cache")
    }

    /// 「내 에이전트」 → 저장: 사람과 같은 규칙·겹침 검사(그 봇 자신의 고정 이름은 겹침 아님) 뒤 주인 경로 PUT, 응답으로 그 봇의 칸을 바로 바꾸고
    /// 캐시에 쓴다(GET 을 더 하지 않는다). 되돌리기는 "" → 그 봇의 고정 이름.
    func testOwnerRenamesAndResetsABot() async throws {
        let relay = InMemoryRelay(); relay.nicknameRoute = true
        relay.nicknameOwners = ["dungae": "owner"]
        relay.setNickname(actor: "mom", "엄마")
        let cache = try makeCache()
        let model = try await readyModel(relay: relay, cache: cache)
        let dungae = try XCTUnwrap(Strings.agentNames["dungae"])
        let jingun = try XCTUnwrap(Strings.agentNames["jingun"])
        let jungin = try XCTUnwrap(Strings.peopleNames["jungin"])
        let cases: [(String, AppModel.NicknameSaveResult)] = [
            ("   ", .problem(.empty)),
            ("가\u{202E}", .problem(.char)),
            (jingun, .taken(jingun)),
            (jungin, .taken(jungin)),
            ("엄마", .taken("엄마")),
        ]
        for (input, want) in cases {
            let got = await model.saveBotNickname("dungae", input)
            XCTAssertEqual(got, want, input)
        }
        XCTAssertTrue(relay.actorNicknamePuts.isEmpty, "nothing was sent")

        let own = await model.saveBotNickname("dungae", dungae)
        XCTAssertEqual(own, .saved(dungae), "the bot's own fixed name is not a collision")
        let saved = await model.saveBotNickname("dungae", " 파도\(wave) ")
        XCTAssertEqual(saved, .saved("파도\(wave)"))
        XCTAssertEqual(relay.actorNicknamePuts.last, InMemoryRelay.ActorNicknamePut(actor: "dungae", device: "owner-iphone-abc123", nickname: "파도\(wave)"))
        XCTAssertTrue(relay.nicknamePuts.isEmpty, "not my own nickname route")
        XCTAssertEqual(model.nicknames, ["mom": "엄마", "dungae": "파도\(wave)"])
        XCTAssertEqual(model.botName("dungae"), "파도\(wave)")
        XCTAssertEqual(model.personNames.participant(device: "dungae-bot"), "파도\(wave)")
        XCTAssertEqual(model.myName, Strings.peopleNames["owner"], "my own name is untouched")
        XCTAssertEqual(SharedStorage.readNicknames(cache), model.nicknames)
        XCTAssertEqual(relay.nicknameGets, 1, "the PUT answer is applied without another GET")

        let reset = await model.resetBotNickname("dungae")
        XCTAssertEqual(reset, .reset(dungae))
        XCTAssertEqual(relay.actorNicknamePuts.last?.nickname, "")
        XCTAssertEqual(model.nicknames, ["mom": "엄마"])
        XCTAssertEqual(model.botName("dungae"), dungae)
        XCTAssertFalse(model.hasCustomBotNickname("dungae"))
    }

    /// 주인 경로 실패: 403 not_owner → `.notOwner`, 주인 경로 없는 릴레이(404) → `.unsupported` 이지만 **사람 닉네임 동기화는 그대로**
    /// (`nicknamesUnsupported` 아님, 내 닉네임 저장은 된다), 닿지 않음 → `.network`. 표·화면 오류는 그대로.
    func testBotRenameFailuresKeepThePeopleSyncOn() async throws {
        let relay = InMemoryRelay(); relay.nicknameRoute = true
        relay.nicknameOwners = ["dungae": "owner", "sanghyang": "jungin"]
        let model = try await readyModel(relay: relay)
        let notMine = await model.saveBotNickname("sanghyang", "파도")
        XCTAssertEqual(notMine, .failed(.notOwner))
        relay.failNextNicknameCalls([.network("offline")])
        let offline = await model.saveBotNickname("dungae", "파도")
        XCTAssertEqual(offline, .failed(.network("offline")))
        relay.nicknameOwners = nil   // 운영자 파일이 빠졌다 → 주인 경로 404
        let gone = await model.saveBotNickname("dungae", "파도")
        XCTAssertEqual(gone, .failed(.unsupported))
        XCTAssertFalse(model.nicknamesUnsupported, "owner-route 404 does not turn the people sync off")
        XCTAssertEqual(model.nicknames, [:])
        XCTAssertNil(model.lastError)
        let mine = await model.saveNickname("엄마")
        XCTAssertEqual(mine, .saved("엄마"))
        XCTAssertEqual(relay.actorNicknamePuts.count, 2, "the 404 relay never received the third PUT")
    }

    /// 순수 규칙: 봇은 주인 표에 있고 이름을 정했을 때만 릴레이 값, 사람은 종전 그대로. 겹침 검사의 「자기」가 봇이면 그 봇의 고정 이름은 빠진다.
    func testPersonNamesBotPrecedence() async throws {
        let dungae = try XCTUnwrap(Strings.agentNames["dungae"])
        let card = try XCTUnwrap(Strings.serviceNames["card"])
        let names = PersonNames(nicknames: ["owner": "엄마", "dungae": "파도", "card": "카드봇", "claude": "클로드", "jingun": "가짜"],
                                owners: ["dungae": "owner", "card": "owner", "claude": "owner", "sogyo": "jungin"], agentActors: ["claude"])
        XCTAssertEqual(names.bot("dungae"), "파도")
        XCTAssertEqual(names.person("dungae"), "파도")
        XCTAssertEqual(names.person("card"), "카드봇")
        XCTAssertEqual(names.participant(device: "card-bot"), "카드봇")
        XCTAssertEqual(names.participant(device: "claude-bot-01"), "클로드", "FC_AGENT_ACTORS bot owned too")
        XCTAssertEqual(names.person("jingun"), Strings.agentNames["jingun"], "not owned → fixed")
        XCTAssertEqual(names.person("sogyo"), Strings.agentNames["sogyo"], "owned but not renamed")
        XCTAssertEqual(names.person("owner"), "엄마", "people unchanged")
        XCTAssertEqual(names.roomLabel("dungae"), "파도")
        XCTAssertEqual(names.roomLabel("family"), Strings.roomNames["family"])
        XCTAssertEqual(names.roomLabel("family-acc"), Strings.roomNames["family-acc"], "room table first")
        XCTAssertEqual(names.roomLabel("test-room"), "test-room")
        XCTAssertEqual(names.ownedBots(of: "owner"), ["card", "claude", "dungae"])
        XCTAssertEqual(names.ownedBots(of: nil), [])
        XCTAssertEqual(PersonNames.botDefaultName("dungae"), dungae)
        XCTAssertEqual(PersonNames.botDefaultName("card"), card)
        XCTAssertEqual(PersonNames.botDefaultName("claude"), "claude")
        XCTAssertNil(names.takenBy(dungae, selfActor: "dungae"))
        XCTAssertEqual(names.takenBy(dungae, selfActor: "sogyo"), dungae)
        XCTAssertNil(names.takenBy(card, selfActor: "card"))
        XCTAssertEqual(names.takenBy("파도", selfActor: "sogyo"), "파도")
        // 주인 표 없이(v1 릴레이)는 종전과 같다.
        let v1 = PersonNames(nicknames: names.nicknames, agentActors: ["claude"])
        XCTAssertEqual(v1.person("dungae"), dungae)
        XCTAssertEqual(v1.participant(device: "bot-dungae"), dungae)
        XCTAssertEqual(v1.roomLabel("dungae"), Strings.roomLabel("dungae"))
        XCTAssertEqual(v1.person("claude"), "claude")
    }

    /// NSE 알림 제목: 앱이 캐시에 쓴 닉네임 표 + 봇 주인 표를 읽어, 주인 있는 봇만 주인이 정한 이름(옛·새 봇 기기 ID 모두).
    func testNotificationTitleUsesOwnerSetNamesOnlyForOwnedBots() async throws {
        let relay = InMemoryRelay(); relay.nicknameRoute = true
        relay.nicknameOwners = ["dungae": "owner"]
        relay.setNickname(actor: "dungae", "파도\(wave)", by: "owner")
        relay.setNickname(actor: "gongmyoung", "가짜 이름")
        relay.setNickname(actor: "mom", "엄마")
        let cache = try makeCache()
        _ = try await readyModel(relay: relay, cache: cache)
        let environment = NotificationProcessor.Environment(
            identity: { "owner-iphone-abc123" }, credential: { nil }, makeTransport: { _ in nil },
            engineFactory: FakeFactory(), stateStore: InMemoryStateStore(), messages: InMemoryMessageStore(),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            agentActors: ["bot", "dungae", "gongmyoung"], nicknames: { SharedStorage.readNicknames(cache) },
            nicknameOwners: { SharedStorage.readNicknameOwners(cache) })
        let processor = NotificationProcessor(environment)
        func title(_ device: DeviceID) -> String? {
            processor.content(for: MessageRecord(room: "dungae", seq: 5, senderDevice: device, clientId: "c", kind: .text, body: "응",
                                                 attachment: nil, receivedAt: Date(), decryptedBy: .nse))?.title
        }
        XCTAssertEqual(title("dungae-bot"), "파도\(wave)")
        XCTAssertEqual(title("bot-dungae"), "파도\(wave)")
        XCTAssertEqual(title("gongmyoung-bot"), Strings.agentNames["gongmyoung"], "not owned → fixed name")
        XCTAssertEqual(title("mom-iphone-1"), "엄마")
        // 주인 표를 읽지 않는 옛 환경(기본값)은 고정 이름.
        var legacy = environment
        legacy.nicknameOwners = { [:] }
        let old = NotificationProcessor(legacy).content(for: MessageRecord(room: "dungae", seq: 6, senderDevice: "dungae-bot", clientId: "c2",
                                                                            kind: .text, body: "응", attachment: nil, receivedAt: Date(),
                                                                            decryptedBy: .nse))
        XCTAssertEqual(old?.title, Strings.agentNames["dungae"])
    }
}
