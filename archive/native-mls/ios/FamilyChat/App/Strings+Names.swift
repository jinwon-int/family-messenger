// 이름 표(#422 · 결정 2026-10-19 ③): 에이전트·사람 닉네임과 대화방 이름 = **Matrix 와 동일**.
// 정본은 Matrix profile displayname · m.room.name(2026-10-21 실측). 웹 `web/hande/strings.js` 의 같은 표와 함께 고친다.
// 앱과 알림 확장(NSE)이 함께 쓴다 — UIKit 의존 없음(project.yml FamilyChatNSE sources · scripts/linux-smoke.sh 복사 목록).
// #1077: 사람 이름은 이 표 위에 릴레이 닉네임을 얹는다(v1.1: 봇은 주인이 정한 닉네임만) — 우선순위는 아래 `PersonNames` 한 곳.
import Foundation
import FamilyMLSCore

extension Strings {
    /// 에이전트 노드 이름(옛 봇 기기 `bot-<node>` 의 <node>, 새 봇 기기 `<node>-<suffix>` 의 actor) → Matrix 닉네임(한글 + 계정 마커).
    static let agentNames: [String: String] = [
        "bangtong": "방통✳️", "daegyo": "대교✴️", "dungae": "등애🎭", "gongmyoung": "공명✴️",
        "gongyung": "공융✴️", "gwakga": "곽가✳️", "jingun": "진군✳️", "nosuk": "노숙✳️",
        "seoseo": "서서✴️", "sogyo": "소교✴️", "soonwook": "순욱✴️", "yukson": "육손✳️",
        "sanghyang": "상향✴️",  // 정인 전용 에이전트(플릿 밖 가족 노드, 2026-12-05)
        "botpc": "PC🖥️", "botpc2": "PC 2🖥️", "botpc3": "PC 3🖥️",  // 윈도우 PC 프로그램(archive/native-mls/pc, #1200) — PC 마다 하나
    ]
    /// 사람 actor → 보여 줄 이름. 오너(관리자)는 「진원」(오너 결정 2026-10-21, Matrix `jinon86` 대신), 그 밖은 Matrix 닉네임. 없으면 actor 그대로.
    static let peopleNames: [String: String] = [
        "owner": "진원",
        "jungin": "쩡이🍎",
    ]
    /// 대화방 ID → Matrix 방 이름. 노드 개인방(ID = 노드 이름)은 그 노드 닉네임. `family-acc` = 오너 ↔ 공명 에이전트 방.
    static let roomNames: [String: String] = [
        "family": "🏠 가족",
        "family-acc": "공명✴️",
        "family-card": "💳 가족 카드 알림",
        "fleet-alerts": "🔔 플릿 알림",
        "bunjang-alerts": "⚡ 번개장터 알림",
        "kakaotalk-alerts": "💬 카카오톡 알림",
        "insta-news": "📷 인스타 새 글",
        "community-news": "📰 커뮤니티 뉴스",
        "nclex-news": "🩺 엔클렉스 뉴스",
    ]
    /// 알림만 오는 방(#1244). 전용 봇(`serviceNames`)이 아니라 에이전트의 봇이 글을 올리는 방도 있어 방 ID 로 정한다. 목록의 표지는 종이다.
    /// 새 알림 방을 만들면 `roomNames` 와 여기에 함께 넣는다(웹 `alertRooms` 와 같은 목록).
    static let alertRooms: Set<String> = [
        "family-card", "fleet-alerts", "bunjang-alerts", "kakaotalk-alerts", "insta-news", "community-news", "nclex-news",
    ]
    /// 알림 전용 서비스 봇 actor → 보여 줄 이름(사람도 에이전트도 아님 — FC_AGENT_ACTORS 에 넣지 않는다). 웹 `serviceNames` 와 같은 표.
    /// `card` = 카드 결제 알림 봇(기기 `card-bot`, 방 `family-card` — Matrix 「💳 가족 카드 알림」과 같은 알림).
    static let serviceNames: [String: String] = [
        "card": "💳 카드 알림",
        "fleet": "🔔 플릿 알림",
        "bunjang": "⚡ 번개장터 알림",
        "insta": "📷 인스타 알림",
    ]
    /// 보여 줄 방 이름. 모르는 방은 ID 그대로.
    static func roomLabel(_ room: String) -> String { roomNames[room] ?? agentNames[room] ?? room }
}

/// 보여 줄 사람·봇 이름을 정하는 **한 곳**(#1077 nickname v1·v1.1, 웹 `strings.js` `personName`·`participantName`·`botName`·`roomLabel`).
/// 앱 화면(말풍선 이름줄·에이전트 카드·목록 미리보기·방 이름·멤버·입력 중·답장)과 알림 확장(NSE 알림 제목)이 같은 규칙을 쓴다:
///   · 에이전트(`agentNames` 키 · 빌드 설정 `FC_AGENT_ACTORS` · 옛 봇 기기 `bot-<node>`)·알림 봇(`serviceNames`) = `bot`: **봇 주인 표
///     (`owners`, 릴레이 v1.1)에 있는 봇만** 주인이 정한 릴레이 닉네임 → 고정 이름(에이전트 → 알림 봇 → actor). `owners` 에 없는 봇의 값과
///     `owners` 를 주지 않는 v1 릴레이에서는 그 봇이 스스로 넣은 값일 수 있으니 쓰지 않는다.
///   · 사람 = 릴레이 닉네임(`nicknames`, `AppModel.nicknames` — App Group 캐시) → 기본 표(`peopleNames`) → actor.
struct PersonNames: Equatable {
    /// 릴레이 닉네임 표(actor → 닉네임). 사람은 그대로, 봇은 `owners` 에 있을 때만 쓴다.
    var nicknames: [String: String]
    /// #1077 v1.1 봇 주인 표(봇 actor → 주인 actor, `AppModel.nicknameOwners` — App Group 캐시). 비어 있으면 봇은 모두 고정 이름.
    var owners: [String: String]
    /// 이름이 고정인 에이전트 actor(빌드 설정 `FC_AGENT_ACTORS`). `agentNames` 키와 `bot` 은 이 목록과 상관없이 고정이다.
    var agentActors: Set<String>

    init(nicknames: [String: String] = [:], owners: [String: String] = [:], agentActors: Set<String> = []) {
        self.nicknames = nicknames
        self.owners = owners
        self.agentActors = agentActors
    }

    /// 닉네임 없이 표만(로그인 전·테스트 기본).
    static let builtIn = PersonNames()

    /// 고정 이름 — 사람이 닉네임으로 쓸 수 없는 이름(에이전트·알림 봇, 사칭 방지). 순서는 웹 `nameTakenBy` 처럼 에이전트 → 알림 봇.
    static let fixedNames: [String] =
        Strings.agentNames.sorted { $0.key < $1.key }.map(\.value) + Strings.serviceNames.sorted { $0.key < $1.key }.map(\.value)

    /// 봇의 기본 이름(고정 표, 웹 `botDefaultName`): 에이전트 → 알림 봇 → actor. 「내 에이전트」 시트 제목·되돌린 뒤 문구가 쓴다.
    static func botDefaultName(_ actor: String) -> String {
        Strings.agentNames[actor] ?? Strings.serviceNames[actor] ?? actor
    }

    /// 이 actor 의 이름이 고정 표 규칙인가(에이전트·알림 봇 — v1.1 부터는 주인이 정한 이름이 앞선다, `bot`).
    func isFixed(_ actor: String) -> Bool {
        actor == "bot" || Strings.agentNames[actor] != nil || Strings.serviceNames[actor] != nil || agentActors.contains(actor)
    }

    /// 봇 actor → 보여 줄 이름(웹 `botName`): 주인이 정한 릴레이 닉네임(`owners` 에 있을 때만, Core `Nickname.ownedName`) → 고정 표 → actor.
    func bot(_ actor: String) -> String {
        Nickname.ownedName(actor, nicknames: nicknames, owners: owners) ?? Self.botDefaultName(actor)
    }

    /// actor → 보여 줄 이름: 알림 봇·에이전트는 `bot`, 사람은 닉네임 → 기본 표 → actor.
    func person(_ actor: String) -> String {
        if isFixed(actor) { return bot(actor) }
        return nicknames[actor] ?? Strings.peopleNames[actor] ?? actor
    }

    /// 기기 → 참여자 이름(기기 종류 없이). 옛 봇 기기 `bot-<node>` 는 그 노드가 주인 있는 봇이고 이름을 정했으면 그 이름, 아니면 노드
    /// 닉네임(Core `AgentRoster.displayName` 과 같은 규칙), 그 밖은 기기 ID 의 첫 `-` 앞(actor)으로 `person`.
    func participant(device: String) -> String {
        let parts = device.split(separator: "-", maxSplits: 1)
        if parts.count == 2, parts[0].hasPrefix("bot"), Strings.agentNames[String(parts[0])] == nil {
            if let owned = Nickname.ownedName(String(parts[1]), nicknames: nicknames, owners: owners) { return owned }
            return AgentRoster.displayName(device: device, names: Strings.agentNames.merging(Strings.serviceNames) { a, _ in a })
        }
        return person(parts.first.map(String.init) ?? device)
    }

    /// 보여 줄 방 이름(웹 `roomLabel`): 방 이름 표 → 노드 개인방(ID = 에이전트 노드)이면 `bot`(주인이 정한 이름 → 고정 이름) → ID.
    /// `Strings.roomLabel` 은 닉네임을 모르는 곳(공유 확장·시리·토스트)용 고정 이름 판이다.
    func roomLabel(_ room: String) -> String {
        if let name = Strings.roomNames[room] { return name }
        return Strings.agentNames[room] != nil ? bot(room) : room
    }

    /// 이 이름이 다른 참여자의 이름과 겹치는가(웹 `nameTakenBy`, Core `Nickname.takenBy`) — 겹치면 그 이름. `selfActor`(사람이면 나,
    /// 봇 이름을 바꿀 때는 그 봇) 자신의 고정 이름·기본 이름·닉네임은 겹침이 아니다.
    func takenBy(_ name: String, selfActor: String) -> String? {
        Nickname.takenBy(name, selfActor: selfActor, nicknames: nicknames, fixedTables: [Strings.agentNames, Strings.serviceNames],
                         people: Strings.peopleNames)
    }

    /// #1077 v1.1 설정 「내 에이전트」: `owner` 가 주인인 봇 actor(actor 순, 웹 `ownedBots`).
    func ownedBots(of owner: String?) -> [String] {
        Nickname.ownedBots(owners, owner: owner)
    }
}
