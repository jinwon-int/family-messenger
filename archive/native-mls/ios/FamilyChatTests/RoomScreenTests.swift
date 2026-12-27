import SwiftUI
import XCTest
import FamilyMLSCore
@testable import FamilyChat

/// 방 화면의 규칙(「A 둘레」 #1174): 부른 에이전트 · 이름 아래 한 줄 · 「내 마지막 말」 한 줄 · 보낸이 이름 · 말풍선 모양.
@MainActor
final class RoomScreenTests: XCTestCase {
    private func record(_ body: String, from device: DeviceID = "owner-iphone-1", kind: MessageRecord.Kind = .text) -> MessageRecord {
        MessageRecord(room: "family", seq: 1, senderDevice: device, clientId: "c", kind: kind, body: body, attachment: nil,
                      receivedAt: Date(timeIntervalSince1970: 0), decryptedBy: .app)
    }

    // MARK: 부른 에이전트

    func testCalledWordsAreTheNameWithoutItsMarkAndTheNode() {
        let table = ["haram": "🐯하람", "nuri": "누리✳️", "daon": "daon", "raon": "✴️"]
        XCTAssertEqual(CalledAgents.words(node: "haram", table: table), ["하람", "haram"])
        XCTAssertEqual(CalledAgents.words(node: "nuri", table: table), ["누리", "nuri"])
        XCTAssertEqual(CalledAgents.words(node: "daon", table: table), ["daon"], "이름과 노드 이름이 같으면 한 번만")
        XCTAssertEqual(CalledAgents.words(node: "raon", table: table), ["raon"], "표식뿐인 이름은 부를 수 없다")
        XCTAssertEqual(CalledAgents.words(node: "maru", table: table), ["maru"], "이름표에 없는 에이전트")
    }

    func testCalledNamesFollowTheTextAndAreNotRepeated() {
        let called = CalledAgents([.init(name: "하람✴️", words: ["하람", "haram"]), .init(name: "누리✳️", words: ["누리", "nuri"])])
        XCTAssertEqual(called.names(in: "누리는 사진을 찾고 하람은 순서를 정리해 줘. nuri 먼저!"), ["누리✳️", "하람✴️"])
        XCTAssertEqual(called.names(in: "하람이네 가게에 들렀어요"), [], "다른 말의 일부는 부른 것이 아니다")
        XCTAssertTrue(CalledAgents.none.names(in: "하람, 도와줘").isEmpty)
    }

    /// 개인방은 부르지 않아도 답하므로 표지를 붙이지 않는다. 여럿이 쓰는 방에서는 주인이 정한 이름으로 보인다.
    func testOnlySharedRoomsShowWhoWasCalled() {
        let agents = AgentRoster(actors: ["haram", "nuri"])
        let names = PersonNames(nicknames: ["haram": "하람"], owners: ["haram": "owner"], agentActors: ["haram", "nuri"])
        func called(_ devices: [DeviceID]) -> CalledAgents {
            CalledAgents(roster: RoomRoster(devices: devices, agents: agents, serviceActors: []), names: names)
        }
        XCTAssertTrue(called(["owner-iphone-1", "owner-web-2", "haram-mac"]).isEmpty)
        let shared = called(["owner-iphone-1", "mom-iphone-3", "haram-mac", "haram-tablet", "nuri-server"])
        XCTAssertEqual(shared.names(in: "Haram, nuri 둘이 나눠서 해 줘"), ["하람", "nuri"])
    }

    // MARK: 방 이름 아래 한 줄

    func testSubtitleSaysTheStateBeforeTheKind() {
        XCTAssertEqual(RoomTitle.subtitle(halted: SyncHaltReason.removedFromRoom, kind: .agent, members: 2), "멈춘 방")
        XCTAssertEqual(RoomTitle.subtitle(halted: SyncHaltReason.roomClosed, kind: .person, members: 4), "닫힌 방")
        XCTAssertEqual(RoomTitle.subtitle(halted: nil, kind: .service, members: 2), "알림만 오는 방")
        XCTAssertNil(RoomTitle.subtitle(halted: nil, kind: .agent, members: 2), "에이전트와 둘이 쓰는 방은 이름만")
        XCTAssertEqual(RoomTitle.subtitle(halted: nil, kind: .person, members: 4), "멤버 4")
        XCTAssertNil(RoomTitle.subtitle(halted: nil, kind: .person, members: nil), "명단을 읽기 전에는 수를 짐작하지 않는다")
    }

    // MARK: 방 머리의 자리(#1257)

    func testHeadKeepsTheNameInTheMiddleUntilAButtonIsInTheWay() {
        func title(_ ideal: CGFloat) -> [CGFloat] {
            let place = RoomHeadLayout.title(ideal: ideal, width: 380, leading: 44, trailing: 88)
            return [place.x, place.width]
        }
        XCTAssertEqual(title(100), [140, 100], "짧은 이름은 화면 가운데")
        XCTAssertEqual(title(180), [100, 180], "오른쪽 단추에 막 닿지 않는 이름")
        XCTAssertEqual(title(220), [66, 220], "닿으면 그만큼만 왼쪽으로")
        XCTAssertEqual(title(900), [50, 236], "그래도 모자라면 남은 자리만 쓴다")
        let narrow = RoomHeadLayout.title(ideal: 100, width: 60, leading: 44, trailing: 88)
        XCTAssertEqual(narrow.width, 0, "자리가 없어도 너비가 음수가 되지 않는다")
    }

    // MARK: 「내 마지막 말」 한 줄

    func testLastSentLineIsOnlyWhatISaid() {
        func line(_ body: String, kind: MessageRecord.Kind = .text) -> String { LastSentPanel.text(record(body, kind: kind)) }
        XCTAssertEqual(line("장은 내가\n\n봐 올게"), "장은 내가 봐 올게")
        XCTAssertEqual(line("> 엄마 #12: 오늘 7시 괜찮지?\n\n네, 갈게요"), "네, 갈게요", "답장 인용은 내가 한 말이 아니다")
        XCTAssertEqual(line("> 하람 #302: [답변 필요] 하나만 선택 · 3개\n\n답변 안 함"), "Q302 답변 안 함")
        XCTAssertEqual(line("> 하람 #305: [직접 답변] 예약 번호를 알려 주세요.\n\nAB-1234"), "Q305 AB-1234")
        XCTAssertEqual(line("image/jpeg", kind: .fileV2), "사진")
        XCTAssertEqual(line("application/pdf", kind: .fileV2), "PDF 파일")
        XCTAssertEqual(line("", kind: .fileV2), "파일")
    }

    // MARK: 말풍선

    /// 사람은 어느 기기에서 썼는지까지, 에이전트는 이름만.
    func testSpeakerNameTellsTheDeviceOnlyForPeople() {
        let roster = AgentRoster(actors: ["haram"])
        let names = PersonNames(nicknames: ["mom": "엄마"], agentActors: ["haram"])
        XCTAssertEqual(MessageRow.speakerName(record("", from: "mom-iphone-1"), roster: roster, names: names), "엄마 · 아이폰")
        XCTAssertEqual(MessageRow.speakerName(record("", from: "haram-mac"), roster: roster, names: names), "haram")
    }

    /// 말한 쪽 귀퉁이만 날카롭다. 내가 붙여 넣은 긴 보고서는 오른쪽 둘 다 — 내 색 줄이 그 변에 선다.
    func testBubbleCornerPointsAtTheSpeaker() {
        let size = CGSize(width: 200, height: 100), near = 3.0
        // 왼쪽 위 → 오른쪽 위 → 오른쪽 아래 → 왼쪽 아래. 둥근 귀퉁이면 이 점이 모양 밖이다.
        let corners = [CGPoint(x: near, y: near), CGPoint(x: 200 - near, y: near),
                       CGPoint(x: 200 - near, y: 100 - near), CGPoint(x: near, y: 100 - near)]
        func sharp(_ kind: BubbleShape.Kind) -> [Bool] {
            let path = BubbleShape(kind).path(in: CGRect(origin: .zero, size: size))
            return corners.map { path.contains($0) }
        }
        XCTAssertEqual(sharp(.other), [true, false, false, false])
        XCTAssertEqual(sharp(.mine), [false, false, true, false])
        XCTAssertEqual(sharp(.paper), [false, true, true, false])
    }

    /// 「내 차례」 카드는 말한 쪽의 면에 불빛 테두리다. 낮불에서도 보통 말풍선보다 굵은 선이라 색 없이 가려진다.
    func testAskingCardKeepsTheSpeakersFaceAndAddsTheEdge() {
        for p in [HandePalette.night, .day, .sun] {
            let agent = p.bubble(.asking(service: false)), alert = p.bubble(.asking(service: true))
            XCTAssertEqual([agent.fill, agent.text], [p.bubble(.agent).fill, p.bubble(.agent).text])
            XCTAssertEqual([alert.fill, alert.text], [p.bubble(.other).fill, p.bubble(.other).text])
            for face in [agent, alert] {
                XCTAssertEqual(face.line, p.accent)
                XCTAssertGreaterThan(face.lineWidth, p.bubble(.agent).lineWidth)
                XCTAssertTrue(face.dash.isEmpty)
                XCTAssertEqual(face.shape, .other)
            }
        }
    }

    /// 아직 못 간 글과 못 읽는 글은 투명도로 흐리지 않고 선으로 말한다. 보내지 못한 글과 못 읽는 글만 점선이다.
    func testUnsentAndUnreadableBubblesUseLinesNotFading() {
        for p in [HandePalette.night, .day, .sun] {
            XCTAssertEqual(p.bubble(.waiting).fill, .clear)
            XCTAssertTrue(p.bubble(.waiting).dash.isEmpty)
            XCTAssertEqual(p.bubble(.failed).fill, .clear)
            XCTAssertFalse(p.bubble(.failed).dash.isEmpty)
            XCTAssertFalse(p.bubble(.unreadable(mine: false)).dash.isEmpty)
            XCTAssertEqual(p.bubble(.failed).text, p.text)
            XCTAssertTrue([p.bubble(.agent), p.bubble(.other), p.bubble(.mine)].allSatisfy(\.dash.isEmpty))
        }
    }
}
