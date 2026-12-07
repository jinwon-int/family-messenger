// 리디자인 4차 1a 목록 관제판(#954 조각 ⑤) — 방 행 왼쪽 표지(누구 방인지) · 오른쪽 상태 열 한 칸 · 맨 위 「내 차례」 모음.
// 웹 `ui.js` roomStatusKind · roomInitial · turnRooms, `app.js` 방 종류(kind)와 같은 판정. 순수 로직(Linux `swift test`).
import Foundation

public enum RoomBoard {
    /// 행 왼쪽 표지 종류: 에이전트와 둘이 쓰는 방 = 파랑 ● · 사람 방 = 크림 ● · 서비스 봇 방 = 네모.
    public enum Kind: String, Equatable, CaseIterable {
        case agent, person, service
    }

    /// 행 오른쪽 상태 열 — 하나만: 상태 알약(정지·닫힘) > 답변 필요 > 작업 중 > 새 글 > 대기 중 > 시각.
    public enum Status: String, Equatable, CaseIterable {
        case state, answer, unread, working, waiting, time
    }

    /// 방 종류(웹 app.js `kind`): 서비스 봇이 있는 방 = service, 에이전트가 있고 1:1 = agent, 그 밖 = person.
    /// 웹은 MLS 명단으로 보지만 iOS 목록은 방마다 엔진을 열지 않으므로 말한 사람(`RoomGlance`)으로 근사한다(`isOneToOne` 과 같은 결).
    /// `serviceActors` = 알림 전용 서비스 봇 actor(앱 `Strings.serviceNames` 키) — 에이전트가 아니라 `people` 에 들어 있다.
    public static func kind(_ glance: RoomGlance, serviceActors: Set<String>) -> Kind {
        if glance.people.contains(where: { serviceActors.contains($0) }) { return .service }
        if glance.hasAgent && glance.isOneToOne { return .agent }
        return .person
    }

    /// 상태 열 한 칸(웹 `roomStatusKind`). `out` = 정지·닫힘(꺼진 자리), `answer` = 미리보기 자리가 답변 필요(카드·직접 답변),
    /// `activity` = status 줄 판정(`StatusActivity.of`). 꺼진 자리는 답변·새 글·작업 상태를 보이지 않는다.
    public static func status(out: Bool, answer: Bool, unread: Bool, activity: StatusActivity?) -> Status {
        if out { return .state }
        if answer { return .answer }
        // 작업 중의 중간 말풍선이 새 글로 들어와 「작업 중」을 가리지 않게 작업 중이 새 글보다 앞선다(대기 중은 새 글 뒤).
        if let activity, activity.kind != .waiting { return .working }
        if unread { return .unread }
        if activity?.kind == .waiting { return .waiting }
        return .time
    }

    /// 표지 글자(웹 `roomInitial` — 「누구 방인지만」): 이름의 첫 글자(문자·숫자). 앞의 공백·이모지·계정 마커(✳️·🍎 등)는 건너뛴다.
    /// 영문은 대문자. 없으면 「?」.
    public static func initial(_ name: String?) -> String {
        for scalar in (name ?? "").unicodeScalars where isLetterOrNumber(scalar) {
            return String(Character(scalar)).uppercased()
        }
        return "?"
    }

    /// 「내 차례」 모음(웹 `turnRooms`): 답을 기다리는 방만, 목록 순서 그대로. 순서 편집 중에는 없다.
    public static func turnRooms<Room>(_ rooms: [Room], editing: Bool, needsAnswer: (Room) -> Bool) -> [Room] {
        editing ? [] : rooms.filter(needsAnswer)
    }

    /// 웹 `/[\p{L}\p{N}]/u`.
    private static func isLetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }
}
