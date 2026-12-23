import XCTest
@testable import FamilyMLSCore

/// 「A 둘레」의 「내 차례」: 질문을 한 줄로 부르는 글(§7.3)과 목록 · 도크에 드는 허락 요청(§7.2) — 웹 · 안드로이드와 같은 공유 벡터.
final class AgentQuestionTests: XCTestCase {
    private func loadFixture(_ name: String) throws -> [String: Any] {
        let relative = "archive/native-mls/tests/fixtures/\(name)"
        var dir = URL(fileURLWithPath: #filePath)
        for _ in 0..<10 {
            dir.deleteLastPathComponent()
            let candidate = dir.appendingPathComponent(relative)
            guard FileManager.default.fileExists(atPath: candidate.path) else { continue }
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: candidate)) as? [String: Any], "\(name) root")
        }
        throw NSError(domain: "AgentQuestionTests.fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(name) not found"])
    }

    private let roster = AgentRoster(setting: "bot")
    private let me: DeviceID = "owner-iphone-27a879"
    private let other: DeviceID = "mom-iphone-1b89e3"
    private let bot: DeviceID = "bot-haram"

    private func rec(_ seq: Int64, _ device: DeviceID, _ body: String, kind: MessageRecord.Kind = .text) -> MessageRecord {
        MessageRecord(room: "family-acc", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: kind, body: body,
                      attachment: nil, receivedAt: AgentChoices.stickySince.addingTimeInterval(TimeInterval(seq)), decryptedBy: .app)
    }

    /// 벡터의 entry → 기록. `seq` 가 없으면 색인 + 1.
    private func records(_ raw: [String: Any], _ name: String) throws -> [MessageRecord] {
        let entries = try XCTUnwrap(raw["entries"] as? [[String: Any]], "[\(name)] entries")
        return try entries.enumerated().map { index, entry in
            let device: DeviceID
            if entry["isMe"] as? Bool == true { device = me }
            else if entry["isAgent"] as? Bool == true { device = bot }
            else if entry["isService"] as? Bool == true { device = "fleet-bot" }
            else { device = other }
            let kind = try XCTUnwrap(["text": MessageRecord.Kind.text, "attachment": .attachment, "system": .system][entry["kind"] as? String ?? ""],
                                     "[\(name)] kind")
            return rec((entry["seq"] as? NSNumber)?.int64Value ?? Int64(index + 1), device, entry["body"] as? String ?? "", kind: kind)
        }
    }

    private func turns(_ records: [MessageRecord]) -> [AgentChoices.Turn] {
        AgentChoices.openTurns(records, roster: roster, myDevice: me, serviceActors: ["fleet"]).map(\.turn)
    }

    // MARK: - §7.3 질문 문장

    func testTurnQuestionVectors() throws {
        let vectors = try XCTUnwrap(try loadFixture("agent-choices-vectors.json")["turnQuestion"] as? [[String: Any]], "turnQuestion array")
        XCTAssertGreaterThanOrEqual(vectors.count, 17)
        for raw in vectors {
            let name = raw["name"] as? String ?? "?"
            let records = try records(raw, name)
            let turn = try XCTUnwrap(turns(records).first, "[\(name)] expected an open turn")
            XCTAssertEqual(AgentChoices.turnQuestion(turn, in: records), raw["expected"] as? String, "[\(name)]")
        }
    }

    /// 질문 글을 찾지 못하면(지워진 옛 기록 등) 대표 선택지로 부른다. 「(권장)」은 떼고, 떼고 나서 빈 항목은 「(내용 없음)」.
    func testTurnQuestionFallsBackToTheShownOption() {
        let answer = AgentChoices.RoomAnswer(mode: .one, count: 2, number: 2, label: "(권장) 웹부터 구현")
        XCTAssertEqual(AgentChoices.turnQuestion(.choice(seq: 7, answer: answer), in: []), "웹부터 구현")
        XCTAssertEqual(AgentChoices.shownLabel("(권장) 웹부터 구현"), "웹부터 구현")
        XCTAssertEqual(AgentChoices.shownLabel("(권장)"), AgentChoices.emptyLabel)
        XCTAssertEqual(AgentChoices.shownLabel("앱 먼저 (권장)"), "앱 먼저 (권장)", "뒤에 붙은 글은 라벨의 일부다")
        XCTAssertEqual(AgentChoices.shownLabel("나중에"), "나중에")
    }

    /// 답한 뒤의 결과 줄과 내가 고른 답: 링크와 굵은 글씨의 기호 없이 글만 보인다.
    func testPlainLabelShowsOnlyTheWords() {
        XCTAssertEqual(AgentChoices.plainLabel("(권장) [사진 정리](https://example.com/a) **먼저**"), "사진 정리 먼저")
        XCTAssertEqual(AgentChoices.plainLabel("(권장)"), AgentChoices.emptyLabel)
        XCTAssertEqual(AgentChoices.plainLabel(AgentChoices.dismissText), AgentChoices.dismissText)
        XCTAssertEqual(AgentChoices.plainLabel("나중에"), "나중에")
    }

    /// 질문 문장을 찾아도 카드의 판정은 그대로다.
    func testTurnQuestionDoesNotChangeTheCard() {
        let body = "어느 쪽으로 할까요?\n\n**[답변 필요]** 하나만 선택\n1. 앱 먼저\n2. (권장) 웹부터 구현"
        let records = [rec(1, bot, body)]
        XCTAssertEqual(turns(records), [.choice(seq: 1, answer: AgentChoices.RoomAnswer(mode: .one, count: 2, number: 2, label: "(권장) 웹부터 구현"))])
        XCTAssertEqual(AgentChoices.turnQuestion(turns(records)[0], in: records), "어느 쪽으로 할까요?")
    }

    // MARK: - §7.2 허락 요청

    func testApprovalTurnVectors() throws {
        let vectors = try XCTUnwrap(try loadFixture("agent-approval-vectors.json")["turns"] as? [[String: Any]], "turns array")
        XCTAssertGreaterThanOrEqual(vectors.count, 16)
        for raw in vectors {
            let name = raw["name"] as? String ?? "?"
            let records = try records(raw, name)
            let expected = try XCTUnwrap(raw["expected"] as? [String: Any], "[\(name)] expected")
            let turns = turns(records)
            XCTAssertEqual(turns.first.map(shape), (expected["first"] as? [String: Any]).map(shape), "[\(name)] first")
            let approvals = turns.filter { if case .approval = $0 { return true } else { return false } }
            XCTAssertEqual(approvals.map(shape), try XCTUnwrap(expected["approvals"] as? [[String: Any]], "[\(name)] approvals").map(shape),
                           "[\(name)] approvals")
            XCTAssertEqual(AgentChoices.openTurn(records, roster: roster, myDevice: me, serviceActors: ["fleet"]), turns.first, "[\(name)] openTurn")
        }
    }

    /// 차례 하나를 견줄 꼴 — 벡터의 `index` 는 기록 seq − 1. 선택과 직접 답변은 종류와 자리만 본다(내용은 다른 벡터가 본다).
    private func shape(_ turn: AgentChoices.Turn) -> String {
        switch turn {
        case .choice(let seq, _): return "choice@\(seq - 1)"
        case .ask(let seq, _): return "ask@\(seq - 1)"
        case .approval(let seq, let number, let label): return "approval@\(seq - 1) #\(number) \(label)"
        }
    }

    private func shape(_ raw: [String: Any]) -> String {
        let place = "\(raw["kind"] as? String ?? "?")@\((raw["index"] as? NSNumber)?.intValue ?? -1)"
        guard let number = (raw["number"] as? NSNumber)?.intValue else { return place }
        return "\(place) #\(number) \(raw["label"] as? String ?? "?")"
    }

    private let request = "⚠️ 승인 필요 #3 — 기기 초대\n대상: 새 기기\n내용: 기기를 방에 초대\n영향: 그 기기에서 글이 보입니다\n답장: `승인 3` / `거절 3`"

    /// 번호로 답을 묶지 않으므로 `multi` 는 false, 하루 넘게 열려 있으면 낡은 표시는 다른 질문과 같다.
    func testApprovalTurnIsNotAMultiQuestion() throws {
        let records = [rec(1, bot, request)]
        let asked = records[0].receivedAt
        let fresh = AgentChoices.openTurns(records, roster: roster, myDevice: me, now: asked.addingTimeInterval(60))
        XCTAssertEqual(fresh, [AgentChoices.OpenTurn(turn: .approval(seq: 1, number: 3, label: "기기를 방에 초대"), multi: false, stale: false)])
        let late = AgentChoices.openTurns(records, roster: roster, myDevice: me, now: asked.addingTimeInterval(AgentChoices.staleInterval + 60))
        XCTAssertEqual(late.map(\.stale), [true])
        XCTAssertNil(AgentChoices.roomAsk(records, roster: roster, myDevice: me), "허락 요청은 직접 답변 질문이 아니다")
        XCTAssertNil(AgentChoices.roomAnswer(records, roster: roster, myDevice: me), "선택 카드도 아니다")
    }

    /// 마지막 「다른 에이전트 글」 뒤만 훑는 지름길이 글 전체를 훑은 `states` 와 같은 답을 낸다.
    func testOpenRequestsMatchTheFullTimeline() {
        let other = "⚠️ 승인 필요 #4 — 방 알림\n내용: 알림 방식을 바꿉니다"
        let timelines: [[MessageRecord]] = [
            [],
            [rec(1, me, "안녕")],
            [rec(1, bot, request), rec(2, bot, "다른 이야기입니다."), rec(3, bot, other)],
            [rec(1, bot, "먼저 한 말"), rec(2, bot, request), rec(3, me, "승인 4"), rec(4, bot, other)],
            [rec(1, bot, request), rec(2, bot, other), rec(3, me, "승인 3")],
            [rec(1, bot, request), rec(2, me, "사진", kind: .attachment), rec(3, "mom-iphone-1b89e3", "승인 3")],
            [rec(1, bot, request), rec(2, bot, other), rec(3, bot, "끝까지 확인하지 못했습니다")],
        ]
        for (index, records) in timelines.enumerated() {
            let states = AgentApproval.states(records, roster: roster)
            let expected = records.filter { states[$0.seq] == .open }.map(\.seq)
            XCTAssertEqual(AgentApproval.openRequests(records, roster: roster).map { records[$0.index].seq }, expected, "timeline \(index)")
        }
    }
}

/// 방 앞의 둘레 표지 — 웹 `ringSeats` · `ringPoints` 와 같은 규칙(`web/hande/tests/room-board.test.mjs` · `list-round.test.mjs`).
/// 다른 것 하나: iOS 는 명단을 열지 않고 말한 사람으로 근사하므로 「나 → 에이전트 → 나머지 사람」 순서다.
final class RoomRingTests: XCTestCase {
    private let roster = AgentRoster(setting: "bot")
    private let me: DeviceID = "owner-iphone-27a879"
    private let agents = ["haram", "nuri", "daon", "raon", "maru", "saeron"].map { "bot-\($0)" }
    private let people = ["mom", "dad", "sis", "bro", "aunt"].map { "\($0)-iphone-1a2b3c" }

    private func seats(_ devices: [DeviceID]) -> [RoomRing.Seat] {
        let records = devices.enumerated().map { index, device in
            MessageRecord(room: "family", seq: Int64(index + 1), senderDevice: device, clientId: "c\(index)", kind: .text, body: "글",
                          attachment: nil, receivedAt: Date(timeIntervalSince1970: 1000), decryptedBy: .app)
        }
        return RoomRing.seats(RoomGlance.make(records, roster: roster), myDevice: me)
    }

    func testMeComesFirstEvenWhenSilent() {
        XCTAssertEqual(RoomRing.seats(nil, myDevice: me), [.person], "아직 읽지 못한 방")
        XCTAssertEqual(seats([]), [.person])
        XCTAssertEqual(seats([me]), [.person])
        XCTAssertEqual(seats([agents[0]]), [.person, .agent], "내가 말하지 않았어도 내 자리는 있다")
        XCTAssertEqual(seats([people[0]]), [.person, .person])
    }

    func testOneSeatPerPersonNotPerDevice() {
        XCTAssertEqual(seats([agents[0], me, "owner-pc"]), [.person, .agent], "내 PC 와 폰은 한 자리")
        XCTAssertEqual(seats([people[0], "mom-android-7a8b9c", me]), [.person, .person], "가족의 기기 둘도 한 자리")
    }

    func testAtMostFiveAndNeitherKindVanishes() {
        XCTAssertEqual(seats([me] + people), [.person, .person, .person, .person, .person])
        XCTAssertEqual(seats([me] + agents), [.person, .agent, .agent, .agent, .agent])
        XCTAssertEqual(seats([me] + agents + [people[0]]), [.person, .agent, .agent, .agent, .person], "다른 사람이 있는 방이 나와 에이전트만 있는 방으로 보이지 않는다")
        XCTAssertEqual(seats([me] + people + [agents[0]]), [.person, .agent, .person, .person, .person])
    }

    func testPointsSitAtEvenStepsFromTheBottom() {
        XCTAssertEqual(RoomRing.points(count: 0), [])
        for count in 1...RoomRing.maxSeats {
            let points = RoomRing.points(count: count)
            XCTAssertEqual(points.count, count)
            XCTAssertEqual(points[0].x, 22, accuracy: 0.001)
            XCTAssertEqual(points[0].y, 36, accuracy: 0.001, "첫 자리(나)는 맨 아래")
            for (index, point) in points.enumerated() {
                XCTAssertEqual(((point.x - 22) * (point.x - 22) + (point.y - 22) * (point.y - 22)).squareRoot(), 14, accuracy: 0.001)
                let next = points[(index + 1) % count]
                let step = ((point.x - next.x) * (point.x - next.x) + (point.y - next.y) * (point.y - next.y)).squareRoot()
                XCTAssertEqual(step, 28 * sin(Double.pi / Double(count)) * (count == 1 ? 0 : 1), accuracy: 0.001, "\(count)명: 같은 간격")
            }
        }
        let pair = RoomRing.points(count: 2)
        XCTAssertEqual(pair[1].x, 22, accuracy: 0.001)
        XCTAssertEqual(pair[1].y, 8, accuracy: 0.001, "둘이면 마주 앉는다")
        let four = RoomRing.points(count: 4)
        XCTAssertLessThan(four[1].x, 22, "둘째 자리는 왼쪽")
        XCTAssertGreaterThan(four[3].x, 22, "넷째 자리는 오른쪽")
        let big = RoomRing.points(count: 1, center: 110, radius: 78)
        XCTAssertEqual(big[0].y, 188, accuracy: 0.001, "빈 목록의 큰 둘레")
    }
}
