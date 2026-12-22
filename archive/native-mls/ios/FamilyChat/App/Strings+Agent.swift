// 에이전트 대화 문구(#405 P1). 화면 전용 — Linux 스모크 복사 목록에 넣지 않는다.
import Foundation
import FamilyMLSCore
extension Strings {
    // 에이전트·사람 닉네임 표(agentNames·peopleNames)는 Strings+Names.swift — NSE 와 공유.
    /// 말풍선 위에는 이름만 보이고(종류는 점 모양과 색이 말한다), 이 말은 화면 낭독기와 명단 표지에 쓴다(웹 strings.chat.agentSpoken).
    static let agentBadge = "에이전트"
    static let agentBadgePlain = "AI 에이전트"
    /// #834 답 아래 스킬 칩 줄(접근성 이름).
    static let skillsLabel = "사용한 스킬"
    /// #913 에이전트 「직접 답변」 줄(선택지 없는 필수 질문) 앞 라벨 — 웹 strings.chat.directAnswerLabel · Android Strings.directAnswerLabel 과 같은 말.
    static let directAnswerLabel = "직접 답변"
    /// 리디자인 4차-3 결정 1(#954): 에이전트의 긴 답 = 보고서 카드 — 웹 strings.chat.reportLabel · reportCollapse · reportExpand · reportCode 와 같은 말.
    static let reportLabel = "보고서"
    static let reportCollapse = "접기"
    static let reportExpand = "펼치기"
    /// 보고서 카드의 코드 블록(기본 접힘) 머리: 「코드 5줄」.
    static func reportCode(_ lines: Int) -> String { "코드 \(lines)줄" }
    /// 카드 머리: 「보고서 · 오후 3:58」 — 시각을 숨기는 행이면 「보고서」만.
    static func reportHead(_ time: Date?) -> String { time.map { "\(reportLabel) · \(messageTime($0))" } ?? reportLabel }
    static func approvalTitle(_ name: String) -> String { "\(name)\(subjectParticle(name)) 허락을 구합니다" }
    // subjectParticle 은 Strings.swift.
    /// 허락 카드 본문 줄 머리(디자인 1차: 대상·내용·영향 3줄 고정). 봇이 방 명령에 3줄을 보낸다(#619) — 그 밖의 요청은 「내용」 한 줄.
    static let approvalTargetLabel = "대상"
    static let approvalSummaryLabel = "내용"
    static let approvalImpactLabel = "영향"
    static let approvalAllow = "허락"
    static let approvalDeny = "거절"
    static let approvalAllowed = "허락했습니다"
    static let approvalDenied = "거절했습니다"
    static let approvalSending = "답을 보냈습니다 · 처리 기다리는 중"
    static let approvalClosed = "더는 답할 수 없는 요청입니다"
    /// 버튼이 대신 보내는 글 — 봇이 알아듣는 형식(native-mls-bot `parse_approval_reply`).
    static func approvalReply(_ number: Int, allow: Bool) -> String { allow ? "승인 \(number)" : "거절 \(number)" }
    static let lastSentLabel = "내 마지막 말"
    static func lastSentReplies(_ count: Int) -> String { count == 0 ? "아직 답 없음" : "답장 \(count)" }
    /// 펼침·접기(오너 2026-11-01 「누르면 과거에 쓴 말 10개 이상」, 웹 last-sent 바와 같은 말).
    static let lastSentExpand = "내 마지막 말 펼치기"
    static let lastSentCollapse = "내 마지막 말 접기"
    static let lastSentJumpHint = "누르면 그 글로 이동"
    static let lastSentEarlierRegion = "이전에 내가 한 말, 누르면 그 글로 이동"
    /// 우측 상단 버튼(오너 2026-11-19 — 바는 누를 때만 내려온다).
    static let lastSentShow = "내 마지막 말 보기"
    static let lastSentHide = "내 마지막 말 닫기"

    // agent-choices-v1(#620 · 복수 선택 #624): 에이전트 선택지 카드. 보내기 버튼이 대신 보내는 글은 Core `AgentChoices.compose`
    // (줄마다 `N. 라벨` — 번호보다 내용, 봇·브리지 무변경).
    static let choiceSend = "보내기"
    static let choiceRecommended = "권장"
    /// 답한 뒤 카드 대신 한 줄: 「✓ 2번 선택 — 보류」 / 여럿이면 「✓ 1, 3번 선택 — 병합 · 롤백」.
    static func choiceAnswered(_ numbers: [Int], labels: [String]) -> String {
        "✓ \(choiceNumberList(numbers))번 선택 — \(labels.joined(separator: " · "))"
    }
    // 「답변 안 함」(#1009, 규격 §9.2): 열린 카드·직접 답변 카드의 둘째 버튼 — `답변 안 함` 한 줄(Core `AgentChoices.dismissText`)을 내 글로
    // 보내 질문을 닫는다. 웹 strings.choices.dismiss · dismissLabel · dismissed 와 같은 말.
    static let choiceDismiss = "답변 안 함"
    /// 접근성 힌트(웹은 aria-label): 버튼 글자는 그대로 읽고 무엇을 하는지 덧붙인다.
    static let choiceDismissHint = "답하지 않고 이 질문 닫기"
    /// 「답변 안 함」으로 닫은 뒤 카드 대신 한 줄.
    static let choiceDismissed = "— 답변 안 함"
    /// 접근성: 행 = 「N번: 라벨」(+ 「, 권장」).
    static func choiceRowA11y(_ number: Int, label: String, recommended: Bool) -> String {
        recommended ? "\(number)번: \(label), \(choiceRecommended)" : "\(number)번: \(label)"
    }
    /// 접근성: 행의 체크 상태(체크 상자 — iOS 16 이라 `.isToggle` 대신 값으로 말한다).
    static func choiceRowA11yValue(_ checked: Bool) -> String { checked ? "체크됨" : "체크 안 됨" }
    /// 접근성: 보내기 버튼 = 「1, 3번 보내기」(고른 번호, 선택 없음 = 「보내기」).
    static func choiceSendA11y(_ numbers: [Int]) -> String {
        numbers.isEmpty ? choiceSend : "\(choiceNumberList(numbers))번 보내기"
    }
    /// 번호 목록 표시(오름차순·중복 없음): [3, 1] → 「1, 3」.
    // #870(AGENT-CHOICES §7): 방 목록 「답변 필요」 — 웹 strings.rooms.answerBadge / answerPreview 와 같은 문구.
    static let answerNeededPill = "답변 필요"
    /// #1039(§10.6): 열린 질문이 여럿이면 「답변 필요 N」(웹 strings.rooms.answerBadgeCount).
    static func answerNeededPill(count: Int) -> String { count >= 2 ? "\(answerNeededPill) \(count)" : answerNeededPill }
    /// #1039(§10.1): 질문 관리번호 — 질문 글의 릴레이 seq(웹 strings.choices.qLabel).
    static func questionNumber(_ seq: Int64) -> String { "Q\(seq)" }
    /// #1039(§10.6): 7일 넘게 열린 질문 — 도크에 표시만 한다(자동으로 닫지 않는다).
    static let turnStale = "오래됨"
    /// 방 목록의 미리보기(§7.3): 무엇을 묻는지 질문 문장으로 — 「하나만 선택 · 3개」 같은 설명은 쓰지 않는다. 내용 없는 허락 요청은 번호로 부른다.
    static func turnPreview(_ turn: AgentChoices.Turn, in records: [MessageRecord]) -> String {
        let question = AgentChoices.turnQuestion(turn, in: records)
        if question.isEmpty, case .approval(_, let number, let label) = turn { return approvalPreview(number: number, label: label) }
        return question
    }
    /// 허락 요청을 한 줄로 부르는 글: 「허락 요청 #3 · 기기를 방에 초대」(웹 strings.rooms.approvalPreview).
    static func approvalPreview(number: Int, label: String) -> String {
        label.isEmpty ? "허락 요청 #\(number)" : "허락 요청 #\(number) · \(label)"
    }
    /// 도크의 직접 답변 줄: 「직접 답변 · 서버 주소는?」.
    static func askNeededPreview(_ question: String) -> String { "\(directAnswerLabel) · \(question)" }
    static func choiceNumberList(_ numbers: [Int]) -> String {
        Array(Set(numbers)).sorted().map { String($0) }.joined(separator: ", ")
    }
    static let choiceA11yHint = "눌러서 체크하거나 해제하세요. 여러 개 고른 뒤 보내기를 누르세요"
    /// #671 PR B(규격 §5.1): 「하나만」 카드 행 = 라디오 — 상태는 값으로, 바꿔 고르기를 힌트로 말한다(SwiftUI 에 radio 역할이 없다).
    static func choiceRadioA11yValue(_ selected: Bool) -> String { selected ? "선택됨, 하나만 고를 수 있음" : "선택 안 됨, 하나만 고를 수 있음" }
    static let choiceRadioA11yHint = "하나만 고를 수 있습니다. 누르면 이 항목으로 바꿉니다. 고른 뒤 보내기를 누르세요"
    /// §3.1(#629): 하드웨어 키보드가 연결돼 있을 때 열린 카드 아래 작은 안내.
    static let choiceKeyHint = "⌥1~9 체크 · ⌥Enter 보내기"
    /// iPad ⌘ 길게 누르기 단축키 목록에 보이는 이름.
    static func choiceKeyToggle(_ number: Int) -> String { "선택지 \(number)번 체크" }
    static let choiceKeySend = "선택지 보내기"

    // 「내 차례」 가족(리디자인 4차 1b · #954 ④): 카드 머리 · 도크 · 직접 답변 카드 · 접힌 줄 꼬리말 — 웹 strings.choices.turn …
    // dockJump 와 같은 말. 이름 조사는 웹 `subjectParticle` 과 같은 규칙(꼬리 이모지를 건너뛴 마지막 한글 음절, 없으면 「이」 — `typingParticle`).
    static let turnPill = "내 차례"
    static let turnKindOne = "하나만 선택"
    static let turnKindMany = "여러 개 선택"
    static let turnAlertKind = "알림 확인"
    static func turnChooseWho(_ name: String) -> String { "\(name)\(typingParticle(name)) 선택을 기다립니다" }
    static func turnConfirmWho(_ name: String) -> String { "\(name)\(typingParticle(name)) 확인을 기다립니다" }
    static let turnSendIdle = "고른 뒤 보내기"
    static let turnAskKind = "직접 답변"
    static func turnAskWho(_ name: String) -> String { "\(name)\(typingParticle(name)) 답을 기다립니다" }
    static let turnAskHint = "입력창에 이 질문을 인용해 둡니다. 답은 평소처럼 씁니다."
    static let turnAskWrite = "답 쓰기"
    static let turnElsewhere = "다른 기기에서 보냄"
    static let turnDockJump = "질문으로 가기"
    /// 카드 머리 종류: 「하나만 선택」 / 「여러 개 선택」 — 서비스 봇(플릿 알림)이 물으면 앞에 「알림 확인 · 」.
    static func turnKind(_ mode: AgentChoices.Mode, service: Bool) -> String {
        let kind = mode == .one ? turnKindOne : turnKindMany
        return service ? turnAlertKind + " · " + kind : kind
    }
    /// 주 버튼: 고르기 전 「고른 뒤 보내기」(비활성) → 「1, 3번 보내기」 → 보내는 중 「보내는 중…」(웹 sendIdle · sendNumber · sending).
    static func turnSendLabel(_ numbers: [Int], sending: Bool) -> String {
        if sending { return outgoingSending }
        return numbers.isEmpty ? turnSendIdle : "\(choiceNumberList(numbers))번 보내기"
    }
    /// 도크 한 줄(방향안 1b): 「하나만 선택 · 1. (권장) 웹부터 구현」 — 개수는 카드에 있으니 뺀다. 직접 답변은 「직접 답변 · 질문」.
    static func turnDockChoice(_ a: AgentChoices.RoomAnswer) -> String {
        "\(a.mode == .many ? turnKindMany : turnKindOne) · \(a.number). \(a.label)"
    }
    static func turnDockSummary(_ turn: AgentChoices.Turn) -> String {
        switch turn {
        case .choice(_, let answer): return turnDockChoice(answer)
        case .ask(_, let question): return askNeededPreview(question)
        case .approval(_, let number, let label): return approvalPreview(number: number, label: label)
        }
    }

    // 방 줄의 상태 칸 · 맨 위 「내 차례」 줄 · 방 종류(보조기기용) — 웹 strings.rooms 의 working · waiting · unreadBadge · turnTitle · turnWait ·
    // kindLabel · halted · closed 와 같은 말.
    static let roomWorking = "작업 중"
    static let roomWaiting = "대기 중"
    static let roomUnread = "새 글"
    static let roomTurnTitle = "내 차례, 답을 기다리는 방"
    /// 방 이름에 붙는 말: 「하람✴️」 + 「이 답을 기다립니다」.
    static func roomTurnWait(_ name: String) -> String { "\(typingParticle(name)) 답을 기다립니다" }
    static let roomStateHalted = "정지"
    static let roomStateClosed = "닫힘"
    static func roomKindLabel(_ kind: RoomBoard.Kind) -> String {
        switch kind {
        case .agent: return "에이전트 방"
        case .person: return "대화방"
        case .service: return "알림만 오는 방"
        }
    }

    // 활동 줄(4차 1a · #954 ⑥): 타임라인 맨 아래 보낸이마다 한 줄 — 웹 strings.chat.activity · activityRegion 과 같은 말.
    static func activityLabel(_ kind: StatusActivity.Kind) -> String {
        switch kind {
        case .typing: return "입력 중"
        case .thinking: return "생각하는 중"
        case .working: return "작업 중"
        case .waiting: return "대기 중"
        }
    }
    static let activityRegion = "활동"
    /// 화면 낭독·복사용 한 줄: 칸 사이는 실제 공백 글자(「mom 입력 중」 · 「서서 작업 중 Bash: ls」). 빈 칸은 건너뛴다.
    static func activityAccessibility(name: String, label: String?, detail: String) -> String {
        [name, label ?? "", detail].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

// #405 P2 모닥불 테마 문구.
extension Strings {
    /// 영문 이름(뒤로 가기·내비게이션 제목). 오프닝·목록 머리 워드마크는 같은 글자를 윤곽으로 그린다(HandeWordmarkArt).
    static let wordmark = "hande"
    static let campfireEmpty = "아직 피운 모닥불이 없습니다"
    /// 빈 목록의 단추(웹 strings.rooms.create). 메뉴와 시트에서는 「새 대화방」이라고 한다.
    static let kindleRoom = "불 피우기"
    /// 이 기기에서 멈춘 방(운영자가 닫은 방이 아닌 정지) — 방 행 보조 글자.
    static let roomClosedPreview = "멈춘 방"
    /// 운영자가 닫은 방(`SyncHaltReason.roomClosed`) — 방 행 보조 글자.
    static let roomClosedByOperator = "닫힌 방 · 운영자가 닫음"
    /// 정지된 방의 보조 글자(방 줄의 미리보기 자리).
    static func roomOutNote(_ reason: String?) -> String { reason == SyncHaltReason.roomClosed ? roomClosedByOperator : roomClosedPreview }
    static let roomNoMessages = "아직 아무도 말하지 않았어요"
    /// 오늘의 불 세기(방 행 아이콘 불꽃 1~3단, 숫자 없음) — VoiceOver 만 말로.
    static func fireLevelLabel(_ level: Int) -> String {
        switch level {
        case ...1: return "오늘의 불 세기 조용함"
        case 2: return "오늘의 불 세기 보통"
        default: return "오늘의 불 세기 활발"
        }
    }
    /// 대화방 제목 아래 사람 요약: ●●● 가족 3 · ● 에이전트 공명
    static func seatPeople(_ count: Int) -> String { "가족 \(count)" }
    static func seatAgents(_ names: [String]) -> String { "\(agentBadge) \(names.joined(separator: ", "))" }
    /// 설정 「화면」 — 테마(밤 고정이 기본, 낮불은 e-ink·밝은 곳용 고대비).
    static let themeSection = "화면"
    static let themeLabel = "테마"
    static let themeNight = "밤 (기본)"
    static let themeDay = "낮불 (e-ink·밝은 곳)"
    static let themeHint = "낮불은 e-ink 태블릿과 밝은 곳에서 읽기 쉬운 고대비 화면입니다. 사람은 ●, 에이전트는 ◆ 로 구별합니다."
    /// 기기 종류(기기 ID 둘째 마디) → 표시. 없으면 표시하지 않는다.
    static let deviceKinds: [String: String] = [
        "iphone": "아이폰", "ipad": "아이패드", "pc": "PC", "web": "웹", "android": "안드로이드", "mac": "맥",
    ]
    /// 다른 사람 말풍선 위 이름줄: 오너 · PC. 이름은 `PersonNames`(#1077: 사람은 릴레이 닉네임 → 기본 표 → actor).
    static func senderLabel(device: String, names: PersonNames = .builtIn) -> String {
        let name = names.participant(device: device)
        guard let kind = DeviceKindName.of(device) else { return name }
        return "\(name) · \(kind)"
    }
    /// 목록 미리보기 한 줄: 줄바꿈·마크다운 기호(**, `, 줄 앞 #·>·|)는 걷어 낸다.
    static func previewLine(name: String, body: String) -> String {
        let lines = body.split(separator: "\n").map { line -> String in
            var s = line.trimmingCharacters(in: .whitespaces)
            while let c = s.first, "#>|".contains(c) { s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces) }
            return s
        }.filter { !$0.isEmpty }
        let flat = lines.joined(separator: " ").replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        return name.isEmpty ? flat : "\(name): \(flat)"  // 이름이 비면 접두 없이(1:1 방 — 웹 previewLine 과 같다)
    }
}

enum DeviceKindName {
    static func of(_ device: String) -> String? { DeviceLabel.kind(device).flatMap { Strings.deviceKinds[$0] } }
}

// #405 P3 키보드·편의 문구.
extension Strings {
    static let unreadLabel = "안 읽은 글"
    static let shortcutReadTimeline = "대화 읽기"
    static let shortcutPreviousRoom = "이전 대화방"
    static let shortcutNextRoom = "다음 대화방"
    static let shortcutRoomList = "대화방 목록"
}

// #405 메시지 시간 표시.
extension Strings {
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "a h:mm"
        return f
    }()
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "M월 d일 EEEE"
        return f
    }()
    private static let dayYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "yyyy년 M월 d일 EEEE"
        return f
    }()

    /// 말풍선 옆 시간: 오후 3:58
    static func messageTime(_ date: Date) -> String { timeFormatter.string(from: date) }

    /// 날짜 구분선: 오늘 · 어제 · 10월 18일 토요일 · (다른 해) 2025년 10월 18일 토요일
    static func dayLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "오늘" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "어제" }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return (sameYear ? dayFormatter : dayYearFormatter).string(from: date)
    }

    private static let shortDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "M월 d일"
        return f
    }()
    private static let shortDayYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "yyyy년 M월 d일"
        return f
    }()

    /// 방 목록 카드 오른쪽: 마지막 말이 언제였나(오너 2026-10-30) — 방금 · N분 전 · N시간 전 · N일 전(7일 미만) · 10월 18일 · 2025년 10월 18일.
    /// 기준은 `MessageRecord.receivedAt`(동기화된 글 = 릴레이 기록 시각). 시계가 어긋나 미래 시각이면 「방금」.
    static func relativeTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "방금" }
        if seconds < 3_600 { return "\(Int(seconds / 60))분 전" }
        if seconds < 86_400 { return "\(Int(seconds / 3_600))시간 전" }
        if seconds < 7 * 86_400 { return "\(Int(seconds / 86_400))일 전" }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return (sameYear ? shortDayFormatter : shortDayYearFormatter).string(from: date)
    }

    /// 「내 마지막 말」 펼친 목록의 시각: 오늘 = 오후 3:58 · 어제 오후 3:58 · 10월 18일 오후 3:58 · (다른 해) 2025년 10월 18일 오후 3:58.
    /// 오늘 말이 적으면 지난 날 말로 채우므로(`LastSent.earlier`) 날짜를 붙여 오늘 것과 구별한다.
    static func lastSentTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let clock = messageTime(date)
        if calendar.isDate(date, inSameDayAs: now) { return clock }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "어제 \(clock)" }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return "\((sameYear ? shortDayFormatter : shortDayYearFormatter).string(from: date)) \(clock)"
    }
}

// #414 오프닝 화면.
extension Strings {
    static let openingKorean = "한데"
    static let openingTagline = "모닥불가에 한데 모여 이야기를 나눠요"
    static let openingAccessibility = "한데. 모닥불가에 한데 모여 이야기를 나눠요. 불을 피우는 중"
}

// 디자인 2차-A(2026-10-31) 2c~2f 화면 문구 — 화면 전용(AppModel 이 쓰는 문구는 Strings.swift).
extension Strings {
    // 2c 대화 목록 빈 상태 · 순서 편집
    static let emptyRoomsHint = "운영자가 초대하면 여기에 자리가 생겨요."
    /// 초대가 있을 때 빈 상태 아래 안내 카드 — 건수 숫자 대신 「있어요」.
    static let invitesInBellPlain = "받은 초대가 있어요. 오른쪽 위 알림에서 수락하세요."

    // 2d 대화방 상태
    static let relayUnreachableBanner = "연결이 끊겼습니다. 연결되면 이어서 보냅니다."
    /// #654 방 목록 머리 아래: 릴레이에 닿지 않는 동안(`AppModel.reconnecting`) — 등록 화면 대신 목록을 보이며 연결을 기다린다.
    static let roomsReconnectingBanner = "연결 중입니다. 연결되면 새 글을 불러옵니다."
    /// 운영자가 닫은 방(`SyncHaltReason.roomClosed`) — 입력창 자리의 안내 상자.
    static let roomClosedTitle = "운영자가 이 대화방을 닫았습니다"
    static let roomClosedBody = "지난 글은 읽을 수 있습니다. 다시 열려면 운영자에게 말해 주세요."

    // 2e 설정
    static let settingsThisDevice = "이 기기"
    static let settingsDeviceManage = "기기 관리"
    static let settingsAccount = "계정"
    static let settingsDanger = "위험 구역"
    static let settingsAbout = "정보"
    static let serverChangeShort = "바꾸기"
    static let themeChipNight = "밤"
    static let themeChipDay = "낮불"
    static let themeChipSun = "볕"
    static let themeChipAuto = "시스템"
    static let themeSunHint = "밝은 곳의 일반 화면입니다. 옅은 하늘색 바탕에 짙은 글자입니다."
    static let themeAutoHint = "iPhone이 라이트 모드면 볕, 아니면 밤으로 바뀝니다."
    /// 테마 타일 이름(테마 리디자인 5차).
    static func themeModeName(_ mode: HandeThemeMode) -> String {
        switch mode {
        case .night: return themeChipNight
        case .day: return themeChipDay
        case .sun: return themeChipSun
        case .auto: return themeChipAuto
        }
    }
    /// 타일 아래 한 줄 안내 — 지금 고른 테마.
    static func themeModeHint(_ mode: HandeThemeMode) -> String {
        switch mode {
        case .night: return themeNightHint
        case .day: return themeDayHint
        case .sun: return themeSunHint
        case .auto: return themeAutoHint
        }
    }
    static let themeNightHint = "밤이 기본입니다. 시스템 다크/라이트를 따르지 않습니다."
    static let themeDayHint = "e-ink·강한 햇빛용. 흰 바탕에 먹 글자, 고대비에 움직임이 꺼집니다."
    /// 설정 「화면」 — 하드웨어 키보드로 대화를 읽을 때 ↑/↓ 한 번의 이동(`HardwareKeys.ArrowScrollStep`).
    static let arrowStepLabel = "↑/↓ 키 이동"
    static func arrowStepChip(_ step: HardwareKeys.ArrowScrollStep) -> String {
        switch step {
        case .small: return "작게"
        case .medium: return "보통"
        case .large: return "크게"
        case .bubble: return "말풍선"
        }
    }
    static func arrowStepHint(_ step: HardwareKeys.ArrowScrollStep) -> String {
        switch step {
        case .small: return "키보드 ↑/↓ 한 번에 화면의 1/6씩 움직입니다."
        case .medium: return "키보드 ↑/↓ 한 번에 화면의 1/3씩 움직입니다. 기본값입니다."
        case .large: return "키보드 ↑/↓ 한 번에 화면의 2/3씩 움직입니다."
        case .bubble: return "키보드 ↑/↓ 한 번에 말풍선 하나씩 움직입니다(예전 방식)."
        }
    }
    static let pushLabel = "새 메시지 알림"
    /// 설정 행 값(짧게). 긴 설명판 `lockPreview(_:)` 는 측정 기록·접근성용으로 남긴다.
    static func lockPreviewShort(_ value: LockScreenPreview) -> String {
        switch value {
        case .unknown: return "확인 전"
        case .off: return "꺼짐"
        case .whenUnlocked: return "잠금 해제 시"
        case .never: return "안 함"
        case .always: return "항상"
        }
    }
    static let lockPreviewWarningBodyShort = "「잠금 해제 시」로 바꾸면 잠금화면에는 「새 메시지」만 보입니다."
    static let copyAction = "복사"
    static let operatorInfo = "운영자용 정보"
    static let relayLabel = "서버"
    static let lobbyHintPlain = "로비 키는 이 기기의 공개 키 묶음입니다. 앱을 열 때마다 채웁니다."
    static let logoutHintPlain = "세션만 지웁니다. 다시 로그인하면 같은 기기로 이어집니다."
    static let wipeDangerBody = "이 기기의 키와 대화가 모두 지워집니다. 되돌릴 수 없습니다."
    /// 정보 칸의 링크 이름(목적지는 `PolicyLinks.deleteAccount` 그대로).
    static let deleteDataGuide = "데이터 삭제 안내"
    static let versionShort = "버전"

    // 2e 알림함
    static let notifyCopyLogsShort = "기록 복사"
    static let notifyEmptyBody = "받은 초대와 새 기기 승인이 여기 모입니다."
    static let inviteKicker = "새 대화방 초대"
    /// 카드 머리: 「새 대화방 초대 · 방금」 — 시각을 모르면 「새 대화방 초대」만.
    static func inviteKickerLine(_ when: String?) -> String {
        guard let when, !when.isEmpty else { return inviteKicker }
        return "\(inviteKicker) · \(when)"
    }
    static func inviteCardBody(_ room: String) -> String { "「\(room)」에 초대받았습니다. 운영자가 이 기기를 초대했습니다." }
    static func inviteFailedTitle(_ room: String) -> String { "「\(room)」에 들어가지 못했습니다" }
    /// 실패 횟수를 사람 말로(한·두·세 번, 넷부터는 숫자). 기술 사유는 진단 기록으로.
    static func inviteAutoFailedPlain(_ tries: Int) -> String {
        "자동 수락이 \(countWord(tries)) 안 됐습니다. 다시 해도 괜찮습니다."
    }
    static func countWord(_ n: Int) -> String {
        switch n {
        case ...1: return "한 번"
        case 2: return "두 번"
        case 3: return "세 번"
        default: return "\(n)번"
        }
    }

    // 2f 정지된 기기
    static let haltedDeviceTitle = "이 기기의 대화가\n멈췄습니다"
    static let haltedDeviceHint = "운영자에게 알려 주세요. 아래 기록을 붙여 보내면 원인을 찾을 수 있습니다."
}
