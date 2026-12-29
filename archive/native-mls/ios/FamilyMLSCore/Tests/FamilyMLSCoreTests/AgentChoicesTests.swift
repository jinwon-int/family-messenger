import XCTest
@testable import FamilyMLSCore

/// agent-choices(#620 · v2 #671 · §6 명시 블록만 · §9 답할 때까지 열림 #1009): 공유 벡터(웹·안드로이드와 같은 답) + 타임라인 상태.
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

    /// #671 PR B · #1009(§9.1): `one`(「하나만」) 선택지 뒤 내 글이 번호 둘 이상이면 답이 아니다 — 카드는 열린 채 남는다. 하나면 answered.
    /// 시작 시점(§9.5) 전의 질문은 옛 §2 대로 closed.
    func testOneModeMultiNumberReplyIsNotAnAnswer() {
        let one = "**[답변 필요]** 하나만 선택\n1. A\n2. B\n3. C"
        XCTAssertEqual(AgentChoices.parse(one)?.mode, .one)
        XCTAssertEqual(AgentChoices.states([rec(1, bot, one), rec(2, me, "1, 2")], roster: roster, myDevice: me)[1], .open)
        XCTAssertEqual(AgentChoices.states([rec(1, bot, one), rec(2, me, "1. A\n2. B")], roster: roster, myDevice: me)[1], .open)
        XCTAssertEqual(AgentChoices.states([rec(1, bot, one), rec(2, me, "2")], roster: roster, myDevice: me)[1], .answered([2]))
        XCTAssertEqual(AgentChoices.cards([rec(1, bot, one), rec(2, me, "2. B")], roster: roster, myDevice: me)[1]?.state, .answered([2]))
        // 번호 둘을 보낸 뒤 하나를 다시 보내면 그 글이 답이다.
        let retried = AgentChoices.cards([rec(1, bot, one), rec(2, me, "1, 2"), rec(3, me, "3")], roster: roster, myDevice: me)[1]
        XCTAssertEqual(retried?.state, .answered([3]))
        XCTAssertEqual(retried?.by, 3)
        XCTAssertEqual(AgentChoices.states([rec(1, bot, one, at: legacy), rec(2, me, "1, 2")], roster: roster, myDevice: me)[1], .closed)
    }

    // MARK: - timeline state

    let roster = AgentRoster(setting: "bot")
    let me: DeviceID = "owner-iphone-27a879"
    let myPC: DeviceID = "owner-pc"
    let other: DeviceID = "jungin-iphone-1b89e3"
    let bot: DeviceID = "bot-gongmyoung"
    let choices = "다음 단계\n**[답변 필요]** 여러 개 선택 가능\n1. 병합\n2. 보류\n3. 롤백"

    /// 시작 시점(§9.5) 전의 시각 — 이 시각의 질문 글은 옛 §2·§7·§7.1 로 판정한다.
    var legacy: Date { AgentChoices.stickySince.addingTimeInterval(-60) }

    /// `at` 을 주지 않으면 시작 시점 뒤의 시각(새 규칙 §9, seq 만큼 초를 더해 차례대로) — 손으로 쓴 사례의 기본값.
    func rec(_ seq: Int64, _ device: DeviceID, _ body: String, kind: MessageRecord.Kind = .text, at: Date? = nil) -> MessageRecord {
        MessageRecord(room: "family-acc", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: kind, body: body,
                      attachment: nil, receivedAt: at ?? AgentChoices.stickySince.addingTimeInterval(TimeInterval(seq)),
                      decryptedBy: .app)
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
        // 답 뒤에 에이전트가 이어 말해도 answered 그대로다.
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
        // 줄 형식은 모든 줄이 항목 줄이어야 한다 — 덧붙인 말이 있으면 답이 아니다(§9.1: 카드는 열린 채, 옛 §2: closed).
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, me, sent + "\n그리고 빨리요")], roster: roster, myDevice: me)[1], .open)
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices, at: legacy), rec(2, me, sent + "\n그리고 빨리요")], roster: roster, myDevice: me)[1],
                       .closed)
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, me, "3,1")], roster: roster, myDevice: me)[1], .answered([1, 3]))
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, me, "1 → 2 → 3")], roster: roster, myDevice: me)[1],
                       .answered([1, 2, 3]))
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, myPC, "2번, 2번")], roster: roster, myDevice: me)[1], .answered([2]))
        // 하나라도 범위 밖 · 끝이 구분자 · 다른 사람의 복수 답 → 답이 아니다(§9.1: 열린 채, 옛 §2: closed).
        for next in [rec(2, me, "1, 4"), rec(2, me, "1,"), rec(2, other, "1, 3")] {
            XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), next], roster: roster, myDevice: me)[1], .open, next.body)
            XCTAssertEqual(AgentChoices.states([rec(1, bot, choices, at: legacy), next], roster: roster, myDevice: me)[1], .closed, next.body)
        }
    }

    /// #1009(§9.1): 답이 아닌 뒤 글은 카드를 닫지 않는다 — 답할 때까지 열려 있다.
    func testOtherFollowUpsKeepTheCardOpen() {
        // 범위 밖 번호 · 일반 글 · 다른 사람의 답 · 에이전트의 다음 글 · 내 첨부 → 건너뛴다(open).
        for next in [rec(2, me, "4"), rec(2, me, "병합해 줘"), rec(2, other, "1"), rec(2, bot, "더 할 말"),
                     rec(2, me, "photo.jpg", kind: .attachment)] {
            XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), next], roster: roster, myDevice: me)[1], .open, next.body)
        }
        // 답은 바로 다음 글이 아니어도 된다 — 사이에 다른 글이 끼어도 그 뒤 내 번호가 답이고, `by` 는 그 글이다.
        let late = [rec(1, bot, choices), rec(2, other, "음"), rec(3, bot, "한 줄 더"), rec(4, me, "1")]
        let card = AgentChoices.cards(late, roster: roster, myDevice: me)[1]
        XCTAssertEqual(card?.state, .answered([1]))
        XCTAssertEqual(card?.by, 4)
        XCTAssertNil(AgentChoices.cards([rec(1, bot, choices), rec(2, other, "음")], roster: roster, myDevice: me)[1]?.by)
    }

    /// §9.5: 시작 시점 전의 질문은 옛 §2 — 뒤에 저장된 글이 하나라도 오면 닫히고, 「바로 다음」 내 답만 answered 다.
    func testLegacyQuestionKeepsTheOldRule() {
        for next in [rec(2, me, "4"), rec(2, me, "병합해 줘"), rec(2, other, "1"), rec(2, bot, "더 할 말"),
                     rec(2, me, "photo.jpg", kind: .attachment), rec(2, me, "답변 안 함")] {
            XCTAssertEqual(AgentChoices.states([rec(1, bot, choices, at: legacy), next], roster: roster, myDevice: me)[1], .closed, next.body)
        }
        // 「바로 다음」만 본다 — 사이에 다른 글이 끼면 그 뒤 내 번호는 답이 아니다.
        let late = [rec(1, bot, choices, at: legacy), rec(2, other, "음"), rec(3, me, "1")]
        XCTAssertEqual(AgentChoices.states(late, roster: roster, myDevice: me)[1], .closed)
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices, at: legacy)], roster: roster, myDevice: me)[1], .open)
        let answered = AgentChoices.cards([rec(1, bot, choices, at: legacy), rec(2, me, "2")], roster: roster, myDevice: me)[1]
        XCTAssertEqual(answered?.state, .answered([2]))
        XCTAssertEqual(answered?.by, 2)
        // 경계: 시작 시점 바로 그 시각은 새 규칙이다.
        let boundary = [rec(1, bot, choices, at: AgentChoices.stickySince), rec(2, bot, "더 할 말")]
        XCTAssertEqual(AgentChoices.states(boundary, roster: roster, myDevice: me)[1], .open)
    }

    /// §9.5: 시각을 모르는 글(저장된 시각 0)은 새 규칙으로 본다.
    func testUnknownTimestampUsesTheNewRule() {
        let unknown = Date(timeIntervalSince1970: 0)
        let records = [rec(1, bot, choices, at: unknown), rec(2, bot, "더 할 말", at: unknown)]
        XCTAssertEqual(AgentChoices.states(records, roster: roster, myDevice: me)[1], .open)
        XCTAssertEqual(AgentChoices.roomAnswer(records, roster: roster, myDevice: me)?.label, "병합")
    }

    /// #1009(§9.2): 내 「답변 안 함」이 카드를 닫는다 — 답과 「답변 안 함」 가운데 먼저 온 것이 이긴다. 남의 같은 글은 닫지 않는다.
    func testDismissClosesTheCard() {
        XCTAssertEqual(AgentChoices.dismissText, "답변 안 함")
        XCTAssertTrue(AgentChoices.isDismiss(AgentChoices.dismissText))
        let dismissed = AgentChoices.cards([rec(1, bot, choices), rec(2, bot, "한 줄 더"), rec(3, myPC, AgentChoices.dismissText)],
                                           roster: roster, myDevice: me)[1]
        XCTAssertEqual(dismissed?.state, .dismissed)
        XCTAssertEqual(dismissed?.by, 3)
        let first = [rec(1, bot, choices), rec(2, me, "답변 안 함"), rec(3, me, "1")]
        XCTAssertEqual(AgentChoices.states(first, roster: roster, myDevice: me)[1], .dismissed)
        let second = [rec(1, bot, choices), rec(2, me, "3"), rec(3, me, "답변 안 함")]
        XCTAssertEqual(AgentChoices.states(second, roster: roster, myDevice: me)[1], .answered([3]))
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, other, "답변 안 함")], roster: roster, myDevice: me)[1], .open)
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, me, "답변 안 함 — 나중에")], roster: roster, myDevice: me)[1], .open)
        // 방 목록·도크에서도 사라진다.
        XCTAssertNil(AgentChoices.openTurn(first, roster: roster, myDevice: me))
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
        // 새 질문이 오기 전에 답한 앞선 선택지는 answered 그대로, 뒤 선택지는 따로 판정한다.
        let newer = "**[답변 필요]** 하나만 선택\n1. 가\n2. 나"
        let records = [rec(1, bot, choices), rec(2, me, "1"), rec(3, bot, newer)]
        let states = AgentChoices.states(records, roster: roster, myDevice: me)
        XCTAssertEqual(states[1], .answered([1]))
        XCTAssertEqual(states[3], .open)
    }

    /// #1009(§9.1): 새 질문(카드든 직접 답변이든)이 앞 질문을 대신한다 — 열린 카드는 방당 많아야 하나.
    func testNewerQuestionReplacesTheOlderCard() {
        let newer = "**[답변 필요]** 하나만 선택\n1. 가\n2. 나"
        let replaced = AgentChoices.states([rec(1, bot, choices), rec(2, bot, "중간 보고"), rec(3, bot, newer), rec(4, me, "1")],
                                           roster: roster, myDevice: me)
        XCTAssertEqual(replaced[1], .closed)            // 뒤의 `1` 은 새 카드의 답이다
        XCTAssertEqual(replaced[3], .answered([1]))
        let byAsk = [rec(1, bot, choices), rec(2, bot, "**[직접 답변]** 서버 주소는?")]
        XCTAssertEqual(AgentChoices.states(byAsk, roster: roster, myDevice: me)[1], .closed)
        // 내 글·남의 글의 머리줄·표시 줄은 질문이 아니다.
        for next in [rec(2, me, newer), rec(2, other, "**[직접 답변]** 저녁 뭐 먹어요?")] {
            XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), next], roster: roster, myDevice: me)[1], .open, next.body)
        }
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

    /// 빈 기기 ID 는 아무것도 내 글이 아니다 — 답으로 세지 않는다(§9.1: 카드는 열린 채, 옛 §2: closed).
    func testEmptyDeviceNeverAnswers() {
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices), rec(2, me, "1")], roster: roster, myDevice: "")[1], .open)
        XCTAssertEqual(AgentChoices.states([rec(1, bot, choices, at: legacy), rec(2, me, "1")], roster: roster, myDevice: "")[1], .closed)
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

    // MARK: - #1009 「답변 안 함」 · 답할 때까지 열림(규격 §9) — 공유 벡터 dismiss · stickySince · stickyState

    /// §9.2 보낼 글: 공유 벡터 `dismissCompose`(웹 `composeDismiss` 와 같은 글) — 보낸 글은 다시 「답변 안 함」으로 판정된다(왕복).
    func testDismissComposeVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["dismissCompose"] as? [[String: Any]], "fixture must have a dismissCompose array")
        XCTAssertGreaterThanOrEqual(vectors.count, 6)
        var kinds: Set<String> = []
        for (idx, raw) in vectors.enumerated() {
            let name = raw["name"] as? String ?? "#\(idx)"
            let expected = try XCTUnwrap(raw["expected"] as? String, "dismissCompose[\(idx)] expected")
            let sent: String
            if let question = raw["question"] as? [String: Any] {
                let kind = try XCTUnwrap(question["kind"] as? String, "[\(name)] kind")
                kinds.insert(kind)
                if kind == "choice" {
                    let mode: AgentChoices.Mode = (question["mode"] as? String) == "many" ? .many : .one
                    let count = try XCTUnwrap((question["count"] as? NSNumber)?.intValue, "[\(name)] count")
                    sent = AgentChoices.composeDismiss(mode: mode, count: count)
                } else {
                    sent = AgentChoices.composeDismiss(ask: try XCTUnwrap(question["ask"] as? String, "[\(name)] ask"))
                }
            } else {
                kinds.insert("none")
                sent = AgentChoices.dismissText   // 질문을 모르면 한 줄만
            }
            XCTAssertEqual(sent, expected, "[\(name)]")
            XCTAssertTrue(AgentChoices.isDismiss(sent), "[\(name)] round trip")
        }
        XCTAssertEqual(kinds, ["choice", "ask", "none"])
    }

    /// §9.2: 선택 카드의 인용 줄에는 선택지 라벨이 실리지 않는다 — 승인 문구가 내 글에 들어가지 않게. 인용 꼴이 카드를 dismissed 로 닫는다.
    func testDismissQuoteCarriesNoOptionLabel() throws {
        let body = "**[답변 필요]** 하나만 선택\n1. (권장) #39 relay 머지\n2. 보류"
        let choices = try XCTUnwrap(AgentChoices.parse(body))
        let sent = choices.composeDismiss()
        XCTAssertEqual(sent, "> [답변 필요] 하나만 선택 · 2개\n답변 안 함")
        for item in choices.items { XCTAssertFalse(sent.contains(item.label), item.label) }
        XCTAssertNil(AgentChoices.answer(choices, sent))
        XCTAssertTrue(AgentChoices.isDismiss(sent))
    }

    /// §9.2: 공유 벡터 `dismiss`(웹 `isDismissReply` 와 같은 답).
    func testDismissVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["dismiss"] as? [[String: Any]], "fixture must have a dismiss array")
        XCTAssertGreaterThanOrEqual(vectors.count, 18)
        var seen: Set<Bool> = []
        for (idx, raw) in vectors.enumerated() {
            let text = try XCTUnwrap(raw["text"] as? String, "dismiss[\(idx)] text")
            let expected = try XCTUnwrap(raw["expected"] as? Bool, "dismiss[\(idx)] expected")
            XCTAssertEqual(AgentChoices.isDismiss(text), expected, "dismiss[\(idx)] \(text.debugDescription)")
            seen.insert(expected)
        }
        XCTAssertEqual(seen, [true, false])
    }

    /// §9.5: 시작 시점 = 공유 벡터 `stickySince`(ms). `Date` 판(초)과 같은 순간이어야 한다 — 2026-12-10 00:00 KST.
    func testStickySinceMatchesTheVector() throws {
        let root = try loadRoot()
        let since = try XCTUnwrap((root["stickySince"] as? NSNumber)?.int64Value, "fixture must have stickySince")
        XCTAssertEqual(AgentChoices.stickySinceMs, since)
        XCTAssertEqual(AgentChoices.stickySince, Date(timeIntervalSince1970: TimeInterval(since) / 1000))
        var kst = Calendar(identifier: .gregorian)
        kst.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 9 * 3600))
        let parts = kst.dateComponents([.year, .month, .day, .hour, .minute, .second], from: AgentChoices.stickySince)
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second], [2026, 12, 10, 0, 0, 0])
    }

    /// #1110: 글 시각 — 공유 벡터 `messageTime`(웹 `messageTimeMs` · Android `MessageSchema.messageTimeMs` 와 같은 답).
    /// 저장된 `receivedAt` 이 이 값이고 §9.5 · §10 시작 시점 판정이 그것을 본다.
    func testMessageTimeVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["messageTime"] as? [[String: Any]], "fixture must have a messageTime array")
        XCTAssertGreaterThanOrEqual(vectors.count, 5)
        for (idx, raw) in vectors.enumerated() {
            let name = (raw["name"] as? String) ?? "messageTime[\(idx)]"
            let createdAt = (raw["createdAt"] as? NSNumber)?.int64Value ?? 0
            let receivedMs = try XCTUnwrap((raw["receivedAtMs"] as? NSNumber)?.int64Value, name)
            let expectedMs = try XCTUnwrap((raw["expectedMs"] as? NSNumber)?.int64Value, name)
            let got = RoomSyncEngine.messageTime(createdAt: createdAt, fallback: Date(timeIntervalSince1970: TimeInterval(receivedMs) / 1000))
            XCTAssertEqual(Int64((got.timeIntervalSince1970 * 1000).rounded()), expectedMs, name)
        }
    }

    /// 웹 벡터의 entry({kind, body, isAgent, isService, isMe, ts?}) → MessageRecord. 에이전트 = `bot`, 서비스 봇 = `fleet-bot`
    /// (serviceActors `fleet`), 내 글 = `me`, 그 밖 = `other`. `ts`(Unix ms) → `receivedAt`(초) — 없으면 시각을 모르는 글(0)이고
    /// 새 규칙으로 본다(§9.5).
    private func vectorRecord(_ seq: Int64, _ raw: [String: Any]) throws -> MessageRecord {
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
        default: throw fixtureError("unknown vector entry kind \(String(describing: raw["kind"]))")
        }
        let millis = (raw["ts"] as? NSNumber)?.doubleValue
        return rec(seq, device, (raw["body"] as? String) ?? "", kind: kind,
                   at: Date(timeIntervalSince1970: millis.map { $0 / 1000 } ?? 0))
    }

    /// §9.1: 공유 벡터 `stickyState`(웹 `choiceState` 와 같은 답) — `{state, numbers?, by?}` 를 비교한다. `null` = 카드 없음 또는 closed.
    /// `by` 는 답(또는 「답변 안 함」)으로 판정한 글의 entries 색인이다 — 기록 seq 는 색인 + 1 로 넣는다. `ts` 가 든 사례는 시작 시점(§9.5) 앞뒤를 가른다.
    func testStickyStateVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["stickyState"] as? [[String: Any]], "fixture must have a stickyState array")
        XCTAssertGreaterThanOrEqual(vectors.count, 35)
        var seen: Set<String> = []
        var timed = 0
        for (idx, raw) in vectors.enumerated() {
            let name = (raw["name"] as? String) ?? "stickyState[\(idx)]"
            let entries = try XCTUnwrap(raw["entries"] as? [[String: Any]], "[\(name)] entries")
            let index = try XCTUnwrap(int(raw["index"]), "[\(name)] index")
            if entries.contains(where: { $0["ts"] != nil }) { timed += 1 }
            let records = try entries.enumerated().map { try vectorRecord(Int64($0.offset + 1), $0.element) }
            let card = AgentChoices.cards(records, roster: roster, myDevice: me, serviceActors: ["fleet"])[Int64(index + 1)]
            guard let expected = raw["expected"] as? [String: Any] else {
                if let card {
                    XCTAssertEqual(card.state, .closed, "[\(name)] expected null")
                    XCTAssertNil(card.by, "[\(name)] closed has no by")
                }
                seen.insert("null")
                continue
            }
            let state = try XCTUnwrap(expected["state"] as? String, "[\(name)] expected.state")
            let got = try XCTUnwrap(card, "[\(name)] expected \(state), got no card")
            switch state {
            case "open":
                XCTAssertEqual(got.state, .open, "[\(name)]")
            case "answered":
                let numbers = try XCTUnwrap(ints(expected["numbers"]), "[\(name)] expected.numbers")
                XCTAssertEqual(got.state, .answered(numbers), "[\(name)]")
            case "dismissed":
                XCTAssertEqual(got.state, .dismissed, "[\(name)]")
            default:
                XCTFail("[\(name)] unknown expected.state \(state)")
            }
            XCTAssertEqual(got.by.map { Int($0) - 1 }, int(expected["by"]), "[\(name)] by")
            seen.insert(state)
        }
        XCTAssertEqual(seen, ["open", "answered", "dismissed", "null"])
        XCTAssertGreaterThanOrEqual(timed, 7, "ts 사례(시작 시점 앞뒤)가 실렸다")
    }

    // MARK: - #870 방 목록 「답변 필요」(규격 §7 · §9.4) — 공유 벡터 stickyRoomList(웹 roomAnswerNeeded 와 같은 답)
    // 옛 묶음 roomList · roomListAsk 는 옛 규칙(§2 — 뒤에 글이 오면 닫힘)을 담고 있어 더 돌리지 않는다(#1009, §9.6).

    func testStickyRoomListVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["stickyRoomList"] as? [[String: Any]], "fixture must have a stickyRoomList array")
        XCTAssertGreaterThanOrEqual(vectors.count, 20)
        for (idx, raw) in vectors.enumerated() {
            let name = (raw["name"] as? String) ?? "stickyRoomList[\(idx)]"
            let entries = try XCTUnwrap(raw["entries"] as? [[String: Any]], "[\(name)] entries")
            let records = try entries.enumerated().map { try vectorRecord(Int64($0.offset + 1), $0.element) }
            let got = AgentChoices.roomAnswer(records, roster: roster, myDevice: me, serviceActors: ["fleet"])
            let turn = AgentChoices.openTurn(records, roster: roster, myDevice: me, serviceActors: ["fleet"])
            guard let expected = raw["expected"] as? [String: Any] else {
                XCTAssertNil(got, "[\(name)] expected null, got \(String(describing: got))")
                if case .choice? = turn { XCTFail("[\(name)] openTurn must not be a choice turn") }
                continue
            }
            let mode = try XCTUnwrap(AgentChoices.Mode(rawValue: try XCTUnwrap(expected["mode"] as? String)), "[\(name)] mode")
            let want = AgentChoices.RoomAnswer(mode: mode,
                                               count: try XCTUnwrap(int(expected["count"]), "[\(name)] count"),
                                               number: try XCTUnwrap(int(expected["number"]), "[\(name)] number"),
                                               label: try XCTUnwrap(expected["label"] as? String, "[\(name)] label"))
            XCTAssertEqual(got, want, "[\(name)]")
            // 「내 차례」(도크 · 단축키 대상)도 같은 답이고, 그 seq 는 열린 카드의 질문 글이다(§9.4 — 마지막 글이 아닐 수 있다).
            guard case .choice(let seq, let answer)? = turn else { XCTFail("[\(name)] expected a choice turn, got \(String(describing: turn))"); continue }
            XCTAssertEqual(answer, want, "[\(name)] openTurn")
            XCTAssertEqual(AgentChoices.cards(records, roster: roster, myDevice: me, serviceActors: ["fleet"])[seq]?.state, .open,
                           "[\(name)] openTurn.seq is the open card")
        }
    }

    /// §7.1(#954) · §9.3: 직접 답변도 「답변 필요」 — 공유 벡터 stickyRoomListAsk(웹 roomAskNeeded 와 같은 답). entry 매핑은 stickyRoomList 와 같다
    /// (시스템 줄 entry 도 `.system` 기록으로 넣는다 — iOS 타임라인에는 시스템 줄이 있다).
    func testStickyRoomListAskVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["stickyRoomListAsk"] as? [[String: Any]], "fixture must have a stickyRoomListAsk array")
        XCTAssertGreaterThanOrEqual(vectors.count, 15)
        for (idx, raw) in vectors.enumerated() {
            let name = (raw["name"] as? String) ?? "stickyRoomListAsk[\(idx)]"
            let entries = try XCTUnwrap(raw["entries"] as? [[String: Any]], "[\(name)] entries")
            let records = try entries.enumerated().map { try vectorRecord(Int64($0.offset + 1), $0.element) }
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

    /// 답했거나(카드 = 내 번호, 직접 답변 = 내 글 아무거나) 사람 글 · 내 글 · 빈 목록이면 nil.
    func testOpenTurnNilWhenAnsweredHumanMineOrEmpty() {
        XCTAssertNil(AgentChoices.openTurn([rec(1, bot, turnCard), rec(2, me, "2")], roster: roster, myDevice: me))
        XCTAssertNil(AgentChoices.openTurn([rec(1, bot, turnAsk), rec(2, me, "처리 중이에요")], roster: roster, myDevice: me))
        XCTAssertNil(AgentChoices.openTurn([rec(1, other, turnAsk)], roster: roster, myDevice: me))
        XCTAssertNil(AgentChoices.openTurn([rec(1, me, turnAsk)], roster: roster, myDevice: me))
        XCTAssertNil(AgentChoices.openTurn([], roster: roster, myDevice: me))
    }

    /// #1009(§9.4): 차례의 seq 는 **질문 글**의 seq 다 — 뒤에 에이전트의 일반 글·남의 글·첨부가 쌓여도 그대로 열려 있고 마지막 글의 seq 가 아니다.
    func testOpenTurnKeepsTheQuestionSeqAfterLaterMessages() {
        let after = [rec(2, bot, "한 줄 더"), rec(3, other, "음"), rec(4, bot, "photo.jpg", kind: .attachment)]
        XCTAssertEqual(AgentChoices.openTurn([rec(1, bot, turnCard)] + after, roster: roster, myDevice: me),
                       .choice(seq: 1, answer: AgentChoices.RoomAnswer(mode: .one, count: 2, number: 2, label: "(권장) 웹부터 구현")))
        XCTAssertEqual(AgentChoices.openTurn([rec(1, bot, turnAsk)] + after, roster: roster, myDevice: me),
                       .ask(seq: 1, question: "정부24 신청내역의 처리 상태를 알려 주세요."))
        // 답이 아닌 내 글은 카드를 닫지 않지만(§9.1), 직접 답변은 내 글이면 무엇이든 닫는다(§9.3 — 첨부 포함).
        XCTAssertEqual(AgentChoices.openTurn([rec(1, bot, turnCard), rec(2, me, "잠깐만")], roster: roster, myDevice: me)?.seq, 1)
        XCTAssertNil(AgentChoices.openTurn([rec(1, bot, turnAsk), rec(2, me, "photo.jpg", kind: .attachment)], roster: roster, myDevice: me))
        // 새 질문이 오면 차례는 새 질문으로 옮긴다.
        XCTAssertEqual(AgentChoices.openTurn([rec(1, bot, turnCard), rec(2, bot, "중간 보고"), rec(3, bot, turnAsk)], roster: roster, myDevice: me)?.seq, 3)
        // 시작 시점(§9.5) 전의 질문은 마지막 저장 글일 때만 — 뒤에 글이 오면 차례가 없다.
        XCTAssertEqual(AgentChoices.openTurn([rec(1, bot, turnCard, at: legacy)], roster: roster, myDevice: me)?.seq, 1)
        XCTAssertNil(AgentChoices.openTurn([rec(1, bot, turnCard, at: legacy), rec(2, bot, "한 줄 더")], roster: roster, myDevice: me))
        XCTAssertNil(AgentChoices.openTurn([rec(1, bot, turnAsk, at: legacy), rec(2, bot, "한 줄 더")], roster: roster, myDevice: me))
        // 질문이 아닌 옛 글을 만나면 그 앞은 더 훑지 않는다(§9.5 — 옛 질문이 한꺼번에 다시 열리지 않게).
        XCTAssertNil(AgentChoices.openTurn([rec(1, bot, turnCard), rec(2, bot, "한 줄 더", at: legacy)], roster: roster, myDevice: me))
    }

    /// 시스템 줄은 건너뛰고 질문 글의 seq 를 준다.
    func testOpenTurnSkipsSystemRowsAndKeepsTheQuestionSeq() {
        let turn = AgentChoices.openTurn([rec(1, bot, turnAsk), rec(2, "relay", "입장", kind: .system)], roster: roster, myDevice: me)
        XCTAssertEqual(turn?.seq, 1)
        // 서비스 봇(플릿 알림)은 serviceActors 로 넘겼을 때만.
        let alert = "#69pgri ⏰ 재통지\n\n[답변 필요] 하나만 선택\n1. ok 6c9kzj\n2. hold 6c9kzj"
        XCTAssertNil(AgentChoices.openTurn([rec(1, "fleet-bot", alert)], roster: roster, myDevice: me))
        XCTAssertEqual(AgentChoices.openTurn([rec(1, "fleet-bot", alert)], roster: roster, myDevice: me, serviceActors: ["fleet"])?.seq, 1)
    }

    /// #1047 B-3: 보내는 중이거나 전송에 실패한 내 답(음수 seq — 아직 저장되지 않음)은 답이 아니다(§2 「아직 안 올라간(보내는 중)
    /// 내 글은 건너뛴다」). 방 목록은 보내는 글까지 넘기고 방 화면은 저장된 글만 넘겨, 실패한 답 하나로 목록의 「답변 필요」만 사라졌다 —
    /// Core 가 직접 건너뛴다.
    func testSendingOrFailedOwnAnswerDoesNotCloseTheTurn() {
        let sending = rec(-1_000, me, "1", at: AgentChoices.stickySince.addingTimeInterval(10))
        let records = [rec(1, me, "어떻게 할까"), rec(2, bot, choices), sending]
        XCTAssertEqual(AgentChoices.openTurns(records, roster: roster, myDevice: me).map(\.turn.seq), [2],
                       "the answer is not stored yet")
        XCTAssertEqual(AgentChoices.openTurn(records, roster: roster, myDevice: me)?.seq, 2)
        XCTAssertEqual(AgentChoices.cards(records, roster: roster, myDevice: me)[2]?.state, .open)
        // 저장되면(릴레이 seq) 그때 답이 된다.
        let stored = [rec(1, me, "어떻게 할까"), rec(2, bot, choices), rec(3, me, "1")]
        XCTAssertEqual(AgentChoices.openTurns(stored, roster: roster, myDevice: me).map(\.turn.seq), [])
        XCTAssertNotEqual(AgentChoices.cards(stored, roster: roster, myDevice: me)[2]?.state, .open)
    }

    func testRoomAnswerIgnoresUndecryptableTail() {
        // 복호화 실패 줄은 「저장된 메시지」가 아니다(§2) — 그 뒤에 와도 카드는 열린 채다.
        let records = [rec(1, bot, choices), rec(2, other, "", kind: .undecryptable)]
        XCTAssertEqual(AgentChoices.roomAnswer(records, roster: roster, myDevice: me),
                       AgentChoices.RoomAnswer(mode: .many, count: 3, number: 1, label: "병합"))
        XCTAssertNil(AgentChoices.roomAnswer([], roster: roster, myDevice: me))
    }
}

// MARK: - §10 질문 관리번호 · 여러 질문 열림(#1039) — 공유 벡터 multiState · multiRoomList · quoteRef · quoteCompose · supersede

extension AgentChoicesTests {
    /// §10 벡터의 글 → 기록. seq 는 벡터의 `seq`(질문 번호로 쓰인다), 없으면 겹치지 않는 임시 번호. 보낸 기기는 `sender`/`isAgent`/`isService`/`isMe` 로
    /// 정한다 — 에이전트 두 대(`agent-a`·`agent-b`)는 같은 actor(`bot`)의 다른 기기라 「대체」의 같은 보낸 사람(기기) 판정을 가른다.
    private func multiRecord(_ index: Int, _ raw: [String: Any]) throws -> MessageRecord {
        let seq = (raw["seq"] as? NSNumber).map { $0.int64Value } ?? Int64(1_000_000 + index)
        let device: DeviceID
        if raw["isMe"] as? Bool == true { device = me }
        else if raw["isService"] as? Bool == true { device = "fleet-bot" }
        else if raw["isAgent"] as? Bool == true { device = (raw["sender"] as? String) == "agent-b" ? "bot-beta" : "bot-alpha" }
        else { device = other }
        let kind: MessageRecord.Kind
        switch raw["kind"] as? String {
        case "text": kind = .text
        case "attachment": kind = .attachment
        case "system": kind = .system
        default: throw fixtureError("unknown vector entry kind \(String(describing: raw["kind"]))")
        }
        let millis = (raw["ts"] as? NSNumber)?.doubleValue
        return MessageRecord(room: "family-acc", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: kind,
                             body: (raw["body"] as? String) ?? "", attachment: nil,
                             receivedAt: Date(timeIntervalSince1970: millis.map { $0 / 1000 } ?? 0), decryptedBy: .app)
    }

    func testMultiConstantsMatchVectors() throws {
        let root = try loadRoot()
        XCTAssertEqual((root["multiSince"] as? NSNumber)?.int64Value, AgentChoices.multiSinceMs)
        XCTAssertEqual(AgentChoices.multiSince.timeIntervalSince1970 * 1000, Double(AgentChoices.multiSinceMs))
        XCTAssertEqual((root["alertSince"] as? NSNumber)?.int64Value, AgentChoices.alertSinceMs)
        XCTAssertEqual((root["multiStaleMs"] as? NSNumber)?.doubleValue, AgentChoices.staleInterval * 1000)
    }

    func testMultiStateVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["multiState"] as? [[String: Any]], "fixture must have a multiState array")
            + XCTUnwrap(root["alertState"] as? [[String: Any]], "fixture must have a alertState array")   // §11(#1269)
        XCTAssertGreaterThanOrEqual(vectors.count, 40)
        for raw in vectors {
            let name = (raw["name"] as? String) ?? "?"
            let entries = try XCTUnwrap(raw["entries"] as? [[String: Any]], "[\(name)] entries")
            let records = try entries.enumerated().map { try multiRecord($0.offset, $0.element) }
            let indexOf = Dictionary(uniqueKeysWithValues: records.enumerated().map { ($0.element.seq, $0.offset) })
            let got = AgentChoices.multiStates(records, roster: roster, myDevice: me, serviceActors: ["fleet"])
            let expected = try XCTUnwrap(raw["expected"] as? [[String: Any]], "[\(name)] expected")
            XCTAssertEqual(got.count, expected.count, "[\(name)] number of §10 questions")
            let cards = AgentChoices.cards(records, roster: roster, myDevice: me, serviceActors: ["fleet"])
            for want in expected {
                let index = try XCTUnwrap(int(want["index"]), "[\(name)] index")
                let seq = records[index].seq
                guard let result = got[seq] else { XCTFail("[\(name)] no state for index \(index)"); continue }
                let state = (want["state"] as? String) ?? ""
                switch (state, result.state) {
                case ("open", .open), ("dismissed", .dismissed), ("superseded", .superseded), ("closed", .closed): break
                case ("answered", .answered(let numbers)):
                    let wantNumbers = (want["numbers"] as? [NSNumber])?.map(\.intValue)
                    XCTAssertEqual(numbers, wantNumbers, "[\(name)] numbers at \(index)")
                default: XCTFail("[\(name)] index \(index): expected \(state), got \(result.state)")
                }
                let wantBy = int(want["by"])
                XCTAssertEqual(result.by.flatMap { indexOf[$0] }, wantBy, "[\(name)] by at \(index)")
                // 같은 판정이 카드(선택 카드만)로도 나온다 — superseded·closed 는 .closed.
                if let card = cards[seq] {
                    switch (state, card.state) {
                    case ("open", .open), ("dismissed", .dismissed), ("superseded", .closed), ("closed", .closed), ("answered", .answered): break
                    default: XCTFail("[\(name)] card at \(index): expected \(state), got \(card.state)")
                    }
                }
            }
        }
    }

    func testMultiRoomListVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["multiRoomList"] as? [[String: Any]], "fixture must have a multiRoomList array")
            + XCTUnwrap(root["alertRoomList"] as? [[String: Any]], "fixture must have a alertRoomList array")   // §11(#1269)
        XCTAssertGreaterThanOrEqual(vectors.count, 8)
        for raw in vectors {
            let name = (raw["name"] as? String) ?? "?"
            let entries = try XCTUnwrap(raw["entries"] as? [[String: Any]], "[\(name)] entries")
            let records = try entries.enumerated().map { try multiRecord($0.offset, $0.element) }
            let now = Date(timeIntervalSince1970: ((raw["now"] as? NSNumber)?.doubleValue ?? 0) / 1000)
            let turns = AgentChoices.openTurns(records, roster: roster, myDevice: me, serviceActors: ["fleet"], now: now).filter(\.multi)
            let expected = try XCTUnwrap(raw["expected"] as? [[String: Any]], "[\(name)] expected")
            XCTAssertEqual(turns.count, expected.count, "[\(name)] count")
            for (turn, want) in zip(turns, expected) {
                let wantSeq = (want["seq"] as? NSNumber)?.int64Value
                if let wantSeq { XCTAssertEqual(turn.turn.seq, wantSeq, "[\(name)] seq") }
                XCTAssertEqual(turn.stale, want["stale"] as? Bool, "[\(name)] stale")
                switch (want["kind"] as? String, turn.turn) {
                case ("choice", .choice(_, let answer)):
                    XCTAssertEqual(answer.mode == .one ? "one" : "many", want["mode"] as? String, "[\(name)] mode")
                    XCTAssertEqual(answer.count, int(want["count"]), "[\(name)] count")
                    XCTAssertEqual(answer.number, int(want["number"]), "[\(name)] number")
                    XCTAssertEqual(answer.label, want["label"] as? String, "[\(name)] label")
                case ("ask", .ask(_, let question)):
                    XCTAssertEqual(question, want["ask"] as? String, "[\(name)] ask")
                default: XCTFail("[\(name)] kind mismatch: \(String(describing: want["kind"])) vs \(turn.turn)")
                }
            }
        }
    }

    func testQuoteRefVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["quoteRef"] as? [[String: Any]], "fixture must have a quoteRef array")
        XCTAssertGreaterThanOrEqual(vectors.count, 15)
        for raw in vectors {
            let text = try XCTUnwrap(raw["text"] as? String)
            let want = try XCTUnwrap(raw["expected"] as? [String: Any])
            let got = AgentChoices.quoteRef(text)
            XCTAssertEqual(got.seq, (want["seq"] as? NSNumber)?.int64Value, "quoteRef seq: \(text.debugDescription)")
            XCTAssertEqual(got.body, want["body"] as? String, "quoteRef body: \(text.debugDescription)")
        }
    }

    func testQuoteComposeVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["quoteCompose"] as? [[String: Any]], "fixture must have a quoteCompose array")
        XCTAssertGreaterThanOrEqual(vectors.count, 10)
        for raw in vectors {
            let name = (raw["name"] as? String) ?? "?"
            let question = try XCTUnwrap(raw["question"] as? [String: Any], "[\(name)] question")
            let quoted: AgentChoices.QuotedQuestion
            if question["kind"] as? String == "ask" {
                quoted = .ask((question["ask"] as? String) ?? "")
            } else {
                quoted = .choice(mode: question["mode"] as? String == "many" ? .many : .one, count: int(question["count"]) ?? 0)
            }
            let seq = (raw["seq"] as? NSNumber)?.int64Value
            let body = (raw["body"] as? String) ?? ""
            let got = AgentChoices.composeQuoted(name: (raw["sender"] as? String) ?? "", seq: seq, question: quoted, body: body)
            XCTAssertEqual(got, raw["expected"] as? String, "[\(name)]")
            if let seq {   // 왕복(§10.3): 보낸 글의 번호·본문이 그대로 읽힌다
                XCTAssertEqual(AgentChoices.quoteRef(got), AgentChoices.QuoteRef(seq: seq, body: body), "[\(name)] roundtrip")
            }
        }
    }

    func testSupersedeVectors() throws {
        let root = try loadRoot()
        let vectors = try XCTUnwrap(root["supersede"] as? [[String: Any]], "fixture must have a supersede array")
        XCTAssertGreaterThanOrEqual(vectors.count, 20)
        for raw in vectors {
            let text = try XCTUnwrap(raw["text"] as? String)
            let got = AgentChoices.supersede(text)
            if let want = raw["expected"] as? [String: Any] {
                let seqs = ((want["seqs"] as? [NSNumber]) ?? []).map(\.int64Value)
                XCTAssertEqual(got, AgentChoices.Supersede(seqs: seqs, previous: want["previous"] as? Bool ?? false), "supersede: \(text.debugDescription)")
            } else {
                XCTAssertNil(got, "supersede: \(text.debugDescription)")
            }
        }
    }
}
