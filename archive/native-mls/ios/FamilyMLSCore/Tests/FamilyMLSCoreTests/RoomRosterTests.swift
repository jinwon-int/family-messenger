import XCTest
@testable import FamilyMLSCore

/// 방 머리와 부른 이름이 보는 방 명단(#1174) — 웹 `strings.js` 의 명단 규칙과 같은 답을 내는가.
final class RoomRosterTests: XCTestCase {
    private func roster(_ devices: [DeviceID]) -> RoomRoster {
        RoomRoster(devices: devices, agents: AgentRoster(actors: ["bot", "haram", "nuri"]), serviceActors: ["alarm"])
    }

    func testDevicesOfOnePersonOrOneAgentAreOneParticipant() {
        let r = roster(["owner-iphone-1", "haram-1a", "mom-iphone-2", "owner-pc-3", "bot-haram"])
        XCTAssertEqual(r.participants, [
            RoomRoster.Participant(key: "owner", isAgent: false, devices: ["owner-iphone-1", "owner-pc-3"]),
            RoomRoster.Participant(key: "haram", isAgent: true, devices: ["haram-1a", "bot-haram"]),
            RoomRoster.Participant(key: "mom", isAgent: false, devices: ["mom-iphone-2"]),
        ], "옛 기기 ID 와 새 기기 ID 는 같은 에이전트다")
        XCTAssertEqual(r.kind, .person)
        XCTAssertEqual(r.seats(myDevice: "owner-iphone-1"), [.person, .agent, .person], "나 → 에이전트 → 나머지 사람")
    }

    func testKindFollowsWhoIsInTheRoom() {
        XCTAssertEqual(roster(["owner-iphone-1", "owner-pc-2", "haram-1a"]).kind, .agent)
        XCTAssertEqual(roster(["owner-iphone-1", "mom-iphone-2"]).kind, .person)
        XCTAssertEqual(roster(["owner-iphone-1", "haram-1a", "nuri-2b"]).kind, .person, "에이전트가 둘이면 개인방이 아니다")
        XCTAssertEqual(roster(["owner-iphone-1", "alarm-bot-1"]).kind, .service)
        XCTAssertEqual(roster([]).kind, .person, "명단을 읽지 못한 방")
    }

    /// 말하지 않는 기록 봇이 들어와도 개인방은 개인방이고, 「멤버 N」에는 그대로 센다.
    func testSilentObserverDoesNotChangeTheKindOrTheRing() {
        let r = roster(["owner-iphone-1", "haram-1a", "archive-host"])
        XCTAssertEqual(r.kind, .agent)
        XCTAssertEqual(r.participants.count, 3)
        XCTAssertEqual(r.seats(myDevice: "owner-iphone-1"), [.person, .agent])
        XCTAssertTrue(r.callable.isEmpty)
    }

    func testOnlyRoomsWithMoreThanTwoNeedCalling() {
        XCTAssertTrue(roster(["owner-iphone-1", "haram-1a"]).callable.isEmpty, "개인방은 부르지 않아도 답한다")
        XCTAssertEqual(roster(["owner-iphone-1", "haram-1a", "mom-iphone-2", "nuri-2b"]).callable.map(\.key), ["haram", "nuri"])
        XCTAssertTrue(roster(["owner-iphone-1", "mom-iphone-2", "dad-android-3"]).callable.isEmpty)
    }

    /// 다섯에서 잘려도 사람이나 에이전트가 통째로 빠져 보이지 않는다.
    func testRingKeepsBothKindsWhenItIsCut() {
        XCTAssertEqual(RoomRing.seats(agents: 6, people: 1), [.person, .agent, .agent, .agent, .person])
        XCTAssertEqual(RoomRing.seats(agents: 0, people: 9), [.person, .person, .person, .person, .person])
        XCTAssertEqual(RoomRing.seats(agents: 0, people: 0), [.person])
    }

    func testAgentNodeReadsOldAndNewDeviceNames() {
        XCTAssertEqual(AgentRoster.node(of: "bot-haram"), "haram")
        XCTAssertEqual(AgentRoster.node(of: "bot-haram-2"), "haram")
        XCTAssertEqual(AgentRoster.node(of: "haram-1a"), "haram")
        XCTAssertEqual(AgentRoster.node(of: "bot"), "bot")
    }
}
