// 방 목록의 판정(#954 조각 ⑤ → 「A 둘레」 #1174) — 방 종류 · 이름 줄 끝의 상태 한 칸 · 맨 위 「내 차례」 줄. 둘레 표지의 자리는 RoomRing.
// 웹 `ui.js` roomStatusKind · turnRooms, `app.js` 방 종류(kind)와 같은 판정. 순수 로직(Linux `swift test`).
import Foundation

public enum RoomBoard {
    /// 방 종류: 에이전트와 둘이 쓰는 방 · 사람들이 있는 방 · 알림만 오는 방(표지가 둘레가 아니라 종). 보조기기에는 말로 알린다.
    public enum Kind: String, Equatable, CaseIterable {
        case agent, person, service
    }

    /// 이름 줄 끝의 상태 — 하나만: 정지 · 닫힘 > 답변 필요 > 작업 중 > 새 글 > 대기 중 > 시각.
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
    /// `activity` = status 줄 판정(`StatusActivity.of`), `talking` = 에이전트가 아직 말하는 중(`speechWait` > 0). 꺼진 자리는 답변·새 글·작업 상태를 보이지 않는다.
    public static func status(out: Bool, answer: Bool, unread: Bool, activity: StatusActivity?, talking: Bool = false) -> Status {
        if out { return .state }
        if answer { return .answer }
        // 작업 중의 중간 말풍선이 새 글로 들어와 「작업 중」을 가리지 않게 작업 중이 새 글보다 앞선다(대기 중은 새 글 뒤).
        if talking { return .working }
        if let activity, activity.kind != .waiting { return .working }
        if unread { return .unread }
        if activity?.kind == .waiting { return .waiting }
        return .time
    }

    /// 에이전트의 글 뒤 이만큼 「작업 중」이 다시 오지 않으면 말을 다 한 것으로 본다(#1233). 일하는 중간에 보낸 글은 status 줄을 지우고,
    /// 봇은 곧바로(잰 값: 95% 2.2초, 99% 10초) 다시 보낸다. 마지막 글 뒤에는 오지 않는다.
    public static let speechSettle: TimeInterval = 10

    /// 에이전트가 말을 마칠 때까지 남은 시간(초). 0 = 마쳤다. 웹 `speechWait` 와 같은 판정(공유 벡터 `speech-wait`).
    /// 사람의 글은 보내면 끝난 말이고, 「대기 중」이면 턴이 끝났다. 이 기기 시계가 글 시각보다 10초 넘게 늦으면 잴 수 없으므로 기다리지 않는다.
    public static func speechWait(agent: Bool, waiting: Bool, at: Date?, now: Date) -> TimeInterval {
        guard agent, !waiting, let at else { return 0 }
        let wait = at.timeIntervalSince(now) + speechSettle
        return wait > 2 * speechSettle ? 0 : max(0, wait)
    }

    /// 둘레 표지의 그림 「불씨」(#1233) — 앞서는 순서대로. 그림과 상태 글자는 늘 같은 값에서 나온다.
    public enum Mark: String, Equatable, CaseIterable {
        /// 답변 필요 · 작업 중 · 다 말함(안 읽음) · 대기 중 · 다 말함(읽음).
        case answer, work, unread, wait, read

        /// 타는 불인가. 불에서 불로 바뀔 때는 새 불만 선다.
        public var burns: Bool { self == .work || self == .wait }
    }

    /// 상태 한 칸 → 표지의 그림(웹 `STATUS_MARK`). 멈춘 방과 닫힌 방은 표지가 스스로 빈 점을 그리므로 읽은 모습으로 둔다.
    public static func mark(_ status: Status) -> Mark {
        switch status {
        case .answer: return .answer
        case .working: return .work
        case .unread: return .unread
        case .waiting: return .wait
        case .time, .state: return .read
        }
    }

    /// 「내 차례」 모음(웹 `turnRooms`): 답을 기다리는 방만, 목록 순서 그대로. 순서 편집 중에는 없다.
    public static func turnRooms<Room>(_ rooms: [Room], editing: Bool, needsAnswer: (Room) -> Bool) -> [Room] {
        editing ? [] : rooms.filter(needsAnswer)
    }
}
