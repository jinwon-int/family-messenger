// 방 화면의 말(「A 둘레」, #1174) — 웹 strings.js 와 같은 말이다. 화면 전용이라 Linux 스모크 복사 목록에 넣지 않는다.
import Foundation

extension Strings {
    // 방 머리의 부제. 목록의 짧은 표시(`roomStateHalted` · `roomStateClosed`)와는 다른 말이다.
    static let roomHaltedSubtitle = "멈춘 방"
    static let roomClosedSubtitle = "닫힌 방"
    static let roomKindService = "알림만 오는 방"
    static func roomMembers(_ count: Int) -> String { "멤버 \(count)" }
    static let roomBack = "대화 목록으로"
    /// 뒤로 단추 옆의 수 — 다른 방에서 답을 기다리는 질문.
    static func roomWaitingCount(_ count: Int) -> String { count > 99 ? "99+" : "\(count)" }
    static func roomBack(waiting: Int) -> String { waiting > 0 ? "\(roomBack), 다른 방 답변 필요 \(waiting)" : roomBack }
    static let membersInvite = "멤버와 초대"
    static let roomMore = "알림, 멤버, 초대"

    // 띠의 「자세히」(`haltedDetails`)가 펼쳐졌는지 — 화면 낭독기에만.
    static let disclosureOpen = "펼침"
    static let disclosureClosed = "접힘"

    /// 내 글이 부른 에이전트 — 말풍선 아래.
    static func calledTo(_ names: String) -> String { "\(names)에게" }

    /// 알림 봇 카드의 「⋯」.
    static let alertMore = "접기, 복사"

    /// 멈춘 방의 입력칸.
    static let composerHalted = "지금은 보낼 수 없습니다"

    /// 「내 마지막 말」을 펼쳤을 때 머리 오른쪽.
    static let lastSentGuide = "눌러서 그 자리로"

    // 아직 아무 말도 없는 방.
    static let roomEmptyTitle = "아직 아무도 말하지 않았어요."
    static let roomEmptyBody = "첫 인사를 보내 보세요."
}
