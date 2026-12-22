// #1029(오너 선택 2026-12-11 「1」): 지난 보고서 카드는 접힌 채로 연다 — 방의 마지막 보고서 3개만 펼친다. 순수 Swift(Linux `swift test`).
//
// 왜: 방 열기 측정(#1029, run 48692669386 · 48696115224)에서 방 열기 시간은 펼친 보고서 카드에 놓인 글의 양을 따랐다.
// 접힌 카드(한 줄 요약)는 펼친 카드의 약 1/6 로, 사람 글과 비슷하다.
//
// 규칙:
// - 보고서 카드 = 화면이 `AgentReportCard` 로 그리는 글(`MessageRow` 의 두 갈래와 같은 판정 — `isReportCard`).
// - **경계는 방에 들어올 때 한 번 정하고 고정한다**(`foldBelow`): 그때 불러온 보고서 중 뒤에서 `keepLatest` 번째의 seq.
//   그보다 오래된(seq 가 작은) 보고서만 기본 접힘. 들어온 뒤 새로 온 보고서는 seq 가 커서 펼친 채다 — 읽는 중에 위 카드가 접혀
//   화면이 밀리지 않는다. 위로 올려 더 읽은 과거 글(#472)은 seq 가 작아 접힌 채로 붙는다.
// - 보고서가 `keepLatest` 개보다 적으면 경계 없음(아무것도 접지 않음). 그 뒤 과거 글을 더 읽어 개수가 차면 그때 정한다 —
//   새로 붙는 행만 경계 아래에 놓이므로 이미 보이던 카드는 바뀌지 않는다.
// - 접는 방(`foldedRooms`, 오너 2026-12-21)은 경계와 상관없이 모든 보고서 카드가 접힌 채로 열린다(마지막 3개 · 들어온 뒤 온 보고서도).
//   다른 방은 위 규칙 그대로.
// - 열린 「내 차례」 질문 글은 접지 않는다(질문을 읽고 답해야 한다).
// - 사용자가 직접 펼치거나 접은 카드는 그 선택을 따른다(화면 쪽 상태).
import Foundation

public enum ReportFold {
    /// 펼친 채로 두는 마지막 보고서 수(오너 선택 2026-12-11).
    public static let keepLatest = 3

    /// 화면이 보고서 카드로 그리는 글인가 — `MessageRow` 의 `isAgentReport`(에이전트의 긴 답) · `isFleetReport`(플릿 알림 보고서)와 같은 판정.
    /// 에이전트 글: 내 글이 아니고 · 글(.text)이고 · 에이전트 actor 이고 · 승인 요청/처리 결과가 아니고 · 스킬 줄을 뗀 본문이 보고서.
    /// 플릿 알림: 글(.text)이고 · 플릿 actor 이고 · 노드 알림 머리이거나 보고서 모양.
    public static func isReportCard(_ record: MessageRecord, roster: AgentRoster, myDevice: DeviceID) -> Bool {
        guard record.kind == .text else { return false }
        if !record.isMine(device: myDevice), roster.isAgent(record) {
            guard AgentApproval.request(in: record.body) == nil, AgentApproval.resolution(in: record.body) == nil else { return false }
            return AgentMarkdown.isReport(AgentSkills.split(record.body).body)
        }
        return record.senderActor == AlertRefs.fleetActor
            && (AlertRefs.isNodeAlert(record.body) || AgentMarkdown.isReport(record.body))
    }

    /// 경계: 보고서 seq 중 뒤에서 `keep` 번째(이보다 작은 seq 의 보고서가 기본 접힘). 보고서가 `keep` 개보다 적으면 nil.
    /// 보내는 중인 글(음수 seq)은 보지 않는다.
    public static func foldBelow(_ records: [MessageRecord], roster: AgentRoster, myDevice: DeviceID, keep: Int = keepLatest) -> Int64? {
        guard keep > 0 else { return nil }
        let reports = records.filter { $0.seq > 0 && isReportCard($0, roster: roster, myDevice: myDevice) }.map(\.seq).sorted()
        guard reports.count >= keep else { return nil }
        return reports[reports.count - keep]
    }

    /// 보고서 카드를 모두 접은 채로 여는 방(오너 2026-12-21) — 가장 새 보고서도 한 줄 요약으로 열고, 읽는 사람이 펼칠 때까지 접어 둔다.
    /// 공유 벡터 `report.fold_rooms` · 웹 `REPORT_FOLD_ROOMS` · Android `AgentMarkdown.REPORT_FOLD_ROOMS` 와 같은 목록.
    public static let foldedRooms: Set<String> = ["community-news"]

    /// 이 보고서 카드가 기본으로 접혀 있는가(사용자가 손대기 전). `openTurnSeq` = 열린 「내 차례」 질문 글. `room` = 지금 방.
    /// 접는 방(`foldedRooms`)이면 경계와 상관없이 접는다(열린 차례 · 보내는 중인 글은 빼고). 아니면 마지막 3개 규칙.
    public static func foldedByDefault(seq: Int64, foldBelow: Int64?, openTurnSeq: Int64?, room: String? = nil) -> Bool {
        if let room, foldedRooms.contains(room) { return seq > 0 && seq != openTurnSeq }
        guard let foldBelow, seq > 0, seq < foldBelow else { return false }
        return seq != openTurnSeq
    }
}
