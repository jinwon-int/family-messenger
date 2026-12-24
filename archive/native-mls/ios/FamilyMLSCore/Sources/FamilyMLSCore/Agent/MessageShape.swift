// 글 하나를 무엇으로 그릴지(「A 둘레」 #1174): 말풍선 · 보고서 카드 · 질문 카드. 웹 `ui.js` bubble 과 같은 판정을 화면 없이 정한다(Linux `swift test`).
// - 답을 기다리는 질문은 글까지 카드 한 장에 담는다. 나머지 글이 보고서면 그 글은 보고서 카드로 위에 따로 선다.
// - 답한 질문은 머리줄만 뺀 보통 말풍선이다. 닫힌 선택지는 질문이 아니라 보통 글이다.
import Foundation

public struct MessageShape: Equatable {
    /// 글에 걸린 질문.
    public enum Turn: Equatable {
        /// 봇의 허락 요청(#1058).
        case approval(AgentApproval.Request, AgentApproval.State)
        case choices(AgentChoices.Card)
        /// 「직접 답변」의 질문 한 줄.
        case ask(String)
    }

    public enum Report: Equatable {
        /// 에이전트의 긴 답(제목 · 표 · 코드가 있거나 12줄 초과, #954).
        case agent
        /// 플릿 알림(#998, ALERT-REFS-V1 §3): 노드 알림(`[노드] #번호` 머리)은 길이와 상관없이, 릴레이가 만든 글은 긴 것만.
        case alert
    }

    public let turn: Turn?
    public let report: Report?
    /// 선택지가 든 글을 카드에 나눠 담을 조각.
    public let layout: AgentChoices.Layout?
    /// 카드 밖(말풍선이나 보고서 카드)에 보일 글. 카드나 허락 기록이 글을 대신하면 nil.
    public let text: String?
    /// 답이 쓴 스킬 이름(#834). 스킬 줄은 `text` 에 없다.
    public let skills: [String]

    /// - Parameters:
    ///   - fromAgent: 남이 보낸 에이전트의 글인가.
    ///   - approval: 허락 요청의 상태(`AgentApproval.states`).
    ///   - card: 선택지 카드(`AgentChoices.cards`).
    ///   - ask: 열린 직접 답변의 질문.
    public init(_ record: MessageRecord, fromAgent: Bool, approval: AgentApproval.State? = nil, card: AgentChoices.Card? = nil, ask: String? = nil) {
        let isText = record.kind == .text
        let split = isText && fromAgent ? AgentSkills.split(record.body) : (body: record.body, skills: [])
        let body = split.body
        skills = split.skills
        if isText, fromAgent, let request = AgentApproval.request(in: record.body) {
            self.turn = .approval(request, approval ?? .closed)
            self.report = nil
            self.layout = nil
            self.text = nil
            return
        }

        var turn = ask.map { Turn.ask($0) }
        var layout: AgentChoices.Layout?
        if let card, card.state != .closed {
            turn = .choices(card)
            layout = AgentChoices.layout(body)
        }
        var report: Report?
        if isText, fromAgent {
            // 질문은 카드에 따로 보이므로 나머지 글로만 정한다.
            if AgentMarkdown.isReport(layout?.around ?? body) { report = .agent }
        } else if isText, record.senderActor == AlertRefs.fleetActor {
            if AlertRefs.isNodeAlert(body) || AgentMarkdown.isReport(body) { report = .alert }
        }
        self.turn = turn
        self.layout = layout
        self.report = report

        if let layout {
            if !Self.asks(turn) {
                text = layout.plain
            } else {
                text = report.map { $0 == .alert ? layout.rest : layout.around }
            }
        } else if case .ask? = turn, fromAgent, report == nil {
            text = nil
        } else {
            text = body
        }
    }

    /// 답을 기다리는가 — 말풍선이 아니라 카드로 보인다.
    public var isAsking: Bool { Self.asks(turn) }

    /// 알림의 질문: 알림 글까지 카드 한 장이다. 에이전트의 보고서는 한 열을 다 쓰는 카드라 질문 카드를 그 아래에 둔다.
    public var alertAsks: Bool { report == .alert && isAsking && layout != nil }

    /// 보고서 카드가 접힌 채로 오는가(오너 2026-12-24 — 어느 방에서나, 사용자가 손대기 전). 답을 기다리는 알림은 글이 곧 질문이라 펼쳐 둔다.
    public var startsFolded: Bool { report != nil && !alertAsks }

    private static func asks(_ turn: Turn?) -> Bool {
        switch turn {
        case .approval(_, let state)?: return state == .open
        case .choices(let card)?: return card.state == .open
        case .ask?: return true
        case nil: return false
        }
    }
}
