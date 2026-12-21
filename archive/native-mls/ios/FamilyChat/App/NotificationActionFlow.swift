// #1143 A 2단계: 잠금화면 알림 버튼으로 바로 결정 — 버튼 → (Face ID, 시스템) → 앱이 배경에서 깨어 재판정 → 한 번만 송신 / 안내.
//
//   - 보내기 직전에 그 질문이 아직 열려 있는지 다시 판정한다(Core `NotificationDecision.reply` — 카드와 같은 글). 닫혔으면 보내지 않는다.
//   - 보낼 글은 카드 [보내기] · [답변 안 함] · 승인 카드 버튼과 같다(브리지 판정 불변). 같은 모델 · 같은 송신 경로(단일 작성자).
//   - 릴레이가 받지 않았으면(보관 · 실패) 그 글을 버리고(`sendOnce`) 「보내지 못했어요」 로컬 알림만 띄운다 — 자동 재전송 없음.
// Apple 전용(UserNotifications) — Linux 스모크 복사 대상이 아니다(판정 · 송신 본체는 Core · AppModel 에 있다).
import Foundation
import UserNotifications
import FamilyMLSCore

enum NotificationActionResult: Equatable {
    case sent
    /// 보내지 않았다(사람이 읽는 사유 — 로컬 알림 본문).
    case notSent(String)
}

extension AppModel {
    /// 재판정이 읽는 방의 최신 글 수.
    static let decisionScan = 300

    func performNotificationAction(_ action: NotificationDecision.Action, room: RoomID, seq: Int64) async -> NotificationActionResult {
        await runWhileWokenByNotification { () async -> NotificationActionResult in
            await bootstrap()
            await refresh()   // 다른 기기에서 이미 답했는지 — 한 바퀴 동기화한 뒤 판정한다
            guard case .ready = phase else { return .notSent(Strings.notificationActionFailed) }
            let records = recentRecords(room: room, limit: AppModel.decisionScan)
            let names = personNames
            let reply = NotificationDecision.reply(for: action, seq: seq, records: records, roster: agentRoster, myDevice: deviceId,
                                                   serviceActors: Set(Strings.serviceNames.keys),
                                                   askerName: { names.participant(device: $0.senderDevice) })
            let text: String
            switch reply {
            case .approval(let number, let allow): text = Strings.approvalReply(number, allow: allow)
            case .text(let body): text = body
            case .closed, .mismatch: return .notSent(Strings.notificationActionClosed)
            }
            return await sendOnce(room: room, text: text) ? .sent : .notSent(Strings.notificationActionFailed)
        }
    }
}

/// 버튼으로 보내지 못했을 때의 로컬 알림 — 탭하면 그 방(`room` 키, 일반 알림과 같은 경로)이 열린다. 잠금 숨김 규칙도 같다(`fc.message`).
enum NotificationActionNotice {
    static func post(room: RoomID, reason: String) async {
        let content = UNMutableNotificationContent()
        content.title = Strings.notificationActionNoticeTitle
        content.body = reason
        content.userInfo = ["room": room]
        content.categoryIdentifier = NotificationCategory.message
        let request = UNNotificationRequest(identifier: "fc.action-notice.\(room)", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}
