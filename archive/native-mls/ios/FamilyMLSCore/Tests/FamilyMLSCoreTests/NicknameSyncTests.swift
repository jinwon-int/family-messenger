// 사람 닉네임(#1077 nickname v1) — 이름 규칙(릴레이 nicknameProblem · 웹 nicknames.js 와 같은 벡터), 겹침 검사, 와이어 디코드·요청 URL/인증/본문,
// PUT 응답 매핑(400 bad_nickname → invalid), 판정기(채택·간격·404·실패 분류). 실제 왕복은 RelayTransportTests 와 같은 이유(Linux corelibs
// URLSession 모킹 불가)로 순수 함수만 고정한다. 보이지 않는 문자는 소스에 그대로 두지 않는다 — `\u{…}` 로만 쓴다.
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import FamilyMLSCore

final class NicknameSyncTests: XCTestCase {
    private let baseURL = URL(string: "https://relay.example.com")!
    private func transport(_ credential: RelayCredential = .bearer("t"), base: URL? = nil) -> URLSessionRelayTransport {
        URLSessionRelayTransport(baseURL: base ?? baseURL, credential: credential)
    }
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func scalar(_ value: UInt32) -> String { String(Unicode.Scalar(value)!) }

    // MARK: - 이름 규칙 (릴레이 nicknameProblem 과 같다)

    func testAllowedNames() {
        let apple = "\u{1F34E}"
        let allowed = [
            "a", "엄마", "쩡이\(apple)", "진군\u{2733}\u{FE0F}", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "우리 엄마", "Mom-2!",
            "e\u{301}", String(repeating: "가", count: Nickname.maxScalars), String(repeating: apple, count: Nickname.maxScalars),
        ]
        for name in allowed { XCTAssertNil(Nickname.problem(name), name.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")) }
    }

    func testRejectedNamesWithReasons() {
        let cases: [(String, Nickname.Problem)] = [
            ("", .empty),
            (" 엄마", .space), ("엄마 ", .space), ("엄마\u{3000}", .space), ("a\u{A0}", .space), ("   ", .space), ("\u{2003}엄마", .space),
            (String(repeating: "가", count: Nickname.maxScalars + 1), .long),
            (String(repeating: "\u{1F34E}", count: Nickname.maxScalars + 1), .long),
            ("엄\n마", .char), ("엄\t마", .char), ("엄\u{85}마", .char), ("a\u{7F}b", .char),
            ("엄마\u{202E}", .char), ("\u{2066}엄마", .char), ("엄\u{200F}마", .char), ("엄\u{61C}마", .char),
            ("엄\u{2028}마", .char), ("엄\u{200B}마", .char), ("엄\u{2060}마", .char), ("엄\u{FEFF}마", .char),
            ("\u{FE0F}", .invisible), ("\u{301}", .invisible), ("\u{200D}", .invisible),
        ]
        for (input, want) in cases {
            XCTAssertEqual(Nickname.problem(input), want, input.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " "))
        }
    }

    /// 20자 셈은 코드포인트다(그래핌 묶음·UTF-16 단위가 아니다): 가족 이모지 하나(ZWJ 묶음)는 5자.
    func testLengthCountsCodePoints() {
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        XCTAssertEqual(family.count, 1)
        XCTAssertEqual(family.unicodeScalars.count, 5)
        XCTAssertNil(Nickname.problem(String(repeating: family, count: 4)))          // 20 코드포인트
        XCTAssertEqual(Nickname.problem(String(repeating: family, count: 4) + "a"), .long)   // 21
        XCTAssertEqual(String(repeating: "\u{1F34E}", count: Nickname.maxScalars).utf16.count, Nickname.maxScalars * 2)
    }

    func testForbiddenRangeEdges() {
        for value: UInt32 in [0x00, 0x1F, 0x7F, 0x9F, 0x061C, 0x200B, 0x200E, 0x200F, 0x2028, 0x2029, 0x202A, 0x202E, 0x2060, 0x2066, 0x2069, 0xFEFF] {
            XCTAssertTrue(Nickname.isForbidden(Unicode.Scalar(value)!), String(value, radix: 16))
        }
        for value: UInt32 in [0x20, 0x7E, 0xA1, 0x200C, 0x200D, 0x2030, 0x2065, 0x206A, 0xFE0F, 0xAC00] {
            XCTAssertFalse(Nickname.isForbidden(Unicode.Scalar(value)!), String(value, radix: 16))
        }
    }

    func testNormalizeTrimsOnlyTheEnds() {
        XCTAssertEqual(Nickname.normalize("  우리 엄마 \n"), "우리 엄마")
        XCTAssertEqual(Nickname.normalize("\u{3000}\u{FEFF}엄마\u{A0}"), "엄마")
        XCTAssertEqual(Nickname.normalize(" \t\n"), "")
        XCTAssertEqual(Nickname.normalize(""), "")
        // 정규화한 값에는 앞뒤 공백이 남지 않는다 → 그 이유로는 거부되지 않는다.
        XCTAssertNil(Nickname.problem(Nickname.normalize("\u{2003}진원\u{2003}")))
    }

    // MARK: - 겹침 검사 (웹 nameTakenBy 와 같다)

    private let fixed = ["진군\u{2733}\u{FE0F}", "공명\u{2734}\u{FE0F}", "\u{1F4B3} 카드 알림"]
    private let people = ["owner": "진원", "jungin": "쩡이\u{1F34E}"]

    func testTakenByFixedPeopleAndNicknames() {
        XCTAssertEqual(Nickname.takenBy("진군\u{2733}\u{FE0F}", selfActor: "mom", nicknames: [:], fixedNames: fixed, people: people),
                       "진군\u{2733}\u{FE0F}")
        XCTAssertEqual(Nickname.takenBy("진군\u{2733}", selfActor: "mom", nicknames: [:], fixedNames: fixed, people: people),
                       "진군\u{2733}\u{FE0F}", "변형 선택자 없이도 같은 이름")
        XCTAssertEqual(Nickname.takenBy("\u{1F4B3} 카드 알림", selfActor: "mom", nicknames: [:], fixedNames: fixed, people: people),
                       "\u{1F4B3} 카드 알림")
        XCTAssertEqual(Nickname.takenBy("진원", selfActor: "jungin", nicknames: [:], fixedNames: fixed, people: people), "진원")
        XCTAssertNil(Nickname.takenBy("진원", selfActor: "owner", nicknames: [:], fixedNames: fixed, people: people), "내 기본 이름")
        XCTAssertEqual(Nickname.takenBy("MOM", selfActor: "dad", nicknames: ["mom": "Mom"], fixedNames: fixed, people: people), "Mom")
        XCTAssertNil(Nickname.takenBy("Mom", selfActor: "mom", nicknames: ["mom": "Mom"], fixedNames: fixed, people: people), "내 지금 닉네임")
        XCTAssertNil(Nickname.takenBy("엄마", selfActor: "mom", nicknames: ["dad": "아빠"], fixedNames: fixed, people: people))
    }

    /// NFC: 조합형(ᄋ+ᅵ…)·결합 문자로 쓴 같은 이름도 겹침이다.
    func testTakenByComparesCanonicalForms() {
        let decomposed = "e\u{301}lise"
        XCTAssertEqual(Nickname.takenBy(decomposed, selfActor: "mom", nicknames: ["dad": "\u{E9}lise"], fixedNames: [], people: [:]), "\u{E9}lise")
        XCTAssertEqual(Nickname.takenBy("\u{110C}\u{1175}\u{11AB}\u{110B}\u{116F}\u{11AB}", selfActor: "jungin", nicknames: [:],
                                        fixedNames: [], people: people), "진원")
    }

    // MARK: - 와이어

    func testDecodesListBodiesLikeTheWeb() throws {
        let t = transport()
        XCTAssertEqual(try t.decode(NicknameList.self, Data(#"{"nicknames":{},"updated_at":0}"#.utf8)), .empty)
        XCTAssertEqual(try t.decode(NicknameList.self, Data(#"{"nicknames":{}}"#.utf8)), .empty, "updated_at 은 없어도 된다")
        let json = #"{"nicknames":{"mom":"엄마","bad actor":"아빠","dad":"아빠\u202e","kid":3,"jiyu":"지유🌱","x":null},"updated_at":42}"#
        XCTAssertEqual(try t.decode(NicknameList.self, Data(json.utf8)),
                       NicknameList(nicknames: ["mom": "엄마", "jiyu": "지유\u{1F331}"], updatedAt: 42))
        XCTAssertEqual(try t.decode(NicknameList.self, Data(#"{"nicknames":{"mom":"엄마"},"updated_at":"5"}"#.utf8)).updatedAt, 0)
        for bad in [#"{}"#, #"{"nicknames":[]}"#, #"{"nicknames":"x"}"#, #"{"nicknames":null}"#, #"[]"#] {
            XCTAssertThrowsError(try t.decode(NicknameList.self, Data(bad.utf8)), bad) {
                guard case .decoding? = $0 as? RelayError else { return XCTFail("\($0)") }
            }
        }
    }

    func testDecodesEntryAndRejectsBadActor() throws {
        let t = transport()
        XCTAssertEqual(try t.decode(NicknameEntry.self, Data(#"{"actor":"mom","nickname":"엄마","updated_at":7}"#.utf8)),
                       NicknameEntry(actor: "mom", nickname: "엄마", updatedAt: 7))
        XCTAssertEqual(try t.decode(NicknameEntry.self, Data(#"{"actor":"mom","nickname":"","updated_at":8}"#.utf8)).nickname, "")
        XCTAssertThrowsError(try t.decode(NicknameEntry.self, Data(#"{"actor":"bad actor","nickname":"x"}"#.utf8)))
        XCTAssertThrowsError(try t.decode(NicknameEntry.self, Data(#"{"nickname":"x"}"#.utf8)))
    }

    func testGetRequestCarriesDeviceAndSameAuth() throws {
        let bearer = try transport(.bearer("jwt-x")).nicknamesRequest(device: "owner-iphone-1")
        XCTAssertEqual(bearer.httpMethod, "GET")
        XCTAssertEqual(bearer.url?.absoluteString, "https://relay.example.com/v2/nicknames?device=owner-iphone-1")
        XCTAssertEqual(bearer.value(forHTTPHeaderField: "Cf-Access-Jwt-Assertion"), "jwt-x")
        XCTAssertNil(bearer.httpBody)
        let cookie = try transport(.accessCookie("jwt-c")).nicknamesRequest(device: "d")
        XCTAssertEqual(cookie.value(forHTTPHeaderField: "Cookie"), "CF_Authorization=jwt-c")
        let based = try transport(base: URL(string: "https://example.com/relay/")!).nicknamesRequest(device: "d")
        XCTAssertEqual(based.url?.absoluteString, "https://example.com/relay/v2/nicknames?device=d")
    }

    func testPutRequestBodyMatchesContract() throws {
        let request = try transport(.accessCookie("jwt-c")).putNicknameRequest(device: "owner-iphone-1", nickname: "엄마\u{1F34E}")
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example.com/v2/me/nickname")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "CF_Authorization=jwt-c")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(object["device"] as? String, "owner-iphone-1")
        XCTAssertEqual(object["nickname"] as? String, "엄마\u{1F34E}")
        XCTAssertEqual(Set(object.keys), ["device", "nickname"])
        // 지우기도 `nickname` 키가 있어야 한다(없으면 릴레이 400 nickname_required).
        let clear = try transport().putNicknameRequest(device: "d", nickname: "")
        let cleared = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(clear.httpBody)) as? [String: Any])
        XCTAssertEqual(cleared["nickname"] as? String, "")
    }

    func testPutResponseMapping() throws {
        let t = transport()
        XCTAssertEqual(try t.nicknamePutResult(status: 200, data: Data(#"{"actor":"mom","nickname":"엄마","updated_at":9}"#.utf8)),
                       .saved(NicknameEntry(actor: "mom", nickname: "엄마", updatedAt: 9)))
        XCTAssertEqual(try t.nicknamePutResult(status: 400, data: Data(#"{"error":"bad_nickname","detail":"longer than 20 characters"}"#.utf8)),
                       .invalid(detail: "longer than 20 characters"))
        XCTAssertEqual(try t.nicknamePutResult(status: 400, data: Data(#"{"error":"bad_nickname"}"#.utf8)), .invalid(detail: ""))
        XCTAssertThrowsError(try t.nicknamePutResult(status: 400, data: Data(#"{"error":"nickname_required"}"#.utf8))) {
            XCTAssertEqual($0 as? RelayError, .refused(code: "nickname_required", status: 400))
        }
        XCTAssertThrowsError(try t.nicknamePutResult(status: 403, data: Data(#"{"error":"device_subject_mismatch"}"#.utf8))) {
            XCTAssertEqual($0 as? RelayError, .refused(code: "device_subject_mismatch", status: 403))
        }
        XCTAssertThrowsError(try t.nicknamePutResult(status: 404, data: Data("404 page not found".utf8))) {
            XCTAssertEqual($0 as? RelayError, .refused(code: "http_404", status: 404))
        }
        XCTAssertThrowsError(try t.nicknamePutResult(status: 200, data: Data(#"{"actor":"a b","nickname":"x"}"#.utf8))) {
            guard case .decoding? = $0 as? RelayError else { return XCTFail("\($0)") }
        }
    }

    /// 옛 전송(테스트 대역 포함)은 프로토콜 기본 구현 = 404 → 기능 감지로 꺼진다.
    func testDefaultTransportIs404() async {
        final class Old: RelayTransport {
            func postKeyPackages(room: RoomID, _ post: KeyPackagePost) async throws -> KeyPackagesResponse { throw RelayError.network("n/a") }
            func consumeKeyPackage(room: RoomID, device: DeviceID, target: DeviceID) async throws -> StoredKeyPackage? { nil }
            func postEvent(room: RoomID, _ post: EventPost) async throws -> EventPostResponse { throw RelayError.network("n/a") }
            func getEvents(room: RoomID, device: DeviceID, after: Int64, limit: Int, ack: Int64?) async throws -> EventsPage { throw RelayError.network("n/a") }
            func closeRoom(room: RoomID, device: DeviceID) async throws {}
            func listRooms(device: DeviceID) async throws -> RoomsResponse { throw RelayError.network("n/a") }
            func registerPush(_ registration: PushRegistration) async throws {}
            func unregisterPush(device: DeviceID) async throws {}
        }
        do { _ = try await Old().nicknames(device: "d"); XCTFail("expected 404") } catch {
            XCTAssertEqual(NicknameSync.Failure.classify(error), .unsupported)
        }
        do { _ = try await Old().putNickname(device: "d", nickname: "엄마"); XCTFail("expected 404") } catch {
            XCTAssertEqual(NicknameSync.SaveFailure.classify(error), .unsupported)
        }
        // v1.1 주인 경로도 기본 구현은 404 → `.unsupported`(판정기는 끄지 않는다 — testOwnedPutFailuresKeepTheSessionOn).
        do { _ = try await Old().putActorNickname(device: "d", actor: "dungae", nickname: "x"); XCTFail("expected 404") } catch {
            XCTAssertEqual(NicknameSync.SaveFailure.classifyOwned(error), .unsupported)
        }
    }

    // MARK: - 판정

    func testFetchIntervalIsAtLeast60Seconds() {
        var sync = NicknameSync()
        XCTAssertTrue(sync.canFetch(now: t0))
        XCTAssertTrue(sync.beginFetch(now: t0))
        XCTAssertFalse(sync.beginFetch(now: t0.addingTimeInterval(59)))
        XCTAssertTrue(sync.beginFetch(now: t0.addingTimeInterval(60)))
        XCTAssertEqual(sync.lastFetchAt, t0.addingTimeInterval(60))
    }

    /// 받은 표를 통째로 채택한다 — 다른 기기에서 지운 닉네임도 빠진다. 같으면 nil(다시 쓰지 않는다).
    func testFetchedAdoptsTheWholeTable() {
        let sync = NicknameSync()
        XCTAssertEqual(sync.fetched(NicknameList(nicknames: ["mom": "엄마"], updatedAt: 5), current: [:]), ["mom": "엄마"])
        XCTAssertNil(sync.fetched(NicknameList(nicknames: ["mom": "엄마"], updatedAt: 6), current: ["mom": "엄마"]))
        XCTAssertEqual(sync.fetched(.empty, current: ["mom": "엄마"]), [:])
    }

    func testNotFoundTurnsSyncOffForTheSession() {
        var sync = NicknameSync()
        XCTAssertTrue(sync.beginFetch(now: t0))
        XCTAssertEqual(sync.fetchFailed(RelayError.refused(code: "http_404", status: 404)), .unsupported)
        XCTAssertTrue(sync.unsupported)
        XCTAssertFalse(sync.canFetch(now: t0.addingTimeInterval(3600)))
    }

    /// 네트워크 오류·그 밖의 거부: 표는 그대로, 마지막 시작 시각부터 60초 뒤에 다시.
    func testTransientFetchFailureRetriesAfterTheInterval() {
        var sync = NicknameSync()
        XCTAssertTrue(sync.beginFetch(now: t0))
        XCTAssertEqual(sync.fetchFailed(RelayError.network("offline")), .transient)
        XCTAssertEqual(sync.fetchFailed(RelayError.refused(code: "device_not_allowed", status: 403)), .transient)
        XCTAssertEqual(sync.fetchFailed(RelayError.decoding("x")), .transient)
        XCTAssertFalse(sync.unsupported)
        XCTAssertFalse(sync.canFetch(now: t0.addingTimeInterval(30)))
        XCTAssertTrue(sync.canFetch(now: t0.addingTimeInterval(60)))
    }

    /// PUT 200 은 응답 actor 의 칸만 바꾼다(보낸 값으로) — 지우기는 그 칸을 뺀다.
    func testPutFinishedAppliesTheResponseActor() {
        let sync = NicknameSync()
        let current = ["dad": "아빠", "mom": "엄마"]
        XCTAssertEqual(sync.putFinished(.saved(NicknameEntry(actor: "mom", nickname: "엄마\u{1F34E}", updatedAt: 9)), nickname: "엄마\u{1F34E}", current: current),
                       .success(NicknameSync.Saved(actor: "mom", nickname: "엄마\u{1F34E}", table: ["dad": "아빠", "mom": "엄마\u{1F34E}"])))
        XCTAssertEqual(sync.putFinished(.saved(NicknameEntry(actor: "mom", nickname: "", updatedAt: 10)), nickname: "", current: current),
                       .success(NicknameSync.Saved(actor: "mom", nickname: "", table: ["dad": "아빠"])))
        XCTAssertEqual(sync.putFinished(.invalid(detail: "no visible character"), nickname: "x", current: current),
                       .failure(.invalid("no visible character")))
    }

    func testSaveFailureClassification() {
        var sync = NicknameSync()
        XCTAssertEqual(sync.putFailed(RelayError.network("offline")), .network("offline"))
        XCTAssertEqual(sync.putFailed(RelayError.refused(code: "device_subject_mismatch", status: 403)), .rejected("403 device_subject_mismatch"))
        XCTAssertEqual(sync.putFailed(RelayError.refused(code: "http_502", status: 502)), .rejected("502"))
        XCTAssertEqual(sync.putFailed(RelayError.unauthorized), .rejected("401 unauthorized"))
        XCTAssertEqual(sync.putFailed(RelayError.decoding("x")), .rejected("200"))
        XCTAssertFalse(sync.unsupported)
        XCTAssertEqual(sync.putFailed(RelayError.refused(code: "http_404", status: 404)), .unsupported)
        XCTAssertTrue(sync.unsupported, "PUT 404 도 이 세션을 끈다")
        XCTAssertEqual(NicknameSync.SaveFailure.classify(CancellationError()), .network("CancellationError()"))
    }

    func testSanitizedDropsBadKeysAndValues() {
        XCTAssertEqual(Nickname.sanitized(["mom": "엄마", "bad actor": "x", "dad": " 아빠", "kid": "", "jiyu": "지유"]), ["mom": "엄마", "jiyu": "지유"])
        XCTAssertTrue(Nickname.isRelayIdentifier("Owner_1-x"))
        XCTAssertFalse(Nickname.isRelayIdentifier("엄마"))
    }

    // MARK: - v1.1 봇 닉네임은 봇 주인이 (릴레이 owners · 웹 nicknames.js 와 같은 규칙)

    private let wave = "\u{1F30A}"
    private let mask = "\u{1F3AD}"

    /// `owners` 는 v1.1 릴레이만 준다: 없거나 객체가 아니면 nil, 양쪽 actor 형식·자기 소유 아님·문자열 값만(웹 `parseOwners`).
    func testListDecodesOwnersLikeTheWeb() throws {
        let t = transport()
        XCTAssertNil(try t.decode(NicknameList.self, Data(#"{"nicknames":{},"updated_at":0}"#.utf8)).owners, "v1 relay")
        for bad in [#""x""#, #"[]"#, #"null"#, #"3"#] {
            let json = #"{"nicknames":{},"owners":"# + bad + "}"
            XCTAssertNil(try t.decode(NicknameList.self, Data(json.utf8)).owners, bad)
        }
        let json = #"{"nicknames":{"dungae":"파도"},"updated_at":9,"owners":{"dungae":"owner","bad id":"owner","sanghyang":"jungin","x":"x","y":3,"z":"no owner","w":null}}"#
        let list = try t.decode(NicknameList.self, Data(json.utf8))
        XCTAssertEqual(list, NicknameList(nicknames: ["dungae": "파도"], updatedAt: 9, owners: ["dungae": "owner", "sanghyang": "jungin"]))
        XCTAssertEqual(try t.decode(NicknameList.self, Data(#"{"nicknames":{},"owners":{}}"#.utf8)).owners, [:], "empty object ≠ missing")
        XCTAssertNotEqual(NicknameList(nicknames: [:], updatedAt: 0, owners: [:]), .empty)
    }

    func testSanitizedOwnersAndOwnedBots() {
        XCTAssertEqual(Nickname.sanitizedOwners(["dungae": "owner", "bad id": "owner", "sogyo": "bad owner", "x": "x", "card": "jungin"]),
                       ["dungae": "owner", "card": "jungin"])
        let owners = ["sogyo": "owner", "dungae": "owner", "sanghyang": "jungin"]
        XCTAssertEqual(Nickname.ownedBots(owners, owner: "owner"), ["dungae", "sogyo"], "actor order")
        XCTAssertEqual(Nickname.ownedBots(owners, owner: "jungin"), ["sanghyang"])
        XCTAssertEqual(Nickname.ownedBots(owners, owner: "mom"), [])
        XCTAssertEqual(Nickname.ownedBots(owners, owner: nil), [])
        XCTAssertEqual(Nickname.ownedBots(owners, owner: ""), [])
        XCTAssertEqual(Nickname.ownedBots([:], owner: "owner"), [])
    }

    /// 봇 이름의 릴레이 값은 `owners` 에 있는 봇만(주인이 정했을 때만) — 주인 없는 봇의 값(v1 에서 봇이 스스로 넣었을 수 있음)은 무시.
    func testOwnedNameOnlyForOwnedActors() {
        let nicknames = ["dungae": "파도\(wave)", "jingun": "가짜", "mom": "엄마"]
        let owners = ["dungae": "owner", "sogyo": "owner"]
        XCTAssertEqual(Nickname.ownedName("dungae", nicknames: nicknames, owners: owners), "파도\(wave)")
        XCTAssertNil(Nickname.ownedName("jingun", nicknames: nicknames, owners: owners), "not owned → fixed table")
        XCTAssertNil(Nickname.ownedName("sogyo", nicknames: nicknames, owners: owners), "owned but not renamed yet")
        XCTAssertNil(Nickname.ownedName("dungae", nicknames: nicknames, owners: [:]), "v1 relay (no owners)")
    }

    /// 봇 이름을 바꿀 때 「자기」는 그 봇: 그 봇의 고정 이름은 겹침이 아니고, 다른 봇·사람·닉네임 이름은 겹침이다. 사람에게는 종전과 같다.
    func testTakenByFixedTablesExcludesTheBotsOwnFixedName() {
        let agents = ["dungae": "가면\(mask)", "jingun": "별\u{2733}\u{FE0F}"]
        let services = ["card": "\u{1F4B3} 카드 알림"]
        let tables = [agents, services]
        func taken(_ name: String, _ me: String, _ nicknames: [String: String] = [:]) -> String? {
            Nickname.takenBy(name, selfActor: me, nicknames: nicknames, fixedTables: tables, people: people)
        }
        XCTAssertNil(taken("가면\(mask)", "dungae"), "the bot's own fixed name")
        XCTAssertEqual(taken("별\u{2733}", "dungae"), "별\u{2733}\u{FE0F}", "another bot's fixed name")
        XCTAssertNil(taken("\u{1F4B3} 카드 알림", "card"))
        let ownerName = people["owner"] ?? ""
        XCTAssertEqual(taken(ownerName, "dungae"), ownerName, "a person's built-in name")
        XCTAssertEqual(taken("엄마", "dungae", ["mom": "엄마"]), "엄마")
        XCTAssertNil(taken("파도", "dungae", ["dungae": "파도"]), "the bot's own current nickname")
        XCTAssertEqual(taken("파도", "sogyo", ["dungae": "파도"]), "파도", "another bot's owner-set name")
        // 사람(selfActor 가 고정 표에 없음)에게는 fixedNames 판과 같은 답.
        for (name, me) in [("가면\(mask)", "mom"), ("\u{1F4B3} 카드 알림", "mom"), (ownerName, "owner"), ("새 이름", "mom")] {
            XCTAssertEqual(taken(name, me),
                           Nickname.takenBy(name, selfActor: me, nicknames: [:], fixedNames: tables.flatMap { $0.values }, people: people), name)
        }
    }

    func testActorPutRequestMatchesContract() throws {
        let request = try transport(.bearer("jwt-x")).putActorNicknameRequest(device: "owner-iphone-1", actor: "dungae", nickname: "가면\(mask)")
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example.com/v2/actors/dungae/nickname")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cf-Access-Jwt-Assertion"), "jwt-x")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(object["device"] as? String, "owner-iphone-1")
        XCTAssertEqual(object["nickname"] as? String, "가면\(mask)")
        XCTAssertEqual(Set(object.keys), ["device", "nickname"])
        let clear = try transport().putActorNicknameRequest(device: "d", actor: "dungae", nickname: "")
        let cleared = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(clear.httpBody)) as? [String: Any])
        XCTAssertEqual(cleared["nickname"] as? String, "", "clearing still sends the key")
        // 경로 한 마디로 인코딩(식별자가 아니면 릴레이가 400 bad_identifier — 경로를 벗어나지 않게).
        XCTAssertEqual(NicknameEntry.actorRoutePath("a/b?c"), "/v2/actors/a%2Fb%3Fc/nickname")
        let based = try transport(base: URL(string: "https://example.com/relay/")!).putActorNicknameRequest(device: "d", actor: "sogyo", nickname: "x")
        XCTAssertEqual(based.url?.absoluteString, "https://example.com/relay/v2/actors/sogyo/nickname")
    }

    func testActorPutResponseMapping() throws {
        let t = transport()
        XCTAssertEqual(try t.nicknamePutResult(status: 200, data: Data(#"{"actor":"dungae","nickname":"파도","updated_at":4}"#.utf8)),
                       .saved(NicknameEntry(actor: "dungae", nickname: "파도", updatedAt: 4)))
        XCTAssertThrowsError(try t.nicknamePutResult(status: 403, data: Data(#"{"error":"not_owner","detail":"actor mom is not the owner of dungae"}"#.utf8))) {
            XCTAssertEqual($0 as? RelayError, .refused(code: "not_owner", status: 403))
            XCTAssertEqual(NicknameSync.SaveFailure.classifyOwned($0), .notOwner)
            XCTAssertEqual(NicknameSync.SaveFailure.classify($0), .rejected("403 not_owner"), "the people route never sees not_owner")
        }
        XCTAssertThrowsError(try t.nicknamePutResult(status: 403, data: Data(#"{"error":"owned_actor"}"#.utf8))) {
            XCTAssertEqual(NicknameSync.SaveFailure.classifyOwned($0), .rejected("403 owned_actor"))
        }
        XCTAssertEqual(RelayErrorCode(rawValue: "not_owner"), .notOwner)
        XCTAssertEqual(RelayErrorCode(rawValue: "owned_actor"), .ownedActor)
    }

    /// 주인 표는 GET 마다 통째로 채택: 같으면 nil, `owners` 없는 응답(v1 릴레이)은 빈 표 — 닉네임 표가 같아도 주인 표만 바뀌면 값이 나온다.
    func testFetchedOwnersAdoptsTheWholeTableAndMissingIsEmpty() {
        let sync = NicknameSync()
        let owned = NicknameList(nicknames: [:], updatedAt: 0, owners: ["dungae": "owner"])
        XCTAssertEqual(sync.fetchedOwners(owned, current: [:]), ["dungae": "owner"])
        XCTAssertNil(sync.fetchedOwners(owned, current: ["dungae": "owner"]))
        XCTAssertNil(sync.fetched(owned, current: [:]), "the nickname table itself did not change")
        XCTAssertEqual(sync.fetchedOwners(.empty, current: ["dungae": "owner"]), [:], "v1 relay → no owned bots")
        XCTAssertNil(sync.fetchedOwners(.empty, current: [:]))
        XCTAssertEqual(sync.fetchedOwners(NicknameList(nicknames: [:], updatedAt: 0, owners: ["dungae": "jungin"]), current: ["dungae": "owner"]),
                       ["dungae": "jungin"], "owner changed")
    }

    /// 주인 경로 200: 그 봇의 칸만 바꾼다(""면 지운다) — 응답 actor 가 그 봇이 아니면 거절(웹 `saveOwned`). 400 은 invalid.
    func testOwnedPutFinishedAppliesTheBotAndRejectsAnotherActor() {
        let sync = NicknameSync()
        let current = ["mom": "엄마", "dungae": "파도"]
        XCTAssertEqual(sync.ownedPutFinished(.saved(NicknameEntry(actor: "dungae", nickname: "가면", updatedAt: 7)), actor: "dungae",
                                             nickname: "가면", current: current),
                       .success(NicknameSync.Saved(actor: "dungae", nickname: "가면", table: ["mom": "엄마", "dungae": "가면"])))
        XCTAssertEqual(sync.ownedPutFinished(.saved(NicknameEntry(actor: "dungae", nickname: "", updatedAt: 8)), actor: "dungae",
                                             nickname: "", current: current),
                       .success(NicknameSync.Saved(actor: "dungae", nickname: "", table: ["mom": "엄마"])))
        XCTAssertEqual(sync.ownedPutFinished(.saved(NicknameEntry(actor: "sogyo", nickname: "x", updatedAt: 9)), actor: "dungae",
                                             nickname: "x", current: current),
                       .failure(.rejected("200")))
        XCTAssertEqual(sync.ownedPutFinished(.invalid(detail: "leading or trailing space"), actor: "dungae", nickname: "x", current: current),
                       .failure(.invalid("leading or trailing space")))
    }

    /// 주인 경로 실패 분류: not-owner · unsupported(404) · invalid 는 결과로, 그 밖은 rejected/network — 어느 것도 이 세션의 GET 을 끄지 않는다.
    func testOwnedPutFailuresKeepTheSessionOn() {
        var sync = NicknameSync()
        XCTAssertEqual(sync.ownedPutFailed(RelayError.refused(code: "not_owner", status: 403)), .notOwner)
        XCTAssertEqual(sync.ownedPutFailed(RelayError.refused(code: "http_404", status: 404)), .unsupported)
        XCTAssertEqual(sync.ownedPutFailed(RelayError.refused(code: "actor_owners_unavailable", status: 500)), .rejected("500 actor_owners_unavailable"))
        XCTAssertEqual(sync.ownedPutFailed(RelayError.refused(code: "bad_identifier", status: 400)), .rejected("400 bad_identifier"))
        XCTAssertEqual(sync.ownedPutFailed(RelayError.network("offline")), .network("offline"))
        XCTAssertEqual(sync.ownedPutFailed(RelayError.decoding("x")), .rejected("200"))
        XCTAssertFalse(sync.unsupported, "owner-route 404 does not turn the people sync off")
        XCTAssertTrue(sync.beginFetch(now: t0))
    }
}
