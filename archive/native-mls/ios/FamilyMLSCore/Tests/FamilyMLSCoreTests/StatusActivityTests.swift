// 리디자인 4차 1a(#954 ⑤⑥): status 줄 나누기 · 목록 상태 열 · 표지 글자 · 「내 차례」 모음 · 활동 줄 —
// 웹 `tests/room-board.test.mjs` · `tests/activity-line.test.mjs` 와 같은 사례.
import XCTest
@testable import FamilyMLSCore

final class StatusActivityTests: XCTestCase {
    private func act(_ kind: StatusActivity.Kind, _ detail: String) -> StatusActivity { StatusActivity(kind: kind, detail: detail) }

    // MARK: ⑤ room-board.test.mjs

    func testActivityOfSplitsWorkingAndWaiting() {
        XCTAssertEqual(StatusActivity.of("⏳ Working — 10s | Bash: ls"), act(.working, "Bash: ls"))
        XCTAssertEqual(StatusActivity.of("⏳ Working — 5s"), act(.working, ""))
        XCTAssertEqual(StatusActivity.of("⏳ Waiting for progress — 30s"), act(.working, ""))
        XCTAssertEqual(StatusActivity.of("⏳ Waiting for results · PR #963 CI checks"), act(.waiting, "PR #963 CI checks"))
        XCTAssertEqual(StatusActivity.of("⏳ 대기 중 · PR #870 CI"), act(.waiting, "PR #870 CI"))
        XCTAssertNil(StatusActivity.of(""))
        XCTAssertNil(StatusActivity.of("⏳ "))
        XCTAssertNil(StatusActivity.of(nil))
    }

    /// #996: 턴이 끝난 뒤의 대기 글 — 분리 실행·백그라운드도 「대기 중」, 결과 줄이 앞에 와도 대기 줄을 찾는다(웹 room-board.test.mjs 와 같은 벡터).
    func testActivityOfReadsPostTurnWaitLinesAsWaiting() {
        XCTAssertEqual(StatusActivity.of("⏳ Running detached · fm-verify — 확인 (registered 20:42, up to 6h)"),
                       act(.waiting, "fm-verify — 확인 (registered 20:42, up to 6h)"))
        XCTAssertEqual(StatusActivity.of("⏳ Running in background · task-1 (since 20:42; resumes automatically when done)"),
                       act(.waiting, "task-1 (since 20:42; resumes automatically when done)"))
        XCTAssertEqual(StatusActivity.of("✅ CI green → continuing · PR #1351 CI (21:31)\n⏳ Waiting for results · PR #1351 merge queue"),
                       act(.waiting, "PR #1351 merge queue"))
        XCTAssertEqual(StatusActivity.of("✅ detached job finished → continuing · a (20:37)\r\n⏳ Running detached · b"), act(.waiting, "b"))
        XCTAssertEqual(StatusActivity.of("⏳ Working — 3s | Bash: echo Waiting for results · x"),
                       act(.working, "Bash: echo Waiting for results · x"), "a turn line wins")
        XCTAssertEqual(StatusActivity.of("⏳ Waiting for results · PR #1 CI\n⏳ Working — 3s | Read"), act(.working, "Read"))
        XCTAssertEqual(StatusActivity.of("✅ CI green → continuing · X"), act(.working, ""), "unknown shape stays working")
    }

    func testActivityOfFoldsWhitespaceAndUsesTheLastBar() {
        XCTAssertEqual(StatusActivity.of("  ⏳⏳ Working —\n 10s |  Read |\tBash:   ls  "), act(.working, "Bash: ls"))
        XCTAssertEqual(StatusActivity.of("⏳ waiting FOR RESULTS · CI"), act(.waiting, "CI"), "case-insensitive like the web /i")
        XCTAssertEqual(StatusActivity.of("⏳ 대기 중"), act(.waiting, ""))
    }

    /// 상태 열은 하나만 — 상태 알약 > 답변 필요 > 작업 중 > 새 글 > 대기 중 > 시각.
    func testStatusPriority() {
        let working = StatusActivity.of("⏳ Working")
        XCTAssertEqual(RoomBoard.status(out: true, answer: true, unread: true, activity: working), .state)
        XCTAssertEqual(RoomBoard.status(out: false, answer: true, unread: true, activity: working), .answer)
        XCTAssertEqual(RoomBoard.status(out: false, answer: false, unread: true, activity: working), .working)
        XCTAssertEqual(RoomBoard.status(out: false, answer: false, unread: true, activity: StatusActivity.of("⏳ 대기 중 · PR #1 CI")), .unread)
        XCTAssertEqual(RoomBoard.status(out: false, answer: false, unread: true, activity: nil), .unread)
        XCTAssertEqual(RoomBoard.status(out: false, answer: false, unread: false, activity: StatusActivity.of("⏳ Working | Bash: ls")), .working)
        XCTAssertEqual(RoomBoard.status(out: false, answer: false, unread: false, activity: StatusActivity.of("⏳ 대기 중 · PR #1 CI")), .waiting)
        XCTAssertEqual(RoomBoard.status(out: false, answer: false, unread: false, activity: nil), .time)
    }

    /// 에이전트의 글 바로 뒤에는 아직 작업 중이다(#1233) — 답변 필요와 멈춘 방만 앞선다. 읽은 방도 같다.
    func testStatusStaysWorkingWhileTheAgentIsStillTalking() {
        XCTAssertEqual(RoomBoard.status(out: false, answer: false, unread: true, activity: nil, talking: true), .working)
        XCTAssertEqual(RoomBoard.status(out: false, answer: false, unread: false, activity: nil, talking: true), .working)
        XCTAssertEqual(RoomBoard.status(out: false, answer: true, unread: true, activity: nil, talking: true), .answer)
        XCTAssertEqual(RoomBoard.status(out: true, answer: false, unread: true, activity: nil, talking: true), .state)
    }

    /// 말을 마쳤는가: 웹 · Android 와 같은 공유 벡터 tests/fixtures/speech-wait-vectors.json.
    func testSharedSpeechWaitVectors() throws {
        var dir = URL(fileURLWithPath: #filePath)
        var found: [String: Any]?
        for _ in 0..<10 where found == nil {
            dir.deleteLastPathComponent()
            let file = dir.appendingPathComponent("archive/native-mls/tests/fixtures/speech-wait-vectors.json")
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            found = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        }
        let vectors = try XCTUnwrap(found, "speech-wait-vectors.json not found")
        XCTAssertEqual((vectors["settle_ms"] as? NSNumber)?.doubleValue, RoomBoard.speechSettle * 1000)
        let cases = try XCTUnwrap(vectors["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 11)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for item in cases {
            let name = try XCTUnwrap(item["name"] as? String)
            let age = (item["age_ms"] as? NSNumber)?.doubleValue
            let got = RoomBoard.speechWait(agent: try XCTUnwrap(item["agent"] as? Bool), waiting: try XCTUnwrap(item["waiting"] as? Bool),
                                           at: age.map { now.addingTimeInterval(-$0 / 1000) }, now: now)
            XCTAssertEqual(Int((got * 1000).rounded()), try XCTUnwrap(item["wait_ms"] as? NSNumber).intValue, name)
        }
    }

    /// 표지의 그림은 상태 글자와 같은 값에서 나온다(#1233).
    func testMarkFollowsStatus() {
        XCTAssertEqual(RoomBoard.Status.allCases.map { RoomBoard.mark($0) }, [.read, .answer, .unread, .work, .wait, .read])
        XCTAssertEqual(RoomBoard.Mark.allCases.filter(\.burns), [.work, .wait])
    }

    /// 움직임은 0 에서 시작해 0.4초 안에 모두 1 로 끝난다 — 끝난 뒤에는 멈춘 그림과 같다.
    func testEmberMotionStartsAtZeroAndSettles() {
        let parts: [KeyPath<EmberMotion, Double>] = [\.rise, \.fall, \.fill, \.drain, \.ask, \.embers, \.smoke, \.cool]
        for part in parts {
            XCTAssertEqual(EmberMotion(t: -1)[keyPath: part], 0)
            XCTAssertEqual(EmberMotion(t: EmberMotion.duration)[keyPath: part], 1)
            let values = stride(from: 0, through: EmberMotion.duration, by: 0.01).map { EmberMotion(t: $0)[keyPath: part] }
            XCTAssertEqual(values, values.sorted(), "뒤로 가지 않는다")
        }
        XCTAssertEqual(EmberMotion(t: 0.12).ask, 0)
        XCTAssertEqual(EmberMotion(t: 0.18).ask, 0.5, accuracy: 0.001)
        XCTAssertEqual(EmberMotion.bezier(0.5, (0, 0, 0.58, 1)), 0.6846, accuracy: 0.001, "CSS ease-out")
    }

    func testTurnRoomsKeepListOrderAndHideWhileEditing() {
        let rooms = ["a", "b", "c", "d"]
        let waiting: Set<String> = ["c", "a"]
        XCTAssertEqual(RoomBoard.turnRooms(rooms, editing: false) { waiting.contains($0) }, ["a", "c"])
        XCTAssertEqual(RoomBoard.turnRooms(rooms, editing: true) { waiting.contains($0) }, [])
        XCTAssertEqual(RoomBoard.turnRooms(rooms, editing: false) { _ in false }, [])
    }

    /// 방 종류: 서비스 봇 방 · 에이전트 1:1 · 그 밖(웹 app.js `kind`). iOS 는 말한 사람으로 근사한다.
    func testRoomKind() {
        let roster = AgentRoster(actors: ["bot"])
        func rec(_ seq: Int64, _ device: DeviceID) -> MessageRecord {
            MessageRecord(room: "r", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: .text, body: "x",
                          attachment: nil, receivedAt: Date(timeIntervalSince1970: 0), decryptedBy: .app)
        }
        let services: Set<String> = ["fleet"]
        let agent = RoomGlance.make([rec(1, "owner-iphone-1"), rec(2, "bot-gongmyoung")], roster: roster)
        XCTAssertEqual(RoomBoard.kind(agent, serviceActors: services), .agent)
        XCTAssertTrue(agent.lastFromAgent)
        let group = RoomGlance.make([rec(1, "owner-iphone-1"), rec(2, "bot-gongmyoung"), rec(3, "mom-iphone-2")], roster: roster)
        XCTAssertEqual(RoomBoard.kind(group, serviceActors: services), .person, "an agent in a group room is a person room")
        XCTAssertFalse(group.lastFromAgent)
        let family = RoomGlance.make([rec(1, "owner-iphone-1"), rec(2, "mom-iphone-2")], roster: roster)
        XCTAssertEqual(RoomBoard.kind(family, serviceActors: services), .person)
        let service = RoomGlance.make([rec(1, "fleet-alerts"), rec(2, "bot-gongmyoung")], roster: roster)
        XCTAssertEqual(RoomBoard.kind(service, serviceActors: services), .service, "a service bot wins")
        XCTAssertEqual(RoomBoard.kind(RoomGlance.make([], roster: roster), serviceActors: services), .person)
    }

    // MARK: ⑥ activity-line.test.mjs

    func testActivityLineThinkingWorkingWaiting() {
        XCTAssertEqual(StatusActivity.line("⏳ Working — 5s"), act(.thinking, ""))
        XCTAssertEqual(StatusActivity.line("⏳ Waiting for progress — 30s"), act(.thinking, ""))
        XCTAssertEqual(StatusActivity.line("⏳ Working — 9s | Bash: xcodebuild test"), act(.working, "Bash: xcodebuild test"))
        XCTAssertEqual(StatusActivity.line("⏳ Waiting for results · PR #947 CI"), act(.waiting, "PR #947 CI"))
        XCTAssertNil(StatusActivity.line(""))
    }

    func testTypingPeopleDropMineAndSecondDevicesOfTheSamePerson() {
        let agents: Set<String> = ["bot"]
        let out = ActivityLine.typingPeople(["owner-android-bbbbbb", "jeong-ios-cccccc", "jeong-pc-dddddd"],
                                            myDevice: "owner-ios-aaaaaa", agentActors: agents)
        XCTAssertEqual(out, ["jeong-ios-cccccc"])
        XCTAssertEqual(ActivityLine.typingPeople([], myDevice: "owner-ios-aaaaaa", agentActors: agents), [])
        // 옛 `bot-<노드>` 는 노드마다 다른 참여자(웹 participantOf).
        XCTAssertEqual(ActivityLine.typingPeople(["bot-gongmyoung", "bot-seoseo", "bot-gongmyoung-2"], myDevice: "owner-ios-a", agentActors: agents),
                       ["bot-gongmyoung", "bot-seoseo"])
    }

    /// 타임라인 맨 아래: status 줄(오래된 것부터) 다음 입력 중 — status 가 있는 보낸이의 입력 중은 뺀다.
    func testRowsStatusesFirstThenTypingWithoutBusySenders() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let statuses = [
            AgentStatusBoard.Entry(sender: "bot-seoseo", text: "⏳ Working — 9s | Bash: ls", seq: 3, at: now),
            AgentStatusBoard.Entry(sender: "bot-gongmyoung", text: "⏳ Waiting for results · PR #947 CI", seq: 5, at: now),
        ]
        let rows = ActivityLine.rows(statuses: statuses, typing: ["bot-seoseo", "mom-iphone-1", "owner-pc", "bot-luna"],
                                     myDevice: "owner-iphone-9", agentActors: ["bot"])
        XCTAssertEqual(rows.map(\.id), ["status:bot-seoseo", "status:bot-gongmyoung", "typing:mom-iphone-1", "typing:bot-luna"])
        XCTAssertEqual(rows.map(\.kind), [.working, .waiting, .typing, .thinking])
        XCTAssertEqual(rows.map(\.detail), ["Bash: ls", "PR #947 CI", "", ""])
        XCTAssertEqual(rows.map(\.agent), [true, true, false, true])
        XCTAssertEqual(rows.map(\.hollow), [false, true, false, false])
        XCTAssertEqual(ActivityLine.rows(statuses: [], typing: [], myDevice: "owner-iphone-9", agentActors: ["bot"]), [])
    }

    func testStatusWithoutToolIsThinking() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let rows = ActivityLine.rows(statuses: [AgentStatusBoard.Entry(sender: "bot-seoseo", text: "⏳ Working — 5s", seq: 1, at: now)],
                                     typing: [], myDevice: "owner-iphone-9", agentActors: ["bot"])
        XCTAssertEqual(rows, [ActivityLine(id: "status:bot-seoseo", sender: "bot-seoseo", agent: true, kind: .thinking, detail: "")])
    }
}
