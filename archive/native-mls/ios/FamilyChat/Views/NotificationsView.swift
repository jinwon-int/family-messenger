// 알림함(#521): 사람이 정할 일과 잘 안 된 일만 모은다 — 승인을 기다리는 새 기기, 받은 초대, 내 다른 기기를 초대하지 못한 방.
// 대화 목록에는 두지 않고 종 아이콘의 점으로만 알린다(오너 2026-10-28). 정한 결과는 `AppModel` 의 목록으로 돌아와 카드가 바뀌거나 사라진다.
import SwiftUI
import UIKit
import FamilyMLSCore

struct NotificationsView: View {
    @EnvironmentObject private var model: AppModel
    /// 지문을 맞춰 보는 중인 새 기기. 승인하거나 거절하면 카드가 먼저 사라지므로 카드가 아니라 여기서 든다.
    @State private var approving: DeviceCandidate?
    @State private var toast: String?

    var body: some View {
        HandeSheet(title: Strings.notifyTitle) {
            if model.notificationCount == 0 {
                SheetState(title: Strings.notifyEmpty, text: Strings.notifyEmptyBody).accessibilityIdentifier("notify-empty")
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(model.candidates) { candidate in
                        CandidateNotice(candidate: candidate) { approving = candidate }
                    }
                    ForEach(model.pendingInvites, id: \.room) { InviteNotice(room: $0.room) }
                    ForEach(model.siblingNotes) { SiblingNoteRow(note: $0) }
                    if anyInviteFailed { SheetHint(Strings.notifyHint) }
                }
            }
        } action: {
            // #535: 수락이 안 되는 까닭을 운영자에게 보낼 수 있게 — 기기 · 방 · 초대 상태와 최근 기록(비밀값 없음).
            Button(Strings.notifyCopyLogsShort) {
                UIPasteboard.general.string = model.diagnosticsReport()
                toast = Strings.notifyCopied
            }
            .buttonStyle(TextButtonStyle())
            .accessibilityLabel(Strings.notifyCopyLogs)
            .accessibilityHint(Strings.notifyCopyLogsHint)
            .accessibilityIdentifier("notify-copy-logs")
        }
        .handeToast($toast)
        .sheet(item: $approving) { CandidateApprovalView(candidate: $0).environmentObject(model) }
    }

    /// 「기록 복사」를 권하는 안내는 초대를 받아들이지 못했을 때만 필요하다.
    private var anyInviteFailed: Bool {
        model.inviteStates.values.contains { if case .failed = $0 { return true } else { return false } }
    }
}

/// 받은 초대. 수락하면 그 방에 들어가고, 무시하면 이번 실행에서만 숨긴다(다음에 앱을 열면 다시 보인다).
/// 가족 기기의 새 초대와, 오너 기기에서 자동 참여가 실패한 초대가 같은 카드를 쓴다. 실패한 까닭은 진단 기록에 남는다.
private struct InviteNotice: View {
    @EnvironmentObject private var model: AppModel
    let room: RoomID
    @State private var busy = false
    @State private var message: String?

    private var tries: Int? {
        if case .failed(let tries, _)? = model.inviteStates[room] { return tries }
        return nil
    }

    var body: some View {
        let name = model.personNames.roomLabel(room)
        let failed = tries != nil
        NoticeCard(title: failed ? Strings.inviteFailedTitle(name) : Strings.inviteCardTitle(name),
                   text: tries.map(Strings.inviteAutoFailedPlain) ?? message ?? Strings.inviteCardBody,
                   failed: failed,
                   busy: busy || model.inviteStates[room] == .accepting ? Strings.inviteAccepting : nil) {
            ButtonPair {
                Button(failed ? Strings.retryInvite : Strings.acceptInvite) { Task { await accept() } }
                    .buttonStyle(.notice(failed ? .secondary : .primary))
                    .accessibilityIdentifier("invite-accept")
            } other: {
                Button(Strings.ignoreInvite) { model.dismissInvite(room: room) }
                    .buttonStyle(.notice(.secondary))
                    .accessibilityIdentifier("invite-ignore")
            }
        }
    }

    private func accept() async {
        busy = true
        message = nil
        defer { busy = false }
        do { try await model.acceptInvite(room: room) } catch { message = Strings.inviteAcceptFailed("\(error)") }
    }
}

/// 승인을 기다리는 새 기기(#574, 알림함 · 내 기기). 기기 이름과 지문은 맞춰 보는 시트에서 본다.
struct CandidateNotice: View {
    @EnvironmentObject private var model: AppModel
    let candidate: DeviceCandidate
    let onCompare: () -> Void

    var body: some View {
        NoticeCard(title: Strings.candidateIncoming,
                   text: Strings.candidateUntil(Strings.deviceOwner(candidate.deviceId, names: model.personNames),
                                                Date(timeIntervalSince1970: TimeInterval(candidate.expiresAt)))) {
            ButtonPair {
                Button(Strings.candidateApproveButton, action: onCompare)
                    .buttonStyle(.notice(.primary))
                    .accessibilityIdentifier("candidate-approve")
            } other: {
                Button(Strings.candidateIgnoreButton) { model.dismissCandidate(candidate.deviceId) }
                    .buttonStyle(.notice(.secondary))
                    .accessibilityIdentifier("candidate-ignore")
            }
        }
    }
}

/// 내 다른 기기를 초대하지 못했다는 알림(#574). 정할 것이 없어 상자도 단추 줄도 없다.
private struct SiblingNoteRow: View {
    @EnvironmentObject private var model: AppModel
    let note: AppModel.SiblingNote
    @Environment(\.hande) private var p

    var body: some View {
        HStack(spacing: 8) {
            HandeLineIcon(.alert, size: 19).foregroundStyle(p.warnText)
            Text(note.text)
                .font(.subheadline)
                .foregroundStyle(p.text2)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { model.dismissSiblingNote(note.id) } label: { HandeLineIcon(.close, size: 18) }
                .buttonStyle(HandeToolStyle(color: p.text2))
                .accessibilityLabel(Strings.dismissNote)
        }
        .frame(minHeight: 48)
        .padding(.leading, 4)
    }
}
