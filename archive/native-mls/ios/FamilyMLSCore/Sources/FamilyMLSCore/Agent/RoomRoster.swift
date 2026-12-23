// 방 명단(MLS 자리 = 기기)을 사람 · 에이전트 단위로 본 것(「A 둘레」 #1174) — 방 머리의 둘레 표지 · 「멤버 N」 · 방 종류와, 이름을 불러 말을 걸 수
// 있는 에이전트. 웹 `strings.js` groupParticipants · isOneToOne · callableAgents, `app.js` roomKind 와 같은 규칙이다. 방 목록은 방마다 엔진을
// 열지 않으므로 말한 사람(`RoomGlance`)으로 근사한다. 순수 로직(Linux `swift test`).
import Foundation

public struct RoomRoster: Equatable {
    /// 참여자 하나. 같은 사람의 여러 기기, 같은 에이전트의 옛 · 새 기기 ID 는 한 명이다.
    public struct Participant: Equatable {
        /// 사람은 actor, 에이전트는 노드 이름.
        public let key: String
        public let isAgent: Bool
        /// 명단 순서 그대로.
        public let devices: [DeviceID]
    }

    /// 명단에 처음 나온 순서.
    public let participants: [Participant]
    public let kind: RoomBoard.Kind

    /// 기록만 하는 봇의 actor. 명단과 「멤버 N」에는 있지만 말하지 않으므로 둘레 표지와 1:1 판정에서는 세지 않는다.
    static let silentActor = "archive"

    /// - Parameter serviceActors: 알림만 보내는 서비스 봇 actor(앱 `Strings.serviceNames` 키) — 에이전트가 아니다.
    public init(devices: [DeviceID], agents: AgentRoster, serviceActors: Set<String>) {
        var order: [String] = []
        var groups: [String: [DeviceID]] = [:]
        var agentKeys: Set<String> = []
        for device in devices where !device.isEmpty {
            let isAgent = agents.isAgent(device: device)
            let key = isAgent ? AgentRoster.node(of: device) : MessageRecord.actor(of: device)
            let id = isAgent ? "agent:\(key)" : key
            if groups[id] == nil { order.append(id) }
            if isAgent { agentKeys.insert(id) }
            groups[id, default: []].append(device)
        }
        participants = order.map { id in
            let isAgent = agentKeys.contains(id)
            return Participant(key: isAgent ? String(id.dropFirst("agent:".count)) : id, isAgent: isAgent, devices: groups[id] ?? [])
        }
        let talking = participants.filter { $0.isAgent || $0.key != Self.silentActor }
        oneToOne = (1...2).contains(talking.count)
        if participants.contains(where: { !$0.isAgent && serviceActors.contains($0.key) }) {
            kind = .service
        } else if oneToOne, !agentKeys.isEmpty {
            kind = .agent
        } else {
            kind = .person
        }
    }

    /// 참여자가 둘 이하인 방.
    private let oneToOne: Bool

    /// 둘레 표지의 자리: 나 → 에이전트 → 나머지 사람(목록의 표지와 같은 순서).
    public func seats(myDevice: DeviceID) -> [RoomRing.Seat] {
        let me = MessageRecord.actor(of: myDevice)
        return RoomRing.seats(agents: participants.filter(\.isAgent).count,
                              people: participants.filter { !$0.isAgent && $0.key != me && $0.key != Self.silentActor }.count)
    }

    /// 이름을 불러 말을 걸 수 있는 에이전트. 1:1 방은 부르지 않아도 답하므로 비어 있다.
    public var callable: [Participant] { oneToOne ? [] : participants.filter(\.isAgent) }
}
