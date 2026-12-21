// #1143 A: 잠금화면 알림에서 바로 결정하기 — 순수 규칙(시험 가능, Linux 스모크도 컴파일).
//
//   1. NSE 가 복호화한 **에이전트** 글에 알림 카테고리를 단다(`category(for:)`): 승인 요청 → `fc.approval`([허락][거절]),
//      「하나만 선택」 항목 2·3개 → `fc.choice2` / `fc.choice3`([1번][2번]([3번]) + [답변 안 함]). 그 밖은 nil(일반 `fc.message`).
//      여러 개 선택 · 항목 4개 이상은 알림 안에서 고르지 않는다(앱에서 고른다).
//   2. 버튼 이름에는 내용이 없다(「허락」「1번」) — 선택지 글은 잠금을 푼 뒤 펼친 알림 본문에서만 보인다(#520).
//   3. 버튼을 누르면 앱이 **보내기 직전에 다시** 판정한다(`reply(for:...)`): 지금 저장된 방 글로 그 질문이 아직 열려 있을 때만,
//      카드 [보내기] · [답변 안 함] · 승인 카드 버튼이 보내는 글과 **같은 글**을 돌려준다. 이미 답함 · 답변 안 함 · `대체:` · 새 질문으로
//      닫혔으면 `.closed`(보내지 않는다). 승인 문구가 든 항목도 카드와 같은 글이므로 브리지 판정은 바뀌지 않는다.
//
// 카드와의 일치: RoomView 의 `answerChoice` · `dismissQuestion` · `answerApproval` 과 같은 Core 함수(`cards` · `openTurns` ·
// `composeReply` · `composeDismiss` · `composeQuoted` · `AgentApproval.states`)를 같은 입력(저장된 글만, 같은 serviceActors)으로 부른다.
import Foundation

public enum NotificationDecision {
    /// NSE 가 다는 카테고리 id — 앱이 같은 id 로 등록한다(`NotificationCategory`).
    public enum Category: String, CaseIterable, Equatable {
        case approval = "fc.approval"
        case choice2 = "fc.choice2"
        case choice3 = "fc.choice3"
    }

    /// 알림 버튼 id. 이름(「허락」「1번」 등)은 앱 문구가 정한다 — 여기에는 내용이 없다.
    public enum Action: String, CaseIterable, Equatable {
        case allow = "fc.allow"
        case deny = "fc.deny"
        case pick1 = "fc.pick.1"
        case pick2 = "fc.pick.2"
        case pick3 = "fc.pick.3"
        case dismiss = "fc.dismiss"

        /// 고른 번호(1~3). 번호 버튼이 아니면 nil.
        public var pick: Int? {
            switch self {
            case .pick1: return 1
            case .pick2: return 2
            case .pick3: return 3
            case .allow, .deny, .dismiss: return nil
            }
        }
    }

    /// 그 카테고리에 다는 버튼(순서대로).
    public static func actions(for category: Category) -> [Action] {
        switch category {
        case .approval: return [.allow, .deny]
        case .choice2: return [.pick1, .pick2, .dismiss]
        case .choice3: return [.pick1, .pick2, .pick3, .dismiss]
        }
    }

    /// 에이전트 글 본문 → 카테고리. 에이전트 글인지는 호출부(NSE)가 판정해 에이전트 글에만 부른다.
    public static func category(for text: String) -> Category? {
        if AgentApproval.request(in: text) != nil { return .approval }
        guard let choices = AgentChoices.parse(text), choices.mode == .one else { return nil }
        switch choices.items.count {
        case 2: return .choice2
        case 3: return .choice3
        default: return nil
        }
    }

    /// 보내기 직전 판정 결과.
    public enum Reply: Equatable {
        /// 승인 카드 버튼과 같은 답(앱 문구 `approvalReply(number, allow:)` 로 보낸다).
        case approval(number: Int, allow: Bool)
        /// 선택 카드 [보내기] · [답변 안 함] 과 같은 글.
        case text(String)
        /// 그 질문이 이제 열려 있지 않다(답함 · 답변 안 함 · 대체 · 새 질문 · 처리됨) 또는 저장된 글에 없다 — 보내지 않는다.
        case closed
        /// 버튼이 그 질문과 맞지 않는다(예: 항목 2개 질문에 [3번], 승인 요청에 번호 버튼) — 보내지 않는다.
        case mismatch
    }

    /// 지금 저장된 방 글(`records`, 보내는 중인 글 제외)로 seq 질문에 대한 버튼의 답을 다시 정한다.
    /// `askerName` = 카드가 인용 줄에 쓰는 질문한 쪽 이름(앱 `PersonNames.participant`).
    public static func reply(for action: Action, seq: Int64, records: [MessageRecord], roster: AgentRoster,
                             myDevice: DeviceID, serviceActors: Set<String> = [],
                             askerName: (MessageRecord) -> String) -> Reply {
        guard let question = records.first(where: { $0.seq == seq && $0.kind == .text }) else { return .closed }

        if let request = AgentApproval.request(in: question.body) {
            guard action == .allow || action == .deny else { return .mismatch }
            guard AgentApproval.states(records, roster: roster)[seq] == AgentApproval.State.open else { return .closed }
            return .approval(number: request.number, allow: action == .allow)
        }

        guard action != .allow, action != .deny else { return .mismatch }
        let cards = AgentChoices.cards(records, roster: roster, myDevice: myDevice, serviceActors: serviceActors)
        guard let card = cards[seq] else { return .closed }
        let choices = card.choices
        guard choices.mode == .one, (2...3).contains(choices.items.count) else { return .mismatch }
        guard card.state == .open else { return .closed }

        let body: String
        if let number = action.pick {
            guard number <= choices.items.count else { return .mismatch }
            body = choices.composeReply([number])
        } else {
            body = AgentChoices.dismissText
        }
        let multi = AgentChoices.openTurns(records, roster: roster, myDevice: myDevice, serviceActors: serviceActors)
            .contains { $0.multi && $0.turn.seq == seq }
        if multi {
            return .text(AgentChoices.composeQuoted(name: askerName(question), seq: seq,
                                                    question: .choice(mode: choices.mode, count: choices.items.count),
                                                    body: body))
        }
        return .text(action.pick == nil ? choices.composeDismiss() : body)
    }
}
