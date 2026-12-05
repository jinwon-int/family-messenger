import XCTest
@testable import FamilyMLSCore

/// agent-choices(#620 · v2 #671 · §6 명시 블록만): 공유 벡터(웹·안드로이드와 같은 답) + 타임라인 상태.
final class AgentChoicesTests: XCTestCase {
    // MARK: - fixture loading (#filePath walk-up)

    private func fixtureError(_ message: String) -> NSError {
        NSError(domain: "AgentChoicesTests.fixture", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func fixtureURL() throws -> URL {
        let relative = "archive/native-mls/tests/fixtures/agent-choices-vectors.json"
        var dir = URL(fileURLWithPath: #filePath)
        var searched: [String] = []
        for _ in 0..<10 {
            dir.deleteLastPathComponent()
            let candidate = dir.appendingPathComponent(relative)
            searched.append(candidate.path)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        XCTFail("agent-choices-vectors.json not found — searched:\n\(searched.joined(separator: "\n"))")
        throw fixtureError("fixture not found")
    }

    private func loadRoot() throws -> [String: Any] {
        let data = try Data(contentsOf: try fixtureURL())
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any], "fixture root must be an object")
    }

    private func int(_ raw: Any?) -> Int? {
        guard let raw, !(raw is NSNull) else { return nil }
        return (raw as? NSNumber)?.intValue
    }

    /// JSON 숫자 배열 → [Int], null(또는 배열 아님) → nil.
    private func ints(_ raw: Any?) -> [Int]? {
        guard let raw, !(raw is NSNull), let array = raw as? [Any] else { return nil }
        return array.compactMap { ($0 as? NSNumber)?.intValue }
    }

    // MARK: - shared vectors

    func testParseVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["parse"] as? [[String: Any]], "fixture must have a parse array")
        XCTAssertFalse(vectors.isEmpty)
        for (idx, raw) in vectors.enumerated() {
            let name = (raw["name"] as? String) ?? "parse[\(idx)]"
            let text = try XCTUnwrap(raw["text"] as? String, "[\(name)] text")
            let got = AgentChoices.parse(text)
            guard let expected = raw["expected"] as? [String: Any] else {
                XCTAssertNil(got, "[\(name)] expected null, got \(String(describing: got))")
                continue
            }
            let rawItems = try XCTUnwrap(expected["items"] as? [[String: Any]], "[\(name)] expected.items")
            let items = try rawItems.map { item in
                AgentChoices.Item(number: try XCTUnwrap(int(item["number"]), "[\(name)] item.number"),
                                  label: try XCTUnwrap(item["label"] as? String, "[\(name)] item.label"))
            }
            let want = AgentChoices(items: items, recommended: int(expected["recommended"]),
                                    recommendedNumbers: ints(expected["recommendedNumbers"]))
            XCTAssertEqual(got, want, "[\(name)]")
        }
    }

    /// v2(#671, 규격 §5): `[답변 필요]` 명시 블록 — 공유 벡터 `explicit`(웹·안드로이드와 같은 답).
    func testExplicitVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["explicit"] as? [[String: Any]], "fixture must have an explicit array")
        XCTAssertGreaterThanOrEqual(vectors.count, 10, "explicit vectors loaded")
        for (idx, raw) in vectors.enumerated() {
            let name = (raw["name"] as? String) ?? "explicit[\(idx)]"
            let text = try XCTUnwrap(raw["text"] as? String, "[\(name)] text")
            let got = AgentChoices.parse(text)
            guard let expected = raw["expected"] as? [String: Any] else {
                XCTAssertNil(got, "[\(name)] expected null, got \(String(describing: got))")
                continue
            }
            let rawItems = try XCTUnwrap(expected["items"] as? [[String: Any]], "[\(name)] expected.items")
            let items = try rawItems.map { item in
                AgentChoices.Item(number: try XCTUnwrap(int(item["number"]), "[\(name)] item.number"),
                                  label: try XCTUnwrap(item["label"] as? String, "[\(name)] item.label"))
            }
            let rawMode = try XCTUnwrap(expected["mode"] as? String, "[\(name)] expected.mode")
            let mode = try XCTUnwrap(AgentChoices.Mode(rawValue: rawMode), "[\(name)] mode \(rawMode)")
            let parsed = try XCTUnwrap(got, "[\(name)] expected choices, got nil")
            XCTAssertEqual(parsed.items, items, "[\(name)] items")
            XCTAssertEqual(parsed.recommended, int(expected["recommended"]), "[\(name)] recommended")
            let recommendedNumbers = try XCTUnwrap(ints(expected["recommendedNumbers"]), "[\(name)] expected.recommendedNumbers")
            XCTAssertEqual(parsed.recommendedNumbers, recommendedNumbers, "[\(name)] recommendedNumbers")
            XCTAssertEqual(parsed.mode, mode, "[\(name)] mode")
            XCTAssertTrue(parsed.explicit, "[\(name)] explicit")
        }
    }

    /// §6(#671 PR D): 머리줄 없는 끝 목록은 단서어가 있어도 카드가 아니다. 명시 블록 결과는 언제나 explicit.
    func testOnlyExplicitBlocksParse() {
        XCTAssertNil(AgentChoices.parse("다음 단계\n1. 병합\n2. 보류\n3. 롤백"))
        XCTAssertNil(AgentChoices.parse("어떻게 할까요? 권장: 2번\n1. 유지\n2. 롤백"))
        let parsed = AgentChoices.parse(choices)
        XCTAssertEqual(parsed?.mode, .many)
        XCTAssertEqual(parsed?.explicit, true)
    }

    func testReplyVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["reply"] as? [[String: Any]], "fixture must have a reply array")
        XCTAssertFalse(vectors.isEmpty)
        for (idx, raw) in vectors.enumerated() {
            let text = try XCTUnwrap(raw["text"] as? String, "reply[\(idx)] text")
            let count = try XCTUnwrap(int(raw["count"]), "reply[\(idx)] count")
            // #624: expected = 번호 배열(오름차순·중복 없음) 또는 null.
            XCTAssertEqual(AgentChoices.reply(text, count: count), ints(raw["expected"]), "reply[\(idx)] \(text.debugDescription)")
        }
    }

    func testComposeVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["compose"] as? [[String: Any]], "fixture must have a compose array")
        XCTAssertFalse(vectors.isEmpty)
        for (idx, raw) in vectors.enumerated() {
            let numbers = try XCTUnwrap(ints(raw["numbers"]), "compose[\(idx)] numbers")
            let labels = try XCTUnwrap(raw["labels"] as? [String], "compose[\(idx)] labels")
            let expected = try XCTUnwrap(raw["expected"] as? String, "compose[\(idx)] expected")
            XCTAssertEqual(AgentChoices.compose(numbers, labels: labels), expected, "compose[\(idx)] \(numbers)")
            // 보낸 글은 답 판정 B 로 다시 같은 번호 집합이 된다(answered 왕복).
            XCTAssertEqual(AgentChoices.reply(expected, count: labels.count), Array(Set(numbers)).sorted(), "compose[\(idx)] round-trip")
        }
    }

    /// #671 PR B(규격 §5.1): 공유 벡터 `toggle` — many 는 켜고 끄기, one 은 바꿔 고르기(웹 `choiceToggle` 과 같은 답).
    func testToggleVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["toggle"] as? [[String: Any]], "fixture must have a toggle array")
        XCTAssertGreaterThanOrEqual(vectors.count, 8, "toggle vectors loaded")
        for (idx, raw) in vectors.enumerated() {
            let rawMode = try XCTUnwrap(raw["mode"] as? String, "toggle[\(idx)] mode")
            let mode = try XCTUnwrap(AgentChoices.Mode(rawValue: rawMode), "toggle[\(idx)] mode \(rawMode)")
            let selected = try XCTUnwrap(ints(raw["selected"]), "toggle[\(idx)] selected")
            let number = try XCTUnwrap(int(raw["number"]), "toggle[\(idx)] number")
            let expected = try XCTUnwrap(ints(raw["expected"]), "toggle[\(idx)] expected")
            XCTAssertEqual(AgentChoices.toggle(selected: selected, number: number, mode: mode), expected,
                           "toggle[\(idx)] \(rawMode) \(selected) + \(number)")
        }
    }

    /// #671 PR B(규격 §5.1): 공유 벡터 `answer` — parse(text) 뒤 answer(choices, reply). one 에 번호 둘 이상 → nil.
    func testAnswerVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["answer"] as? [[String: Any]], "fixture must have an answer array")
        XCTAssertGreaterThanOrEqual(vectors.count, 8, "answer vectors loaded")
        for (idx, raw) in vectors.enumerated() {
            let name = (raw["name"] as? String) ?? "answer[\(idx)]"
            let text = try XCTUnwrap(raw["text"] as? String, "[\(name)] text")
            let reply = try XCTUnwrap(raw["reply"] as? String, "[\(name)] reply")
            let parsed = try XCTUnwrap(AgentChoices.parse(text), "[\(name)] text must parse")
            XCTAssertEqual(AgentChoices.answer(parsed, reply), ints(raw["expected"]), "[\(name)] \(reply.debugDescription)")
        }
    }

    /// #671 PR B: `one`(「하나만」) 선택지 뒤 내 답이 번호 둘 이상이면 closed, 하나면 answered.
    func testOneModeMultiNumberReplyCloses() {
        let one = "**[답변 필요]** 하나만 선택\n1. A\n2. B\n3. C"
        XCTAssertEqual(AgentChoices.parse(one)?.mode, .one)
        XCTAssertEqual(AgentChoices.states([rec(1, bot, one), rec(2, me, "1, 2")], roster: roster, myDevice: me)[1], .closed)
        XCTAssertEqual(AgentChoices.states([rec(1, bot, one), rec(2, me, "1. A\n2. B")], roster: roster, myDevice: me)[1], .closed)
        XCTAssertEqual(AgentChoices.states([rec(1, bot, one), rec(2, me, "2")], roster: roster, myDevice: me)[1], .answered([2]))
        XCTAssertEqual(AgentChoices.cards([rec(1, bot, one), rec(2, me, "2. B")], roster: roster, myDevice: me)[1]?.state, .answered([2]))
    }

    // MARK: - timeline state

    let roster = AgentRoster(setting: "bot")
    let me: DeviceID = "owner-iphone-27a879"
    let myPC: DeviceID = "owner-pc"
    let other: DeviceID = "jungin-iphone-1b89e3"
    let bot: DeviceID = "bot-gongmyoung"
    let choices = "다음 단계\n**[답변 필요]** 여러 개 선택 가능\n1. 병합\n2. 보류\n3. 롤백"

    func rec(_ seq: Int64, _ device: DeviceID, _ body: String, kind: MessageRecord.Kind = .text) -> MessageRecord {
        MessageRecord(room: "family-acc", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: kind, body: body,
                      attachment: nil, receivedAt: Date(timeIntervalSince1970: 0), decryptedBy: .app)
    }

    func testLastAgentChoiceIsOpen() {
        let cards = AgentChoices.cards([rec(1, me, "어떻게 할까"), rec(2, bot, choices)], roster: roster, myDevice: me)
        XCTAssertEqual(cards[2]?.state, .open)
        XCTAssertEqual(cards[2]?.choices.items.map(\.label), ["병합", "보류", "롤백"])
        XCTAssertNil(cards[1])
    }

    func testMyNumberReplyAnswersIncludingOtherDeviceAndManualTyping() {
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, me, "2")], roster: roster, myDevice: me)[1], .answered([2]))
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, me, " 3번. ")], roster: roster, myDevice: me)[1], .answered([3]))
        // 같은 사람의 다른 기기(PC)에서 보낸 답도 내 답(MessageRecord.isMine).
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, myPC, "1")], roster: roster, myDevice: me)[1], .answered([1]))
        // 답 뒤에 에이전트가 이어 말해도 「바로 다음」이 내 답이면 answered.
        let after = [rec(1, bot, choices), rec(2, me, "1"), rec(3, bot, "병합하겠습니다.")]
        XCTAssertEqual(AgentChoices.states(after, roster: roster, myDevice: me)[1], .answered([1]))
    }

    /// #624 복수 선택: 카드가 보낸 `1. 병합\n3. 롤백` 이나 손으로 친 `3,1` · `1 → 2 → 3` 도 answered(번호 목록, 오름차순·중복 없음).
    func testMultiNumberReplyAnswers() {
        // 카드가 보내는 글 = 여러 줄 `N. 라벨`(답 판정 B).
        let parsed = AgentChoices.parse(choices)
        let sent = parsed?.composeReply([3, 1]) ?? ""
        XCTAssertEqual(sent, "1. 병합\n3. 롤백")
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, me, sent)], roster: roster, myDevice: me)[1], .answered([1, 3]))
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, me, parsed?.composeReply([2]) ?? "")], roster: roster, myDevice: me)[1],
                       .answered([2]))
        // 줄 형식은 모든 줄이 항목 줄이어야 한다 — 덧붙인 말이 있으면 closed.
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, me, sent + "\n그리고 빨리요")], roster: roster, myDevice: me)[1], .closed)
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, me, "3,1")], roster: roster, myDevice: me)[1], .answered([1, 3]))
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, me, "1 → 2 → 3")], roster: roster, myDevice: me)[1],
                       .answered([1, 2, 3]))
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, myPC, "2번, 2번")], roster: roster, myDevice: me)[1], .answered([2]))
        // 하나라도 범위 밖 · 끝이 구분자 · 다른 사람의 복수 답 → closed.
        for next in [rec(2, me, "1, 4"), rec(2, me, "1,"), rec(2, other, "1, 3")] {
            XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), next], roster: roster, myDevice: me)[1], .closed, next.body)
        }
    }

    func testOtherFollowUpsClose() {
        // 범위 밖 번호 · 일반 글 · 다른 사람의 답 · 에이전트의 다음 글 · 첨부 → closed.
        for next in [rec(2, me, "4"), rec(2, me, "병합해 줘"), rec(2, other, "1"), rec(2, bot, "더 할 말"),
                     rec(2, me, "photo.jpg", kind: .attachment)] {
            XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), next], roster: roster, myDevice: me)[1], .closed, next.body)
        }
        // 「바로 다음」만 본다 — 사이에 다른 글이 끼면 그 뒤 내 번호는 답이 아니다.
        let late = [rec(1, bot, choices), rec(2, other, "음"), rec(3, me, "1")]
        XCTAssertEqual(AgentChoices.states(late, roster: roster, myDevice: me)[1], .closed)
    }

    func testSystemRowsAreSkipped() {
        let records = [rec(1, bot, choices), rec(2, "relay", "멤버 추가", kind: .system), rec(3, me, "2")]
        XCTAssertEqual(AgentChoices.states(records, roster: roster, myDevice: me)[1], .answered([2]))
        let openAfterSystem = [rec(1, bot, choices), rec(2, "relay", "멤버 추가", kind: .system)]
        XCTAssertEqual(AgentChoices.states(openAfterSystem, roster: roster, myDevice: me)[1], .open)
    }

    func testOnlyAgentTextWithChoicesGetsACard() {
        // 사람이 쓴 같은 글은 카드가 아니다 · 선택지 없는 에이전트 글도 아니다.
        XCTAssertTrue(AgentChoices.cards([rec(1, other, choices)], roster: roster, myDevice: me).isEmpty)
        XCTAssertTrue(AgentChoices.cards([rec(1, bot, "설치 순서입니다.\n1. a\n2. b")], roster: roster, myDevice: me).isEmpty)
        // §6: 머리줄 없는 끝 질문 목록도 카드가 아니다(단서어 추측 없음).
        XCTAssertTrue(AgentChoices.cards([rec(1, bot, "어느 쪽?\n1. 가\n2. 나")], roster: roster, myDevice: me).isEmpty)
        // 앞선 선택지는 뒤 선택지가 와도 각자 판정한다.
        let records = [rec(1, bot, choices), rec(2, me, "1"), rec(3, bot, "**[답변 필요]** 하나만 선택\n1. 가\n2. 나")]
        let states = AgentChoices.states(records, roster: roster, myDevice: me)
        XCTAssertEqual(states[1], .answered([1]))
        XCTAssertEqual(states[3], .open)
    }

    /// §6.1(ccc-node#2700): 알림 전용 서비스 봇(플릿 알림)의 명시 블록도 카드 — 서비스 actor 로 넘겼을 때만.
    func testServiceBotExplicitBlockIsACardOnlyWhenListed() {
        let fleet: DeviceID = "fleet-bot"
        let alert = "#69pgri ⏰ 재통지 1/3 #6c9kzj (action) — 아래에서 고르거나 답하면 멈춥니다.\n\n[답변 필요] 하나만 선택\n1. ok 6c9kzj\n2. hold 6c9kzj"
        XCTAssertTrue(AgentChoices.cards([rec(1, fleet, alert)], roster: roster, myDevice: me).isEmpty, "not listed → no card")
        let cards = AgentChoices.cards([rec(1, fleet, alert)], roster: roster, myDevice: me, serviceActors: ["fleet"])
        XCTAssertEqual(cards[1]?.state, .open)
        XCTAssertEqual(cards[1]?.choices.mode, .one)
        XCTAssertEqual(cards[1]?.choices.items.map(\.label), ["ok 6c9kzj", "hold 6c9kzj"])
        let sent = cards[1]?.choices.composeReply([2]) ?? ""
        XCTAssertEqual(sent, "2. hold 6c9kzj")
        XCTAssertEqual(AgentChoices.states([rec(1, fleet, alert), rec(2, me, sent)], roster: roster, myDevice: me,
                                           serviceActors: ["fleet"])[1], .answered([2]))
        // 머리줄 없는 서비스 봇 목록은 카드가 아니다.
        XCTAssertTrue(AgentChoices.cards([rec(1, fleet, "알림\n1. 하나\n2. 둘")], roster: roster, myDevice: me,
                                         serviceActors: ["fleet"]).isEmpty)
    }

    func testEmptyDeviceNeverAnswers() {
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, me, "1")], roster: roster, myDevice: "")[1], .closed)
    }

    /// 받은 글은 신뢰하지 않는다 — 아주 긴 숫자열도 넘치지 않고 그냥 선택지가 아니다.
    func testLongDigitRunsDoNotOverflow() {
        let long = String(repeating: "9", count: 40)
        XCTAssertNil(AgentChoices.parse("선택?\n\(long). 가\n\(long). 나"))
        XCTAssertNil(AgentChoices.reply(long, count: 3))
        let parsed = AgentChoices.parse("권장: \(long)번\n**[답변 필요]**\n1. 가\n2. 나")
        XCTAssertNotNil(parsed)
        XCTAssertNil(parsed?.recommended)
        XCTAssertEqual(parsed?.recommendedNumbers, [])
    }

    /// §1.7(#876): 접두 `(권장)` 만 권장 — 부정 표현·다른 뜻·옛 접미·본문 `권장 N번` 은 알약을 받지 않는다.
    func testRecommendedIsPrefixOnly() {
        let parsed = AgentChoices.parse("권장: 2번\n**[답변 필요]** 여러 개 선택 가능\n1. **(권장)** 측정부터\n2. 그대로 작성 (권장하지 않음)\n3. 둘 다 추가(비권장)\n4. 재배포 (권장)")
        XCTAssertEqual(parsed?.recommended, 1)
        XCTAssertEqual(parsed?.recommendedNumbers, [1])
        XCTAssertEqual(parsed?.label(of: 1), "(권장) 측정부터")
        let none = AgentChoices.parse("**[답변 필요]** 하나만 선택\n1. 이슈 코멘트에서 권장한 안\n2. 보류")
        XCTAssertNil(none?.recommended)
        XCTAssertEqual(none?.recommendedNumbers, [])
    }

    /// §1.7: 접두 `N. (권장) …` 여러 항목은 모두 권장 — `recommended` 는 예전처럼 첫 항목 하나(하위 호환).
    func testSeveralPrefixRecommendations() {
        let parsed = AgentChoices.parse("**[답변 필요]** 여러 개 선택 가능\n1. (권장) PR #12 머지 승인\n2. (권장) 노드 재시작 승인\n3. 보류")
        XCTAssertEqual(parsed?.recommended, 1)
        XCTAssertEqual(parsed?.recommendedNumbers, [1, 2])
        XCTAssertEqual(parsed?.label(of: 1), "(권장) PR #12 머지 승인")
        // recommendedNumbers 를 주지 않은 옛 생성자는 recommended 하나(또는 빈 배열)로 채운다.
        XCTAssertEqual(AgentChoices(items: [], recommended: 2).recommendedNumbers, [2])
        XCTAssertEqual(AgentChoices(items: [], recommended: nil).recommendedNumbers, [])
    }

    func testLabelLookup() {
        let parsed = AgentChoices.parse(choices)
        XCTAssertEqual(parsed?.label(of: 2), "보류")
        XCTAssertNil(parsed?.label(of: 9))
    }

    // MARK: - #870 방 목록 「답변 필요」(규격 §7) — 공유 벡터 roomList(웹 roomAnswerNeeded 와 같은 답)

    /// 웹 벡터의 entry({kind, body, isAgent, isService, isMe}) → MessageRecord. 에이전트 = `bot`, 서비스 봇 = `fleet-bot`
    /// (serviceActors `fleet`), 내 글 = `me`, 그 밖 = `other`.
    private func roomListRecord(_ seq: Int64, _ raw: [String: Any]) throws -> MessageRecord {
        let device: DeviceID
        if raw["isMe"] as? Bool == true { device = me }
        else if raw["isAgent"] as? Bool == true { device = bot }
        else if raw["isService"] as? Bool == true { device = "fleet-bot" }
        else { device = other }
        let kind: MessageRecord.Kind
        switch raw["kind"] as? String {
        case "text": kind = .text
        case "attachment": kind = .attachment
        case "system": kind = .system
        default: throw fixtureError("unknown roomList entry kind \(String(describing: raw["kind"]))")
        }
        return rec(seq, device, (raw["body"] as? String) ?? "", kind: kind)
    }

    func testRoomListVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["roomList"] as? [[String: Any]], "fixture must have a roomList array")
        XCTAssertGreaterThanOrEqual(vectors.count, 12)
        for (idx, raw) in vectors.enumerated() {
            let name = (raw["name"] as? String) ?? "roomList[\(idx)]"
            let entries = try XCTUnwrap(raw["entries"] as? [[String: Any]], "[\(name)] entries")
            let records = try entries.enumerated().map { try roomListRecord(Int64($0.offset + 1), $0.element) }
            let got = AgentChoices.roomAnswer(records, roster: roster, myDevice: me, serviceActors: ["fleet"])
            guard let expected = raw["expected"] as? [String: Any] else {
                XCTAssertNil(got, "[\(name)] expected null, got \(String(describing: got))")
                continue
            }
            let mode = try XCTUnwrap(AgentChoices.Mode(rawValue: try XCTUnwrap(expected["mode"] as? String)), "[\(name)] mode")
            let want = AgentChoices.RoomAnswer(mode: mode,
                                               count: try XCTUnwrap(int(expected["count"]), "[\(name)] count"),
                                               number: try XCTUnwrap(int(expected["number"]), "[\(name)] number"),
                                               label: try XCTUnwrap(expected["label"] as? String, "[\(name)] label"))
            XCTAssertEqual(got, want, "[\(name)]")
        }
    }

    /// §7.1(#954): 직접 답변도 「답변 필요」 — 공유 벡터 roomListAsk(웹 roomAskNeeded 와 같은 답). entry 매핑은 roomList 와 같다
    /// (시스템 줄 entry 도 `.system` 기록으로 넣는다 — iOS 타임라인에는 시스템 줄이 있다).
    func testRoomListAskVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["roomListAsk"] as? [[String: Any]], "fixture must have a roomListAsk array")
        XCTAssertGreaterThanOrEqual(vectors.count, 18)
        for (idx, raw) in vectors.enumerated() {
            let name = (raw["name"] as? String) ?? "roomListAsk[\(idx)]"
            let entries = try XCTUnwrap(raw["entries"] as? [[String: Any]], "[\(name)] entries")
            let records = try entries.enumerated().map { try roomListRecord(Int64($0.offset + 1), $0.element) }
            let got = AgentChoices.roomAsk(records, roster: roster, myDevice: me, serviceActors: ["fleet"])
            guard let expected = raw["expected"] as? [String: Any] else {
                XCTAssertNil(got, "[\(name)] expected null, got \(String(describing: got))")
                continue
            }
            let ask = try XCTUnwrap(expected["ask"] as? String, "[\(name)] ask")
            XCTAssertEqual(got, ask, "[\(name)]")
        }
    }

    func testRoomAskIgnoresUndecryptableTailAndUnlistedServiceBot() {
        let ask = "**[직접 답변]** 서버 주소는?"
        XCTAssertEqual(AgentChoices.roomAsk([rec(1, bot, ask), rec(2, other, "", kind: .undecryptable)], roster: roster, myDevice: me),
                       "서버 주소는?")
        // 서비스 봇은 serviceActors 로 넘겼을 때만.
        XCTAssertNil(AgentChoices.roomAsk([rec(1, "fleet-bot", ask)], roster: roster, myDevice: me))
        XCTAssertNil(AgentChoices.roomAsk([], roster: roster, myDevice: me))
    }

    // MARK: - 리디자인 4차 1b 「내 차례」(#954 조각 ④) — 웹 tests/my-turn.test.mjs 의 openTurn 표와 같은 답

    let turnCard = "고르세요\n\n**[답변 필요]** 하나만 선택\n1. 앱 먼저\n2. (권장) 웹부터 구현"
    let turnAsk = "정리했습니다.\n\n**[직접 답변]** 정부24 신청내역의 처리 상태를 알려 주세요."

    func testOpenTurnChoiceUsesFirstRecommended() {
        XCTAssertEqual(AgentChoices.openTurn([rec(1, bot, turnCard)], roster: roster, myDevice: me),
                       .choice(seq: 1, answer: AgentChoices.RoomAnswer(mode: .one, count: 2, number: 2, label: "(권장) 웹부터 구현")))
    }

    func testOpenTurnAskIsTheFirstQuestionLine() {
        XCTAssertEqual(AgentChoices.openTurn([rec(1, bot, turnAsk)], roster: roster, myDevice: me),
                       .ask(seq: 1, question: "정부24 신청내역의 처리 상태를 알려 주세요."))
    }

    /// §7.1: 카드와 직접 답변이 함께 있으면 카드가 앞선다.
    func testOpenTurnCardBeatsAsk() {
        let turn = AgentChoices.openTurn([rec(1, bot, "\(turnAsk)\n\n\(turnCard)")], roster: roster, myDevice: me)
        guard case .choice? = turn else { return XCTFail("expected a choice turn, got \(String(describing: turn))") }
    }

    /// 답했거나(다음 글이 있음) 사람 글 · 내 글 · 빈 목록이면 nil.
    func testOpenTurnNilWhenAnsweredHumanMineOrEmpty() {
        XCTAssertNil(AgentChoices.openTurn([rec(1, bot, turnCard), rec(2, me, "2")], roster: roster, myDevice: me))
        XCTAssertNil(AgentChoices.openTurn([rec(1, bot, turnAsk), rec(2, me, "처리 중이에요")], roster: roster, myDevice: me))
        XCTAssertNil(AgentChoices.openTurn([rec(1, other, turnAsk)], roster: roster, myDevice: me))
        XCTAssertNil(AgentChoices.openTurn([rec(1, me, turnAsk)], roster: roster, myDevice: me))
        XCTAssertNil(AgentChoices.openTurn([], roster: roster, myDevice: me))
    }

    /// 시스템 줄은 건너뛰고 마지막 저장 글의 seq 를 준다.
    func testOpenTurnSkipsSystemRowsAndKeepsTheLastStoredSeq() {
        let turn = AgentChoices.openTurn([rec(1, bot, turnAsk), rec(2, "relay", "입장", kind: .system)], roster: roster, myDevice: me)
        XCTAssertEqual(turn?.seq, 1)
        // 서비스 봇(플릿 알림)은 serviceActors 로 넘겼을 때만.
        let alert = "#69pgri ⏰ 재통지\n\n[답변 필요] 하나만 선택\n1. ok 6c9kzj\n2. hold 6c9kzj"
        XCTAssertNil(AgentChoices.openTurn([rec(1, "fleet-bot", alert)], roster: roster, myDevice: me))
        XCTAssertEqual(AgentChoices.openTurn([rec(1, "fleet-bot", alert)], roster: roster, myDevice: me, serviceActors: ["fleet"])?.seq, 1)
    }

    func testRoomAnswerIgnoresUndecryptableTail() {
        // 복호화 실패 줄은 「저장된 메시지」가 아니다(§2) — 그 뒤에 와도 카드는 열린 채다.
        let records = [rec(1, bot, choices), rec(2, other, "", kind: .undecryptable)]
        XCTAssertEqual(AgentChoices.roomAnswer(records, roster: roster, myDevice: me),
                       AgentChoices.RoomAnswer(mode: .many, count: 3, number: 1, label: "병합"))
        XCTAssertNil(AgentChoices.roomAnswer([], roster: roster, myDevice: me))
    }
}
